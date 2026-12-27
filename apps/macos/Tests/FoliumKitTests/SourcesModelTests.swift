import Foundation
import FoliumKit
import Testing

@MainActor
struct SourcesModelTests {
    func model(archive: String? = "field") async throws -> SourcesModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: archive)
        let model = SourcesModel(folium: folium)
        await model.simulateSources()
        return model
    }

    func source(_ label: String, in model: SourcesModel) throws -> SourceReport {
        try #require(model.sources.first { $0.label == label })
    }

    @Test func everyGapIsSaidInWords() async throws {
        let model = try await model()
        let apple = try source("Apple Photos", in: model)
        #expect(apple.gaps.map(\.explanation) == ["IMG_8101.JPG is a Live Photo, and its motion is missing."])
        #expect(apple.coverage == "5 of 5 files verified on the archive")
        #expect(apple.limits == ["Shows only what was exported or selected. Anything else has not been checked."])
        let google = try source("Google Photos", in: model)
        #expect(google.gaps.map(\.explanation) == ["takeout-20261220 is missing part 2 of 3."])
        let drive = try source("OneDrive", in: model)
        #expect(drive.status() == "Cannot be used now: the connection was lost")
        #expect(drive.checkedAt == nil && drive.waiting == 8 && drive.verified == 0)
        #expect(drive.limits.first == "Its list has not been read to the end. There may be more files.")
    }

    @Test func gapsCloseWhenTheMissingFilesArrive() async throws {
        let model = try await model()
        await model.simulateGapsFilled()
        #expect(model.sources.allSatisfy { $0.gaps.isEmpty && $0.verified == $0.files && $0.failure == nil })
        // As of the check, because a slow Mac can need more than a minute until here.
        let words = model.sources.map { $0.status(now: Date(timeIntervalSince1970: TimeInterval($0.checkedAt ?? 0) + 5)) }
        #expect(words == Array(repeating: "Checked just now", count: 3))
        // One photo is with two services and is stored once.
        let files = model.sources.reduce(0) { $0 + $1.files }
        #expect(UInt64(model.folium.simulatedFilesOn(volume: "field")) == files - 1)
        // An export still speaks only for itself.
        #expect(try source("Google Photos", in: model).limits.count == 1)
        #expect(try source("OneDrive", in: model).limits.isEmpty)
    }

    @Test func sourcesAreListedWhileTheDriveIsAway() async throws {
        let model = try await model(archive: "other")
        let apple = try source("Apple Photos", in: model)
        #expect(apple.coverage == "0 of 5 files verified on the archive")
        #expect(apple.limits.first == "5 files waiting to be copied.")
        #expect(model.folium.simulatedFilesOn(volume: "other") == 0)
        #expect(model.pause == "This is not your archive drive. Nothing will be written to it.")
        model.folium.simulateArchive(volume: nil)
        await model.check()
        #expect(model.pause == "Connect the archive drive to continue.")
        model.folium.simulateArchive(volume: "field")
        await model.check()
        #expect(model.pause == nil)
    }

    @Test func aFailedCopyCanBeTriedAgain() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        folium.simulateCorruptReadBack(corrupt: true)
        let model = SourcesModel(folium: folium)
        await model.simulateSources()
        let apple = try source("Apple Photos", in: model)
        #expect(apple.canRetry && apple.verified == 0)
        folium.simulateCorruptReadBack(corrupt: false)
        await model.retry(apple)
        #expect(try source("Apple Photos", in: model).verified == 5)
        #expect(try !source("Apple Photos", in: model).canRetry)
    }

    @Test func unknownTypesAreCountedAndNamed() {
        #expect(SourceGap.typesUnknown(names: ["a.psd"]).explanation
            == "1 file was not copied, because Folium does not know the type: a.psd.")
        #expect(SourceGap.typesUnknown(names: ["a.psd", "b", "c", "d", "e"]).explanation
            == "5 files were not copied, because Folium does not know the type: a.psd, b, c, and 2 more.")
    }
}
