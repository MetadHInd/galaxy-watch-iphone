import UIKit
import UserNotifications
import os.log

/// Hands a quick reply from the watch to the "WearBridge Reply" shortcut.
///
/// iOS only lets an app open a URL while it is in the foreground, and a reply sent from the
/// watch usually arrives with the iPhone in a pocket. Then the reply becomes a notification,
/// and tapping it runs the shortcut. The notification is generic: iOS keeps it on disk, so the
/// name and text stay in memory and are lost if the app restarts before the tap.
final class QuickReplyLauncher: NSObject, UNUserNotificationCenterDelegate {

    static let shared = QuickReplyLauncher()

    private let logger = Logger(subsystem: "com.wearos.ancsbridge", category: "QuickReply")
    /// Main thread only.
    private var pending = PendingQuickReplies()

    private override init() {
        super.init()
    }

    /// Installs the notification delegate. Called at launch, before any tap is delivered.
    func activate() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks for notification permission once (iOS remembers the answer). Call from the foreground.
    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [logger] granted, error in
            if let error {
                logger.error("Notification permission request failed: \(error.localizedDescription)")
            } else if !granted {
                logger.info("Notifications not allowed: quick replies only work with the app open")
            }
        }
    }

    /// `shortcuts://` URL running "WearBridge Reply" with the watch's `callerName|replyText` payload.
    /// `&`, `=` and `+` are encoded too, so a name like "Mom & Dad" doesn't split the query.
    static func shortcutURL(for payload: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        guard let text = payload.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "shortcuts://run-shortcut?name=WearBridge%20Reply&input=text&text=\(text)")
    }

    /// A message reply opens its chat. Anything else is a call's quick reply, for the shortcut.
    static func url(for payload: String) -> URL? {
        guard MessageReply.isReply(payload) else { return shortcutURL(for: payload) }
        guard let reply = MessageReply(payload) else { return nil }
        return reply.url(numbers: PhoneContacts.numbers(named: reply.sender), region: Locale.current.region?.identifier)
    }

    /// Runs the shortcut now when the app is in the foreground, otherwise posts a notification
    /// that runs it when tapped. Main thread.
    func deliver(_ payload: String) {
        guard let url = Self.url(for: payload) else {
            logger.error("Quick reply could not be encoded")
            return
        }
        guard UIApplication.shared.applicationState == .active else {
            notify(payload)
            return
        }
        open(url)
    }

    private func open(_ url: URL) {
        UIApplication.shared.open(url) { [logger] success in
            if success {
                logger.info("Opened the reply")
            } else {
                logger.error("The reply's app could not be opened")
            }
        }
    }

    static func notificationContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Quick reply from your watch"
        content.body = "Tap to send."
        content.sound = .default
        return content
    }

    private func notify(_ payload: String) {
        let id = "wearbridge.quickReply.\(UUID().uuidString)"
        let center = UNUserNotificationCenter.current()
        if let dropped = pending.add(payload, id: id) {
            center.removeDeliveredNotifications(withIdentifiers: [dropped])
        }
        let request = UNNotificationRequest(identifier: id, content: Self.notificationContent(), trigger: nil)
        center.add(request) { [logger] error in
            if let error {
                logger.error("Quick reply notification failed: \(error.localizedDescription)")
            } else {
                logger.info("Quick reply waiting for a tap (app in background)")
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let id = response.notification.request.identifier
        DispatchQueue.main.async {
            guard let payload = self.pending.take(id), let url = Self.url(for: payload) else {
                self.logger.info("Quick reply no longer available; shortcut not opened")
                return
            }
            self.open(url)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
