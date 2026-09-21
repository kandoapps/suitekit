import Foundation

/// Общая папка набора: ~/Library/Application Support/RomanSuite.
/// Каждое приложение хранит там свои настройки и данные, остальные приложения (и хаб) могут их читать.
public enum SuitePaths {
    public static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RomanSuite", isDirectory: true)
    }

    /// Папка конкретного приложения, например `RomanSuite/island`. Создаётся при первом обращении.
    public static func directory(for app: String) -> URL {
        let url = root.appendingPathComponent(app, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
