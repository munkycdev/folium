#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the service in its bundle (ADR 028). The service is closed off by macOS like Folium
    /// itself, and has no right to the photos.
    @objc public protocol DevelopService {
        /// Starts the program that develops photos, once for each connection. Answers with what it reads from and
        /// what it writes to, or with nothing if it could not be started.
        func start(_ reply: @escaping @Sendable (FileHandle?, FileHandle?) -> Void)

        /// Answers when that program has ended. macOS stops a service that owes nobody an answer.
        func wait(_ reply: @escaping @Sendable () -> Void)
    }
#endif
