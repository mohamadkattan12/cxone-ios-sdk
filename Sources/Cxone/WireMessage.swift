import Foundation

/// Wire format shared with the widget frame (`apps/widget/src/lib/postMessage.ts`):
/// `chatsdk:<type>` or `chatsdk:<type>:<json>`.
enum WireMessage {
    static let prefix = "chatsdk:"

    /// Returns nil when `payload` is not representable as JSON (e.g. a `Date` value).
    static func encode(_ type: String, _ payload: [String: Any]? = nil) -> String? {
        guard let payload else { return prefix + type }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "\(prefix)\(type):\(json)"
    }

    static func parse(_ string: String) -> (type: String, payload: [String: Any])? {
        guard string.hasPrefix(prefix) else { return nil }
        let rest = string.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":") else { return (String(rest), [:]) }
        guard let data = String(rest[rest.index(after: colon)...]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (String(rest[..<colon]), object)
    }
}

/// Messages the frame posts to native.
enum InboundMessage: Equatable {
    case ready
    case config(primaryColor: String?, greeting: String?)
    case session(visitorToken: String)
    case unreadCount(Int)
    case close

    init?(_ string: String) {
        guard let (type, p) = WireMessage.parse(string) else { return nil }
        switch type {
        case "ready": self = .ready
        case "config": self = .config(primaryColor: p["primaryColor"] as? String, greeting: p["greeting"] as? String)
        case "session":
            guard let token = p["visitorToken"] as? String, !token.isEmpty else { return nil }
            self = .session(visitorToken: token)
        case "unread-count":
            guard let count = p["count"] as? Int else { return nil }
            self = .unreadCount(max(0, count))
        case "close": self = .close
        default: return nil
        }
    }
}
