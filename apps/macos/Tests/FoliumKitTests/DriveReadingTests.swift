import FoliumBindings
import FoliumKit
import Foundation
import Testing

/// ADR 018, part 4: the archive drive is read by itself, behind everything else.
@MainActor
@Suite(.serialized)
struct DriveReadingTests {
    /// A drive with photos that nobody has read. `slow` is how long each reading takes, in milliseconds.
    private func newDrive(slow: UInt32 = 0) throws -> (importer: ImportModel, library: LibraryModel) {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSlowDriveReads(milliseconds: slow)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        return (ImportModel(folium: folium), LibraryModel(folium: folium, shrink: { $0 }))
    }

    private func unread(_ library: LibraryModel) async -> UInt64 {
        await library.reload()
        return library.archive?.scan?.unread ?? .max
    }

    @Test func nobodyHasToAskForIt() async throws {
        let (importer, library) = try newDrive()
        importer.startWork()
        await importer.settleDrive()
        #expect(await unread(library) == 0)
        #expect(library.total > 20)
        #expect(library.archive?.verified == library.archive?.files)
        #expect(await library.filesFoundOnArchive() == library.archive?.files)
        importer.simulateCardInserted()
        await importer.settle()
        let before = await library.filesFoundOnArchive()
        importer.importNew()
        await importer.settleDrive()
        #expect(await library.filesFoundOnArchive() <= before, "what a card has too was compared")
        // With nothing left it comes to rest.
        importer.startWork()
        await importer.settleDrive()
        #expect(!importer.isWorking && !importer.isReadingDrive)
    }

    /// That it really waits is shown in `crates/folium-ffi/src/background_tests.rs`.
    @Test func aCardDoesNotWaitForIt() async throws {
        let (importer, library) = try newDrive(slow: 15)
        importer.startWork()
        await importer.settle()
        while await unread(library) > 40 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(importer.isReadingDrive)
        importer.simulateCardInserted()
        await importer.settle()
        // So slow that the drive is still read afterwards, however busy this computer is.
        importer.folium.simulateSlowDriveReads(milliseconds: 150)
        importer.importNew()
        await importer.settle()
        #expect(importer.phase == .finished)
        #expect(importer.isReadingDrive)
        importer.folium.simulateSlowDriveReads(milliseconds: 0)
        await importer.settleDrive()
        #expect(await unread(library) == 0)
    }

    @Test func itGoesOnWithTheRestWhenTheDriveIsBack() async throws {
        let (importer, library) = try newDrive(slow: 5)
        importer.startWork()
        while await unread(library) > 40 { try await Task.sleep(for: .milliseconds(5)) }
        importer.simulateArchive(nil)
        await importer.settleDrive()
        let left = await unread(library)
        #expect(left > 0 && left <= 40)
        #expect(library.archive?.scanned()?.hasSuffix("Folium goes on when the drive is back.") == true)
        importer.folium.simulateSlowDriveReads(milliseconds: 0)
        importer.simulateArchive("field")
        await importer.settleDrive()
        #expect(await unread(library) == 0)
        #expect(library.archive?.missing == 0)
    }

    @Test func anotherDriveIsNotRead() async throws {
        let (importer, library) = try newDrive()
        importer.simulateArchive("other")
        await importer.settleDrive()
        await library.reload()
        #expect(library.total == 0 && library.archive?.scan == nil)
    }

    @Test func aScanThatIsAskedForGoesFirst() async throws {
        let (importer, library) = try newDrive(slow: 2)
        importer.startWork()
        await importer.settle()
        #expect(importer.isReadingDrive)
        await library.scanArchive()
        importer.startWork()
        await importer.settleDrive()
        #expect(await unread(library) == 0)
        #expect(library.archive?.scan?.interrupted == false)
    }

    @Test func whatAnotherProgramBringsIsFoundByAScan() async throws {
        let (importer, library) = try newDrive()
        importer.startWork()
        await importer.settleDrive()
        await library.reload()
        let before = library.total
        library.folium.simulateFileOnArchive(path: "Elsewhere/new.JPG", bytes: Data("a photo".utf8))
        importer.startWork()
        await importer.settleDrive()
        await library.reload()
        #expect(library.total == before, "nobody has looked")
        await library.scanArchive()
        importer.startWork()
        await importer.settleDrive()
        await library.reload()
        #expect(library.total == before + 1)
    }

    /// Photos that come in above must not push away what somebody looks at.
    @Test func thePhotosOnTheScreenStay() async throws {
        let (importer, library) = try newDrive()
        importer.startWork()
        await importer.settleDrive()
        await library.reload()
        await library.look(at: 12..<24)
        let first = try #require(library.item(at: 12)?.capture)
        importer.simulateCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settleDrive()
        let before = library.total
        await library.refresh()
        #expect(library.total > before)
        let destination = try #require(library.destination)
        #expect(destination.index > 12 && destination.onTop)
        await library.look(at: destination.index..<destination.index + 12)
        #expect(library.item(at: destination.index)?.capture == first)
        // At the top the newest photos are welcome.
        await library.look(at: 0..<12)
        let place = library.destination
        importer.simulateOtherCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settleDrive()
        await library.refresh()
        #expect(library.destination == place)
    }
}
