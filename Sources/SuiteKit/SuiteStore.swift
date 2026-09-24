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

    /// Отпечаток файла на момент последнего чтения или записи: по нему лишние события папки отсекаются
    /// одним `stat`, без чтения и разбора JSON.
    private var stamp: FileStamp?
    private var directoryWatch: DirectoryWatch.Token?
    private var fileSource: DispatchSourceFileSystemObject?

    public init(app: String, name: String, default defaultValue: Value) {
        url = SuitePaths.directory(for: app).appendingPathComponent("\(name).json")
        stamp = FileStamp(url)
        value = Self.read(url) ?? defaultValue
        if !FileManager.default.fileExists(atPath: url.path) {
            write(value)
        }
        // Одна слежка на папку на всё приложение: в папке острова лежит с десяток файлов,
        // и раньше запись любого будила каждое хранилище.
        directoryWatch = DirectoryWatch.observe(url.deletingLastPathComponent()) { [weak self] in self?.fileEvent() }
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
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        // Файл есть, но не читается (поменялся формат, файл побился): откладываем копию рядом,
        // а не затираем её первым же сохранением - данные пользователя так не пропадут.
        guard !data.isEmpty else { return nil }
        let backup = url.deletingPathExtension().appendingPathExtension("старое.json")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? data.write(to: backup, options: .atomic)
        }
        return nil
    }

    /// Пишем сразу и здесь же: файлы маленькие, а порядок записей важнее - отложенная запись могла бы
    /// затереть то, что другое приложение записало после нас. Своя запись придёт событием папки:
    /// файл перечитается один раз, значение совпадёт - onChange не будет.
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
        let current = FileStamp(url)
        guard current != stamp else { return }
        // Файл подменили (атомарная запись) - слежку за ним ставим заново.
        if current?.inode != stamp?.inode {
            fileSource?.cancel()
            fileSource = watch(url)
        }
        stamp = current
        reload()
    }

    private func reload() {
        guard let fresh = Self.read(url), fresh != value else { return }
        value = fresh
        onChange?(fresh)
    }
}

/// Время изменения, размер и inode файла.
struct FileStamp: Equatable {
    let modified: timespec
    let size: off_t
    let inode: ino_t

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        modified = info.st_mtimespec
        size = info.st_size
        inode = info.st_ino
    }

    static func == (a: FileStamp, b: FileStamp) -> Bool {
        a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
            && a.size == b.size && a.inode == b.inode
    }
}

/// Слежка за папкой, общая для всех хранилищ в ней.
@MainActor
enum DirectoryWatch {
    final class Token {
        let path: String
        let id = UUID()
        init(path: String) { self.path = path }
        deinit {
            let path = path, id = id
            Task { @MainActor in DirectoryWatch.remove(path: path, id: id) }
        }
    }

    private final class Entry {
        let source: DispatchSourceFileSystemObject
        var handlers: [UUID: () -> Void] = [:]
        init(source: DispatchSourceFileSystemObject) { self.source = source }
    }

    private static var entries: [String: Entry] = [:]

    static func observe(_ directory: URL, _ handler: @escaping () -> Void) -> Token? {
        let path = directory.path
        if entries[path] == nil {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .extend, .rename, .delete], queue: .main
            )
            source.setEventHandler {
                MainActor.assumeIsolated {
                    entries[path]?.handlers.values.forEach { $0() }
                }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            entries[path] = Entry(source: source)
        }
        let token = Token(path: path)
        entries[path]?.handlers[token.id] = handler
        return token
    }

    static func remove(path: String, id: UUID) {
        guard let entry = entries[path] else { return }
        entry.handlers.removeValue(forKey: id)
        if entry.handlers.isEmpty {
            entry.source.cancel()
            entries.removeValue(forKey: path)
        }
    }
}
