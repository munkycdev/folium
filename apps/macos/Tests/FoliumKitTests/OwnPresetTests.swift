import Foundation
@testable import FoliumKit
import Testing

/// Presets of one's own on the page, with the real helper (ADR 037).
extension EditModelTests {
    private func own(_ name: String) throws -> OwnPreset { try #require(edit.ownPresets.first { $0.name == name }) }

    private func save(_ name: String, exposure: Bool = true, balance: Bool = true) async throws {
        #expect(edit.savePreset(name, withExposure: exposure, withBalance: balance))
        try await settle()
    }

    @Test func aPresetKeepsLightAndColourAndNothingElse() async throws {
        try await open()
        #expect(!edit.canSavePreset)
        edit.change { ($0.exposure, $0.temperature, $0.contrast, $0.sharpness, $0.angle) = (60, 30, 20, 50, 15) }
        edit.startBrush()
        try await settle()
        try await save("Warm")
        try await save("Warm, but not brighter", exposure: false)
        #expect(edit.presetsInSight.map(\.name) == ["Warm", "Warm, but not brighter"])
        #expect(edit.presetsInSight.map(\.values.format) == [1, 1], "an older Folium can read what has nothing new")
        #expect(try own("Warm").leaves == nil && (try own("Warm, but not brighter")).leaves == "Leaves exposure alone")
        for preset in edit.presetsInSight { #expect(edit.isOn(try #require(preset.preset)) && !edit.canChange(preset)) }
        #expect(edit.looks.count == Preset.all.count + 2, "each has its small picture")

        try await open(pair)
        try await open()
        edit.reset()
        edit.change { ($0.exposure, $0.sharpness, $0.ratio) = (-40, 10, .square) }
        edit.apply(try #require(try own("Warm, but not brighter").preset))
        try await settle()
        #expect((edit.values.exposure, edit.values.temperature, edit.values.contrast) == (-40, 30, 20))
        #expect(edit.values.sharpness == 10 && edit.values.ratio == .square && edit.values.angle == 0 && edit.values.masks.isEmpty)
        #expect(!edit.isOn(try #require(try own("Warm").preset)))
        edit.undo()
        try await settle()
        #expect(edit.values.temperature == 0 && edit.values.sharpness == 10)
        // Its small picture has the exposure of the photo, and a new one when that changes.
        let look = try #require(try own("Warm, but not brighter").preset).id
        #expect(edit.looks[look]?.set.exposure == -40)
        edit.change { $0.exposure = 10 }
        try await settle()
        #expect(edit.looks[look]?.set.exposure == 10)
        // Without the exposure nothing would be left, and it would only take light and color away.
        edit.reset()
        edit.change { $0.exposure = 50 }
        let (warm, darker) = (try own("Warm"), try own("Warm, but not brighter"))
        #expect(edit.canChange(warm) && !edit.canChange(darker))
        #expect(!edit.savePreset("Nothing", withExposure: false, withBalance: true))
    }

    /// Closing the page ends a small picture that is being made. It is made again the next time.
    @Test func aSmallPictureThatWasInterruptedComesLater() async throws {
        await edit.open(photo)
        for _ in 0..<2_000 where edit.looks.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        edit.close()
        try await settle()
        try await open()
        #expect(edit.looks.count == Preset.all.count)
    }

    /// It may be one preset that the engine cannot draw. The photo stays, and the others are made.
    @Test func aPresetThatStopsTheHelperTakesNothingElseAway() async throws {
        await edit.open(photo)
        let darkroom = try #require(edit.darkroom)
        for _ in 0..<5_000 where edit.after?.isExact != true { try await Task.sleep(for: .milliseconds(1)) }
        for _ in 0..<2 {
            let starts = await darkroom.starts
            while await !darkroom.isAsked { try await Task.sleep(for: .milliseconds(1)) }
            await darkroom.stopHelper()
            for _ in 0..<5_000 where await darkroom.starts == starts { try await Task.sleep(for: .milliseconds(1)) }
        }
        try await settle()
        #expect(edit.state == .ready && edit.looks.count == Preset.all.count - 1)
        edit.change { $0.contrast = 30 }
        try await settle()
        #expect(edit.after?.set.contrast == 30 && edit.looks.count == Preset.all.count - 1)
        await library.look(at: 0..<library.total)
        let others = (0..<library.total).compactMap { library.item(at: $0) }.filter { $0.capture != photo && $0.name.hasSuffix(".JPG") && !$0.hasRaw }
        try await open(try #require(others.first).capture)
        #expect(edit.looks.count == Preset.all.count, "another photo tries it again")
    }

    @Test func aPresetIsChangedAndEachStepCanBeTakenBack() async throws {
        try await open()
        edit.change { $0.contrast = 20 }
        try await save("Mist")
        edit.change { $0.contrast = -30 }
        try await settle()
        let old = try own("Mist")
        #expect(edit.canChange(old) && !old.hasEarlier)
        edit.change(old)
        try await settle()
        #expect(try own("Mist").preset?.set.contrast == -30 && edit.looks[try #require(try own("Mist").preset).id] != nil)
        #expect(edit.values.contrast == -30)
        edit.changeName(of: old, to: "Fog")
        try await settle()
        edit.change { $0.contrast = 50 }
        try await settle()
        edit.change(try own("Fog"))
        try await settle()
        // One after the other, and the name stays.
        edit.restoreEarlier(try own("Fog"))
        try await settle()
        #expect(try own("Fog").preset?.set.contrast == -30)
        #expect(try own("Fog").hasEarlier)
        edit.restoreEarlier(try own("Fog"))
        try await settle()
        #expect(try own("Fog").preset?.set.contrast == 20)
        #expect(try own("Fog").hasEarlier == false)

        edit.putAway(try own("Fog"))
        try await settle()
        #expect(edit.presetsInSight.isEmpty && edit.presetsPutAway.map(\.name) == ["Fog"])
        try await save("Fog")
        edit.bringBack(try #require(edit.presetsPutAway.first))
        try await settle()
        #expect(edit.presetsInSight.map(\.name) == ["Fog 2", "Fog"])
        #expect(edit.obstacle(toPreset: "fog") != nil && edit.obstacle(toPreset: "golden HOUR") != nil && edit.obstacle(toPreset: "Haze") == nil)
        #expect(edit.obstacle(toPreset: "FOG", of: try own("Fog").id) == nil && edit.obstacle(toPreset: " ") == "")
        edit.reset()
        #expect(!edit.canChange(try own("Fog")), "nobody empties a preset with a photo as shot")
    }

    @Test func aPresetOfANewerFoliumIsOnlyNamed() async throws {
        let values = OwnPresetValues(format: 99, adjustments: "{}", withExposure: true, withBalance: true)
        _ = try folium.saveOwnPreset(name: "Tomorrow", values: values)
        try await open()
        edit.change { $0.contrast = 20 }
        try await settle()
        let own = try own("Tomorrow")
        #expect(own.preset == nil && !edit.canChange(own) && edit.looks.count == Preset.all.count && !edit.isBusy)
        edit.changeName(of: own, to: "Later")
        try await settle()
        #expect(edit.ownPresets.map(\.values) == [values] && edit.ownPresets[0].name == "Later")
    }
}
