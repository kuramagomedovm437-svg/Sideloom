import Foundation
import Security

enum KeychainError: LocalizedError {
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Ошибка связки ключей (код \(status))."
        }
    }
}

/// Небольшая обёртка над Keychain для пароля Apple ID и ключей WireGuard.
enum KeychainStore {
    private static let service = "com.sideloom.app"
    private static let passwordAccount = "apple-id-password"
    private static let wireGuardPrivateKeyAccount = "wireguard-private-key"
    private static let wireGuardPresharedKeyAccount = "wireguard-preshared-key"

    // MARK: - Пароль Apple ID

    static func savePassword(_ password: String) throws {
        try save(Data(password.utf8), account: passwordAccount)
    }

    static func readPassword() -> String? {
        guard let data = read(account: passwordAccount) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deletePassword() {
        delete(account: passwordAccount)
    }

    // MARK: - WireGuard

    static func saveWireGuardKeys(privateKey: Data, presharedKey: Data) throws {
        try save(privateKey, account: wireGuardPrivateKeyAccount)
        try save(presharedKey, account: wireGuardPresharedKeyAccount)
    }

    static func readWireGuardKeys() -> (privateKey: Data, presharedKey: Data)? {
        guard let privateKey = read(account: wireGuardPrivateKeyAccount),
              let presharedKey = read(account: wireGuardPresharedKeyAccount) else {
            return nil
        }
        return (privateKey, presharedKey)
    }

    static func deleteWireGuardKeys() {
        delete(account: wireGuardPrivateKeyAccount)
        delete(account: wireGuardPresharedKeyAccount)
    }

    // MARK: - Пароли .p12 сертификатов

    static func saveP12Password(_ password: String, id: UUID) throws {
        try save(Data(password.utf8), account: "p12-password-\(id.uuidString)")
    }

    static func readP12Password(id: UUID) -> String? {
        guard let data = read(account: "p12-password-\(id.uuidString)") else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteP12Password(id: UUID) {
        delete(account: "p12-password-\(id.uuidString)")
    }

    // MARK: - Базовые операции

    private static func save(_ data: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private static func read(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
