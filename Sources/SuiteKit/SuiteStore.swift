import Foundation

/// JSON-файл в общей папке, который приложение читает при старте и перечитывает при изменении снаружи
/// (например, когда настройку поменял хаб).
///
///     let settings = SuiteStore(app: "island", name: "settings", default: IslandSettings())
///     settings.onChange = { new in ... }
///     settings.value.hideDelay
///
/// Незнакомые или отсутствующие поля в файле не ломают загрузку, если у модели есть значения по умолчанию
/// в `init(from:)` (см. `decodeIfPresent`).
@MainActor
public final class SuiteStore<Value: Codable & Equatable> {
    public private(set) var value: Value
    public let url: URL
    /// Вызывается, когда файл изменился снаружи и значение стало другим.
    public var onChange: ((Value) -> Void)?

    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?

    public init(app: String, name: String, default defaultValue: Value) {
        url = SuitePaths.directory(for: app).appendingPathComponent("\(name).json")
        value = Self.read(url) ?? defaultValue
        if !FileManager.default.fileExists(atPath: url.path) {
            write(value)
        }
        directorySource = watch(url.deletingLastPathComponent())
        fileSource = watch(url)
    }

    /// Меняет значение и сохраняет файл.
    public func update(_ change: (inout Value) -> Void) {
        var copy = value
        change(&copy)
        guard copy != value else { return }
        value = copy
        write(copy)
    }

    private static func read(_ url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func write(_ value: Value) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Следим и за папкой (атомарная запись подменяет файл целиком), и за самим файлом (запись на месте).
    /// После подмены файла слежку за ним ставим заново.
    private func watch(_ target: URL) -> DispatchSourceFileSystemObject? {
        let descriptor = open(target.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .rename, .delete], queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fileEvent() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func fileEvent() {
        fileSource?.cancel()
        fileSource = watch(url)
        reload()
    }

    private func reload() {
        guard let fresh = Self.read(url), fresh != value else { return }
        value = fresh
        onChange?(fresh)
    }
}
