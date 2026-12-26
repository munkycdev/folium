import FoliumKit
import Testing

/// Taking back never reaches past the last change.
@MainActor
struct LastChangeTests {
    private func models() async throws -> (LibraryModel, AlbumsModel, LastChange) {
        let library = try await CatalogTests().library()
        let albums = AlbumsModel(folium: library.folium)
        return (library, albums, LastChange(library: library, albums: albums))
    }

    @Test func aChangeWithoutAWayBackHidesTheOlderOnes() async throws {
        let (library, albums, last) = try await models()
        #expect(last.title == nil)
        await last.takeBack()
        #expect(library.notice?.text == "There is nothing to take back.")

        library.select(0)
        await library.toggleFlag()
        #expect(last.title == "Undo Flag")
        let id = try #require(await albums.createAlbum("Harbour"))
        #expect(last.title == nil)
        await last.takeBack()
        #expect(library.notice?.text == "The last change cannot be taken back.")
        #expect(library.tally?.flagged == 1 && albums.album(id)?.putAway == false)

        // It has no way back either, and the one before it had none.
        await albums.createAlbum("Coast")
        await library.toggleFlag()
        #expect(last.title == "Undo Unflag")
    }

    @Test func namesAndPlacesOfAlbumsCountEvenWithoutAMessage() async throws {
        let (library, albums, last) = try await models()
        let id = try #require(await albums.createAlbum("Harbour"))
        library.select(0)
        await library.rate(3)
        await albums.changeName(of: try #require(albums.album(id)), to: "Pier")
        #expect(last.title == "Undo Rename")
        await last.takeBack()
        #expect(albums.album(id)?.name == "Harbour" && library.details?.rating == 3)
        // Only the last change can be taken back.
        await last.takeBack()
        #expect(library.details?.rating == 3 && library.notice?.text == "There is nothing to take back.")

        await library.rate(4)
        await albums.putAway(try #require(albums.album(id)))
        await last.takeBack()
        #expect(albums.album(id)?.putAway == false && library.details?.rating == 4)
    }

    @Test func aMessageIsNoChange() async throws {
        let (library, albums, last) = try await models()
        library.select(0)
        let photo = try #require(library.selection)
        await library.toggleFlag()
        let id = try #require(await albums.createAlbum("Harbour"))
        let album = try #require(albums.album(id))
        await albums.choose(.include, for: [photo], in: album)
        library.say("Nothing on that day.")
        await last.takeBack()
        #expect(albums.counts[album.id]?.photos == 0 && library.tally?.flagged == 1)
    }

    @Test func whatIsInTheAlbumAlreadyIsNoChange() async throws {
        let (library, albums, last) = try await models()
        library.select(0)
        let photo = try #require(library.selection)
        let id = try #require(await albums.createAlbum("Harbour", with: [photo]))
        await library.toggleFlag()
        await albums.choose(.include, for: [photo], in: try #require(albums.album(id)))
        #expect(albums.notice?.text == "Already in Harbour" && last.title == "Undo Flag")
    }

    @Test func itCountsBeforeThePhotosHaveBeenReadAgain() async throws {
        let (library, albums, last) = try await models()
        let id = try #require(await albums.createAlbum("Harbour"))
        let album = try #require(albums.album(id))
        library.select(0)
        let photo = try #require(library.selection)
        await albums.choose(.include, for: [photo], in: album)
        async let flagged: Void = library.toggleFlag()
        while last.title != "Undo Flag" { await Task.yield() }
        await last.takeBack()
        await flagged
        await library.reload()
        #expect(library.tally?.flagged == 0 && albums.counts[album.id]?.photos == 1)
    }
}
