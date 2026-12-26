import Foundation
import FoliumKit
import Testing

struct GlyphTests {
    @Test(arguments: Glyph.allCases) func staysInItsSquare(_ glyph: Glyph) {
        var points: [CGPoint] = []
        for stroke in glyph.strokes {
            switch stroke {
            case .move(let end), .line(let end), .curve(let end, _, _): points.append(end)
            case .close: break
            }
        }
        #expect(points.count > 1)
        #expect(points.allSatisfy { (0...24).contains($0.x) && (0...24).contains($0.y) })
    }

    @Test func anArcGoesAroundItsCircle() throws {
        // The first circle of the sign for editing: centre 12, 8 and radius 6.
        let circle = Glyph.edit.strokes.prefix { $0 != .move(CGPoint(x: 14, y: 15)) }.compactMap {
            if case .curve(let end, _, _) = $0 { end } else { nil }
        }
        #expect(circle.count == 4)
        #expect(circle.allSatisfy { abs(hypot($0.x - 12, $0.y - 8) - 6) < 0.001 })
        let last = try #require(circle.last)
        #expect(abs(last.x - 18) < 0.001 && abs(last.y - 8) < 0.001)
    }
}
