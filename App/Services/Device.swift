import Foundation
import Security
import UIKit

enum Keychain {
    private static let service = "DiamondTV"

    @discardableResult
    static func set(_ data: Data, for key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
}

/// Dados guardados com seguranca: usa o Keychain e, se o Keychain falhar (alguns sideloads), cai para o UserDefaults.
enum SecureStore {
    static func save(_ data: Data, key: String) {
        if Keychain.set(data, for: key) {
            UserDefaults.standard.removeObject(forKey: "fallback." + key)
        } else {
            UserDefaults.standard.set(data, forKey: "fallback." + key)
        }
    }

    static func load(_ key: String) -> Data? {
        Keychain.get(key) ?? UserDefaults.standard.data(forKey: "fallback." + key)
    }
}

enum DeviceIdentity {
    /// O iOS nao revela o MAC real. Geramos um identificador no formato de MAC, fixo para este aparelho,
    /// para a futura ativacao por MAC.
    static let macAddress: String = {
        if let d = SecureStore.load("device.mac"), let s = String(data: d, encoding: .utf8), s.count == 17 { return s }
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] | 0x02) & 0xFE
        let s = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        SecureStore.save(Data(s.utf8), key: "device.mac")
        return s
    }()

    static var model: String {
        "\(UIDevice.current.model) • iOS \(UIDevice.current.systemVersion)"
    }

    static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}
