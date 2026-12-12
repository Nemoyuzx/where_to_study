import Foundation
import Security

struct Credentials: Codable, Equatable, Sendable {
    var account: String
    var password: String
    var teachingCloudPassword: String? = nil

    /// Only the teaching cloud client uses this override. Older Keychain records
    /// decode the optional field as nil and continue using the academic password.
    var effectiveTeachingCloudPassword: String {
        teachingCloudPassword.flatMap { $0.isEmpty ? nil : $0 } ?? password
    }
}

protocol CredentialStoring: Sendable {
    func load() throws -> Credentials?
    func load(epoch: String?) throws -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear() throws
}

extension CredentialStoring {
    func load(epoch _: String?) throws -> Credentials? { try load() }
}

enum AcademicCredentials {
    static let shared: any CredentialStoring = {
        #if os(macOS)
        MacAcademicCredentialStore(item: KeychainCredentialStore(), cache: .shared)
        #else
        KeychainCredentialStore()
        #endif
    }()
}

enum CredentialStoreError: LocalizedError {
    case keychain(OSStatus)
    case authorizationRequired

    static let pausedMessage = "无法读取钥匙串，教务和教学云同步已暂停。请在设置中重新授权。"

    var errorDescription: String? {
        switch self {
        case let .keychain(status):
            return "系统安全存储操作失败（\(status)）。"
        case .authorizationRequired:
            return AppLocalization.string(Self.pausedMessage, language: AppLocalization.persistedLanguage())
        }
    }
}

private struct KeychainCredentialStore: CredentialStoring {
    private var query: [String: Any] {
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.nemoyu.wheretostudy.native.credentials",
            kSecAttrAccount as String: "bupt-jwgl"
        ]
        #if os(macOS)
        // Existing records are in the login Keychain. Avoid a second search
        // of the Data Protection namespace under a different UI policy.
        attributes[kSecUseDataProtectionKeychain as String] = false
        #endif
        return attributes
    }

    func load() throws -> Credentials? {
        try read(interactive: false)
    }

    private func read(interactive: Bool) throws -> Credentials? {
        guard AppLaunchConfiguration.allowsSystemCredentials else { return nil }
        var query = self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        #if os(macOS)
        let status = MacKeychainInteraction.read(query: query as CFDictionary, interactive: interactive, result: &result)
        #else
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        #endif
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CredentialStoreError.keychain(status)
        }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }

    func save(_ credentials: Credentials) throws {
        guard AppLaunchConfiguration.allowsSystemCredentials else { throw CancellationError() }
        let data = try JSONEncoder().encode(credentials)
        let updates: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CredentialStoreError.keychain(updateStatus)
        }

        let attributes = query.merging(updates) { _, value in value }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CredentialStoreError.keychain(status)
        }
    }

    func clear() throws {
        guard AppLaunchConfiguration.allowsSystemCredentials else { throw CancellationError() }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychain(status)
        }
    }
}

#if os(macOS)
extension KeychainCredentialStore: AcademicCredentialItem {
    func loadInteractively() throws -> Credentials? {
        try read(interactive: true)
    }
}
#endif
