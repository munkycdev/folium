import FoliumKit
import SwiftUI

/// What the window shows while no folder is open: the first start, and everything that keeps the known one closed.
struct StartPage: View {
    let own: OwnFolder

    var body: some View {
        VStack(spacing: 0) {
            ApertureMark(module: .catalog).frame(width: 64, height: 64).padding(.bottom, 24)
            Text(title).font(.display(34)).kerning(-0.85).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .part("start-title")
            ForEach(text, id: \.self) { sentence in
                Text(sentence).font(.ui(14)).foregroundStyle(Palette.quiet).lineSpacing(4)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            if let remark = own.remark {
                Text(remark).font(.ui(13)).foregroundStyle(Palette.copper)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                    .part("start-remark")
            }
            Group {
                if own.question != nil { MovedQuestion(own: own) } else { buttons }
            }
            .disabled(own.isBusy)
            .padding(.top, 24)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .foregroundStyle(Palette.ivory)
        .font(.ui(13))
        .tint(Palette.sage)
        .opacity(own.page == .starting ? 0 : 1)
        .part("start")
        .ignoresSafeArea()
    }

    private var title: String {
        switch own.page {
        case .starting, .open: ""
        case .welcome: "Show your photos"
        case .restore, .lost: "Your catalog cannot be used"
        case .refused: own.isSecond ? "Folium is open already" : "Folium cannot open your photos"
        }
    }

    private var text: [String] {
        switch own.page {
        case .starting, .open: []
        case .welcome: ["Pick the folder or disk that holds them. Folium shows the photos and videos in it and in the folders below, by the day they were taken.",
                        "Folium only reads the folder that you pick. It is no backup, so keep your other copies.",
                        "Your stars, albums and edits are kept on this Mac.",
                        "Nothing goes online but the albums that you share, and what the map of MapTiler asks for once you have entered a key."]
        case .restore(let taken): ["It is missing or damaged. Folium keeps your stars, albums and edits in it, and made copies. The newest is from \(taken.formatted(date: .long, time: .shortened)).",
                                   "Your photos are not affected."]
        case .lost: ["It is missing or damaged. Folium kept your stars, albums and edits for “\(own.name)” in it, and found no copy that can be used.",
                     "If you have a backup of this Mac, quit and restore the folder “\(InstalledApp.container)” from it first. A new catalog begins with nothing, and what is left of the old one stays.",
                     "Your photos are not affected."]
        case .refused(let why): [why]
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 9) {
            switch own.page {
            case .starting, .open: EmptyView()
            case .welcome: choose("Choose folder…", isMain: true)
            case .restore:
                quit
                choose("Choose another folder…", isMain: false)
                Button("Restore the copy") { Task { await own.restore() } }.buttonStyle(.foliumPrimary).part("start-restore")
            case .lost:
                quit
                choose("Choose another folder…", isMain: false)
                Button("Begin a new catalog") { Task { await own.startAnew() } }.buttonStyle(.folium).part("start-anew")
            case .refused:
                quit
                if !own.isRefused, !own.isSecond { choose("Choose folder…", isMain: false) }
            }
        }
    }

    private var quit: some View { Button("Quit Folium") { NSApp.terminate(nil) }.buttonStyle(.folium).part("start-quit") }

    private func choose(_ title: String, isMain: Bool) -> some View {
        Button(title) { Task { await own.choose() } }.buttonStyle(FoliumButtonStyle(isPrimary: isMain)).part("start-choose")
    }
}

/// Whether a picked folder is the known one. A wrong yes would show every photo as gone, so nothing is guessed.
struct MovedQuestion: View {
    let own: OwnFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(own.questionTitle ?? "").font(.ui(15, .semibold)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Words(OwnFolder.questionText, size: 13)
            HStack(spacing: 9) {
                Button("No, another folder") { Task { await own.answer(isSame: false) } }.buttonStyle(.folium).part("moved-other")
                Button("Yes, the same") { Task { await own.answer(isSame: true) } }.buttonStyle(.folium).part("moved-same")
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .part("moved")
    }
}

/// At the foot of the sidebar, in the place of the archive drive.
struct FolderCard: View {
    let own: OwnFolder
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        let summary = own.summary(models.library.archive, isListing: models.importer.inspection == .listing, waiting: models.importer.waiting)
        Button { asking = .folder } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(own.name).font(.ui(13, .bold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Circle().fill(summary.isCalm ? Palette.sage : Palette.copper).frame(width: 6, height: 6)
                    Text(summary.state).font(.ui(12)).foregroundStyle(Palette.quiet).fixedSize()
                }
                .frame(height: 18)
                GeometryReader { space in
                    Capsule(style: .circular).fill(Color(0x405047))
                    Capsule(style: .circular).fill(Palette.sage).frame(width: space.size.width * summary.share)
                }
                .frame(height: 4)
                .padding(.top, 11)
                Text(summary.line).font(.ui(12)).monospacedDigit()
                    .foregroundStyle(summary.isCalm ? Palette.quiet : Palette.copper)
                    .lineLimit(1)
                    .frame(height: 17)
                    .padding(.top, 8)
                    .part("folder-state")
                Text("Read only. It is no backup.").font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                    .frame(height: 17)
            }
            .padding(.horizontal, 20)
            .frame(height: 105)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Palette.drive)
        .overlay(alignment: .top) { Palette.line.frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
        .part("folder-card")
        .help("Your folder · \(summary.line)")
        .accessibilityLabel("Your folder \(own.name)")
        .accessibilityValue("\(summary.state), \(summary.line). Read only. It is no backup.")
    }
}

/// What is known about the folder, what was left out and why, and the way to another one.
struct FolderDialog: View {
    let own: OwnFolder
    let models: Models
    let limit: CGFloat
    let close: () -> Void
    @State private var height: CGFloat?

    private var report: ArchiveReport? { models.library.archive }
    private var summary: OwnFolder.Summary { own.summary(report, isListing: models.importer.inspection == .listing, waiting: models.importer.waiting) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DialogHead(eyebrow: "Your folder · \(summary.state)", title: own.name, close: close)
                Words("Folium only reads this folder. It is no backup, so keep your other copies. Your stars, albums and edits are kept on this Mac, apart from the photos, with previews that take up to 20 GB.")
                    .padding(.top, 11)
                well.padding(.top, 15)
                Words(OwnFolder.others, size: 12).padding(.top, 11)
                if own.question != nil { MovedQuestion(own: own).disabled(own.isBusy).padding(.top, 11) }
                if let next = own.nextText {
                    HStack {
                        Text(next).font(.ui(13)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 10)
                        Button("Quit Folium") { NSApp.terminate(nil) }.buttonStyle(.folium).part("folder-quit")
                    }
                    .padding(.top, 14)
                }
                rows.padding(.top, 14)
                foot.padding(.top, 20)
            }
            .padding(25)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height ?? limit, limit))
        .part("folder-page")
    }

    private var well: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(summary.line).font(.ui(15, .semibold)).monospacedDigit().frame(minHeight: 19.5)
                .accessibilityAddTraits(.isHeader)
            if let finished = report?.scan?.finished {
                Text("Last look · \(Date(timeIntervalSince1970: TimeInterval(finished)).formatted(date: .abbreviated, time: .shortened))")
                    .font(.ui(12)).foregroundStyle(Palette.quiet).frame(minHeight: 16.8)
            }
            ForEach([own.remark, OwnFolder.trouble(models.importer.waiting), summary.state == "Reading" ? OwnFolder.reads : nil, models.importer.message, models.library.message].compactMap { $0 }, id: \.self) { trouble in
                Text(trouble).font(.ui(12)).foregroundStyle(Palette.copper).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .part("folder-well")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            if let gone = report?.gone {
                Line(title: "Deleted or replaced in the folder", detail: gone.detail) {
                    Button {
                        close()
                        Task { await models.navigator.showFiles(of: LibraryView(.section(.departed))) }
                    } label: {
                        Signed(gone.count, .forward).font(.ui(13, .medium)).foregroundStyle(Palette.quiet).monospacedDigit()
                            .padding(.horizontal, 10).frame(height: 33).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(report?.departed == 0)
                    .part("folder-gone")
                }
            }
            ForEach(Array((report?.scan?.leftOut ?? []).enumerated()), id: \.element.id) { index, left in
                Line(title: left.why, detail: left.what) {
                    Text("\(left.count.formatted()) not read").font(.ui(13)).foregroundStyle(Palette.quiet).monospacedDigit()
                }
                .part("folder-left-\(index)")
            }
        }
    }

    private var foot: some View {
        HStack(spacing: 9) {
            Button(own.seat == .here ? "Choose another folder…" : "Choose folder…") { Task { await own.choose() } }
                .buttonStyle(.folium).disabled(own.isBusy).part("folder-choose")
            Spacer()
            Button { own.look() } label: { Signed("Look again", .again) }
                .buttonStyle(.folium)
                .disabled(own.seat != .here || models.importer.isWorking)
                .help("Looks for photos that are new, changed or gone. Folium does it by itself every ten minutes, and when you come back to it.")
                .part("folder-look")
            Button("Done", action: close).buttonStyle(.foliumPrimary).part("folder-done")
        }
    }
}
