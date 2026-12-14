#if canImport(UIKit)
import UIKit

/// Entry point of the CXONE live-chat SDK. Call `configure` once at launch.
@MainActor
public enum Cxone {
    /// Posted on the main thread when `unreadCount` changes; `userInfo["count"]` is the new `Int`.
    public static let unreadCountDidChangeNotification = Notification.Name("CxoneUnreadCountDidChange")

    /// Called on the main thread when `unreadCount` changes.
    public static var onUnreadCountChange: ((Int) -> Void)?

    /// Agent messages the visitor has not seen yet. Live while the app is in the foreground.
    public static var unreadCount: Int { session?.bridge.unreadCount ?? 0 }

    static private(set) var session: ChatSession?

    /// - Parameters:
    ///   - widgetToken: the widget token from CXONE Settings → Live chat → Install.
    ///   - hostOrigin: required when the widget lists allowed origins: one of those https origins
    ///     (for example `https://example.com`), sent as the visitor's origin.
    public static func configure(widgetToken: String, hostOrigin: String? = nil) {
        start(widgetToken, hostOrigin, URL(string: "https://widget.cxone.ai")!, URL(string: "https://api.cxone.ai")!)
    }

    #if DEBUG
    /// Debug builds only: point the SDK at another widget/API deployment (for example a local widget).
    public static func configure(widgetToken: String, hostOrigin: String? = nil, widgetBaseURL: URL, apiBaseURL: URL) {
        start(widgetToken, hostOrigin, widgetBaseURL, apiBaseURL)
    }
    #endif

    /// Presents the chat full screen. The chat's own header has the close button.
    public static func presentChat(from presenter: UIViewController) {
        let chat = ChatViewController()
        chat.modalPresentationStyle = .fullScreen
        presenter.present(chat, animated: true)
    }

    /// Links this visitor to your signed-in user. `identityHash` is the hex HMAC-SHA256 of `userId`
    /// with the widget identity secret, computed on YOUR server (never ship the secret in the app).
    public static func identify(userId: String, identityHash: String,
                                name: String? = nil, email: String? = nil, phone: String? = nil) {
        var payload: [String: Any] = ["userId": userId, "identityHash": identityHash]
        payload["name"] = name
        payload["email"] = email
        payload["phone"] = phone
        guard let session, let message = WireMessage.encode("identify", payload) else { return warnNotConfigured() }
        session.bridge.identify(message)
    }

    /// Custom attributes shown to agents. Values must be JSON types (String, Number, Bool, arrays, dictionaries).
    public static func setAttributes(_ attributes: [String: Any]) {
        guard let message = WireMessage.encode("set-attributes", attributes) else {
            return log.error("setAttributes ignored: values must be JSON types")
        }
        send(message)
    }

    /// Sends a message as the visitor.
    public static func sendMessage(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        send(WireMessage.encode("send-message", ["text": text])!)
    }

    /// Registers the APNs device token (from `didRegisterForRemoteNotificationsWithDeviceToken`) so
    /// CXONE can push agent replies while the chat is closed. Needs APNs credentials on the widget
    /// (Settings > Live chat) and reaches the user after a signed `identify`.
    public static func registerPushToken(_ deviceToken: Data) {
        registerPushToken(deviceToken.map { String(format: "%02x", $0) }.joined())
    }

    /// Same, for an FCM registration token when the widget has no APNs key (FCM delivers to iOS).
    public static func registerPushToken(_ token: String) {
        guard let session, !token.isEmpty else { return warnNotConfigured() }
        session.bridge.setPushToken(token)
    }

    /// Forgets the visitor on this device (Keychain token, identity) and starts a fresh anonymous session.
    public static func logout() {
        session?.logout()
    }

    /// Presents the chat when `userInfo` carries a `cxone` key (see README, "Notifications").
    /// Returns false for other notifications, so you can handle them yourself.
    @discardableResult
    public static func handleNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard userInfo["cxone"] != nil, session != nil else { return false }
        if let top = topViewController(), !(top is ChatViewController) {
            presentChat(from: top)
        }
        return true
    }

    // MARK: Internal

    private static func start(_ widgetToken: String, _ hostOrigin: String?, _ widgetBase: URL, _ apiBase: URL) {
        session?.tearDown()
        session = ChatSession(widgetToken: widgetToken, hostOrigin: hostOrigin, widgetBase: widgetBase, apiBase: apiBase)
    }

    private static func send(_ message: String) {
        guard let session else { return warnNotConfigured() }
        session.bridge.send(message)
    }

    private static func warnNotConfigured() {
        log.error("Cxone.configure(widgetToken:) has not been called")
    }

    static func unreadCountChanged(_ count: Int) {
        onUnreadCountChange?(count)
        NotificationCenter.default.post(name: unreadCountDidChangeNotification, object: nil, userInfo: ["count": count])
    }

    static func keyWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    private static func topViewController() -> UIViewController? {
        var top = keyWindow()?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
#endif
