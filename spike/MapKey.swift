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

        /// Its name in the Keychain. The installed app has one of its own, so that a key for another Folium never
        /// puts it online.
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
            // Anew and not changed, because macOS lets only the build that stored a key read it without asking.
            try forget()
            let status = SecItemAdd(item.merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil)
            guard status == errSecSuccess else { throw Refusal(status: status) }
        }

        public func forget() throws {
            var status = SecItemDelete(item as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound {
                // macOS keeps another build from removing it, and not from emptying it and calling it something else.
                let empty: [CFString: Any] = [kSecValueData: Data(), kSecAttrService: "\(service), removed \(UUID().uuidString)"]
                status = SecItemUpdate(item as CFDictionary, empty as CFDictionary)
            }
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Refusal(status: status) }
        }
    }
#endif
