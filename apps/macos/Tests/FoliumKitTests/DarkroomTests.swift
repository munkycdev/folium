import Foundation
@testable import FoliumKit
import Testing

/// The helper that develops photos, started the way the app does. `tools/app.py` builds it first and
/// says where it is.
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
struct DarkroomTests {
    /// A grey picture as a TIFF, which is short to write by hand.
    private func grey(_ side: Int, _ value: UInt8 = 90) -> Data {
        var data = Data("II".utf8)
        func add<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        add(UInt16(42)); add(UInt32(8))
        let entries: [(UInt16, UInt16, UInt32, UInt32)] = [
            (256, 4, 1, UInt32(side)), (257, 4, 1, UInt32(side)), (258, 3, 3, 134), (259, 3, 1, 1), (262, 3, 1, 2),
            (273, 4, 1, 140), (277, 3, 1, 3), (278, 4, 1, UInt32(side)), (279, 4, 1, UInt32(side * side * 3)),
            (284, 3, 1, 1),
        ]
        add(UInt16(entries.count))
        for entry in entries { add(entry.0); add(entry.1); add(entry.2); add(entry.3) }
        add(UInt32(0))
        for _ in 0..<3 { add(UInt16(8)) }
        data.append(Data(repeating: value, count: side * side * 3))
        return data
    }

    private func exposure(_ value: Int) -> Adjustments {
        var set = Adjustments()
        (set.exposure, set.ratio) = (value, .fiveFour)
        return set
    }

    @Test func itDevelopsWhatTheSlidersSay() async throws {
        let darkroom = Darkroom(try #require(helper))
        try await darkroom.open(grey(50), isRaw: false)
        let plain = try await darkroom.finish(Adjustments())
        #expect((plain.width, plain.height, plain.pixels.count) == (50, 50, 7500))
        #expect(abs(Int(plain.pixels[0]) - 90) <= 1)
        let bright = try await darkroom.finish(exposure(100), over: plain.instructions, longSide: 25)
        #expect((bright.width, bright.height) == (25, 20) && bright.pixels[0] > 105)
        #expect(bright.release.hasPrefix("greycard "))
        // What was stored makes the same picture again.
        #expect(try await darkroom.finish(exposure(100), over: bright.instructions, longSide: 25) == bright)
        await darkroom.close()
        await #expect(throws: DarkroomError.notDeveloped("No photo is open.")) { try await darkroom.finish(Adjustments()) }
    }

    @Test func aFastSliderIsNotAnsweredStepByStep() async throws {
        let darkroom = Darkroom(try #require(helper))
        try await darkroom.open(grey(1500), isRaw: false)
        let shown = try await withThrowingTaskGroup(of: (Int, Developed?).self) { group in
            for step in 1...20 { group.addTask { (step, try await darkroom.show(exposure(step * 5))) } }
            return try await group.reduce(into: [Int]()) { if $1.1 != nil { $0.append($1.0) } }
        }
        #expect((1...10).contains(shown.count), "\(shown)")
        await darkroom.close()
    }

    @Test func whatCannotBeReadIsSaid() async throws {
        let darkroom = Darkroom(try #require(helper))
        await #expect { try await darkroom.open(Data("no photo".utf8), isRaw: false) } throws: {
            if case DarkroomError.unreadable = $0 { true } else { false }
        }
        try await darkroom.open(grey(8), isRaw: false)
        #expect(try await darkroom.finish(Adjustments()).width == 8, "the next one opens")
        await #expect { try await darkroom.finish(Adjustments(), over: "{") } throws: {
            if case DarkroomError.unknownInstructions = $0 { true } else { false }
        }
        await darkroom.close()
    }

    @Test func itStartsOnceMoreAndThenSaysThatItStopped() async throws {
        let darkroom = Darkroom(try #require(helper))
        try await darkroom.open(grey(1500), isRaw: false)
        async let first = darkroom.finish(exposure(100))
        while await !darkroom.isAsked { await Task.yield() }
        await darkroom.stopHelper()
        #expect(try await first.width == 1500, "with the same photo and the same values")
        #expect(await darkroom.starts == 2)
        let second = Task { try await darkroom.finish(exposure(50)) }
        while await !darkroom.isAsked { await Task.yield() }
        await darkroom.stopHelper()
        await #expect(throws: DarkroomError.stopped) { try await second.value }
        // Another photo has nothing to do with it.
        try await darkroom.open(grey(8), isRaw: false)
        #expect(try await darkroom.finish(Adjustments()).width == 8)
        await darkroom.close()
    }

    @Test func aHelperThatIsNotThereIsSaid() async throws {
        let nowhere = URL(filePath: "/nowhere/folium-develop")
        let darkroom = Darkroom(.init(program: nowhere, sandbox: try #require(helper).sandbox))
        await #expect(throws: DarkroomError.stopped) { try await darkroom.open(grey(8), isRaw: false) }
    }
}

private let helper: Darkroom.Helper? = ProcessInfo.processInfo.environment["FOLIUM_HELPER"].map {
    .init(program: URL(filePath: $0), sandbox: URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../develop/src/helper.sb").standardizedFileURL)
}
