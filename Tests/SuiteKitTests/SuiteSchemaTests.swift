import Foundation
@testable import SuiteKit
import Testing

private struct Sample: Codable, Equatable {
    var count = 3
    var delay = 0.5
    var on = true
    var mode = "always"
    var widgets = ["a", "b"]
}

@MainActor
struct SuiteSchemaTests {
    let app = "tests-\(UUID().uuidString)"

    @Test func publishesWithDefaultsAndIsFoundByHub() throws {
        let schema = SuiteSchema(app: app, title: "Test", symbol: "gear", groups: [
            .init("Group", fields: [
                .toggle("on", "On"),
                .number("delay", "Delay", min: 0, max: 1, step: 0.1, unit: "с").visible(when: "mode", is: "edge"),
            ]),
        ])
        schema.publish(defaults: Sample())
        defer { try? FileManager.default.removeItem(at: SuitePaths.directory(for: app)) }

        let found = try #require(SuiteSchema.installed().first { $0.app == app })
        #expect(found.groups[0].fields[1].visibleWhen == .init("mode", ["edge"]))
        #expect(found.defaults["count"] == .number(3))
        #expect(found.defaults["on"] == .bool(true))
        #expect(found.defaults["widgets"]?.strings == ["a", "b"])
    }

    @Test func valuesRoundTripIntoAppModels() throws {
        // Хаб правит файл через SuiteValue, приложение читает его своей моделью: целые остаются целыми.
        let data = try JSONEncoder().encode(Sample())
        var values = try JSONDecoder().decode([String: SuiteValue].self, from: data)
        values["count"] = .number(7)
        values["delay"] = .number(1.25)
        values["on"] = .bool(false)
        let sample = try JSONDecoder().decode(Sample.self, from: JSONEncoder().encode(values))
        #expect(sample == Sample(count: 7, delay: 1.25, on: false))
    }
}
