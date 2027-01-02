import FoliumLink
import Foundation
import Synchronization

/// Plays the part that looks for faces, for checks and for Folium as it is started from its source. The first letter of a
/// picture's checksum says who is in it, so that it is the same in every run: one person on the left, another one on the right, both or nobody.
public final class PretendFinder: FaceFinder {
    private struct Play {
        var faces: [String: [SightedFaces.Face]] = [:]
        var collection = 1, groupings = 0
        var isOld = false, fails = false, mixes = false
        var mac = MacState()
    }

    private let play = Mutex(Play())

    public init() {}

    public var groupings: Int { play.withLock(\.groupings) }

    public var mac: MacState { play.withLock(\.mac) }

    /// What a check wants of it, and of the Mac.
    public func become(_ state: String) {
        play.withLock {
            $0.mac = MacState(isPluggedIn: state != "unplugged")
            ($0.isOld, $0.fails, $0.mixes) = (state == "old-system", state == "failing", state == "mixing")
        }
    }

    public static func people(in name: String) -> [String] {
        switch name.first {
        case "0", "1", "2", "3", "4", "5": ["left"]
        case "6", "7", "8": ["right"]
        case "9", "a": ["left", "right"]
        default: []
        }
    }

    public func begin() async -> FaceStart {
        play.withLock { $0.isOld ? .oldSystem : $0.fails ? .later : .ready("pretend-\($0.collection)") }
    }

    public func look(at jpeg: Data, name: String) async -> FaceSight {
        play.withLock {
            guard !$0.fails else { return .later }
            let faces = Self.people(in: name).map { who in
                SightedFaces.Face(number: "\(name)-\(who)", x: who == "left" ? 2000 : 6000, y: 2500, width: 1600, height: 2400)
            }
            $0.faces[name] = faces
            return .faces(SightedFaces(wide: 480, high: 320, faces: faces))
        }
    }

    public func group() async -> [GroupedFace]? {
        play.withLock { play in
            guard !play.fails else { return nil }
            play.groupings += 1
            return play.faces.values.flatMap { $0 }.map { GroupedFace(number: $0.number, group: play.mixes || $0.number.hasSuffix("left") ? "one" : "other") }
        }
    }

    public func forget() async -> Bool {
        play.withLock {
            guard !$0.fails else { return false }
            ($0.faces, $0.collection) = ([:], $0.collection + 1)
            return true
        }
    }
}
