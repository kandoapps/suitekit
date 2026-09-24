import Foundation

/// Описание настроек приложения для хаба: какие поля есть, как их подписать, сгруппировать и какими контролами показать.
/// Приложение кладёт его в `RomanSuite/<app>/schema.json` при каждом запуске, хаб по нему рисует экран настроек
/// и правит `settings.json` (а приложение подхватывает изменения через `SuiteStore`).
///
///     SuiteSchema(app: "island", title: "Island", symbol: "capsule", groups: [
///         .init("Поведение", fields: [
///             .toggle("openOnFileDrag", "Раскрывать при перетаскивании файла"),
///             .number("hideDelay", "Сворачивать через", min: 0, max: 5, step: 0.1, unit: "с"),
///         ]),
///     ]).publish(defaults: IslandSettings())
public struct SuiteSchema: Codable, Equatable, Sendable {
    /// Папка приложения в `RomanSuite`, она же его идентификатор.
    public var app: String
    /// Название в списке хаба.
    public var title: String
    /// Значок SF Symbols.
    public var symbol: String
    /// Одна фраза о приложении под заголовком страницы.
    public var summary: String?
    /// Какое живое превью рисовать над настройками: «island», «sidebar». Незнакомое или пустое - без превью.
    public var preview: String?
    /// Имя файла настроек без `.json`.
    public var file: String
    public var groups: [Group]
    /// Значения по умолчанию: для кнопки «Сбросить». Заполняет `publish(defaults:)`.
    public var defaults: [String: SuiteValue]

    public init(app: String, title: String, symbol: String, summary: String? = nil,
                preview: String? = nil, file: String = "settings", groups: [Group]) {
        self.app = app
        self.title = title
        self.symbol = symbol
        self.summary = summary
        self.preview = preview
        self.file = file
        self.groups = groups
        defaults = [:]
    }

    public struct Group: Codable, Equatable, Sendable {
        public var title: String
        /// Пояснение под группой.
        public var footer: String?
        public var fields: [Field]

        public init(_ title: String, footer: String? = nil, fields: [Field]) {
            self.title = title
            self.footer = footer
            self.fields = fields
        }
    }

    public struct Field: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// Переключатель для Bool.
            case toggle
            /// Число с пределами и шагом (ползунок).
            case number
            /// Одно значение из списка (строка).
            case choice
            /// Упорядоченный набор из списка (массив строк): что включено и в каком порядке.
            case list
            /// Горячая клавиша: `key` - код клавиши (Int), `modifiersKey` - массив из control, option, command, shift.
            case hotkey
            /// Цвет строкой «#RRGGBB»: `options` - готовые образцы, плюс свой цвет из палитры.
            case color
            /// Строка, которую вводят руками (город для погоды). `unit` - подсказка в пустом поле.
            case text
        }

        public struct Option: Codable, Equatable, Sendable {
            public var value: String
            public var title: String
            /// Значок SF Symbols: хаб показывает его в живом превью и в списке.
            public var symbol: String?
            public init(_ value: String, _ title: String, symbol: String? = nil) {
                self.value = value
                self.title = title
                self.symbol = symbol
            }
        }

        public var key: String
        public var kind: Kind
        public var title: String
        public var help: String?
        public var min: Double?
        public var max: Double?
        public var step: Double?
        /// Единица после числа: «с», «pt».
        public var unit: String?
        public var options: [Option]?
        public var modifiersKey: String?
        /// Поле показывается, только когда другое поле равно одному из значений (например, задержки - только в режиме edge).
        public var visibleWhen: Condition?

        public struct Condition: Codable, Equatable, Sendable {
            public var key: String
            public var values: [String]
            public init(_ key: String, _ values: [String]) {
                self.key = key
                self.values = values
            }
        }

        public static func toggle(_ key: String, _ title: String, help: String? = nil) -> Field {
            Field(key: key, kind: .toggle, title: title, help: help)
        }

        public static func number(_ key: String, _ title: String, help: String? = nil,
                                  min: Double, max: Double, step: Double, unit: String? = nil) -> Field {
            var field = Field(key: key, kind: .number, title: title, help: help)
            field.min = min
            field.max = max
            field.step = step
            field.unit = unit
            return field
        }

        public static func choice(_ key: String, _ title: String, help: String? = nil, options: [Option]) -> Field {
            var field = Field(key: key, kind: .choice, title: title, help: help)
            field.options = options
            return field
        }

        public static func list(_ key: String, _ title: String, help: String? = nil, options: [Option]) -> Field {
            var field = Field(key: key, kind: .list, title: title, help: help)
            field.options = options
            return field
        }

        public static func color(_ key: String, _ title: String, help: String? = nil, options: [Option]) -> Field {
            var field = Field(key: key, kind: .color, title: title, help: help)
            field.options = options
            return field
        }

        public static func text(_ key: String, _ title: String, help: String? = nil, placeholder: String? = nil) -> Field {
            var field = Field(key: key, kind: .text, title: title, help: help)
            field.unit = placeholder
            return field
        }

        public static func hotkey(_ key: String, modifiers: String, _ title: String, help: String? = nil) -> Field {
            var field = Field(key: key, kind: .hotkey, title: title, help: help)
            field.modifiersKey = modifiers
            return field
        }

        /// Показывать поле, только когда `key` равно одному из `values`.
        public func visible(when key: String, is values: String...) -> Field {
            var copy = self
            copy.visibleWhen = Condition(key, values)
            return copy
        }

        init(key: String, kind: Kind, title: String, help: String?) {
            self.key = key
            self.kind = kind
            self.title = title
            self.help = help
        }
    }

    public static let fileName = "schema"

    /// Записывает схему в папку приложения вместе со значениями по умолчанию.
    /// `extra` - значения по умолчанию для вложенных ключей через точку («moduleOptions.weather.hours»).
    public func publish<Defaults: Encodable>(defaults: Defaults, extra: [String: SuiteValue] = [:]) {
        var copy = self
        if let data = try? JSONEncoder().encode(defaults),
           let values = try? JSONDecoder().decode([String: SuiteValue].self, from: data) {
            copy.defaults = values
        }
        copy.defaults.merge(extra) { _, new in new }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(copy) else { return }
        let url = SuitePaths.directory(for: app).appendingPathComponent("\(Self.fileName).json")
        if (try? Data(contentsOf: url)) == data { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Все опубликованные схемы в `RomanSuite`, по названию.
    public static func installed() -> [SuiteSchema] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: SuitePaths.root, includingPropertiesForKeys: nil
        )) ?? []
        return folders
            .compactMap { folder in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent("\(fileName).json")) else { return nil }
                return try? JSONDecoder().decode(SuiteSchema.self, from: data)
            }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }
}

/// Любое значение из JSON-файла настроек. Хаб не знает моделей приложений и работает с файлом через него.
public enum SuiteValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SuiteValue])
    case object([String: SuiteValue])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([SuiteValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: SuiteValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .number(let v):
            // Целые пишем без «.0», чтобы Int-поля приложений читались как раньше.
            if v.rounded() == v, abs(v) < 1e15 { try c.encode(Int(v)) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    public var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    public var number: Double? { if case .number(let v) = self { v } else { nil } }
    public var string: String? { if case .string(let v) = self { v } else { nil } }
    public var strings: [String]? {
        if case .array(let v) = self { v.compactMap(\.string) } else { nil }
    }
}
