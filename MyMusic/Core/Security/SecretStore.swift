import Foundation
import Security

/// 凭据存储：Cookie、Token、Subsonic 密码不再放 UserDefaults 明文。
/// Keychain 条目按 service + account 定位，首次读取时把旧 UserDefaults 值迁移过来。
enum SecretStore {
    private static let service = "com.github.mytv.music.ios.secret"

    static func string(for key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for key: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            return SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess
        }
        if status == errSecItemNotFound {
            var create = query
            create.merge(attributes) { _, new in new }
            return SecItemAdd(create as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func remove(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func migrate(key: String, from defaultsKey: String) -> String? {
        if let value = string(for: key), !value.isEmpty { return value }
        guard let legacy = UserDefaults.standard.string(forKey: defaultsKey), !legacy.isEmpty else { return nil }
        if set(legacy, for: key) {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
        return legacy
    }

    static func remove(key: String, defaultsKey: String) {
        remove(key)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    /// 启动自检：侧载包如果缺 application-identifier / keychain-access-groups，
    /// SecItemAdd 会回 -34018；这里用临时条目确认钥匙串真的可写。
    static func selfCheck() -> Bool {
        let key = "__carplay_keychain_check__"
        let value = UUID().uuidString
        guard set(value, for: key) else {
            remove(key)
            return false
        }
        let readBack = string(for: key) == value
        remove(key)
        return readBack
    }
}
