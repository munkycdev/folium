import FoliumBindings
import Foundation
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
        return try await Task.detached { try await look.report(picturesAfter: .seconds(2)) }.value
    }

    private func line(_ start: String, of type: String, in lines: [String]) throws -> String {
        let first = try #require(lines.firstIndex { $0.hasPrefix(type + " ·") })
        return try #require(lines[first...].first { $0.hasPrefix("  " + start) })
    }

    @Test func itTellsWhatIsRightFromWhatIsRead() async throws {
        let library = try await library()
        let right = try await report(library.folium) { _ in SystemFacts(camera: "X-T5", shape: .wide) }
        #expect(try line("Camera:", of: "RAF", in: right).contains(" same"))
        #expect(try !line("Camera:", of: "RAF", in: right).contains("DIFFERENT"))
        #expect(try line("Date:", of: "RAF", in: right).contains("read by Folium only"))
        let wrong = try await report(library.folium) { _ in SystemFacts(captured: "1999-01-01T00:00:00", camera: "Other", lens: "Lens") }
        #expect(try line("Date:", of: "RAF", in: wrong).contains("DIFFERENT"))
        #expect(try line("Camera:", of: "RAF", in: wrong).contains("DIFFERENT"))
        let closed = try await report(library.folium) { _ in nil }
        #expect(try line("macOS cannot open:", of: "JPG", in: closed).count > 0)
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
        #expect(try line("Edit:", of: "DNG", in: said).contains("1 developed"))
        #expect(try line("Edit:", of: "DNG", in: said).contains("1 TURNED WRONGLY"))
        #expect(try line("Edit:", of: "RAF", in: said).contains("cannot be opened"))
    }
}
