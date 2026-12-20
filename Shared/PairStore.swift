import Foundation
import Security

// Only used for a pair explicitly provisioned at development install time.
// The ordinary one-time code never becomes a permanent credential.
enum PairStore {
    static let service = "com.quentinqin.anyscribble.saved-peer"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "local-pair"]
    }

    static func load() -> String? {
        #if targetEnvironment(simulator)
        return nil
        #else
        #if os(macOS)
        let pending = URL.applicationSupportDirectory.appending(path: "com.quentinqin.anyscribble.mac/pair.pending")
        #else
        let pending = URL.libraryDirectory.appending(path: "pair.pending")
        #endif
        if let data = try? Data(contentsOf: pending) {
            defer { try? FileManager.default.removeItem(at: pending) }
            guard valid(data) else { return nil }
            var insert = query
            insert[kSecValueData as String] = data
            #if os(iOS)
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            let result = SecItemAdd(insert as CFDictionary, nil)
            if result == errSecDuplicateItem {
                guard SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
                else { return nil }
            } else if result != errSecSuccess { return nil }
        }
        var item: CFTypeRef?
        var search = query
        search[kSecReturnData as String] = true
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, valid(data) else { return nil }
        return String(decoding: data, as: UTF8.self)
        #endif
    }

    private static func valid(_ data: Data) -> Bool {
        data.count == 36 && data.allSatisfy { Link.alphabet.utf8.contains($0) }
    }

    static func forget() -> Bool {
        let result = SecItemDelete(query as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}
