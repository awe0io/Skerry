import Foundation
import Security
import SkerryKit

struct Credential: Codable, Identifiable, Sendable {
    var id = UUID()
    let token: String
    let access: TokenAccess
    let accounts: [Account]
    var accountID: String
    let expires: Date?
}

/// 令牌存钥匙串。不同步 iCloud，不随备份迁到别的设备。
struct CredentialStore: Sendable {
    struct Failure: Error { let status: OSStatus }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.awe0.skerry",
            kSecAttrAccount as String: "credentials",
        ]
    }

    func load() throws -> [Credential] {
        var item: CFTypeRef?
        let search = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
        return try JSONDecoder().decode([Credential].self, from: data)
    }

    func save(_ credentials: [Credential]) throws {
        guard !credentials.isEmpty else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(credentials),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
