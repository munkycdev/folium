import FoliumBindings
import FoliumKit
import SwiftUI

/// The frame of a list of files that can move: its head and foot stay, and the list scrolls.
private struct MovesPage<Rows: View, Buttons: View>: View {
    let title: String
    let explanation: String
    let part: String
    let isAside: Bool
    let models: Models
    let limit: CGFloat
    let close: () -> Void
    @ViewBuilder let rows: Rows
    @ViewBuilder let buttons: Buttons
    @State private var height: CGFloat = 100

    private var moves: MovesModel { models.moves }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: "Archive · \(models.library.archive?.name ?? "Drive")", title: title, close: close)
            Words(explanation).padding(.top, 11)
            if let obstacle = moves.obstacle { warning(obstacle).part("moves-obstacle") }
            ForEach(moves.damage(aside: isAside), id: \.id) { warning($0.text).part("moves-damaged") }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { rows }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // What stands above and below it is about this high.
            .frame(height: min(height, max(limit - 330, 160)))
            .padding(.top, 14)
            foot
        }
        .padding(25)
        .part(part)
        .task(id: models.library.revision) {
            guard !moves.isMoving else { return }
            await moves.refresh()
        }
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([moves.message].compactMap { $0 } + (moves.state?.stayed.prefix(3).map(\.explanation) ?? []), id: \.self) { text in
                Text(text).font(.ui(12)).foregroundStyle(Palette.copper).fixedSize(horizontal: false, vertical: true)
            }
            if let more = moves.state?.stayed.count, more > 3 {
                Text("\(counted(more - 3, "more file")) stayed too.").font(.ui(12)).foregroundStyle(Palette.copper)
            }
            Words(moves.wayBack, size: 12)
            HStack(spacing: 9) {
                if let account = moves.account {
                    Text(account).font(.ui(13, .medium)).monospacedDigit().part("moves-account")
                }
                Spacer()
                if moves.canStop { Button("Stop") { Task { await moves.stop() } }.buttonStyle(.folium).part("moves-stop") }
                buttons
            }
            .frame(minHeight: 34)
        }
        .padding(.top, 14)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.ui(13, .medium)).foregroundStyle(Palette.copper)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .padding(.top, 12)
    }
}

/// Moves what is offered. If nothing is, there is nothing left to do here.
private struct MoveButton: View {
    let title: String
    let part: String
    let isOffered: Bool
    let moves: MovesModel
    let close: () -> Void
    let action: () async -> Void

    var body: some View {
        if isOffered {
            Button(title) { Task { await action() } }
                // Nobody should go on with a drive that has just damaged a file without a thought.
                .buttonStyle(FoliumButtonStyle(isPrimary: moves.damaged.isEmpty))
                .disabled(!moves.canMove)
                .part(part)
        } else if !moves.canStop {
            Button("Done", action: close).buttonStyle(.foliumPrimary).part("moves-done")
        }
    }
}

/// A photo of a list, what is said about it, and what can be done with it.
private struct PhotoRow<Lines: View, Buttons: View>: View {
    let models: Models
    let capture: Int64?
    let name: String
    let part: String
    @ViewBuilder let lines: Lines
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let capture {
                Picture(data: models.library.thumbnails[capture] ?? (try? models.library.folium.thumbnail(capture: capture)).flatMap { $0 })
                    .frame(width: 74, height: 52)
                    .clipShape(.rect(cornerRadius: 4))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.ui(13, .bold)).lineLimit(1).truncationMode(.middle)
                lines.font(.ui(12)).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            buttons
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .part(part)
    }
}

/// A part of the list with its own title.
private struct Heading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View { SectionTitle(title).frame(height: 15).padding(.top, 20).padding(.bottom, 4) }
}

/// How many rows a list has at first, and how many each click adds. Thousands at once would slow
/// the window down. What is not listed yet moves too, and the button counts it.
private let step = 200

/// Shows more of a long list.
private struct Rest: View {
    let count: Int
    let what: String
    @Binding var listed: Int

    var body: some View {
        if count > listed {
            HStack {
                Text("and \(counted(count - listed, "more \(what)"))").font(.ui(12)).foregroundStyle(Palette.quiet)
                QuietButton("Show \(min(step, count - listed)) more", .plus) { listed += step }
            }
            .padding(.vertical, 5)
        }
    }
}

/// What has moved, and the way back.
private struct Finished: View {
    let models: Models
    let isAside: Bool
    @State private var listed = step

    private var moves: MovesModel { models.moves }

    var body: some View {
        let photos = moves.finished.filter { $0.isAside == isAside }
        let last = moves.lastRequest(aside: isAside).count
        if !photos.isEmpty {
            HStack {
                SectionTitle("What has moved").frame(height: 34)
                Spacer()
                QuietButton("Put the last \(last == 1 ? "file" : counted(last, "file")) back", .again) { Task { await moves.putLastBack(aside: isAside) } }
                    .help("Puts back what moved when you last asked for it.")
                    .disabled(!moves.canMove)
                    .part("back-all")
            }
            .padding(.top, 14)
            ForEach(Array(photos.prefix(listed).enumerated()), id: \.element.id) { index, photo in
                PhotoRow(models: models, capture: nil, name: photo.name, part: "moved-\(index)") {
                    Text(photo.way)
                } buttons: {
                    Button("Put back") { Task { await moves.putBack(photo) } }
                        .buttonStyle(.folium)
                        .disabled(!moves.canMove)
                        .accessibilityLabel("Put back \(photo.name)")
                        .part("back-\(index)")
                }
            }
            Rest(count: photos.count, what: "photo", listed: $listed)
        }
    }
}

/// Pictures that are on the drive more than once, and what is in the folder for duplicates.
struct IdenticalDialog: View {
    @Binding var asking: Asking?
    let models: Models
    let limit: CGFloat
    @State private var showsStaying = false
    @State private var listed = step
    @State private var listedOnly = step
    @State private var listedStaying = step

    private var moves: MovesModel { models.moves }

    var body: some View {
        MovesPage(title: "Identical pictures",
                  explanation: "These pictures are on the drive more than once, byte for byte. The file with the oldest date stays. The others move to the folder Duplicates on the same drive when you say so. Folium never deletes anything there. You clean it yourself.",
                  part: "identical-page", isAside: true, models: models, limit: limit, close: { asking = nil }) {
            if moves.identical.isEmpty && !moves.isReading {
                Text("No identical pictures to move.").foregroundStyle(Palette.quiet).padding(.vertical, 11)
            }
            ForEach(Array(moves.identical.prefix(listed).enumerated()), id: \.element.id) { index, photo in
                PhotoRow(models: models, capture: photo.capture, name: photo.name, part: "identical-\(index)") {
                    ForEach(Array(photo.lines().enumerated()), id: \.offset) { _, line in
                        Text(line.text).foregroundStyle(photo.keepsAll || line.stays ? Palette.quiet : Palette.calm)
                            .strikethrough(photo.keepsAll && !line.stays)
                    }
                } buttons: {
                    QuietButton("Keep all", photo.keepsAll ? .check : .box, isOn: photo.keepsAll) { Task { await moves.keepAll(photo, !photo.keepsAll) } }
                        .help(photo.keepsAll ? "All copies of this photo stay where they are. Click to offer them again."
                            : "Leaves all copies of this photo where they are, from now on.")
                        .accessibilityLabel("Keep all copies of \(photo.name)")
                        .disabled(moves.isMoving)
                        .part("keep-\(index)")
                }
            }
            Rest(count: moves.identical.count, what: "photo", listed: $listed)
            staying
            duplicates
            Finished(models: models, isAside: true)
        } buttons: {
            MoveButton(title: "Move \(counted(moves.movable.count, "file")) to Duplicates", part: "move-aside",
                       isOffered: !moves.movable.isEmpty, moves: moves, close: { asking = nil }, action: moves.moveAside)
        }
        // What was read some days ago says little about today.
        .task(id: moves.inDuplicates) { moves.check() }
    }

    @ViewBuilder private var staying: some View {
        if !moves.staying.isEmpty {
            let count = moves.staying.count
            Button { showsStaying.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8))
                        .rotationEffect(.degrees(showsStaying ? 90 : 0))
                    Text("\(counted(count, "identical file is", "identical files are")) not offered").font(.ui(13, .semibold))
                    Spacer()
                }
                .frame(height: 38)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsStaying ? "Shown" : "Hidden")
            .part("staying-toggle")
            if showsStaying {
                ForEach(moves.staying.prefix(listedStaying), id: \.path) { file in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.path).foregroundStyle(Palette.calm)
                        Text(file.why.explanation).foregroundStyle(Palette.quiet)
                    }
                    .font(.ui(12))
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .combine)
                }
                Rest(count: count, what: "file", listed: $listedStaying)
            }
        }
    }

    @ViewBuilder private var duplicates: some View {
        if moves.inDuplicates > 0 {
            Heading("Before you clean up Duplicates")
            if let proof = moves.proof { Words(proof, size: 12).part("moves-proof") }
            if !moves.unread.isEmpty {
                Text("Folium has not read \(moves.unread.count == 1 ? "this file" : "these \(moves.unread.count) files"), so nobody knows whether \(moves.unread.count == 1 ? "it is" : "they are") somewhere else. Do not remove \(moves.unread.count == 1 ? "it" : "them"):")
                    .font(.ui(12, .bold)).foregroundStyle(Palette.copper)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .part("moves-unread")
                ForEach(moves.unread.prefix(step), id: \.path) { file in
                    Text(file.path + (file.problem.map { ": \($0)" } ?? "")).font(.ui(12)).foregroundStyle(Palette.calm)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 5)
                }
                if moves.unread.count > step {
                    Text("and \(counted(moves.unread.count - step, "more file"))").font(.ui(12)).foregroundStyle(Palette.copper)
                }
            }
            if !moves.only.isEmpty {
                Text("Do not remove \(moves.only.count == 1 ? "this file. It is" : "these \(moves.only.count) files. They are") nowhere else on the drive:")
                    .font(.ui(12, .bold)).foregroundStyle(Palette.copper)
                    .padding(.top, 8)
                ForEach(moves.only.prefix(listedOnly), id: \.path) { file in
                    HStack {
                        Text(file.path).font(.ui(12)).foregroundStyle(Palette.calm)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 10)
                        if let move = file.moved {
                            Button("Put back") { Task { await moves.putBack(move) } }
                                .buttonStyle(.folium)
                                .disabled(!moves.canMove)
                                .accessibilityLabel("Put back \(file.path)")
                        } else {
                            Text("Move it out in Finder").font(.ui(12)).foregroundStyle(Palette.quiet)
                        }
                    }
                    .padding(.vertical, 5)
                }
                Rest(count: moves.only.count, what: "file", listed: $listedOnly)
            }
        }
    }
}

/// The photos in the folder for undated ones, and the dates that are known by now.
struct UndatedDialog: View {
    @Binding var asking: Asking?
    let models: Models
    let limit: CGFloat
    @State private var listed = step

    private var moves: MovesModel { models.moves }

    var body: some View {
        MovesPage(title: "Undated",
                  explanation: "These photos were archived before anybody knew when they were taken. Type a date, and the files move to the folder of that day at once. Dates that Folium found wait here until you press Move.",
                  part: "undated-page", isAside: false, models: models, limit: limit, close: { asking = nil }) {
            if moves.undated.isEmpty && !moves.isReading {
                Text("Folium knows no photo in the folder Undated.").foregroundStyle(Palette.quiet).padding(.vertical, 11)
            }
            ForEach(Array(moves.undated.prefix(listed).enumerated()), id: \.element.capture) { index, photo in
                PhotoRow(models: models, capture: photo.capture, name: photo.name, part: "undated-\(index)") {
                    Text(photo.day.map { day in photo.leftOut ? "Left out: \(PhotoTime.text(day))" : PhotoTime.text(day) } ?? "No date known")
                        .foregroundStyle(photo.day == nil || photo.leftOut ? Palette.quiet : Palette.ivory)
                    Text(photo.explanation)
                    ForEach([moves.sameName(as: photo), photo.folderNote, photo.viewNote].compactMap { $0 }, id: \.self) { Text($0) }
                } buttons: {
                    if photo.day != nil && !photo.waits {
                        QuietButton("Leave out", .close, isOn: photo.leftOut) { Task { await moves.refuse(photo, !photo.leftOut) } }
                            .help(photo.leftOut ? "This photo stays in Undated. Click to offer it again." : "This date is wrong, or the photo should stay where it is.")
                            .accessibilityLabel("Leave out \(photo.name)")
                            .disabled(moves.isMoving)
                            .part("refuse-\(index)")
                    }
                    if photo.origin != .file {
                        Button(photo.day == nil ? "Add date…" : "Change…") { asking = .addDate([photo.capture], fromList: true) }
                            .buttonStyle(.folium)
                            .accessibilityLabel("\(photo.day == nil ? "Add date to" : "Change date of") \(photo.name)")
                            .disabled(moves.isMoving)
                            .part("date-\(index)")
                    }
                }
            }
            Rest(count: moves.undated.count, what: "photo", listed: $listed)
            Finished(models: models, isAside: false)
        } buttons: {
            MoveButton(title: "Move \(counted(moves.datable.count, "photo"))", part: "move-dated",
                       isOffered: !moves.datable.isEmpty, moves: moves, close: { asking = nil }, action: moves.moveDated)
        }
    }
}

/// Asks when photos were taken whose files do not say it.
struct AddDateDialog: View {
    let models: Models
    let photos: [Int64]
    let close: () -> Void
    @State private var day = ""
    @State private var time = ""
    @State private var problem: String?
    @State private var name = ""
    /// What the date does to the files, once that is known.
    @State private var effect: DateEffect?
    /// Whether somebody gave them a date before.
    @State private var isChange = false

    private var typed: TypedDate? { TypedDate(day: day, time: time) }

    var body: some View {
        DialogHead(eyebrow: photos.count == 1 ? name : counted(photos.count, "photo"), title: isChange ? "Change date" : "Add date", close: close)
        Words("The date is kept in Folium's catalog. Nothing is written into a file. " + consequence).padding(.top, 11)
        HStack(alignment: .top, spacing: 12) {
            Field(name: "Day", prompt: "Jul 5, 2019", text: $day, done: save)
            TimeField(text: $time, done: save).frame(width: 130)
        }
        .padding(.top, 15)
        Text(problem ?? typed?.written() ?? " ")
            .font(.ui(13, .medium))
            .foregroundStyle(problem == nil ? Palette.calm : Palette.copper)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 18, alignment: .leading)
            .padding(.top, 10)
            .part("date-read")
            .onChange(of: day + "\n" + time) { problem = nil }
        HStack {
            if isChange { QuietButton("Remove date", .close, action: remove).part("date-remove") }
            Finish(title: isChange ? "Change date" : "Add date", sign: .calendar, action: save)
        }
        .padding(.top, 20)
        .task {
            await models.moves.refresh()
            effect = await models.moves.effect(of: photos)
            isChange = await models.moves.dates(of: photos).missing.isEmpty
            guard let first = photos.first else { return }
            let details = try? models.library.folium.libraryDetails(capture: first)
            name = details?.files.map { $0.name.split(separator: "/").last.map(String.init) ?? $0.name }
                .formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) ?? ""
            // Somebody who changes only the day would lose the time without a word.
            if photos.count == 1, isChange, let captured = details?.captured, day.isEmpty, time.isEmpty {
                day = String(captured.prefix(10))
                if captured.count > 10 { time = String(captured.dropFirst(11).prefix(5)) }
            }
        }
    }

    private var consequence: String { effect.map { models.moves.consequence(of: $0) } ?? "" }

    private func remove() {
        Task {
            await models.moves.removeDate(of: photos)
            await models.library.refresh()
            close()
        }
    }

    private func save() {
        guard let typed else {
            problem = "Write a day such as Jul 5, 2019 or 2019-07-05\(time.isEmpty ? "." : ", and a time such as 15:30, or no time.")"
            return
        }
        Task {
            if let wrong = await models.moves.addDate(typed, to: photos) {
                problem = wrong.contains("future") ? "That day is in the future." : wrong
            } else {
                await models.library.refresh()
                if let effect, let outcome = models.moves.outcome(of: effect) { models.library.say(outcome) }
                close()
            }
        }
    }
}

/// The time beside the day. The day has the focus first.
private struct TimeField: View {
    @Binding var text: String
    let done: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Time, if known").frame(height: 19.6)
            TextField("Time, if known", text: $text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .hint("15:30", isShown: text.isEmpty, Color(0x8A968D), 14)
                .focused($isTyping)
                .onSubmit(done)
                .padding(.horizontal, 13)
                .frame(height: 41.6)
                .background(Color(0x151A17), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.133)) }
                .overlay {
                    if isTyping { RoundedRectangle(cornerRadius: 9).stroke(Palette.copper, lineWidth: 2).padding(-3) }
                }
                .part("time-field")
        }
    }
}
