/// The pages of Explore. `sections` has the order of the sidebar.
public enum ExplorePage: String, CaseIterable, Identifiable, Codable, Sendable {
    case home, anniversary, recent
    case places, timeline, people, trips, subjects
    case gear, seasons, hours, colours

    public var id: Self { self }

    /// The places of the mockup. A page that is not built stands at the end until it is.
    public static let sections: [(title: String, pages: [ExplorePage])] = {
        let planned: [(title: String, pages: [ExplorePage])] = [
            ("Discover", [.home, .anniversary, .recent]),
            ("Browse", [.places, .timeline, .people, .trips, .subjects]),
            ("Photography", [.gear, .seasons, .hours, .colours]),
        ]
        let later = planned.flatMap(\.pages).filter { $0.missing != nil }
        return (planned.map { ($0.title, $0.pages.filter { $0.missing == nil }) } + [("Coming later", later)])
            .filter { !$0.pages.isEmpty }
    }()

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
        // Days at home are suggested in For you. What else happened on them nobody knows yet.
        case .trips: "Trips"
        case .subjects: "Subjects"
        case .gear: "Cameras & lenses"
        case .seasons: "Seasons"
        case .hours: "Time of day"
        case .colours: "Colours"
        }
    }
}
