#if canImport(ObjectiveC)
    import Foundation

    /// The part of the installed app that draws the map with relief, in a web view of its own (ADR 033). It knows neither a
    /// photo nor a place of one, and has not the key of MapTiler.
    @objc public protocol ReliefPage {
        /// How the map moves, as the page reads it.
        func order(_ text: String)
    }

    /// What that part may ask of Folium, and tell it.
    @objc public protocol ReliefDesk {
        /// What the page says: where the map is, how it is projected, and how high the ground is.
        func said(_ text: String)
        /// A piece of the map by its name, or nothing and the number of a problem.
        func piece(_ name: String, number: Int, _ reply: @escaping @Sendable (Data?, Int) -> Void)
        /// The page no longer needs what it asked for with this number.
        func drop(_ number: Int)
    }

    /// How Folium and that part find each other in the bundle.
    public enum Relief {
        public static let point = "map"
        public static let scene = "map"
    }
#endif
