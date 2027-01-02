import FoliumBindings

extension EditModel {
    /// Why a photo is not on the page, and what helps.
    public struct Trouble: Equatable, Sendable {
        public let title: String
        public let text: String
        public var canTryAgain = false
    }

    /// Nil while a photo is open or on its way.
    public var trouble: Trouble? {
        let name = file?.name ?? "This file"
        switch state {
        case .opening, .ready: return nil
        case .closed: return Trouble(title: "No photo selected", text: "Choose one below.")
        case .video: return Trouble(title: "A video cannot be edited", text: "Choose a photo below.")
        case .away:
            return Home(folium).away(name)
        case .nowhere:
            return Home(folium).nowhere(name)
        case .changed:
            return Home(folium).changed(name)
        case .unreadable:
            return Trouble(title: "\(name) cannot be developed", text: "Its type or its camera is not known yet, or the file is damaged\(Home(folium).isFolder ? " or only in a cloud" : ""). Nothing was changed.")
        case .failed:
            return Trouble(title: "This photo could not be opened", text: "The catalog has not answered. Nothing was changed.", canTryAgain: true)
        case .newer:
            return Trouble(title: "A newer Folium has edited this photo", text: "This one does not understand what was set, and leaves it as it is.")
        case .stopped:
            return Trouble(title: "Developing has stopped", text: "It stopped twice with \(name). What you set is kept until you quit Folium.", canTryAgain: true)
        case .missing:
            return Trouble(title: "This build cannot edit", text: "The program that develops photos is not part of it.")
        }
    }

    /// What the page says above a smaller copy.
    public var smallNote: String? {
        guard isSmall else { return nil }
        return Home(folium).smaller(isHere: originalIsHere)
    }

    /// Another file of the photo, if this one cannot be opened.
    public var otherFile: EditablePhoto? {
        guard [.changed, .unreadable, .away, .nowhere].contains(state) else { return nil }
        let others = files.filter { $0.asset != file?.asset }
        return others.first { $0.at == .here } ?? others.first { $0.at == .driveAway && smalls.contains($0.asset) }
    }

    /// What the stage shows at this moment. In a split it is the side with the changes.
    public var onStage: Shown? { stage == .before ? before : after }

    /// Both sides of a split. After another crop the old *Before* has another shape, and is not shown.
    public var halves: (before: Shown, after: Shown)? {
        guard stage == .split, let before, let after, !after.isWhole,
              Adjustments().framed(as: before.set) == Adjustments().framed(as: after.set) else { return nil }
        return (before, after)
    }
}
