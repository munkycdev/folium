import FoliumBindings

extension SharedAlbumInfo {
    /// Where it stands, in a word or two.
    public var standing: String {
        switch state {
        case .waiting where refused != nil: "Not published"
        case .waiting: "On its way"
        case .live: "Live"
        case .closing: "Closing"
        case .closed: "Closed"
        case .stopped: "Never published"
        case .stopping: "Stopping"
        case .needsApproval: "Needs a new yes"
        case .unknown: "Unknown"
        }
    }

    public enum Light: Sendable { case on, between, off }
    /// The colour of the dot beside it.
    public var light: Light {
        switch state {
        case .live: .on
        case .closed, .stopped: .off
        default: .between
        }
    }

    /// Whether anybody can see it, for the line below its title.
    public var access: String {
        switch state {
        case .waiting: "Nobody sees it yet"
        case .live: codes.contains { $0.state == .good || $0.state == .takingBack } ? "View only" : "Nobody has a code"
        case .closing: "Guests can still get in"
        case .stopping, .unknown: "Guests may see it"
        case .needsApproval: "Waits for your yes"
        case .closed, .stopped: "Access off"
        }
    }

    /// The title, also if it was erased.
    public var name: String { isErased ? "Title erased" : title }

    /// What has to be known about it and does not go without saying.
    public func remark(_ trouble: SendingTrouble?) -> String? {
        if let refused {
            let what = switch state {
            case .waiting: "The site did not take this album"
            case .closing, .stopping: "The site did not take it, and guests can still get in"
            default: "The site did not take the last change"
            }
            return "\(what): \(refused)"
        }
        switch state {
        case .waiting:
            if trouble != nil { return nil }
            return sends > 0 && toSend > 0 ? "Sending pictures: \((sends - toSend).formatted()) of \(sends.formatted()). Guests see the album once all are there. Keep Folium open until then."
                : "It goes online in a moment. Keep Folium open until then."
        case .closing: return "Guests can still get in until the site has confirmed it. Keep Folium open for that."
        case .stopping: return "Folium asks the site whether that was in time. Keep Folium open for that."
        case .needsApproval: return "The shared albums were restored from a copy, so this one waits for your yes. Publish it again, or leave it."
        case .unknown: return "The site says something about this album that this version of Folium does not know. Guests may see it. You can close it."
        case .live, .closed, .stopped: return nil
        }
    }

    /// What the album is for guests now. The title is short.
    public var viewing: (title: String, text: String) {
        switch state {
        case .waiting: ("View only", "Nobody can open it yet. Then no account is required, and anyone with the code can view this album.")
        case .live where !codes.contains { [.good, .takingBack, .unknown].contains($0.state) }:
            ("View only", needsCode ? "The album is online, and nobody can open it without a code."
                : "The album is online. Nobody can open it before its code works.")
        case .live: ("View only", "No account required. Anyone with the code can view this album.")
        case .closing, .stopping, .unknown: ("View only", "No account required. Whoever has the code may still view this album.")
        case .needsApproval: ("Waits for your yes", "The list was restored from a copy. Until Folium has asked the site, guests may still see this album.")
        case .closed: ("Access is off", "Nobody can open this album. It stays here and in the private store of the site, and so do its pictures.")
        case .stopped: ("Access is off", "Nobody has seen this album. It stays here, and so do its pictures. Those that were sent already stay in the private store of the site.")
        }
    }

    /// The code that guests should get, or the last one there was.
    public var mainCode: AlbumCode? { codes.first { $0.state == .good || $0.state == .waiting } ?? codes.first }
    /// Others that still open the album.
    public var otherCodes: [AlbumCode] {
        codes.filter { $0.id != mainCode?.id && [.good, .waiting, .takingBack, .unknown].contains($0.state) }
    }
    /// Whether another code would be of use.
    public var needsCode: Bool {
        (state == .live || state == .waiting) && !codes.contains { $0.state == .good || $0.state == .waiting || $0.state == .unknown }
    }

    public var guestAlbum: GuestAlbum {
        GuestAlbum(title: isErased ? "" : title, introduction: introduction, cover: Int(cover), photos: photos)
    }
}

extension AlbumCode {
    public var standing: String {
        switch state {
        case .waiting: "On its way. It does not work yet"
        case .good: "Opens the album"
        case .takingBack: "Still works until the site confirms"
        case .takenBack: "Revoked"
        case .neverSent: "Never worked"
        case .unknown: "May open the album"
        }
    }

    public var canBeRevoked: Bool { state != .takenBack && state != .takingBack && state != .neverSent }
}

extension SendingTrouble {
    public var sentence: String {
        switch self {
        case .noAnswer: "The site does not answer. Folium goes on by itself once it does."
        case .siteFails: "The site has a problem. Folium tries again by itself."
        case .notAllowed(let why): "The site does not let this Mac publish: \(why). Until it does, nothing changes for guests, not even what you take back."
        case .siteForgot: "The site knows less than it did, so Folium sends nothing. Somebody has to look at the site first."
        }
    }
}
