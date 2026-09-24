import Darwin
import Foundation
import Observation

/// Нагрузка на Mac: процессор, память, диск, сеть. Опрашивается раз в пару секунд и только пока есть подписчики
/// (`retain` / `release`), так что без виджетов монитор не работает вовсе.
@MainActor
@Observable
public final class SystemStats {
    public static let shared = SystemStats()

    /// Загрузка процессора, 0...1.
    public private(set) var cpu: Double = 0
    /// Занятая память, 0...1, и в байтах.
    public private(set) var memory: Double = 0
    public private(set) var memoryUsed: UInt64 = 0
    public let memoryTotal = ProcessInfo.processInfo.physicalMemory
    /// Занятое место на системном диске, 0...1, и свободное в байтах.
    public private(set) var disk: Double = 0
    public private(set) var diskFree: Int64 = 0
    /// Скорость сети, байт в секунду.
    public private(set) var download: Double = 0
    public private(set) var upload: Double = 0

    @ObservationIgnored private var users = 0
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored private var lastTicks: (busy: Double, total: Double)?
    @ObservationIgnored private var lastBytes: (received: UInt64, sent: UInt64, at: Date)?

    /// Виджет появился на экране.
    public func retain() {
        users += 1
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                // Пока экран спит, не опрашиваем; в энергосбережении - реже.
                await Energy.nap(2)
            }
        }
    }

    /// Виджет ушёл с экрана; когда не осталось ни одного, опрос останавливается.
    public func release() {
        users = max(users - 1, 0)
        guard users == 0 else { return }
        poller?.cancel()
        poller = nil
        lastTicks = nil
        lastBytes = nil
    }

    private func sample() {
        if let ticks = Self.cpuTicks() {
            if let last = lastTicks, ticks.total > last.total {
                cpu = min(max((ticks.busy - last.busy) / (ticks.total - last.total), 0), 1)
            }
            lastTicks = ticks
        }
        if let used = Self.usedMemory() {
            memoryUsed = used
            memory = min(Double(used) / Double(max(memoryTotal, 1)), 1)
        }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity, total > 0 {
            diskFree = free
            disk = min(max(1 - Double(free) / Double(total), 0), 1)
        }
        if let bytes = Self.networkBytes() {
            let now = Date()
            if let last = lastBytes, bytes.received >= last.received, bytes.sent >= last.sent {
                let seconds = max(now.timeIntervalSince(last.at), 0.1)
                download = Double(bytes.received - last.received) / seconds
                upload = Double(bytes.sent - last.sent) / seconds
            }
            lastBytes = (bytes.received, bytes.sent, now)
        }
    }

    private static func cpuTicks() -> (busy: Double, total: Double)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = Double(info.cpu_ticks.0), system = Double(info.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2), nice = Double(info.cpu_ticks.3)
        return (user + system + nice, user + system + nice + idle)
    }

    /// Как «Используемая память» в Мониторинге системы: активная + связанная + сжатая.
    private static func usedMemory() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * UInt64(getpagesize())
    }

    /// Сколько байт прошло через настоящие сетевые интерфейсы (en*) с момента загрузки.
    private static func networkBytes() -> (received: UInt64, sent: UInt64)? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var received: UInt64 = 0, sent: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: item.pointee.ifa_name).hasPrefix("en"),
                  let data = item.pointee.ifa_data?.assumingMemoryBound(to: if_data.self)
            else { continue }
            received += UInt64(data.pointee.ifi_ibytes)
            sent += UInt64(data.pointee.ifi_obytes)
        }
        return (received, sent)
    }

    /// «1,2 МБ/с», «340 КБ/с»: коротко, для узких виджетов.
    public static func speed(_ bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case ..<1000: "0 КБ"
        case ..<1_000_000: "\(Int(bytesPerSecond / 1000)) КБ"
        case ..<100_000_000: String(format: "%.1f МБ", bytesPerSecond / 1_000_000).replacingOccurrences(of: ".", with: ",")
        default: "\(Int(bytesPerSecond / 1_000_000)) МБ"
        }
    }

    /// «12,4 ГБ».
    public static func gigabytes(_ bytes: Double) -> String {
        String(format: bytes >= 100e9 ? "%.0f ГБ" : "%.1f ГБ", bytes / 1e9).replacingOccurrences(of: ".", with: ",")
    }
}
