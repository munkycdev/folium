#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the only part of the installed app that goes online (ADR 028). It cannot see a
    /// photo, and there is no way here to tell it about one: it knows the names of the pieces of a map, and no others.
    @objc public protocol MapService {
        /// Answers with a piece of the map, or with nothing and the number of a problem. The key comes with each question,
        /// because macOS may have stopped the service since the last one. A connection stays with its first key.
        func piece(_ name: String, key: String, _ reply: @escaping @Sendable (Data?, Int) -> Void)

        /// The key in the Keychain, and whether macOS let the service look. macOS may ask somebody first. The service has
        /// the key, because it hardly ever changes, and macOS asks after each change of the program that stored one.
        func readKey(_ reply: @escaping @Sendable (String?, Bool) -> Void)
        func keepKey(_ key: String, _ reply: @escaping @Sendable (Bool) -> Void)
        func forgetKey(_ reply: @escaping @Sendable (Bool) -> Void)
    }
#endif
