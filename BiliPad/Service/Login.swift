import Foundation
import Security

struct QRCode {
    let url: URL
    let key: String
}

enum LoginStatus {
    case waiting, scanned, authenticated(Creator)
}

struct Login: Codable {
    let session: String
    let creator: Creator

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "BiliPad",
         kSecAttrAccount as String: "Bilibili"]
    }

    static func read() throws -> Login? {
        var search = query
        search[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else {
            throw BiliError.response("无法读取钥匙串（\(status)）。")
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        var item = Self.query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = try JSONEncoder().encode(self)
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: item[kSecValueData as String]!] as CFDictionary)
        }
        guard status == errSecSuccess else { throw BiliError.response("无法写入钥匙串（\(status)）。") }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BiliError.response("无法清除登录信息（\(status)）。")
        }
    }
}
