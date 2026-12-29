import AVFoundation
import FoliumKit
import SwiftUI

/// Plays the video that Quick Look shows, or the motion of a Live Photo. It reads the file in parts through the
/// engine, so a video is never copied, and nothing plays before somebody asks for it.
@MainActor @Observable
final class MoviePlayer {
    enum State: String {
        /// The photo has no video.
        case nothing
        /// Its still is shown.
        case ready
        case opening, playing, paused
    }

    private(set) var state = State.nothing
    /// Whether it is only the motion of a photo.
    private(set) var isLive = false
    /// Why it does not play.
    private(set) var remark: String?
    // One by one, because Swift does not observe two that are declared together.
    private(set) var seconds = 0.0
    private(set) var length = 0.0
    private(set) var capture: Int64?
    /// Until Folium is quit.
    var isSilent = false { didSet { player.isMuted = isSilent || Parts.areWatched } }

    @ObservationIgnored let player = AVPlayer()
    private let library: LibraryModel
    /// The loader of AVFoundation does not hold on to it.
    @ObservationIgnored private var source: MovieSource?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var seeks = 0

    init(library: LibraryModel) {
        self.library = library
        player.actionAtItemEnd = .pause
        // It stays on this Mac, and goes to no television.
        player.allowsExternalPlayback = false
        // Nobody wants to hear the checks.
        player.isMuted = Parts.areWatched
    }

    /// Whether there is a line to drag. A Live Photo plays once and has none.
    var hasBar: Bool { !isLive && (state == .playing || state == .paused) }

    /// Another photo is shown, or none, or something about this one has changed.
    func show(_ capture: Int64?) async {
        if capture != self.capture {
            stop()
            (self.capture, state) = (capture, .nothing)
        }
        // What plays goes on. A mark changes nothing about it.
        guard let capture, state == .nothing || state == .ready else { return }
        let found = await Self.ask(library.folium, capture)
        guard capture == self.capture, state == .nothing || state == .ready else { return }
        (isLive, state) = (found?.isLive == true, found == nil ? .nothing : .ready)
    }

    /// Away from the main thread, because something else can hold the catalog.
    @concurrent private nonisolated static func ask(_ folium: Folium, _ capture: Int64) async -> Playable? {
        (try? folium.playable(capture: capture)) ?? nil
    }

    /// Plays or pauses. A Live Photo goes back to its picture instead.
    func toggle() async {
        switch state {
        case .nothing, .opening: return
        case .ready: await open()
        case .playing where isLive: stop()
        case .playing: (state, _) = (.paused, player.pause())
        case .paused: (state, _) = (.playing, player.play())
        }
    }

    /// Back to the still.
    func stop() {
        watch?.cancel()
        player.replaceCurrentItem(with: nil)
        (watch, source, remark, seconds, length, seeks) = (nil, nil, nil, 0, 0, 0)
        if state != .nothing { state = .ready }
    }

    /// Goes to a place, from 0 to 1.
    func seek(to share: Double) {
        guard hasBar else { return }
        seconds = min(max(share, 0), 1) * length
        seeks += 1
        let source = source
        let near = CMTime(value: 1, timescale: 20)
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: near, toleranceAfter: near) { [weak self] _ in
            Task { @MainActor in
                // It can answer when another video is there already.
                if let self, self.source === source { self.seeks -= 1 }
            }
        }
    }

    /// From the beginning, or from where another copy of it broke off.
    private func open(at start: Double = 0, unlike before: Movie? = nil) async {
        guard let capture else { return }
        (state, remark) = (.opening, nil)
        let found = await Self.ask(library.folium, capture)
        guard capture == self.capture, state == .opening else { return }
        let what = isLive ? "the motion of this Live Photo" : "this video"
        func fail(_ reason: String) {
            stop()
            remark = reason
        }
        let drive = library.archive?.name ?? "the archive"
        guard let found, case .here(let movie) = found.place else {
            return fail(found?.place == .noDrive ? "Connect \(drive) to play \(what)." : "Folium can reach no copy of \(what) now.")
        }
        guard movie != before else { return fail("The video could not be read to its end.") }
        let content = MovieContent(folium: library.folium, movie: movie)
        guard let (asset, source) = MovieSource.asset(movie, content) else { return fail("macOS cannot play this type of video.") }
        self.source = source
        let known = try? await asset.load(.isPlayable, .duration)
        // Meanwhile another photo can have come, or this one again.
        guard self.source === source else { return }
        guard let (isPlayable, duration) = known, isPlayable else {
            return fail(content.hasFailed ? "The video could not be read." : "macOS cannot play this type of video.")
        }
        let item = AVPlayerItem(asset: asset)
        // The drive is near, so little has to be held.
        item.preferredForwardBufferDuration = 5
        player.replaceCurrentItem(with: item)
        length = duration.seconds.isFinite ? duration.seconds : 0
        if start > 0 { await player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        guard self.source === source else { return }
        player.play()
        state = .playing
        watch = Task { [weak self] in
            while !Task.isCancelled, self?.follow(item, content, movie) == true { try? await Task.sleep(for: .milliseconds(100)) }
        }
    }

    /// Takes over how far it is. False once it is over.
    private func follow(_ item: AVPlayerItem, _ content: MovieContent, _ movie: Movie) -> Bool {
        if item.status == .failed || content.hasFailed && player.timeControlStatus != .playing {
            let place = seconds
            stop()
            if content.hasFailed {
                // An import that ends gives its card back, and then the drive has the video.
                Task { await Parts.whileUnderway { await open(at: place, unlike: movie) } }
            } else {
                remark = "macOS cannot play this type of video."
            }
            return false
        }
        guard seeks == 0 else { return true }
        seconds = min(item.currentTime().seconds, length)
        guard state == .playing, player.timeControlStatus == .paused, seconds >= length - 0.2 else { return true }
        stop()
        return false
    }
}

/// What lies over the still of a video: the button that plays it, the moving picture, and the bar below.
struct MovieStage: View {
    @Bindable var player: MoviePlayer

    var body: some View {
        ZStack {
            if player.state == .playing || player.state == .paused {
                MovieLayer(player: player.player).accessibilityHidden(true).part("movie")
            }
            if !player.isLive, player.state != .nothing {
                // A click on the picture does the same as the button.
                Color.clear.contentShape(.rect).onTapGesture { toggle() }.accessibilityHidden(true)
            }
            if !player.isLive, player.state == .ready || player.state == .opening { playButton }
        }
        // Without a moving picture a Live Photo has nothing here that would fill the place.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) { if player.isLive, player.state != .nothing { liveButton.padding(12) } }
        .overlay(alignment: .bottom) {
            if player.hasBar {
                bar.padding(.bottom, 12)
            } else if let remark = player.remark {
                Text(remark)
                    .font(.ui(12)).foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color(0x111111).opacity(0.6), in: .capsule)
                    .padding(.bottom, 12)
                    .part("movie-remark")
            }
        }
        .onChange(of: player.remark) {
            if let remark = player.remark { AccessibilityNotification.Announcement(remark).post() }
        }
    }

    private func toggle() { Task { await Parts.whileUnderway { await player.toggle() } } }

    private var playButton: some View {
        Button(action: toggle) {
            // A drive that slept takes some seconds.
            Group {
                if player.state == .opening { ProgressView().controlSize(.small) } else { Icon(.play, 26, isFilled: true).offset(x: 1) }
            }
            .foregroundStyle(.white)
            .frame(width: 64, height: 64)
            .background(Color(0x111111).opacity(0.6), in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Play · Return")
        .accessibilityLabel(player.state == .opening ? "Opening" : "Play")
        .part("play")
    }

    private var liveButton: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Icon(.live, 15)
                Text("Live").font(.ui(12, .semibold))
            }
            .foregroundStyle(player.state == .ready ? .white : Palette.copper)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color(0x111111).opacity(0.6), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Play the motion · Return")
        .accessibilityLabel("Play the motion of this Live Photo")
        .part("live")
    }

    private var bar: some View {
        let isPlaying = player.state == .playing
        return HStack(spacing: 8) {
            IconButton(name: isPlaying ? "Pause · Return" : "Play · Return", sign: isPlaying ? .pause : .play, size: 15, action: toggle)
                .part("play-pause")
            Text(Self.time(player.seconds)).frame(minWidth: 34, alignment: .trailing)
            line
            Text(Self.time(player.length)).frame(minWidth: 34, alignment: .leading)
            IconButton(name: player.isSilent ? "Sound on" : "Sound off", sign: player.isSilent ? .silent : .sound, size: 16) { player.isSilent.toggle() }
                .part("movie-sound")
        }
        .font(.ui(12)).monospacedDigit().foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .frame(maxWidth: 560)
        .background(Color(0x111111).opacity(0.75), in: .capsule)
        .part("movie-bar")
    }

    private var line: some View {
        GeometryReader { space in
            let share = player.length > 0 ? player.seconds / player.length : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                Capsule().fill(Palette.copper).frame(width: max(4, space.size.width * share), height: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(to: $0.location.x / max(space.size.width, 1)) })
        }
        .frame(height: 24)
        .part("movie-line")
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(Self.time(player.seconds)) of \(Self.time(player.length))")
        .accessibilityAdjustableAction { way in
            player.seek(to: (player.seconds + (way == .increment ? 5 : -5)) / max(player.length, 1))
        }
    }

    /// 0:07, or 1:02:09.
    static func time(_ seconds: Double) -> String {
        let all = Int(seconds.isFinite ? seconds : 0)
        let rest = String(format: "%02d", all % 60)
        return all < 3600 ? "\(all / 60):\(rest)" : "\(all / 3600):\(String(format: "%02d", all / 60 % 60)):\(rest)"
    }
}

/// The moving picture itself, in the frame of the still.
private struct MovieLayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> Screen {
        let screen = Screen()
        screen.layer = screen.moving
        screen.wantsLayer = true
        screen.moving.player = player
        screen.moving.videoGravity = .resizeAspect
        return screen
    }

    func updateNSView(_ screen: Screen, context: Context) {}

    final class Screen: NSView {
        let moving = AVPlayerLayer()
        // The clicks are for what lies around it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
