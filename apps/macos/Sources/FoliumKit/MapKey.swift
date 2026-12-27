import Foundation

/// Where Folium keeps the key for MapTiler. Nothing else of Folium knows it.
public protocol MapKeyPlace: Sendable {
    func read() throws -> String?
    func keep(_ key: String) throws
    func forget() throws
}

#if canImport(Security)
    import Security

    /// The Keychain of this Mac. The key stays on it, also with iCloud Keychain.
    public struct MapKeychain: MapKeyPlace {
        /// What macOS answered instead.
        struct Refusal: Error { let status: OSStatus }

        private let service: String

        public init(service: String = "Folium MapTiler key") { self.service = service }

        private var item: [CFString: Any] {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "MapTiler"]
        }

        public func read() throws -> String? {
            let question = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
            var found: CFTypeRef?
            let status = SecItemCopyMatching(question as CFDictionary, &found)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let key = found as? Data else { throw Refusal(status: status) }
            return String(data: key, encoding: .utf8)
        }

        public func keep(_ key: String) throws {
            let value = [kSecValueData: Data(key.utf8)]
            var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
            if status == errSecItemNotFound { status = SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil) }
            guard status == errSecSuccess else { throw Refusal(status: status) }
        }

        public func forget() throws {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Refusal(status: status) }
        }
    }
#endif
