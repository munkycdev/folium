import FoliumBindings
import FoliumKit
import Foundation
import Synchronization
import SwiftUI

extension TaggingModel {
    /// The one for this start of the app. A first look only shows somebody's photos, and no more was asked for it.
    static func forThisStart(_ library: LibraryModel, isFirstLook: Bool) -> TaggingModel {
        let isChecked = Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested
        if isFirstLook || isChecked {
            // It is off until a check turns it on, and the state of the Mac under the check says nothing.
            return TaggingModel(library: library, tagger: PretendTagger.shared, settings: Snapshot.settings, isOnAtFirst: false,
                                isAllowed: !isFirstLook) { PretendTagger.shared.mac }
        }
        return TaggingModel(library: library, tagger: BuiltInTagger(), settings: Snapshot.settings) { .now }
    }
}

extension MacState {
    static var now: MacState {
        let now = ProcessInfo.processInfo
        return MacState(isPluggedIn: Plug.isIn, savesPower: now.isLowPowerModeEnabled, isHot: [.serious, .critical].contains(now.thermalState))
    }

    /// Whether it has time for work that nobody waits for.
    var hasTime: Bool { isPluggedIn && !savesPower && !isHot }
}

/// Plays the model for the checks, because GitHub's Macs have none. Every photo shows the sea, and every third a dog.
final class PretendTagger: Tagger {
    static let shared = PretendTagger()
    private struct Play { var mac = MacState(), obstacle: TaggingObstacle?, looks = 0, isSlow = false }
    private let play = Mutex(Play())

    let name = "stand-in"
    var mac: MacState { play.withLock(\.mac) }
    func obstacle() -> TaggingObstacle? { play.withLock(\.obstacle) }

    func look(at jpeg: Data) async -> (sight: Sight, side: Int) {
        let (number, isSlow) = play.withLock {
            $0.looks += 1
            return ($0.looks, $0.isSlow)
        }
        if isSlow { try? await Task.sleep(for: .seconds(2)) }
        return (.words(number % 3 == 1 ? ["dog", "sea", "blue", "palm trees"] : ["sea", "palm trees"]), 480)
    }

    /// What a check wants of the Mac.
    func become(_ state: String) {
        play.withLock {
            ($0.mac, $0.obstacle, $0.isSlow) = (MacState(), nil, false)
            switch state {
            case "unplugged": $0.mac.isPluggedIn = false
            case "switched-off": $0.obstacle = .switchedOff
            case "slow": $0.isSlow = true
            default: break
            }
        }
    }
}

/// What the model suggests for the selected photos, below their keywords. Nothing at all without a suggestion, so that
/// what stands below does not move.
struct SuggestedTags: View {
    let models: Models

    private var library: LibraryModel { models.library }

    var body: some View {
        let (tags, count) = (models.tagging.shown, library.selected.count)
        if !tags.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Suggested").font(.ui(12)).foregroundStyle(Palette.quiet).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if tags.count > 1 {
                        Button { Task { await library.keepSuggestedTags(tags.map(\.tag)) } } label: {
                            Text("Keep all").font(.ui(12, .medium)).foregroundStyle(Palette.soft).frame(height: 20).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("Make keywords of all of them")
                        .part("keep-all-tags")
                    }
                }
                .padding(.top, 4)
                Flow {
                    ForEach(tags, id: \.tag) { SuggestedTag(library: library, tag: $0.tag, photos: Int($0.photos), selected: count) }
                }
            }
        }
    }
}

/// Keeps what is suggested for the selected photos up to date.
private struct ReadsSuggestions: ViewModifier {
    let models: Models

    /// A look at a picture changes what one photo has. For many photos the next word to the window is soon enough.
    private var reason: String {
        let (library, tagging) = (models.library, models.tagging)
        let looks = library.selected.count == 1 ? tagging.looks : 0
        return "\(library.selected.hashValue) \(library.revision ?? 0) \(looks) \(tagging.isOn)"
    }

    func body(content: Content) -> some View {
        content.task(id: reason) { await models.tagging.readSuggestions() }
    }
}

extension View {
    /// For the block that has `SuggestedTags`, which is not there before something is suggested.
    func readsSuggestions(_ models: Models) -> some View { modifier(ReadsSuggestions(models: models)) }
}

/// One suggestion, with what can be done with it.
private struct SuggestedTag: View {
    let library: LibraryModel
    let tag: String
    let photos: Int
    let selected: Int

    private var spoken: String {
        selected > 1 ? "Suggested: \(tag), for \(photos) of \(selected) photos" : "Suggested: \(tag)"
    }

    var body: some View {
        Button(action: keep) { SuggestedChip(word: tag, count: selected > 1 ? photos : nil) }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Keep “\(tag)”", action: keep)
                Button("Not This One", action: refuse)
                Divider()
                Button("Find “\(tag)”") { Task { await library.find(tag) } }
            }
            .help("Click to make it a keyword. Right-click for more.")
            .accessibilityLabel(spoken)
            .accessibilityHint("Makes it a keyword")
            .accessibilityAction(named: "Not This One", refuse)
            .part("suggested-" + tag)
    }

    private func keep() { Task { await library.keepSuggestedTags([tag]) } }
    private func refuse() { Task { await library.refuseSuggestedTag(tag) } }
}

/// Like a keyword, but nobody has said yes to it.
private struct SuggestedChip: View {
    let word: String
    let count: Int?

    var body: some View {
        HStack(spacing: 5) {
            Text(word).lineLimit(1)
            if let count { Text(count.formatted()).foregroundStyle(Palette.quiet).monospacedDigit() }
        }
        .font(.ui(12))
        .foregroundStyle(Palette.soft)
        .padding(.horizontal, 8)
        .frame(height: 24.8)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])) }
        .contentShape(.rect)
    }
}

/// Turns suggestions on and off, and says how far they are.
struct SuggestedTagsDialog: View {
    let tagging: TaggingModel
    let close: () -> Void

    var body: some View {
        DialogHead(eyebrow: "Private library", title: "Suggested tags", close: close)
        Words("The AI built into macOS looks at the small pictures of your photos, and Folium suggests what it saw as tags. A search finds them too. They become keywords only when you keep them.")
            .padding(.top, 11)
        Words("All of this happens on this Mac. No photo, picture or tag leaves it.").padding(.top, 8)
        Toggle(isOn: Binding { tagging.isOn } set: { turn(on: $0) }) {
            // macOS takes clicks on the switch alone.
            Text("Suggest tags").font(.ui(14, .medium)).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect).onTapGesture { turn(on: !tagging.isOn) }
        }
        .toggleStyle(.switch)
        .tint(Palette.sage)
        .part("suggest-switch")
        .padding(.top, 20)
        if tagging.isOn {
            VStack(alignment: .leading, spacing: 9) {
                Text(said.title).font(.ui(14, .bold)).part("suggest-state")
                if let progress = tagging.progress, progress.seen + progress.waiting > 0 {
                    ProgressView(value: Double(progress.seen), total: Double(progress.seen + progress.waiting)).tint(Palette.sage)
                    Text("\(progress.seen.formatted()) of \(counted(Int(progress.seen + progress.waiting), "photo")) looked at")
                        .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                        .part("suggest-progress")
                }
                if let more = said.more {
                    Text(more).font(.ui(12)).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .padding(.top, 15)
        }
        Finish(title: "Done", sign: .check, action: close).padding(.top, 36)
    }

    private func turn(on: Bool) { Task { await tagging.turn(on: on) } }

    private var left: Int { Int(tagging.progress?.waiting ?? 0) }

    /// What Folium does now, and what it waits for.
    private var said: (title: String, more: String?) {
        switch tagging.state {
        case .off, .looking: ("Looking at your photos", "One at a time, the latest first, while Folium is open and the Mac is awake and plugged in.")
        case .finished where left > 0:
            ("All but \(counted(left, "photo")) looked at", "The AI gave no answer for the rest. Folium tries again later.")
        case .finished: ("All photos looked at", "New photos follow by themselves.")
        case .unplugged: ("Waits until the Mac is plugged in", nil)
        case .savingPower: ("Waits while Low Power Mode is on", nil)
        case .hot: ("Waits until the Mac has cooled down", nil)
        case .troubled: ("The AI of macOS gives no answer now", "Folium tries again by itself.")
        case .cannot(.oldSystem): ("Needs macOS 27", "The AI of older versions cannot look at pictures. If this Mac has macOS 27, Folium was built with an older Xcode.")
        case .cannot(.unsuitableMac): ("This Mac has no built-in AI", "Apple Intelligence needs a Mac with Apple silicon.")
        case .cannot(.switchedOff): ("Apple Intelligence is switched off", "Turn it on in System Settings. Folium goes on by itself then.")
        case .cannot(.notReady): ("macOS is still getting its AI ready", "This can take a while after an update. Folium goes on by itself then.")
        case .cannot(.unknown): ("macOS does not offer its AI now", "Folium asks again by itself.")
        }
    }
}

/// Says in the dialog for a Smart Album which photos it would not have, and keeps the tags by which it would.
struct OnlySuggestedNote: View {
    let library: LibraryModel
    /// After the tags are kept, or a click that could not.
    let kept: () -> Void
    @State private var found: FoundBySuggestion?

    private var photos: Int { Int(found?.photos ?? 0) }
    /// All of them by name, because one click makes all of them keywords.
    private var tags: [String] { found?.tags ?? [] }
    private var names: String { tags.map { "“\($0)”" }.formatted(.list(type: .and)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if photos > 0, !tags.isEmpty {
                Text("\(counted(photos, "of these has", "of these have")) the word only as a suggested tag. A Smart Album goes by keywords, so \(photos == 1 ? "it stays" : "they stay") out until you keep \(names).")
                    .font(.ui(12)).foregroundStyle(Palette.copper).fixedSize(horizontal: false, vertical: true)
                    .part("only-suggested")
                Button(tags.count == 1 ? "Keep the tag first" : "Keep these \(tags.count) tags first") {
                    Task {
                        await library.keepFoundTags()
                        kept()
                    }
                }
                    .buttonStyle(.folium)
                    .part("keep-found-tags")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, photos > 0 ? 12 : 0)
        .task(id: "\(library.revision ?? 0)") { found = await library.onlySuggested() }
    }
}
