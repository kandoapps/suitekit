import Foundation
import Testing
@testable import SuiteKit

/// Хранилища одной папки делят одну слежку и перечитывают файл, только если он правда изменился.
@MainActor
struct SuiteStoreWatchTests {
    struct Box: Codable, Equatable { var n = 0 }

    @Test func externalWriteReachesStore() async throws {
        let app = "test-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(at: SuitePaths.directory(for: app)) }
        let a = SuiteStore(app: app, name: "a", default: Box())
        let b = SuiteStore(app: app, name: "b", default: Box())
        var seenA: [Int] = [], seenB: [Int] = []
        a.onChange = { seenA.append($0.n) }
        b.onChange = { seenB.append($0.n) }
        try await Task.sleep(for: .milliseconds(300))

        // Чужая атомарная запись в a: a видит новое значение, b молчит.
        try JSONEncoder().encode(Box(n: 7)).write(to: a.url, options: .atomic)
        try await Task.sleep(for: .milliseconds(400))
        #expect(seenA == [7])
        #expect(seenB.isEmpty)
        #expect(a.value.n == 7)

        // Своя запись не вызывает onChange, а файл на диске обновляется (в фоне).
        b.update { $0.n = 3 }
        try await Task.sleep(for: .milliseconds(400))
        #expect(seenB.isEmpty)
        let onDisk = try JSONDecoder().decode(Box.self, from: Data(contentsOf: b.url))
        #expect(onDisk.n == 3)

        // Запись на месте (без подмены файла) тоже замечается.
        let handle = try FileHandle(forWritingTo: a.url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: JSONEncoder().encode(Box(n: 42)))
        try handle.close()
        try await Task.sleep(for: .milliseconds(400))
        #expect(seenA == [7, 42])
    }
}
