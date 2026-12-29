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
    ///
    /// macOS lets only the build that stored an entry read or remove it, and asks for the password of the Mac before
    /// another one may. So each build has an entry of its own, and a key that is typed can always be kept.
    public struct MapKeychain: MapKeyPlace {
        /// What macOS answered instead.
        struct Refusal: Error { let status: OSStatus }

        private let service: String

        /// Its name in the Keychain. The installed app has one of its own, so that a key for another Folium never
        /// puts it online.
        public init(service: String = "Folium MapTiler key") { self.service = service }

        private var all: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service] }
        private func entry(_ build: String) -> [CFString: Any] { all.merging([kSecAttrAccount: build]) { $1 } }

        /// By its signature macOS knows it too.
        private static let thisBuild: String = {
            var code: SecCode?
            var still: SecStaticCode?
            var about: CFDictionary?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
                  SecCodeCopySigningInformation(still, [], &about) == errSecSuccess,
                  let mark = (about as? [CFString: Any])?[kSecCodeInfoUnique] as? Data else { return "MapTiler" }
            return "MapTiler " + mark.prefix(8).map { String(format: "%02x", $0) }.joined()
        }()

        /// The builds with an entry, the latest one first. For this macOS asks nobody.
        private func builds() throws -> [String] {
            var found: CFTypeRef?
            let status = SecItemCopyMatching(all.merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 } as CFDictionary, &found)
            if status == errSecItemNotFound { return [] }
            guard status == errSecSuccess, let entries = found as? [[CFString: Any]] else { throw Refusal(status: status) }
            func date(_ entry: [CFString: Any]) -> Date { entry[kSecAttrModificationDate] as? Date ?? .distantPast }
            return entries.sorted { date($0) > date($1) }.compactMap { $0[kSecAttrAccount] as? String }
        }

        public func read() throws -> String? {
            let builds = try builds()
            guard let build = builds.contains(Self.thisBuild) ? Self.thisBuild : builds.first else { return nil }
            var found: CFTypeRef?
            let status = SecItemCopyMatching(entry(build).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &found)
            guard status == errSecSuccess, let key = found as? Data else { throw Refusal(status: status) }
            return String(data: key, encoding: .utf8)
        }

        public func keep(_ key: String) throws {
            for build in try builds() { SecItemDelete(entry(build) as CFDictionary) }
            let status = SecItemAdd(entry(Self.thisBuild).merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil)
            guard status == errSecSuccess else { throw Refusal(status: status) }
        }

        public func forget() throws {
            for build in try builds() where SecItemDelete(entry(build) as CFDictionary) != errSecSuccess {
                // macOS never lets another build remove it. It asks whether this one may empty it and call it something else.
                let empty: [CFString: Any] = [kSecValueData: Data(), kSecAttrService: "\(service), removed"]
                let status = SecItemUpdate(entry(build) as CFDictionary, empty as CFDictionary)
                guard status == errSecSuccess else { throw Refusal(status: status) }
            }
        }
    }
#endif
