import FoliumBindings
import Foundation

/// Presets of one's own (ADR 037).
extension EditModel {
    /// Those on the list, the oldest first.
    public var presetsInSight: [OwnPreset] { ownPresets.filter { !$0.isAway } }
    public var presetsPutAway: [OwnPreset] { ownPresets.filter(\.isAway) }

    /// Whether there is anything to keep: light and colour that are not as shot.
    public var canSavePreset: Bool { isReady && !values.isLook(of: Preset.all[0]) }
    /// Whether a preset can get the light and the colour of the photo.
    public func canChange(_ own: OwnPreset) -> Bool { canSavePreset && own.preset.map { !isOn($0) } == true }

    /// Whether the photo has exactly the light and the colour of a preset. Two presets may be the same.
    public func isOn(_ preset: Preset) -> Bool { isReady && values.isLook(of: preset) }

    /// Why a preset cannot have this name, or nil if it can.
    public func obstacle(toPreset name: String, of own: Int64? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.isEmpty { return "" }
        if name.count > 80 { return "A name has up to 80 characters." }
        let isTaken = Preset.all.contains { $0.name.lowercased() == name } || presetsInSight.contains { $0.id != own && $0.name.lowercased() == name }
        return isTaken ? "Another preset has this name." : nil
    }

    /// Keeps the light and the colour of the photo under a name.
    public func savePreset(_ name: String, withExposure: Bool, withBalance: Bool) {
        guard canSavePreset else { return }
        endNudge()
        let new = presetValues(withExposure, withBalance)
        changePresets("\(name.trimmingCharacters(in: .whitespacesAndNewlines)) is saved. It is on the left for every photo.") { _ = try $0.saveOwnPreset(name: name, values: new) }
    }

    /// Gives a preset the light and the colour of the photo. What it left alone it leaves alone from now on, too.
    public func change(_ own: OwnPreset) {
        guard canChange(own) else { return }
        endNudge()
        let new = presetValues(own.values.withExposure, own.values.withBalance)
        changePresets("\(own.name) has the light and color of this photo now. No other photo changes.",
                      Change(title: "Undo Change of Preset", photo: photo) { try $0.restoreOwnPreset(id: own.id) }) {
            try $0.changeOwnPreset(id: own.id, values: new)
        }
    }

    public func restoreEarlier(_ own: OwnPreset) {
        changePresets("\(own.name) has its earlier light and color again.", Change(title: "Undo Change of Preset", photo: photo) { try $0.restoreOwnPreset(id: own.id) }) {
            try $0.restoreOwnPreset(id: own.id)
        }
    }

    public func changeName(of own: OwnPreset, to name: String) {
        changePresets(nil) { try $0.nameOwnPreset(id: own.id, name: name) }
    }

    public func putAway(_ own: OwnPreset) {
        changePresets("\(own.name) is put away. No photo changes.", Change(title: "Undo Put Away", photo: photo) { try $0.bringOwnPresetBack(id: own.id) }) {
            try $0.putOwnPresetAway(id: own.id)
        }
    }

    public func bringBack(_ own: OwnPreset) { changePresets(nil) { try $0.bringOwnPresetBack(id: own.id) } }

    /// A preset that nobody has made, for the window checks.
    public func pretendPreset(_ name: String, contrast: Int) {
        var set = Adjustments()
        set.contrast = contrast
        let new = OwnPresetValues(format: set.format, adjustments: set.text, withExposure: true, withBalance: true)
        changePresets(nil) { _ = try $0.saveOwnPreset(name: name, values: new) }
    }

    /// Only what a preset does, so that an older Folium can read as many as possible. What it leaves alone is 0.
    private func presetValues(_ withExposure: Bool, _ withBalance: Bool) -> OwnPresetValues {
        var set = values.unframed
        (set.sharpness, set.noise, set.masks) = (0, 0, [])
        if !withExposure { set.exposure = 0 }
        if !withBalance { (set.temperature, set.tint) = (0, 0) }
        return OwnPresetValues(format: set.format, adjustments: set.text, withExposure: withExposure, withBalance: withBalance)
    }
}

extension OwnPreset: Identifiable {
    /// What it does, or nil if a newer Folium has made it.
    public var preset: Preset? {
        guard let set = Adjustments(format: values.format, text: values.adjustments) else { return nil }
        return Preset(own: state, name, set, setsExposure: values.withExposure, setsBalance: values.withBalance)
    }

    /// What it leaves as the photo has it.
    public var leaves: String? {
        switch (values.withExposure, values.withBalance) {
        case (true, true): nil
        case (false, true): "Leaves the exposure as it is"
        case (true, false): "Leaves temperature and tint as they are"
        case (false, false): "Leaves exposure, temperature and tint as they are"
        }
    }
}
