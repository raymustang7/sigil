import CoreGraphics

/// Places the switcher's preview tiles: rows that wrap, every tile the same height, each tile's
/// width following its window's shape. Pure geometry, no drawing.
enum SwitcherGridLayout {
    /// The panel never exceeds these shares of the display.
    static let maxPanelWidthShare: CGFloat = 0.88
    static let maxPanelHeightShare: CGFloat = 0.80
    static let maxTileHeight: CGFloat = 220
    static let minTileHeight: CGFloat = 110
    /// Width ÷ height limits, so very tall or very wide windows still make usable tiles.
    static let minAspect: CGFloat = 0.6
    static let maxAspect: CGFloat = 2.2
    /// Used when a window reports a shape that makes no sense.
    static let fallbackAspect: CGFloat = 1.6
    static let gap: CGFloat = 14
    /// The icon-and-title line above each preview.
    static let titleLineHeight: CGFloat = 22
    static let padding: CGFloat = 20
    /// Panel size when there is nothing to list.
    static let emptyPanelSize = CGSize(width: 320, height: 90)
    private static let heightStep: CGFloat = 2

    struct Result: Equatable {
        let tileHeight: CGFloat
        /// One per shown window, in rank order; panel coordinates, top-left origin.
        let previewFrames: [CGRect]
        let panelSize: CGSize
        /// Windows left out from the end of the ranking because they did not fit.
        let hiddenCount: Int
    }

    static func layout(aspects rawAspects: [CGFloat], displaySize: CGSize) -> Result {
        guard !rawAspects.isEmpty else {
            return Result(tileHeight: 0, previewFrames: [], panelSize: emptyPanelSize, hiddenCount: 0)
        }
        let aspects = rawAspects.map { aspect -> CGFloat in
            let sane = (aspect.isFinite && aspect > 0) ? aspect : fallbackAspect
            return min(max(sane, minAspect), maxAspect)
        }
        let maxRowWidth = max(displaySize.width * maxPanelWidthShare - 2 * padding, minTileHeight * minAspect)
        let maxHeight = displaySize.height * maxPanelHeightShare

        var height = maxTileHeight
        while height > minTileHeight {
            if let rows = rows(for: aspects, tileHeight: height, maxRowWidth: maxRowWidth),
               panelHeight(rowCount: rows.count, tileHeight: height) <= maxHeight {
                return result(rows: rows, aspects: aspects, tileHeight: height, hidden: 0)
            }
            height -= heightStep
        }

        // At the smallest tile size, leave out the lowest-ranked windows until the rest fits.
        var shown = aspects
        while !shown.isEmpty {
            if let rows = rows(for: shown, tileHeight: minTileHeight, maxRowWidth: maxRowWidth),
               panelHeight(rowCount: rows.count, tileHeight: minTileHeight) <= maxHeight {
                return result(rows: rows, aspects: shown, tileHeight: minTileHeight, hidden: aspects.count - shown.count)
            }
            shown.removeLast()
        }
        return Result(tileHeight: 0, previewFrames: [], panelSize: emptyPanelSize, hiddenCount: aspects.count)
    }

    /// Greedy rows of window indices; nil if a single tile is wider than a row.
    private static func rows(for aspects: [CGFloat], tileHeight: CGFloat, maxRowWidth: CGFloat) -> [[Int]]? {
        var rows: [[Int]] = [[]]
        var rowWidth: CGFloat = 0
        for (index, aspect) in aspects.enumerated() {
            let width = aspect * tileHeight
            if width > maxRowWidth { return nil }
            let needed = rows[rows.count - 1].isEmpty ? width : rowWidth + gap + width
            if needed > maxRowWidth {
                rows.append([index])
                rowWidth = width
            } else {
                rows[rows.count - 1].append(index)
                rowWidth = needed
            }
        }
        return rows
    }

    private static func panelHeight(rowCount: Int, tileHeight: CGFloat) -> CGFloat {
        2 * padding + CGFloat(rowCount) * (titleLineHeight + tileHeight) + CGFloat(max(rowCount - 1, 0)) * gap
    }

    private static func result(rows: [[Int]], aspects: [CGFloat], tileHeight: CGFloat, hidden: Int) -> Result {
        func width(of row: [Int]) -> CGFloat {
            row.reduce(CGFloat(0)) { $0 + aspects[$1] * tileHeight } + CGFloat(max(row.count - 1, 0)) * gap
        }
        let widest = rows.map(width(of:)).max() ?? 0
        let panelSize = CGSize(
            width: widest + 2 * padding,
            height: panelHeight(rowCount: rows.count, tileHeight: tileHeight)
        )
        var frames: [CGRect] = []
        for (rowIndex, row) in rows.enumerated() {
            var x = (panelSize.width - width(of: row)) / 2
            let y = padding + CGFloat(rowIndex) * (titleLineHeight + tileHeight + gap) + titleLineHeight
            for index in row {
                let tileWidth = aspects[index] * tileHeight
                frames.append(CGRect(x: x, y: y, width: tileWidth, height: tileHeight))
                x += tileWidth + gap
            }
        }
        return Result(tileHeight: tileHeight, previewFrames: frames, panelSize: panelSize, hiddenCount: hidden)
    }
}

/// The letters typed to pick a tile. The best-ranked windows get the easiest keys.
enum SwitcherLabels {
    enum Match: Equatable {
        /// The typed text is exactly the label at this index.
        case exact(Int)
        /// The typed text starts at least one longer label.
        case partial
        case none
    }

    /// Index i is the label of the i-th ranked window. Up to 26 windows get one home-row-first
    /// letter each; beyond that labels mix one and two letters and no label starts another.
    static func assign(count: Int) -> [String] {
        guard count > 0 else { return [] }
        let alphabet = HintGenerator.defaultAlphabet
        if count <= alphabet.count {
            return alphabet.prefix(count).map { String($0) }
        }
        let position = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) })
        func key(_ label: String) -> [Int] { label.map { position[$0] ?? Int.max } }
        return HintGenerator(alphabet: alphabet).generate(count: count).sorted { a, b in
            a.count != b.count ? a.count < b.count : key(a).lexicographicallyPrecedes(key(b))
        }
    }

    static func resolve(typed: String, labels: [String]) -> Match {
        guard !typed.isEmpty else { return .none }
        if let index = labels.firstIndex(of: typed) { return .exact(index) }
        return labels.contains { $0.hasPrefix(typed) } ? .partial : .none
    }
}
