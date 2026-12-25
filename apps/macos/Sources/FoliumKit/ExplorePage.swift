/// The pages of Explore, in the order of its sidebar.
public enum ExplorePage: String, CaseIterable, Identifiable, Codable, Sendable {
    case home, anniversary, recent
    case places, timeline, people, trips, subjects
    case gear, seasons, hours, colours

    public var id: Self { self }

    public static let sections: [(title: String, pages: [ExplorePage])] = [
        ("Discover", [.home, .anniversary, .recent]),
        ("Browse", [.places, .timeline, .people, .trips, .subjects]),
        ("Photography", [.gear, .seasons, .hours, .colours]),
    ]

    /// What the way back to its cards is called.
    public var everything: String { self == .hours ? "All times of day" : "All " + title.lowercased() }

    public var title: String {
        switch self {
        case .home: "For you"
        case .anniversary: "On this day"
        case .recent: "Recently rediscovered"
        case .places: "Places"
        case .timeline: "Timeline"
        case .people: "People & pets"
        case .trips: "Events & trips"
        case .subjects: "Subjects"
        case .gear: "Cameras & lenses"
        case .seasons: "Seasons"
        case .hours: "Time of day"
        case .colours: "Colours"
        }
    }
}
