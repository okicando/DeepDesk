import Foundation
import Security

/// One generic password. macOS uses the login keychain to support ad hoc builds.
public struct LocalKeychain: Sendable {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.okicando.DeepDesk",
            kSecAttrAccount as String: "deepseek-api-key"
        ]
    }

    public func read() throws -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = perform(.read(lookup))
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw LocalKeychainError.system(status) }
        guard let data, let key = String(data: data, encoding: .utf8), isValid(key) else {
            throw LocalKeychainError.invalidData
        }
        return key
    }

    public func save(_ apiKey: String) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValid(key) else { throw LocalKeychainError.invalidKey }
        var attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        #if os(iOS)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif

        // Update in place so a failed change does not destroy the existing key.
        var status = perform(.update(query, attributes)).0
        if status == errSecItemNotFound {
            status = perform(.add(query.merging(attributes) { _, new in new })).0
        }
        guard status == errSecSuccess else { throw LocalKeychainError.system(status) }
    }

    public func remove() throws {
        let status = perform(.delete(query)).0
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LocalKeychainError.system(status)
        }
    }

    private func isValid(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    // All system calls pass through one injectable boundary for offline tests.
    enum Operation {
        case read([String: Any])
        case update([String: Any], [String: Any])
        case add([String: Any])
        case delete([String: Any])
    }

    private let perform: @Sendable (Operation) -> (OSStatus, Data?)

    init(perform: @escaping @Sendable (Operation) -> (OSStatus, Data?)) {
        self.perform = perform
    }

    public init() {
        self.init { operation in
            switch operation {
            case .read(let query):
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                return (status, result as? Data)
            case .update(let query, let attributes):
                return (SecItemUpdate(query as CFDictionary, attributes as CFDictionary), nil)
            case .add(let attributes):
                return (SecItemAdd(attributes as CFDictionary, nil), nil)
            case .delete(let query):
                return (SecItemDelete(query as CFDictionary), nil)
            }
        }
    }
}

public enum LocalKeychainError: LocalizedError, Equatable {
    case invalidKey, invalidData, system(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "请输入有效的 API Key，请勿包含空格或换行。"
        case .invalidData: return "钥匙串中的 API Key 格式异常，请重新保存。"
        case .system(errSecInteractionNotAllowed): return "无法访问钥匙串，请解锁设备后重试。"
        case .system(errSecAuthFailed), .system(errSecUserCanceled): return "未获得钥匙串访问授权。"
        case .system(let status): return "钥匙串操作失败（\(status)）。"
        }
    }
}
