import Foundation
import Security

/// Keychain 中保存的四个凭证项（docs/02 §9.1）。
enum KeychainAccount: String, CaseIterable, Sendable {
    case xunfeiAppId = "xunfei.appId"
    case xunfeiAPIKey = "xunfei.apiKey"
    case xunfeiAPISecret = "xunfei.apiSecret"
    case llmAPIKey = "llm.apiKey"
}

/// 钥匙串错误：只包含状态码与中文简述，绝不包含密钥值。
enum KeychainError: Error, Equatable, LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidUTF8Data

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "钥匙串操作失败（\(status)）"
        case .invalidUTF8Data:
            return "钥匙串数据格式无效"
        }
    }
}

struct XunfeiCredentials: Equatable, Sendable {
    var appId: String
    var apiKey: String
    var apiSecret: String

    var isComplete: Bool {
        !appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

protocol KeychainBackend: AnyObject {
    func read(service: String, account: String) throws -> String?
    func write(service: String, account: String, value: String) throws
    func delete(service: String, account: String) throws
}

/// 真实 Security 后端：`kSecClassGenericPassword`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、
/// 仅本机、不同步 iCloud。
final class SecurityKeychainBackend: KeychainBackend {
    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read(service: String, account: String) throws -> String? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidUTF8Data
        }
        return value
    }

    func write(service: String, account: String, value: String) throws {
        let data = Data(value.utf8)
        let query = baseQuery(service: service, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    func delete(service: String, account: String) throws {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainError.unexpectedStatus(status)
    }
}

/// 凭证读写封装。不实现字符串描述协议，不打印密钥，错误文本只含状态码。
final class KeychainStore {
    static let service = "com.jingyi.ipad"

    private let backend: KeychainBackend

    init(backend: KeychainBackend = SecurityKeychainBackend()) {
        self.backend = backend
    }

    func read(_ account: KeychainAccount) throws -> String? {
        try backend.read(service: Self.service, account: account.rawValue)
    }

    func save(_ value: String, for account: KeychainAccount) throws {
        try backend.write(service: Self.service, account: account.rawValue, value: value)
    }

    func delete(_ account: KeychainAccount) throws {
        try backend.delete(service: Self.service, account: account.rawValue)
    }

    func deleteAll() throws {
        for account in KeychainAccount.allCases {
            try delete(account)
        }
    }

    func hasAnyCredentials() throws -> Bool {
        for account in KeychainAccount.allCases {
            if let value = try read(account),
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    func loadXunfeiCredentials() throws -> XunfeiCredentials? {
        let credentials = XunfeiCredentials(
            appId: try read(.xunfeiAppId) ?? "",
            apiKey: try read(.xunfeiAPIKey) ?? "",
            apiSecret: try read(.xunfeiAPISecret) ?? ""
        )
        return credentials.isComplete ? credentials : nil
    }

    func saveXunfeiCredentials(_ credentials: XunfeiCredentials) throws {
        try save(credentials.appId, for: .xunfeiAppId)
        try save(credentials.apiKey, for: .xunfeiAPIKey)
        try save(credentials.apiSecret, for: .xunfeiAPISecret)
    }

    func loadLLMAPIKey() throws -> String? {
        guard let value = try read(.llmAPIKey),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    func saveLLMAPIKey(_ apiKey: String) throws {
        try save(apiKey, for: .llmAPIKey)
    }
}
