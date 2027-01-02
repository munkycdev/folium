import FoliumLink
import Foundation
import ImageIO

#if canImport(MediaIntelligence)
    import MediaIntelligence
#endif

/// Looks for faces with what macOS has for it, in a program of its own (ADR 045). This is the one file that may use it, and
/// the guard keeps it by its checksum (Dave, 2 January 2027, "from now on").
///
/// NEVER delete photos. This program reaches no photo: it gets a small picture as bytes, and macOS lets it touch nothing but
/// its own place. There it takes away the one temporary picture that it makes, and it empties the collection of macOS
/// when Folium asks for that.
#if canImport(MediaIntelligence)
    @available(macOS 27, *)
    actor Finder {
        private static let (named, leaving) = ("collection", "leaving")
        private var analyzer: FaceGroupAnalyzer?
        /// macOS ends a program that does two things with it at once.
        private var isBusy = false

        private func alone<Answer>(_ work: () async throws -> Answer) async throws -> Answer {
            guard !isBusy else { throw CancellationError() }
            isBusy = true
            defer { isBusy = false }
            return try await work()
        }

        /// A folder for the collection and for nothing else, because emptying it takes everything in it. macOS 27 cannot empty
        /// one with a space in its path, so it is not in "Application Support".
        private static func folder(_ name: String) throws -> URL {
            let all = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return all.appending(path: "Faces/\(name)", directoryHint: .isDirectory)
        }

        func begin() async throws -> String {
            try await alone {
                takeAwayPicture()
                // Emptying was cut off the last time. If it fails again, Folium goes on with another collection all the same.
                for name in Self.left { try? await empty(name) }
                return try open().name
            }
        }

        /// Collections that have to be emptied still.
        private static var left: [String] { UserDefaults.standard.stringArray(forKey: leaving) ?? [] }

        /// There is one picture at a time, always of this name. If the program was ended meanwhile, the next one finds it here.
        private static let file = FileManager.default.temporaryDirectory.appending(path: "picture.jpg")

        /// That picture, and nothing else in this program.
        private func takeAwayPicture() { unlink(Self.file.path) }

        private func open() throws -> (name: String, analyzer: FaceGroupAnalyzer) {
            if let name = UserDefaults.standard.string(forKey: Self.named), let old = try? Self.folder(name), FileManager.default.fileExists(atPath: old.path) {
                if let analyzer { return (name, analyzer) }
                let new = try FaceGroupAnalyzer(workingDirectory: old)
                analyzer = new
                return (name, new)
            }
            let name = UUID().uuidString
            var place = try Self.folder(name)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            // It can be made again, and faces of people have no place in a backup that nobody thinks of.
            var apart = URLResourceValues()
            apart.isExcludedFromBackup = true
            try place.setResourceValues(apart)
            let new = try FaceGroupAnalyzer(workingDirectory: place)
            UserDefaults.standard.set(name, forKey: Self.named)
            analyzer = new
            return (name, new)
        }

        func look(_ picture: Data, _ name: String) async throws -> SightedFaces? {
            try await alone {
                // macOS takes half a picture for one without faces.
                guard let size = Self.size(picture) else { return nil }
                let analyzer = try open().analyzer
                takeAwayPicture()
                try picture.write(to: Self.file, options: .withoutOverwriting)
                defer { takeAwayPicture() }
                var found: [FaceGroupAnalyzer.Face]?
                for try await (asset, faces) in try await analyzer.insertOrUpdateAssets([MediaIntelligenceImageAsset(id: .init(name), kind: .url(Self.file))])
                where asset.rawValue == name {
                    found = faces
                }
                // Without an answer it could do nothing with it.
                return found.map { SightedFaces(wide: size.wide, high: size.high, faces: $0.compactMap(Self.face)) }
            }
        }

        func group() async throws -> [GroupedFace] {
            try await alone {
                let analyzer = try open().analyzer
                try await analyzer.update()
                guard await analyzer.state == .ready else { throw CancellationError() }
                var all: [GroupedFace] = []
                for try await face in analyzer.allFaces { all.append(GroupedFace(number: face.id.rawValue, group: face.entityID?.rawValue)) }
                return all
            }
        }

        func forget() async throws {
            try await alone {
                analyzer = nil
                if let name = UserDefaults.standard.string(forKey: Self.named) {
                    // From here on it is another collection, also if this is cut off.
                    UserDefaults.standard.set(Self.left + [name], forKey: Self.leaving)
                    UserDefaults.standard.set(nil, forKey: Self.named)
                }
                var fault: (any Error)?
                for name in Self.left {
                    do { try await empty(name) } catch { fault = error }
                }
                if let fault { throw fault }
            }
        }

        /// Only a folder that `open` has made for a collection.
        private func empty(_ name: String) async throws {
            let place = try Self.folder(name)
            // macOS has an error for a folder that is not there, and then nothing is left to empty.
            if FileManager.default.fileExists(atPath: place.path) { try await FaceGroupAnalyzer.purge(workingDirectory: place) }
            UserDefaults.standard.set(Self.left.filter { $0 != name }, forKey: Self.leaving)
        }

        /// From the lower left corner and parts of one to the upper left and ten-thousandths.
        private static func face(_ face: FaceGroupAnalyzer.Face) -> SightedFaces.Face? {
            func part(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 10_000).rounded()) }
            let (left, top, right, bottom) = (part(face.bounds.minX), part(1 - face.bounds.maxY), part(face.bounds.maxX), part(1 - face.bounds.minY))
            guard right > left, bottom > top else { return nil }
            return .init(number: face.id.rawValue, x: left, y: top, width: right - left, height: bottom - top)
        }

        /// The size of a picture that can be read to its end, or nothing.
        private static func size(_ picture: Data) -> (wide: UInt32, high: UInt32)? {
            guard picture.starts(with: [0xff, 0xd8]), picture.suffix(2).elementsEqual([0xff, 0xd9]),
                  let source = CGImageSourceCreateWithData(picture as CFData, nil), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0, image.height > 0 else { return nil }
            return (UInt32(image.width), UInt32(image.height))
        }
    }
#endif

final class Door: NSObject, NSXPCListenerDelegate, FaceService {
    #if canImport(MediaIntelligence)
        @available(macOS 27, *)
        private static let finder = Finder()
    #endif

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: FaceService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func begin(_ reply: @escaping @Sendable (String?, FaceFault.RawValue) -> Void) {
        #if canImport(MediaIntelligence)
            guard #available(macOS 27, *) else { return reply(nil, FaceFault.oldSystem.rawValue) }
            Task {
                let name = try? await Self.finder.begin()
                reply(name, (name == nil ? FaceFault.later : .none).rawValue)
            }
        #else
            reply(nil, FaceFault.oldSystem.rawValue)
        #endif
    }

    func look(_ picture: Data, name: String, _ reply: @escaping @Sendable (Data?, FaceFault.RawValue) -> Void) {
        #if canImport(MediaIntelligence)
            guard #available(macOS 27, *) else { return reply(nil, FaceFault.oldSystem.rawValue) }
            Task {
                do {
                    let found = try await Self.finder.look(picture, name).map { try JSONEncoder().encode($0) }
                    reply(found, (found == nil ? FaceFault.picture : .none).rawValue)
                } catch {
                    reply(nil, FaceFault.later.rawValue)
                }
            }
        #else
            reply(nil, FaceFault.oldSystem.rawValue)
        #endif
    }

    func group(_ reply: @escaping @Sendable (Data?, FaceFault.RawValue) -> Void) {
        #if canImport(MediaIntelligence)
            guard #available(macOS 27, *) else { return reply(nil, FaceFault.oldSystem.rawValue) }
            Task {
                let groups = try? await JSONEncoder().encode(Self.finder.group())
                reply(groups, (groups == nil ? FaceFault.later : .none).rawValue)
            }
        #else
            reply(nil, FaceFault.oldSystem.rawValue)
        #endif
    }

    func forget(_ reply: @escaping @Sendable (FaceFault.RawValue) -> Void) {
        #if canImport(MediaIntelligence)
            guard #available(macOS 27, *) else { return reply(FaceFault.oldSystem.rawValue) }
            Task {
                let done: Void? = try? await Self.finder.forget()
                reply((done == nil ? FaceFault.later : .none).rawValue)
            }
        #else
            reply(FaceFault.oldSystem.rawValue)
        #endif
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
