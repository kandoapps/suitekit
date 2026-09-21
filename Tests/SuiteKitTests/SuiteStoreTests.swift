import Foundation
@testable import SuiteKit
import Testing

private struct Sample: Codable, Equatable {
    var count = 1
    var name = "a"
}

@MainActor
struct SuiteStoreTests {
    let app = "tests-\(UUID().uuidString)"

    @Test func writesDefaultAndPersistsUpdates() throws {
        let store = SuiteStore(app: app, name: "s", default: Sample())
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        #expect(FileManager.default.fileExists(atPath: store.url.path))

        store.update { $0.count = 5 }
        let reopened = SuiteStore(app: app, name: "s", default: Sample())
        #expect(reopened.value.count == 5)
    }

    @Test func picksUpExternalChanges() async throws {
        let store = SuiteStore(app: app, name: "s", default: Sample())
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        var seen: Sample?
        store.onChange = { seen = $0 }

        let data = try JSONEncoder().encode(Sample(count: 9, name: "hub"))
        try data.write(to: store.url, options: .atomic)

        for _ in 0 ..< 40 where seen == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(seen?.count == 9)
        #expect(store.value.name == "hub")
    }
}

@MainActor
struct SuiteStoreInPlaceTests {
    @Test func picksUpInPlaceWrites() async throws {
        let store = SuiteStore(app: "tests-\(UUID().uuidString)", name: "s", default: Sample())
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        var seen: Sample?
        store.onChange = { seen = $0 }

        let handle = try FileHandle(forWritingTo: store.url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: JSONEncoder().encode(Sample(count: 3, name: "inplace")))
        try handle.close()

        for _ in 0 ..< 40 where seen == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(seen?.name == "inplace")
    }
}
