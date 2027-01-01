import Foundation
import Security
import CryptoKit
import WebKit

/// Хранит cookie сессии YouTube (в Keychain) и строит заголовки авторизации.
final class AuthStore: ObservableObject {
    static let shared = AuthStore()

    @Published private(set) var cookies: [String: String] = [:]
    private let key = "yt.cookies"

    var isLoggedIn: Bool {
        cookies["SAPISID"] != nil || cookies["__Secure-3PAPISID"] != nil
    }

    init() {
        if let data = Keychain.read(key),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            cookies = saved
        }
    }

    func save(_ newCookies: [String: String]) {
        cookies = newCookies
        if let data = try? JSONEncoder().encode(newCookies) { Keychain.write(key, data) }
    }

    func logout() {
        cookies = [:]
        Keychain.delete(key)
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast) {}
    }

    var cookieHeader: String {
        cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    func authorizationHeader(origin: String = "https://www.youtube.com") -> String? {
        let ts = Int(Date().timeIntervalSince1970)
        func hash(_ value: String) -> String {
            let digest = Insecure.SHA1.hash(data: Data("\(ts) \(value) \(origin)".utf8))
            return "\(ts)_" + digest.map { String(format: "%02x", $0) }.joined()
        }
        var parts: [String] = []
        if let s = cookies["SAPISID"] ?? cookies["__Secure-3PAPISID"] { parts.append("SAPISIDHASH \(hash(s))") }
        if let s = cookies["__Secure-1PAPISID"] { parts.append("SAPISID1PHASH \(hash(s))") }
        if let s = cookies["__Secure-3PAPISID"] { parts.append("SAPISID3PHASH \(hash(s))") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "cleartube",
         kSecAttrAccount as String: key]
    }

    static func write(_ key: String, _ data: Data) {
        SecItemDelete(query(key) as CFDictionary)
        var q = query(key)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
