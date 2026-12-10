import AppKit

/// How N tiles are arranged: a list of lines and how many tiles each holds.
/// Lines are rows, or columns when `transposed` (e.g. one tall tile on the left, two stacked on the right).
struct TileLayout: Equatable {
    var lines: [Int]
    var transposed: Bool

    var id: String { (transposed ? "c" : "r") + lines.map(String.init).joined(separator: "-") }

    init(lines: [Int], transposed: Bool) {
        self.lines = lines
        self.transposed = transposed
    }

    init?(id: String) {
        guard let first = id.first, first == "r" || first == "c" else { return nil }
        let nums = id.dropFirst().split(separator: "-").compactMap { Int($0) }
        guard !nums.isEmpty, nums.allSatisfy({ $0 > 0 }) else { return nil }
        self.init(lines: nums, transposed: first == "c")
    }

    var count: Int { lines.reduce(0, +) }

    /// Every distinct arrangement of `n` tiles, most balanced first.
    static func options(for n: Int) -> [TileLayout] {
        guard n > 1 else { return [TileLayout(lines: [max(n, 1)], transposed: false)] }
        var all: [TileLayout] = []
        for transposed in [false, true] {
            for perLine in 1...n {
                let full = Array(repeating: perLine, count: n / perLine), rest = n % perLine
                if rest == 0 {
                    all.append(TileLayout(lines: full, transposed: transposed))
                } else {
                    all.append(TileLayout(lines: full + [rest], transposed: transposed))
                    all.append(TileLayout(lines: [rest] + full, transposed: transposed))
                }
            }
        }
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.signature).inserted }
        return unique.enumerated().sorted { a, b in
            a.element.score != b.element.score ? a.element.score < b.element.score : a.offset < b.offset
        }.map(\.element)
    }

    /// The usual grid: as square as possible, rows first, the short row last.
    static func standard(for n: Int) -> TileLayout { options(for: n)[0] }

    /// Lower is more balanced: tiles close to the window's 3:2 shape.
    private var score: Double {
        let longest = Double(lines.max() ?? 1), count = Double(lines.count)
        // Tiles across vs. down, as if the window were 3 wide by 2 high.
        let across = transposed ? count : longest, down = transposed ? longest : count
        let shape = abs(log((3.0 / across) / (2.0 / down)))
        let uneven = Double(Set(lines).count - 1) * 0.15 + (lines.first! < lines.last! ? 0.05 : 0)
        return shape + uneven + (transposed ? 0.01 : 0)
    }

    /// Tile rectangles in a unit square (y down).
    var unitRects: [CGRect] {
        var out: [CGRect] = []
        let lineSize = 1 / CGFloat(lines.count)
        for (i, n) in lines.enumerated() {
            let itemSize = 1 / CGFloat(n)
            for j in 0..<n {
                let r = CGRect(x: CGFloat(j) * itemSize, y: CGFloat(i) * lineSize, width: itemSize, height: lineSize)
                out.append(transposed ? CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) : r)
            }
        }
        return out
    }

    private var signature: String {
        unitRects.map { r in [r.minX, r.minY, r.width, r.height].map { String(format: "%.3f", $0) }.joined(separator: ",") }
            .sorted().joined(separator: ";")
    }

    var label: String {
        let word = transposed ? "columns" : "rows"
        if Set(lines).count == 1 {
            let across = transposed ? lines.count : lines[0], down = transposed ? lines[0] : lines.count
            return "\(across) × \(down)"
        }
        return "\(lines.count) \(word): " + lines.map(String.init).joined(separator: " + ")
    }

    /// A small picture of the layout, tinted by the control that shows it.
    func icon(size: NSSize = NSSize(width: 24, height: 16)) -> NSImage {
        let image = NSImage(size: size, flipped: true) { bounds in
            NSColor.black.setFill()
            let gap: CGFloat = 1.5
            for r in self.unitRects {
                let frame = NSRect(x: r.minX * bounds.width, y: r.minY * bounds.height,
                                   width: r.width * bounds.width, height: r.height * bounds.height).insetBy(dx: gap / 2, dy: gap / 2)
                NSBezierPath(roundedRect: frame, xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
