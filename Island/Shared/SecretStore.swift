import Foundation
import Security

/// Somewhere to keep one secret: an API key or a sign-in token. The live one is the Keychain; tests use `FakeSecret`.
protocol SecretStoring: AnyObject {
    func read() -> String?
    /// Saves `value`, or removes what was saved when it is nil.
    func write(_ value: String?) throws
}

struct SecretStoreError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

/// One secret, as a generic password in the login Keychain. Only Charm Notch's own signature can read it
/// without macOS asking.
final class KeychainSecret: SecretStoring {
    private let query: [String: Any]

    init(service: String = "app.charm.Island.chat", account: String = "anthropic-api-key") {
        query = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ value: String?) throws {
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return }
        let status = SecItemAdd(query.merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw SecretStoreError(message: "It couldn't be saved in the Keychain (\(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")).")
        }
    }
}

final class FakeSecret: SecretStoring {
    private var value: String?

    init(_ value: String? = nil) {
        self.value = value
    }

    func read() -> String? { value }

    func write(_ value: String?) throws {
        self.value = value
    }
}
