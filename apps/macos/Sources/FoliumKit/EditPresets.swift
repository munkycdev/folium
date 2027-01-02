import FoliumBindings
import Foundation

/// A preset that has just come onto the list. The same one can come again.
public struct NewestPreset: Equatable, Sendable {
    public let id: Int64
    private let time = UUID()
    init(id: Int64) { self.id = id }
}

/// Presets of one's own (ADR 037).
extension EditModel {
    /// Those on the list, the oldest first.
    public var presetsInSight: [OwnPreset] { ownPresets.filter { !$0.isAway } }
    public var presetsPutAway: [OwnPreset] { ownPresets.filter(\.isAway) }

    /// Whether there is anything to keep: light and color that are not as shot.
    public var canSavePreset: Bool { keepsAnything() }

    /// Whether anything is left to keep without what a preset leaves alone. One that does nothing would
    /// take away the light and the color of the next photo.
    public func keepsAnything(withExposure: Bool = true, withBalance: Bool = true) -> Bool {
        isReady && !kept(withExposure, withBalance).isPlain
    }

    /// Whether a preset can get the light and the color of the photo.
    public func canChange(_ own: OwnPreset) -> Bool {
        keepsAnything(withExposure: own.values.withExposure, withBalance: own.values.withBalance) && own.preset.map { !isOn($0) } == true
    }

    /// Whether the photo has exactly the light and the colour of a preset. Two presets may be the same.
    public func isOn(_ preset: Preset) -> Bool { isReady && values.isLook(of: preset) }

    /// Why a preset cannot have this name, or nil if it can.
    public func obstacle(toPreset name: String, of own: Int64? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.isEmpty { return "" }
        if name.unicodeScalars.count > 80 { return "A name has up to 80 characters." }
        let isTaken = Preset.all.contains { $0.name.lowercased() == name } || presetsInSight.contains { $0.id != own && $0.name.lowercased() == name }
        return isTaken ? "Another preset has this name." : nil
    }

    /// Keeps the light and the color of the photo under a name. Returns whether it could be tried.
    public func savePreset(_ name: String, withExposure: Bool, withBalance: Bool) -> Bool {
        guard keepsAnything(withExposure: withExposure, withBalance: withBalance) else { return false }
        endNudge()
        let new = presetValues(withExposure, withBalance)
        let words = "\(name.trimmingCharacters(in: .whitespacesAndNewlines)) is saved. You find it on the left with every photo."
        changePresets { try $0.saveOwnPreset(name: name, values: new) } then: { [self] id in
            newestPreset = NewestPreset(id: id)
            say(words)
        }
        return true
    }

    /// Gives a preset the light and the color of the photo. What it left alone it leaves alone from now on, too.
    public func change(_ own: OwnPreset) {
        guard canChange(own) else { return }
        endNudge()
        let new = presetValues(own.values.withExposure, own.values.withBalance)
        changePresets { try $0.changeOwnPreset(id: own.id, values: new) } then: { [self] before in
            say("\(own.name) is updated\(own.leaves.map { ". It still " + $0.lowercasedFirst } ?? ""). Photos that already have it stay as they are.", back(own, before))
        }
    }

    /// One step back. It can be done again until the first settings are there.
    public func restoreEarlier(_ own: OwnPreset) {
        changePresets { try $0.restoreOwnPreset(id: own.id) } then: { [self] before in
            say("\(own.name) has its previous settings again.", back(own, before))
        }
    }

    /// It names no photo, because taking it back should not lead to another one.
    private func back(_ own: OwnPreset, _ state: Int64) -> Change {
        Change(title: "Undo Change of Preset") { try $0.returnOwnPreset(id: own.id, state: state) }
    }

    public func changeName(of own: OwnPreset, to name: String) { changePresets { try $0.nameOwnPreset(id: own.id, name: name) } }

    public func putAway(_ own: OwnPreset) {
        changePresets { try $0.putOwnPresetAway(id: own.id) } then: { [self] _ in
            say("\(own.name) is put away. No photo changes.", Change(title: "Undo Put Away") { _ = try $0.bringOwnPresetBack(id: own.id) })
        }
    }

    public func bringBack(_ own: OwnPreset) {
        changePresets { try $0.bringOwnPresetBack(id: own.id) } then: { [self] name in
            newestPreset = NewestPreset(id: own.id)
            say(name == own.name ? "\(name) is back." : "\(own.name) is back as \(name), because another preset has its name now.")
        }
    }

    /// A preset that nobody has made, for the window checks.
    public func pretendPreset(_ name: String, contrast: Int) {
        var set = Adjustments()
        set.contrast = contrast
        let new = OwnPresetValues(format: set.format, adjustments: set.text, withExposure: true, withBalance: true)
        changePresets { try $0.saveOwnPreset(name: name, values: new) }
    }

    /// Only what a preset does, so that an older Folium can read as many as possible. What it leaves alone is 0.
    private func presetValues(_ withExposure: Bool, _ withBalance: Bool) -> OwnPresetValues {
        let set = kept(withExposure, withBalance)
        return OwnPresetValues(format: set.format, adjustments: set.text, withExposure: withExposure, withBalance: withBalance)
    }

    private func kept(_ withExposure: Bool, _ withBalance: Bool) -> Adjustments {
        var set = values.unframed
        (set.sharpness, set.noise, set.masks) = (0, 0, [])
        if !withExposure { set.exposure = 0 }
        if !withBalance { (set.temperature, set.tint) = (0, 0) }
        return set
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension OwnPreset: Identifiable {
    /// What it does, or nil if a newer Folium has made it.
    public var preset: Preset? {
        guard let set = Adjustments(format: values.format, text: values.adjustments) else { return nil }
        return Preset(own: "\(id) \(values)", name, set, setsExposure: values.withExposure, setsBalance: values.withBalance)
    }

    /// What it leaves as the photo has it.
    public var leaves: String? {
        switch (values.withExposure, values.withBalance) {
        case (true, true): nil
        case (false, true): "Leaves exposure alone"
        case (true, false): "Leaves temperature and tint alone"
        case (false, false): "Leaves exposure, temperature, tint alone"
        }
    }
}
