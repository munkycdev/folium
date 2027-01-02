import FoliumKit
import Foundation

/// Plays the installed app for the checks, with folders and photos that exist in memory only.
@MainActor
enum OwnShowcase {
    private static let isRequested = [.own, .ownStart].contains(Showcase.requested)
    /// What every folder shows. It is there before one is picked, so that a check can begin with the first page.
    private static let folium: Folium? = isRequested ? try? Folium.syntheticOwn() : nil

    static let mac: PretendFolders = {
        let folium = OwnShowcase.folium
        return PretendFolders {
            guard let folium else { throw CancellationError() }
            return folium
        }
    }()

    /// The shared albums, with a site that plays along.
    static let shares = PretendShares()

    /// Saves exports in memory.
    static let saver = PretendSaver()

    static let own: OwnFolder? = {
        guard isRequested else { return nil }
        if Showcase.requested == .own { mac.rememberOne() }
        return OwnFolder(system: mac.system)
    }()

    static let models: Models? = own.flatMap { own in folium.map { FoliumApp.models($0, own: own, shares: shares.system, desk: saver.desk { own.photoFolders }) } }

    static func play(on models: Models) async {
        let (library, importer) = (models.library, models.importer)
        library.folium.simulateSampleLibrary()
        library.folium.simulateExportFolder(path: PretendSaver.folder, fault: nil)
        importer.simulateArchive("field")
        await importer.settleDrive()
        await library.reload()
        repeat {
            await library.makeThumbnails()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMakingThumbnails
        await library.look(at: 0..<min(library.total, 100))
        importer.refresh()
    }

    /// Something happens to the folder while it is on the screen.
    static func change(_ what: String, _ models: Models) async {
        let (library, importer) = (models.library, models.importer)
        switch what {
        case "connect": importer.simulateArchive("field")
        case "delete":
            // Nobody has looked at the folder since.
            guard let photo = library.item(at: 0) else { return }
            for file in (try? library.folium.libraryDetails(capture: photo.capture).files) ?? [] {
                for place in file.places { library.folium.simulateFileVanished(path: place.path) }
            }
        default:
            mac.move(what)
            importer.simulateArchive(what == "back" ? "field" : nil)
            // Once to notice that it is gone, and once to see what is there instead.
            for _ in 0..<2 { await own?.tend(.nothing) }
        }
        await importer.settle()
        await library.reload()
    }
}
