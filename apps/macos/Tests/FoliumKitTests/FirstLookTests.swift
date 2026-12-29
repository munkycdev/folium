import FoliumBindings
import Foundation
import Synchronization
import Testing
@testable import FoliumKit

/// ADR 024: the report of a first look says what was read rightly, and nothing about the photos themselves.
@MainActor
struct FirstLookTests {
    private func library() async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateRawPhoto()
        folium.simulateArchive(volume: "field")
        _ = try folium.work(paceMs: 0)
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanAndRead()
        return library
    }

    private func report(_ folium: Folium, helper: Darkroom.Helper? = nil,
                        _ examine: @escaping @Sendable (Data) -> SystemFacts?) async throws -> [String] {
        let look = FirstLook(folium: folium, helper: helper, examine: examine, enlarge: { $0 })
        let said = Mutex([String]())
        try await Task.detached { try await look.report(picturesAfter: .seconds(2)) { lines in said.withLock { $0 += lines } } }.value
        return said.withLock { $0 }
    }

    private func line(_ start: String, of type: String, in lines: [String]) throws -> String {
        let first = try #require(lines.firstIndex { $0.hasPrefix(type + " ·") })
        return try #require(lines[first...].first { $0.hasPrefix("  " + start) })
    }

    @Test func itTellsWhatIsRightFromWhatIsRead() async throws {
        let library = try await library()
        let right = try await report(library.folium) { _ in SystemFacts(camera: "X-T5", shape: .wide, longest: 160) }
        #expect(try line("Large picture:", of: "RAF", in: right).hasSuffix("160 pixels long at least"))
        #expect(try line("Camera:", of: "RAF", in: right).contains(" same"))
        #expect(try !line("Camera:", of: "RAF", in: right).contains("DIFFERENT"))
        #expect(try line("Date of the photo:", of: "RAF", in: right).contains("read by Folium only"))
        let wrong = try await report(library.folium) { _ in SystemFacts(captured: "1999-01-01T00:00:00", camera: "Other", lens: "Lens") }
        #expect(try line("Date of the photo:", of: "RAF", in: wrong).contains("DIFFERENT"))
        #expect(try line("Camera:", of: "RAF", in: wrong).contains("DIFFERENT"))
        let closed = try await report(library.folium) { _ in nil }
        #expect(try line("macOS cannot open:", of: "JPG", in: closed).count > 0)
        #expect(try line("Camera:", of: "RAF", in: closed).contains("read by Folium only"))
    }

    /// A file that is in no line of the table must not go unnoticed.
    @Test func itCountsWhatIsNotShown() {
        let scan = ScanAccount(finished: 1, media: 9, unread: 2, other: 3, unreadable: ["Anna/a.RAF"], libraries: [], missing: 0, restored: 0,
                               interrupted: false)
        let said = FirstLook.notShown(scan)
        #expect(said == ["COULD NOT BE READ: 1", "NOT READ YET: 2",
                         "Left out, because they are hidden or Folium does not know their type: 3"])
    }

    @Test func itSaysHowFarItIs() async throws {
        let folium = try await library().folium
        let steps = Mutex([Int]())
        let look = FirstLook(folium: folium, helper: nil, examine: { _ in nil }, enlarge: { $0 })
        try await Task.detached {
            try await look.report(picturesAfter: .zero, progress: { done, _ in steps.withLock { $0.append(done) } }, say: { _ in })
        }.value
        #expect(steps.withLock { $0 == Array(0..<$0.count) && $0.count > 20 })
    }

    /// It is the only thing that leaves the Mac.
    @Test func itNamesNoPhotoNoPlaceAndNoCamera() async throws {
        let library = try await library()
        let said = try await report(library.folium) { _ in SystemFacts(captured: "2026-12-20T07:00:00", camera: "X-T5", lens: "XF16", place: [1, 2]) }
        let text = said.joined(separator: "\n")
        let everything = try library.folium.libraryPageInOrder(filter: LibraryFilter(), order: .newest, skip: 0, limit: 999)
        #expect(everything.count > 20)
        for photo in everything {
            #expect(!text.contains((photo.name as NSString).deletingPathExtension))
            let details = try library.folium.libraryDetails(capture: photo.capture)
            for word in details.files.flatMap({ [$0.camera, $0.lens] }).compactMap({ $0 }) + [photo.captured].compactMap({ $0 }) {
                #expect(!text.contains(word))
            }
            if case .here(_, _, let place) = try library.folium.takenAt(capture: photo.capture) { #expect(!text.contains(place.name)) }
        }
        #expect(!text.contains("X-T5") && !text.contains("2026"))
        #expect(FirstLook.type("Holiday.with Anna") == "Other")
        #expect(FirstLook.kind(.unreadable("/Users/somebody/photo.RAF")) == "cannot be opened")
    }

    @Test(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
    func itDevelopsWhatEditCanOpen() async throws {
        let library = try await library()
        let said = try await report(library.folium, helper: helper) { _ in SystemFacts(shape: .square) }
        // Quitting while it develops must not lose what was read.
        let edit = try #require(said.firstIndex { $0.hasPrefix("Edit, tried") })
        #expect(said[..<edit].contains { $0.hasPrefix("DNG ·") })
        func tried(_ type: String, in lines: [String]) throws -> String { try #require(lines.first { $0.hasPrefix("  \(type), ") }) }
        #expect(try tried("DNG", in: said).contains("1 of 1: 1 developed, 1 TURNED WRONGLY"))
        #expect(try tried("RAF", in: said).contains("\(FirstLook.mostDeveloped) cannot be opened"))
        // That macOS cannot open a file is no reason to leave it out.
        let closed = try await report(library.folium, helper: helper) { _ in nil }
        #expect(try tried("DNG", in: closed).contains("1 developed"))
    }

    @Test(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
    func oneFileDoesNotHoldUpTheOthers() async throws {
        let folium = try await library().folium
        let look = FirstLook(folium: folium, helper: helper, examine: { _ in nil }, enlarge: { $0 }, patience: .milliseconds(1))
        let said = Mutex([String]())
        try await Task.detached { try await look.report(picturesAfter: .zero) { lines in said.withLock { $0 += lines } } }.value
        #expect(said.withLock { $0.contains { $0.hasPrefix("  DNG, 1 of 1: 0 developed, 1 NOT DONE after") } })
    }

    @Test func itDevelopsSomeFromTheFirstToTheLast() {
        #expect(FirstLook.spread(3, most: 12) == [0, 1, 2])
        let some = FirstLook.spread(127, most: 12)
        #expect(some.count == 12 && some.first == 0 && some.last == 126 && Set(some).count == 12)
    }
}
