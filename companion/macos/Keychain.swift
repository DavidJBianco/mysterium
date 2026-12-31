import Foundation
import Security

enum Keychain {
    enum Failure: Error { case unavailable }

    static func secret(_ account: String, rotate: Bool = false) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.davidjbianco.Mysterium",
            kSecAttrAccount as String: account
        ]
        var result: CFTypeRef?
        let lookup = query.merging([kSecReturnData as String: true]) { _, new in new }
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        guard status == errSecItemNotFound || status == errSecSuccess else { throw Failure.unavailable }
        if status == errSecSuccess && !rotate {
            guard let data = result as? Data, data.count == 32 else { throw Failure.unavailable }
            return data.base64EncodedString()
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else { throw Failure.unavailable }
        let changes: [String: Any] = [
            kSecValueData as String: Data(bytes),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let saved = status == errSecItemNotFound
            ? SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
            : SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard saved == errSecSuccess else { throw Failure.unavailable }
        return Data(bytes).base64EncodedString()
    }
}
