#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the only part of the installed app that macOS lets go online (ADR 028). It cannot see a
    /// photo, and there is no way here to tell it about one: a square of the map has three numbers.
    @objc public protocol MapService {
        /// Answers with a picture, or with nothing and the number of a problem. The key comes with each question, because
        /// macOS may have stopped the service since the last one. A connection stays with its first key.
        func picture(zoom: Int, column: Int, row: Int, key: String, _ reply: @escaping @Sendable (Data?, Int) -> Void)

        /// The key in the Keychain, and whether macOS let the service look. macOS may ask somebody first. The service has
        /// the key, because it hardly ever changes, and macOS asks after each change of the program that stored one.
        func readKey(_ reply: @escaping @Sendable (String?, Bool) -> Void)
        func keepKey(_ key: String, _ reply: @escaping @Sendable (Bool) -> Void)
        func forgetKey(_ reply: @escaping @Sendable (Bool) -> Void)
    }
#endif
