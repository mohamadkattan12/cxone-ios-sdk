import Foundation
import Security

/// The widget visitor token, kept in the Keychain (this device only, readable after first unlock).
final class VisitorStore {
    private let service: String
    private let account = "visitorToken"

    init(service: String = "ai.cxone.sdk") {
        self.service = service
    }

    var token: String? {
        get {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(baseQuery as CFDictionary)
            guard let newValue else { return }
            var item = baseQuery
            item[kSecValueData as String] = Data(newValue.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    /// The stored token, or a new random one (persisted) on first use.
    func tokenOrCreate() -> String {
        if let token { return token }
        let fresh = UUID().uuidString.lowercased()
        token = fresh
        return fresh
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
