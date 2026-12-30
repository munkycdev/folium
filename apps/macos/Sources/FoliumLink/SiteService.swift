#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the part of the installed app that sends (ADR 030). It knows one address. What it gets here is
    /// what somebody has approved: entries as text and pictures for guests, and never where they come from.
    ///
    /// Each answer is the status of the site and what it said. A status of 0 means that nothing came back.
    @objc public protocol SiteService {
        func look(_ reply: @escaping @Sendable (Int, Data?) -> Void)
        func read(_ number: UInt64, _ reply: @escaping @Sendable (Int, Data?) -> Void)
        func addEntry(_ number: UInt64, text: String, _ reply: @escaping @Sendable (Int, Data?) -> Void)
        func getPicture(_ name: String, _ reply: @escaping @Sendable (Int, Data?) -> Void)
        func addPicture(_ name: String, _ picture: Data, _ reply: @escaping @Sendable (Int, Data?) -> Void)

        /// Lets go of a picture that is being sent. Its reply is that nothing came back.
        func dropPicture()

        /// The public half of the key of this Mac, which is made the first time. Nothing if there is none, and then why.
        func key(_ reply: @escaping @Sendable (String?, SiteKeyFault.RawValue) -> Void)
    }

    /// Why this Mac has no key.
    @objc public enum SiteKeyFault: Int, Sendable {
        case none, noChip, unusable
    }
#endif
