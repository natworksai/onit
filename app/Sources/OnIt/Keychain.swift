import Foundation
import Security

/// Model keys live in the Mac's Keychain and nowhere else. The names match what onit-core looks for on its own.
enum Keychain {
    private static func item(_ provider: Provider) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "OnIt", kSecAttrAccount: provider.rawValue]
    }

    private static let lock = NSLock()
    /// Read once, because macOS can ask for a password each time.
    nonisolated(unsafe) private static var known: [Provider: String] = [:]
    /// Takes the place of every key while pictures are made.
    nonisolated(unsafe) static var standIn: String?

    static func key(for provider: Provider) -> String? {
        if let standIn { return standIn }
        return lock.withLock {
            if known[provider] == nil { known[provider] = read(provider) }
            return known[provider]
        }
    }

    private static func read(_ provider: Provider) -> String? {
        var query = item(provider)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty key removes the saved one.
    @discardableResult
    static func save(_ key: String, for provider: Provider) -> Bool {
        lock.withLock { known[provider] = nil }
        if key.isEmpty {
            return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(item(provider) as CFDictionary))
        }
        let data = [kSecValueData: Data(key.utf8)] as CFDictionary
        let updated = SecItemUpdate(item(provider) as CFDictionary, data)
        guard updated == errSecItemNotFound else { return updated == errSecSuccess }
        var new = item(provider)
        new[kSecValueData] = Data(key.utf8)
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
