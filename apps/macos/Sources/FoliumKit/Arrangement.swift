/// Rows of photos in their own shapes. Every row but the last is as wide as the grid.
///
/// A row never reaches from one page of the library into the next. So a picture that
/// arrives moves only photos of its own page, and rows can be found without reading
/// the shapes of everything before them.
public struct Arrangement: Equatable, Sendable {
    public struct Row: Equatable, Identifiable, Sendable {
        /// The position of its first photo.
        public let first: Int
        public let count: Int
        public let height: Double
        public var id: Int { first }
    }

    public let rows: [Row]
    public static let gap = 4.0
    /// The shape of a photo until its picture arrives.
    public static let usual = 1.5

    /// `shapes` has the width divided by the height of each photo, for the pages that are known.
    public init(total: Int, page: Int, width: Double, target: Double, shapes: [Int: [Double]]) {
        let target = min(target, width * 0.48)
        func fill(_ sum: Double, _ count: Int) -> Double { (width - Self.gap * Double(count - 1)) / sum }
        func rows(of shapes: [Double], isLast: Bool) -> [Row] {
            var (rows, sums, first, sum): ([Row], [Double], Int, Double) = ([], [], 0, 0)
            for (index, shape) in shapes.enumerated() {
                sum += min(max(shape, 0.3), 4)
                let count = index + 1 - first
                if sum * target + Self.gap * Double(count - 1) >= width * 0.9 {
                    rows.append(Row(first: first, count: count, height: fill(sum, count)))
                    sums.append(sum)
                    (first, sum) = (index + 1, 0)
                }
            }
            let rest = shapes.count - first
            if rest > 0 {
                if isLast {
                    rows.append(Row(first: first, count: rest, height: min(target, fill(sum, rest))))
                } else if sum * target < width * 0.45, let row = rows.popLast(), let other = sums.last {
                    // Too few for a row of their own.
                    let count = row.count + rest
                    rows.append(Row(first: row.first, count: count, height: fill(sum + other, count)))
                } else {
                    rows.append(Row(first: first, count: rest, height: fill(sum, rest)))
                }
            }
            return rows
        }
        guard total > 0, width > 0, target > 0 else {
            self.rows = []
            return
        }
        let pattern = rows(of: Array(repeating: Self.usual, count: page), isLast: false)
        var all: [Row] = []
        for (number, start) in stride(from: 0, to: total, by: page).enumerated() {
            let (count, isLast) = (min(page, total - start), start + page >= total)
            let own: [Row]
            if let known = shapes[number], known.count == count {
                own = rows(of: known, isLast: isLast)
            } else {
                own = isLast ? rows(of: Array(repeating: Self.usual, count: count), isLast: true) : pattern
            }
            all += own.map { Row(first: start + $0.first, count: $0.count, height: $0.height) }
        }
        self.rows = all
    }

    /// The number of the row with this photo.
    public func row(of index: Int) -> Int {
        var (low, high) = (0, rows.count)
        while high - low > 1 {
            let middle = (low + high) / 2
            if rows[middle].first <= index { low = middle } else { high = middle }
        }
        return low
    }

    /// The photo above or below, at about the same distance from the edge.
    public func neighbour(of index: Int, down: Bool) -> Int {
        guard !rows.isEmpty else { return index }
        let here = row(of: index)
        let next = here + (down ? 1 : -1)
        guard rows.indices.contains(next) else { return index }
        let share = (Double(index - rows[here].first) + 0.5) / Double(rows[here].count)
        return rows[next].first + min(Int(share * Double(rows[next].count)), rows[next].count - 1)
    }
}
