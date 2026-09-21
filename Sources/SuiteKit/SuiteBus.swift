import Foundation

/// Короткие сообщения между приложениями набора через системные распределённые уведомления.
/// Подходит для сигналов («на полке новый файл», «открой остров»), не для больших данных:
/// большие данные кладутся в общую папку, а по шине отправляется только путь.
///
///     SuiteBus.post("island.open", ["tab": "shelf"])
///     let token = SuiteBus.observe("island.open") { payload in ... }
public enum SuiteBus {
    public typealias Payload = [String: String]

    private static func name(_ event: String) -> Notification.Name {
        Notification.Name("com.roman.suite.\(event)")
    }

    public static func post(_ event: String, _ payload: Payload = [:]) {
        DistributedNotificationCenter.default().postNotificationName(
            name(event), object: nil, userInfo: payload, deliverImmediately: true
        )
    }

    /// Обработчик вызывается на главном потоке. Храните токен, пока подписка нужна.
    public static func observe(_ event: String, handler: @escaping @MainActor (Payload) -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: name(event), object: nil, queue: .main) { note in
            let payload = note.userInfo as? Payload ?? [:]
            MainActor.assumeIsolated { handler(payload) }
        }
    }
}
