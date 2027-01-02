import Foundation
import Synchronization

/// Stands in for the service that makes a new file, for checks (ADR 039, part two). It keeps what it gets in memory.
public final class PretendSaver: Sendable {
    public enum Answer: String, Sendable {
        /// Somebody picks the proposed name.
        case picks
        case cancels
        /// The window stays open until Folium lets go of it.
        case waits
        /// Somebody types a name that other systems do not take.
        case oddly
        /// It is picked, and then this happens.
        case taken, full, moved, broken, silent
    }

    public static let folder = "/Users/you/Pictures/Prints"
    private let inside = Mutex((answer: Answer.picks, files: [String: Data](), starts: [String]()))

    public init() {}

    public func will(_ answer: Answer) { inside.withLock { $0.answer = answer } }
    public var files: [String: Data] { inside.withLock { $0.files } }
    /// How many windows there were, and where each began.
    public var starts: [String] { inside.withLock { $0.starts } }

    public func desk(photos: @escaping @MainActor @Sendable () -> [String] = { [] }) -> SaveDesk {
        SaveDesk(line: { Line(saver: self) }, home: "/Users/you", photos: photos)
    }

    private final class Line: SaveLine {
        let saver: PretendSaver
        private let picked = Mutex<(name: String, picture: Data)?>(nil)
        private let isOver = Mutex(false)

        init(saver: PretendSaver) { self.saver = saver }

        func end() { isOver.withLock { $0 = true } }

        func pick(_ picture: Data, checksum: String, name: String, start: String) async -> SavePick {
            let answer = saver.inside.withLock {
                $0.starts.append(start)
                return $0.answer
            }
            if answer == .waits {
                while !isOver.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
                return .failed("it was closed")
            }
            if answer == .cancels { return .cancelled }
            let name = answer == .oddly ? "what?.jpg" : name
            picked.withLock { $0 = (name, picture) }
            return .place(PretendSaver.folder + "/" + name)
        }

        func write(disk: UInt64, folder: UInt64) async -> SaveEnd {
            guard let (name, picture) = picked.withLock({ $0 }) else { return .failed("nothing was picked") }
            return saver.inside.withLock {
                switch $0.answer {
                case .taken: return .taken
                case .full: return .full
                case .moved: return .moved
                case .broken: return .broken
                case .silent: return .unknown
                default:
                    guard $0.files[name] == nil else { return .taken }
                    $0.files[name] = picture
                    return .done
                }
            }
        }
    }
}
