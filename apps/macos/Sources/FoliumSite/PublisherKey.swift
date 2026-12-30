#if canImport(CryptoKit)
    import CryptoKit
    import Foundation
    import Security

    /// The key in the security chip of this Mac. Outside of the chip there is only a wrapped form, which no other Mac can use.
    public struct PublisherKey: Publisher {
        public enum Fault: Error {
            /// This Mac has no such chip.
            case noChip
            /// There is a key and the chip does not take it, such as on another Mac. It stays where it is.
            case unusable
        }

        private enum Half {
            case chip(SecureEnclave.P256.Signing.PrivateKey)
            /// Only for a rehearsal, because the Macs of GitHub have no such chip.
            case rehearsal(P256.Signing.PrivateKey)
        }

        private let half: Half
        private let known: P256.Signing.PublicKey
        public var publicHalf: Data { known.derRepresentation }

        private init(_ half: Half) {
            self.half = half
            switch half {
            case .chip(let key): known = key.publicKey
            case .rehearsal(let key): known = key.publicKey
            }
        }

        /// The key of this Mac. The first time it is made, and `keep` gets its wrapped form and says whether that is safe. One that is there is never replaced.
        public static func ofThisMac(_ kept: Data?, isRehearsal: Bool, keep: (Data) -> Bool) throws(Fault) -> Self {
            guard SecureEnclave.isAvailable else {
                guard isRehearsal else { throw .noChip }
                if let kept {
                    guard let key = try? P256.Signing.PrivateKey(rawRepresentation: kept) else { throw .unusable }
                    return Self(.rehearsal(key))
                }
                let key = P256.Signing.PrivateKey()
                guard keep(key.rawRepresentation) else { throw .unusable }
                return Self(.rehearsal(key))
            }
            if let kept {
                guard let key = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: kept) else { throw .unusable }
                return Self(.chip(key))
            }
            // Sending goes on while the screen is locked, once somebody has signed in.
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil),
                  let key = try? SecureEnclave.P256.Signing.PrivateKey(accessControl: access) else { throw .unusable }
            guard keep(key.dataRepresentation) else { throw .unusable }
            return Self(.chip(key))
        }

        public func sign(_ text: Data) throws -> Data {
            switch half {
            case .chip(let key): try key.signature(for: text).rawRepresentation
            case .rehearsal(let key): try key.signature(for: text).rawRepresentation
            }
        }

        public func hasSigned(_ text: Data, with signature: Data) -> Bool {
            (try? P256.Signing.ECDSASignature(rawRepresentation: signature)).map { known.isValidSignature($0, for: text) } ?? false
        }

        public func checksum(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    }
#endif
