import FoliumBindings
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// Knows how near a few words are. All others are far away.
private struct Meanings: WordMeanings {
    var near: [Set<String>: Double] = [["puppy", "dog"]: 0.79, ["puppy", "cat"]: 0.83, ["ocean", "sea"]: 0.93, ["dog", "cat"]: 0.72, ["hound", "dog"]: 0.87]
    func distances(from word: String, to others: [String]) -> [Double?] { others.map { near[[word, $0]] ?? 1.2 } }
}

@MainActor
struct NearWordsTests {
    /// The first photos of the grid are 0: a dog by the sea, 1: a dog, 2: a cat by the sea, 3: the sea in snow.
    private func made(_ meanings: (any WordMeanings)? = Meanings()) async throws -> (LibraryModel, [Int64]) {
        let folium = try Folium.synthetic(catalogPath: nil)
        _ = try await LibraryModelTests().library(of: folium)
        let library = LibraryModel(folium: folium, shrink: { $0 }, meanings: meanings)
        await library.reload()
        let photos = (0..<4).compactMap { library.item(at: $0)?.capture }
        for (photo, words) in zip(photos, [["Dog", "Sea"], ["Dog"], ["Cat", "Sea"], ["Sea", "Snow"]]) {
            for word in words { _ = try library.folium.setKeyword(captures: [photo], name: word, on: true) }
        }
        await library.reload()
        return (library, photos)
    }

    private func shown(_ library: LibraryModel) -> [Int64] { (0..<library.total).compactMap { library.item(at: $0)?.capture } }

    @Test func aSearchThatFindsNothingTakesAsFewNearWordsAsItCan() async throws {
        let (library, photos) = try await made()
        await library.find("the puppy by the sea")
        #expect(shown(library) == [photos[0], photos[2]])
        #expect(library.view.near?.said == "dog, cat for puppy")
        // Nobody has a dog in the snow, and only one word gives way.
        await library.find("dog snow")
        #expect(library.total == 0 && library.view.near == [])
        await library.find("dog ocean")
        #expect(shown(library) == [photos[0]] && library.view.near?.said == "sea for ocean")
        await library.find("sea")
        #expect(library.total == 3 && library.view.near == [] && library.wider.words.isEmpty)
    }

    @Test func nearWordsAreAddedAndTakenOffByHand() async throws {
        let (library, photos) = try await made()
        await library.find("dog")
        #expect(shown(library) == [photos[0], photos[1]] && library.wider.words.said == "cat for dog")
        await library.narrow { $0.widening = .added }
        #expect(shown(library) == Array(photos[0...2]) && library.view.near?.said == "cat for dog")
        await library.narrow { $0.widening = .off }
        #expect(library.total == 2)
        await library.find("hound")
        #expect(library.total == 2 && library.view.widening == nil)
        await library.narrow { $0.widening = .off }
        #expect(library.total == 0 && library.wider.words.said == "dog for hound")
    }

    @Test func theyStayWhileOnlyThePhotosChange() async throws {
        let (library, photos) = try await made()
        await library.find("puppy")
        #expect(library.total == 3)
        _ = try library.folium.setKeyword(captures: [photos[1]], name: "Puppy", on: true)
        await library.refresh()
        #expect(library.total == 3)
        await library.sort(.oldest)
        #expect(library.total == 3)
        // Another filter asks anew, and now one photo has the word.
        await library.narrow { $0.filters.stars = nil; $0.filters.leavesRejectedOut = true }
        #expect(shown(library) == [photos[1]])
    }

    @Test func aWordThatNothingHasCanBeLeftOut() async throws {
        let (library, photos) = try await made()
        await library.find("Happy dog, Anna")
        #expect(library.total == 0 && library.view.near == [])
        #expect(library.wider.shorter == .init(search: "dog", photos: 2))
        await library.find("dog without sea")
        #expect(library.total == 0 && library.wider == Wider())
        let (plain, _) = try await made(nil)
        await plain.find("the puppy by the sea")
        #expect(plain.total == 0 && plain.wider.words.isEmpty && plain.wider.shorter == .init(search: "sea", photos: 3))
        _ = photos
    }

    @Test func aPinKeepsTheChoiceAndNotTheWords() async throws {
        let (library, _) = try await made()
        await library.find("puppy")
        await library.pinView(named: "Puppy")
        #expect(library.pin != nil && library.pins.allSatisfy { !$0.view.contains("cat") })
        await library.find("dog")
        await library.narrow { $0.widening = .added }
        await library.pinView(named: "Dogs and the like")
        let pinned = try #require(library.pin.flatMap { LibraryView(pinned: $0.view) })
        await library.find("")
        await library.show(pinned)
        #expect(library.total == 3)
        // One from before there were near words.
        let old = try #require(LibraryView().pinned)
        #expect(!old.contains("widening") && !old.contains("near\""))
    }

    @Test func anAlbumMadeOfThemHasTheSamePhotos() async throws {
        let (library, photos) = try await made()
        await library.find("the puppy by the sea")
        let rule = try #require(library.rule())
        await library.show(.rule(rule, "Puppies"))
        #expect(shown(library) == [photos[0], photos[2]])
    }
}
