import Foundation
import Security

// MARK: - Keychain (token never printed or written to disk)

enum Keychain {
    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: keychainService,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ token: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: keychainService]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecAttrAccount as String] = "dictate"
        add[kSecValueData as String] = token.data(using: .utf8)!
        SecItemAdd(add as CFDictionary, nil)
    }
}
