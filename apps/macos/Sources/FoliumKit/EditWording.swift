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
            return Trouble(title: "Connect the archive drive", text: "\(name) is on it, and developing needs the whole file. It opens by itself then.")
        case .nowhere:
            return Trouble(title: "\(name) is not on the archive drive", text: "Folium edits files that it has archived. It opens by itself once it is there.")
        case .changed:
            return Trouble(title: "\(name) is not the file that Folium knows", text: "Another program may have changed it since it was archived. Folium has not touched it.")
        case .unreadable:
            return Trouble(title: "\(name) cannot be developed", text: "Its type or its camera is not known yet, or the file is damaged. Nothing was changed.")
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

    /// Another file of the photo, if this one cannot be opened.
    public var otherFile: EditablePhoto? {
        guard [.changed, .unreadable, .away, .nowhere].contains(state) else { return nil }
        return files.first { $0.asset != file?.asset && $0.at == .here }
    }

    /// What the stage shows at this moment. In a split it is the side with the changes.
    public var onStage: Shown? { stage == .before ? before : after }

    /// Both sides of a split. After another crop the old *Before* has another shape, and is not shown.
    public var halves: (before: Shown, after: Shown)? {
        guard stage == .split, let before, let after, before.set.ratio == after.set.ratio else { return nil }
        return (before, after)
    }
}
