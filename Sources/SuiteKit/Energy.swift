import AppKit
import Observation

/// Когда можно тратить силы, а когда нет. Одна точка правды для всех приложений набора:
///
/// - `isAway`: экран спит, Mac заблокирован или сеанс переключён - никто ничего не видит.
///   Опросы и анимации встают целиком.
/// - `calm`: режим энергосбережения или «Уменьшить движение» - декоративные анимации стоят,
///   опросы идут реже (`interval`).
///
///     while !Task.isCancelled {
///         refresh()
///         await Energy.nap(60)        // минуту, с допуском на объединение пробуждений; спит, пока никого нет
///     }
@MainActor
@Observable
public final class Energy {
    public static let shared = Energy()

    public private(set) var screensAsleep = false
    public private(set) var sessionActive = true
    public private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    public private(set) var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    /// Никто не смотрит: экран спит или сеанс заблокирован.
    public var isAway: Bool { screensAsleep || !sessionActive }
    /// Декоративное движение выключено (блики, вращение, дыхание). Смысловые анимации остаются.
    public var calm: Bool { isAway || lowPower || reduceMotion }

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter
        let on = { [weak self] (name: Notification.Name, center: NotificationCenter, change: @escaping @MainActor (Energy) -> Void) in
            self?.observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    change(self)
                    self.wakeWaiters()
                }
            })
        }
        on(NSWorkspace.screensDidSleepNotification, workspace) { $0.screensAsleep = true }
        on(NSWorkspace.screensDidWakeNotification, workspace) { $0.screensAsleep = false }
        on(NSWorkspace.sessionDidResignActiveNotification, workspace) { $0.sessionActive = false }
        on(NSWorkspace.sessionDidBecomeActiveNotification, workspace) { $0.sessionActive = true }
        on(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, workspace) {
            $0.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        on(.NSProcessInfoPowerStateDidChange, .default) { $0.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        // Экран заблокирован, но не спит (заставка, ⌃⌘Q): сеанс формально активен, а смотреть некому.
        let distributed = DistributedNotificationCenter.default()
        on(Notification.Name("com.apple.screenIsLocked"), distributed) { $0.sessionActive = false }
        on(Notification.Name("com.apple.screenIsUnlocked"), distributed) { $0.sessionActive = true }
    }

    /// Интервал опроса с поправкой на режим: в экономии втрое реже.
    public func interval(_ base: Double) -> Double {
        calm ? base * 3 : base
    }

    /// Дождаться, пока кто-нибудь снова смотрит на экран. Если смотрит - возвращается сразу.
    /// Отменённая задача не висит: ожидание снимается сразу.
    public func untilPresent() async {
        guard isAway, !Task.isCancelled else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiters[id] = $0 }
        } onCancel: {
            Task { @MainActor in Energy.shared.waiters.removeValue(forKey: id)?.resume() }
        }
    }

    private func wakeWaiters() {
        guard !isAway, !waiters.isEmpty else { return }
        let ready = waiters.values
        waiters.removeAll()
        ready.forEach { $0.resume() }
    }

    /// Пауза в опросе: `seconds` с поправкой на режим, с допуском 10% (система объединяет пробуждения
    /// нескольких таймеров в одно - главное для батареи), а пока экран спит - ждёт, сколько нужно.
    public static func nap(_ seconds: Double) async {
        let energy = Energy.shared
        let pause = energy.interval(seconds)
        try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(max(pause * 0.1, 0.05)))
        await energy.untilPresent()
    }
}
