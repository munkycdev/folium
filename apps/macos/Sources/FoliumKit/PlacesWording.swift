import FoliumBindings
import Foundation

extension PlaceInfo {
    var spot: Spot { Spot(latitude, longitude) }

    /// "Rialto Beach", "Near Forks", or the position where nothing has a name.
    public var title: String { name.isEmpty ? spot.title : isNear ? "Near \(name)" : name }

    /// The same with the region, or with the country if it has none: "Rialto Beach · Washington".
    public var titleWithRegion: String { [title, region.isEmpty ? country : region].filter { !$0.isEmpty }.joined(separator: " · ") }

    /// "Rialto Beach, Washington, United States".
    public var fullTitle: String { [title, region, country].filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension Spot {
    /// "39.95° S, 119.95° W".
    public var title: String {
        func degrees(_ value: Double, _ positive: String, _ negative: String) -> String {
            let number = abs(value).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US_POSIX")))
            return "\(number)° \(value < 0 ? negative : positive)"
        }
        return degrees(latitude, "N", "S") + ", " + degrees(longitude, "E", "W")
    }
}

extension MapLabel {
    /// "Lake Crescent · 12", or "Lake Crescent + 2 · 24" for several places.
    public var title: String { pins[0].place.title + numbers }

    /// What stays readable if there is no room for the whole name.
    public var numbers: String { (pins.count > 1 ? " + \(pins.count - 1)" : "") + " · \(photos.formatted())" }

    /// Whether the label had to move so far that a line has to lead to the place.
    public var isAway: Bool {
        !CGRect(x: middle.x - 23, y: middle.y - Self.height / 2, width: 46, height: Self.height).insetBy(dx: -4, dy: -4).contains(spot)
    }

    /// "Lake Crescent and 2 more places, 24 photos".
    public var account: String {
        let more = pins.count > 1 ? " and \(counted(pins.count - 1, "more place"))" : ""
        return pins[0].place.title + more + ", " + (photos == 0 ? "no photos" : counted(photos, "photo"))
    }
}

extension PlacesModel {
    /// The same everywhere, because nobody can tell from a file that was not understood whether it says a place.
    public static let whyUnknown = "Folium has not read yet where this was taken, or could not. It reads new files by itself while the archive drive is connected."
}

extension MapDay {
    /// "Oct 10, 2025, 5 of 12 photos".
    public var account: String { "\(title), \(found.formatted()) of \(counted(all, "photo"))" }

    public var title: String { DateMark(period: id, index: 0, captures: 0, videos: 0).title() }
}
