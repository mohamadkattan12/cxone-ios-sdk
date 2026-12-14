import Foundation

/// Platform-free half of the native <-> frame bridge: origin check, inbound handling,
/// and queueing outbound messages until the frame says `ready`.
@MainActor
final class Bridge {
    let widgetBase: URL
    let store: VisitorStore

    /// Delivers one wire message into the frame (WKWebView in the app, a closure in tests).
    var deliver: (String) -> Void = { _ in }
    var onReady: () -> Void = {}
    var onClose: () -> Void = {}
    var onUnreadChange: (Int) -> Void = { _ in }
    /// Called with (visitorToken, pushToken) when the push token should be (re)registered.
    var onPushRegister: (String, String) -> Void = { _, _ in }

    private(set) var isReady = false
    private(set) var isOpen = false
    private(set) var unreadCount = 0
    private(set) var primaryColor: String?
    private var pending: [String] = []
    private var identifyMessage: String?
    private(set) var pushToken: String?
    private var sessionReady = false

    init(widgetBase: URL, store: VisitorStore) {
        self.widgetBase = widgetBase
        self.store = store
    }

    /// Handles a message the frame posted. Returns false (and ignores it) unless it came
    /// from the widget origin and is a known message.
    @discardableResult
    func receive(_ body: Any, scheme: String, host: String, port: Int) -> Bool {
        guard Self.isSameOrigin(scheme: scheme, host: host, port: port, as: widgetBase),
              let string = body as? String, let message = InboundMessage(string) else { return false }
        switch message {
        case .ready:
            isReady = true
            // A reloaded frame has forgotten everything: identity first, then visibility, then the queue.
            if let identifyMessage { deliver(identifyMessage) }
            deliver(visibility(isOpen))
            pending.forEach(deliver)
            pending.removeAll()
            onReady()
        case .config(let color, _):
            primaryColor = color
        case .session(let token):
            store.token = token // the server may have minted a different token
            sessionReady = true
            registerPush()
        case .unreadCount(let count):
            setUnread(count)
        case .close:
            onClose()
        }
        return true
    }

    func send(_ message: String) {
        if isReady { deliver(message) } else { pending.append(message) }
    }

    /// Kept so it is re-sent every time the frame (re)loads.
    func identify(_ message: String) {
        identifyMessage = message
        if isReady { deliver(message) }
    }

    func setOpen(_ open: Bool) {
        isOpen = open
        if isReady { deliver(visibility(open)) }
    }

    /// Reports visibility without changing the chat's open state (app background/foreground).
    func reportVisibility(_ open: Bool) {
        if isReady { deliver(visibility(open)) }
    }

    /// Stored, and registered now if the widget session exists, else on the next `session`.
    func setPushToken(_ token: String) {
        pushToken = token
        if sessionReady { registerPush() }
    }

    private func registerPush() {
        guard let pushToken, let visitor = store.token else { return }
        onPushRegister(visitor, pushToken)
    }

    func frameWillReload(clearUser: Bool) {
        isReady = false
        sessionReady = false
        guard clearUser else { return }
        identifyMessage = nil
        pending.removeAll()
        setUnread(0)
    }

    private func setUnread(_ count: Int) {
        guard count != unreadCount else { return }
        unreadCount = count
        onUnreadChange(count)
    }

    private func visibility(_ open: Bool) -> String {
        WireMessage.encode("visibility", ["open": open])!
    }

    /// Port 0 (WKSecurityOrigin) and a missing URL port both mean the scheme's default port.
    nonisolated static func isSameOrigin(scheme: String, host: String, port: Int, as url: URL) -> Bool {
        func defaultPort(_ scheme: String) -> Int { scheme == "https" ? 443 : scheme == "http" ? 80 : -1 }
        let scheme = scheme.lowercased()
        guard scheme == url.scheme?.lowercased(), host.lowercased() == url.host?.lowercased() else { return false }
        return (port == 0 ? defaultPort(scheme) : port) == (url.port ?? defaultPort(scheme))
    }

    /// `<widgetBase>/frame/index.html?token=&vt=&api=&hl=[&ho=]`, every value strictly percent-encoded
    /// (URLSearchParams would read a raw `+` as a space).
    nonisolated static func frameURL(widgetBase: URL, widgetToken: String, visitorToken: String,
                                     apiBase: URL, language: String, hostOrigin: String?) -> URL {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var params = [("token", widgetToken), ("vt", visitorToken), ("api", apiBase.absoluteString), ("hl", language)]
        if let hostOrigin { params.append(("ho", hostOrigin)) }
        let query = params
            .map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")" }
            .joined(separator: "&")
        return URL(string: widgetBase.appendingPathComponent("frame/index.html").absoluteString + "?" + query)!
    }
}
