import UserNotifications

/// Runs on the receiving iPhone the instant a push arrives — even when
/// OnlyUs is closed — and tells the backend "this was delivered". That is
/// what turns "Sent" into "Delivered" on the sender's screen.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        content = request.content.mutableCopy() as? UNMutableNotificationContent

        guard let receipt = request.content.userInfo["receipt"] as? String,
              let url = URL(string: receipt), url.scheme == "https" else {
            finish()
            return
        }
        var call = URLRequest(url: url)
        call.httpMethod = "POST"
        call.timeoutInterval = 8
        URLSession.shared.dataTask(with: call) { [weak self] _, _, _ in
            self?.finish()
        }.resume()
    }

    override func serviceExtensionTimeWillExpire() {
        finish()
    }

    private func finish() {
        guard let handler else { return }
        self.handler = nil
        handler(content ?? UNNotificationContent())
    }
}
