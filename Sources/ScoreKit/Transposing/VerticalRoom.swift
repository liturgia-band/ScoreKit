import CoreGraphics

/// The free space of a page between its staves, and how bands of the page move to give rows the
/// room they want.
///
/// A page has a gap above its first staff, one between each two staves that follow each other,
/// and one below its last staff. Each is cut where it holds no ink: above the chord row of the
/// staff below it and below the lyrics of the staff above it, straight across where the page has
/// free rows there, and in steps around the ink of either staff where the lyrics of one stand
/// beside the notes of the other. Room opens where rows want it, and is taken from the gaps between
/// systems and from the space below the last staff, down to the bottom margin or the footer; gaps
/// inside a system and the space under the heading give none. The page is never scaled.
struct VerticalRoom {
    /// A gap where the page can be cut.
    struct Gap {
        var cut: PageBands.Cut
        /// How far the gap can close.
        var spare: Double
    }

    /// The staves of the page top to bottom, by index in `Score.staves`.
    let staffIndices: [Int]
    /// The gaps by position: 0 above the first staff, `i` above the staff at position `i`, and the
    /// last below the last staff; `nil` where the page cannot be cut.
    let gaps: [Gap?]

    /// A gap between systems closes to no less than this share of its free rows...
    private static let keptShare = 0.5
    /// ...nor to fewer than this many line spacings, which a gap above the footer also keeps.
    private static let keptSpacings = 2.0
    /// Rows this many points high or more count as free.
    private static let minimumFreeHeight = 0.6
    /// A cut over the first staff of a page lies at most this many line spacings above its rows.
    private static let headingReach = 3.0
    /// A filled stroke narrower than this (points) may run through a cut, as a thick barline does.
    private static let strokeWidth = 4.0
    /// A path that starts more than this (points) left of where the lines of a staff start marks
    /// the start of the system, as a brace or bracket does.
    private static let systemMarkTolerance = 0.5

    init(page: PageContent, staves: [(index: Int, staff: Staff)]) {
        let ordered = staves.map(\.staff).sorted { $0.lines.top < $1.lines.top }
        staffIndices = staves.sorted { $0.staff.lines.top < $1.staff.lines.top }.map(\.index)
        let (width, height) = (Double(page.size.width), Double(page.size.height))
        let inkTop = page.glyphs.compactMap { $0.outline.map { Double($0.bounds.minY) } }.min() ?? 0
        func straight(_ rows: ClosedRange<Double>) -> PageBands.Cut {
            PageBands.Cut(steps: [PageBands.Step(left: 0, right: width, y: (rows.lowerBound + rows.upperBound) / 2, free: rows)])
        }
        var gaps: [Gap?] = []
        for position in 0...ordered.count {
            let upper = position > 0 ? ordered[position - 1] : nil
            let lower = position < ordered.count ? ordered[position] : nil
            let top = upper.map { Self.bottomOfOwnRows(of: $0, page: page) } ?? 0
            let bottom = lower.map { Self.topOfOwnRows(of: $0, page: page) } ?? height
            let spacing = (upper ?? lower)?.lines.spacing ?? 0
            guard let upper, let lower else {
                let free = top < bottom ? Self.freeRows(of: page, from: top, to: bottom, through: nil) : []
                if let lower, upper == nil {
                    // Above the first staff: in steps right over the staff's own rows, so that what
                    // heads the page stays where it is, or else straight across, as close to the
                    // staff as possible.
                    let stepped = Self.steppedCut(between: nil, and: lower, page: page, width: width)
                    gaps.append((stepped ?? free.last.map(straight)).map { Gap(cut: $0, spare: 0) })
                } else if let rows = free.first {
                    // Below the last staff: as close to the staff as possible; the rows down to the
                    // footer, or to a bottom margin as wide as the top one, can be given.
                    let limit = rows.upperBound >= height - 0.5 ? height - max(inkTop, 0) : rows.upperBound
                    gaps.append(Gap(cut: straight(rows), spare: max(0, limit - rows.lowerBound - Self.keptSpacings * spacing)))
                } else {
                    gaps.append(nil)
                }
                continue
            }
            // Strokes that run from one staff to the next may pass through the cut.
            let through = (upper.lines.bottom, lower.lines.top)
            let free = top < bottom ? Self.freeRows(of: page, from: top, to: bottom, through: through) : []
            if let rows = free.max(by: { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }) {
                var spare = 0.0
                if lower.partIndex == 0 {
                    let freeHeight = rows.upperBound - rows.lowerBound
                    spare = max(0, freeHeight - max(Self.keptShare * freeHeight, Self.keptSpacings * spacing))
                }
                gaps.append(Gap(cut: straight(rows), spare: spare))
            } else {
                gaps.append(Self.steppedCut(between: upper, and: lower, page: page, width: width).map { Gap(cut: $0, spare: 0) })
            }
        }
        self.gaps = gaps
    }

    /// The position in `gaps` of a gap above or below a staff.
    func position(of gap: RowMoves.Gap) -> Int? {
        switch gap {
        case .above(let staffIndex): staffIndices.firstIndex(of: staffIndex)
        case .below(let staffIndex): staffIndices.firstIndex(of: staffIndex).map { $0 + 1 }
        }
    }

    /// The bands that open each gap by the room it wants, taken from the gaps that can give it, and
    /// how many points of the room wanted the page could not give.
    func bands(opening wanted: [Int: Double]) -> (bands: PageBands, missing: Double) {
        var room = gaps.indices.map { wanted[$0].map { max(0, $0) } ?? 0 }
        // Room wanted where the page cannot be cut cannot be made.
        var missing = 0.0
        for index in gaps.indices where gaps[index] == nil {
            missing += room[index]
            room[index] = 0
        }
        var needed = room.reduce(0, +)
        // The space below the last staff gives first, then the gaps between systems, the widest first.
        let last = gaps.count - 1
        let donors = gaps.indices
            .filter { room[$0] == 0 && (gaps[$0]?.spare ?? 0) > 0 }
            .sorted { first, second in
                first == last || (second != last && (gaps[first]?.spare ?? 0) > (gaps[second]?.spare ?? 0))
            }
        var given = gaps.indices.map { _ in 0.0 }
        for donor in donors where needed > 0 {
            let gives = min(needed, gaps[donor]?.spare ?? 0)
            given[donor] = gives
            needed -= gives
        }
        if needed > 0 {
            // What cannot be given is taken off the gaps that want room, from the bottom up.
            missing += needed
            for index in gaps.indices.reversed() where needed > 0 {
                let taken = min(needed, room[index])
                room[index] -= taken
                needed -= taken
            }
        }
        var cuts: [PageBands.Cut] = []
        var offsets = [0.0]
        for (index, gap) in gaps.enumerated() {
            guard let gap else {
                continue
            }
            cuts.append(gap.cut)
            offsets.append((offsets.last ?? 0) + room[index] - given[index])
        }
        return (PageBands(cuts: cuts, offsets: offsets), missing)
    }

    // MARK: Finding the cuts

    /// The lowest point of what belongs below a staff: its lines and its lyrics.
    private static func bottomOfOwnRows(of staff: Staff, page: PageContent) -> Double {
        max(staff.lines.bottom, lyricRows(of: staff, page: page)?.upperBound ?? 0)
    }

    /// The rows the lyrics of a staff take.
    private static func lyricRows(of staff: Staff, page: PageContent) -> ClosedRange<Double>? {
        let boxes = staff.lyricLines.flatMap(\.pageGlyphIndices).compactMap { page.glyphs[$0].outline?.bounds }
        guard let top = boxes.map(\.minY).min(), let bottom = boxes.map(\.maxY).max() else {
            return nil
        }
        return Double(top)...Double(bottom)
    }

    /// The glyphs of the chord row of a staff: its chord symbols and volta numbers.
    private static func rowGlyphs(of staff: Staff) -> [Int] {
        staff.chords.flatMap(\.pageGlyphIndices) + staff.voltas.flatMap(\.pageGlyphIndices)
    }

    /// The highest point of what belongs above a staff: its lines, chord symbols and volta numbers.
    private static func topOfOwnRows(of staff: Staff, page: PageContent) -> Double {
        let rows = rowGlyphs(of: staff).compactMap { page.glyphs[$0].outline.map { Double($0.bounds.minY) } }
        return min(staff.lines.top, rows.min() ?? .infinity)
    }

    /// The runs of rows between `top` and `bottom` without ink, top to bottom. Vertical strokes that
    /// run through the whole span `through` do not count.
    private static func freeRows(
        of page: PageContent,
        from top: Double,
        to bottom: Double,
        through: (top: Double, bottom: Double)?
    ) -> [ClosedRange<Double>] {
        let taken = inkBoxes(of: page, from: top, to: bottom, through: through).map(\.box)
            .map { max(Double($0.minY), top)...min(Double($0.maxY), bottom) }
        var free: [ClosedRange<Double>] = []
        var cursor = top
        for run in taken.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if run.lowerBound - cursor >= minimumFreeHeight {
                free.append(cursor...run.lowerBound)
            }
            cursor = max(cursor, run.upperBound)
        }
        if bottom - cursor >= minimumFreeHeight {
            free.append(cursor...bottom)
        }
        return free
    }

    /// An element of the page whose ink reaches between two heights.
    private struct Ink {
        var box: CGRect
        var element: PageEdit.Erased
    }

    /// The boxes of the ink between `top` and `bottom`: a glyph as a whole, a path piece by piece,
    /// leaving out vertical strokes that run through the whole span `through`.
    private static func inkBoxes(
        of page: PageContent,
        from top: Double,
        to bottom: Double,
        through: (top: Double, bottom: Double)?
    ) -> [Ink] {
        var inks: [Ink] = []
        func take(_ box: CGRect, _ element: PageEdit.Erased) {
            if Double(box.maxY) > top, Double(box.minY) < bottom {
                inks.append(Ink(box: box, element: element))
            }
        }
        for (index, glyph) in page.glyphs.enumerated() {
            if let box = glyph.outline?.bounds {
                take(box, .glyph(index))
            }
        }
        for (index, path) in page.paths.enumerated() where Double(path.bounds.maxY) > top && Double(path.bounds.minY) < bottom {
            let half = path.paint == .fill ? 0 : (path.lineWidth > 0 ? path.lineWidth : CGFloat(PageEdit.defaultLineWidth)) / 2
            for segment in path.segments {
                let points = VectorPath(paint: path.paint, lineWidth: 0, isClosed: false, bounds: .zero, segments: [segment]).points
                let xs = points.map(\.x)
                let ys = points.map(\.y)
                guard let left = xs.min(), let right = xs.max(), let high = ys.min(), let low = ys.max() else {
                    continue
                }
                if let through, isVerticalStroke(segment), Double(high) <= through.top, Double(low) >= through.bottom {
                    continue
                }
                take(CGRect(x: left - half, y: high - half, width: right - left + 2 * half, height: low - high + 2 * half), .path(index))
            }
        }
        return inks
    }

    /// Whether a piece of a path is a vertical line, or a rectangle as narrow as a stroke.
    private static func isVerticalStroke(_ segment: VectorPath.Segment) -> Bool {
        switch segment {
        case let .line(from, to): abs(from.x - to.x) < 0.05
        case let .rectangle(rect): Double(rect.width) <= strokeWidth
        case .curve, .quad: false
        }
    }

    /// A cut in steps over a staff where no row is free all the way across: under the lyrics and
    /// other ink of the staff above, over the notes and chord row of the staff, column by column;
    /// `nil` where the two meet. Without a staff above, it passes right over the staff's own rows,
    /// under whatever else stands above them.
    private static func steppedCut(between upper: Staff?, and lower: Staff, page: PageContent, width: Double) -> PageBands.Cut? {
        let ownTop = topOfOwnRows(of: lower, page: page)
        let top = upper?.lines.bottom ?? ownTop - Self.headingReach * lower.lines.spacing
        let bottom = lower.lines.top
        guard top < bottom else {
            return nil
        }
        let through = upper.map { ($0.lines.bottom, bottom) }
        // The brace or bracket that joins the staves of a system, left of their lines, belongs to
        // the system: between its staves it runs through the cut and is stretched with the seams;
        // over the first staff it stays with that staff.
        let systemStart = min(upper?.lines.left ?? lower.lines.left, lower.lines.left) - Self.systemMarkTolerance
        let isSystemMark = { (ink: Ink) in ink.element.pathIndex != nil && Double(ink.box.minX) < systemStart }
        let inks = inkBoxes(of: page, from: top, to: bottom, through: through).filter { upper == nil || !isSystemMark($0) }
        let lyrics = Set(upper?.lyricLines.flatMap(\.pageGlyphIndices) ?? [])
        let lyricRows = upper.flatMap { lyricRows(of: $0, page: page) }
        let upperGlyphs = Set(upper?.source.glyphs.map(\.pageGlyphIndex) ?? []).union(lyrics)
        let lowerGlyphs = Set(lower.source.glyphs.map(\.pageGlyphIndex)).union(rowGlyphs(of: lower))
        // Each element belongs to one staff: lyrics and the extender lines between them to the one
        // above, chord symbols to the one below, notes to their own, the rest to the nearer one.
        // Without a staff above, text belongs to what heads the page, and lines to the staff where
        // they reach below the top of its rows.
        var owners: [PageEdit.Erased: Bool] = [:]
        var paths: [Int: CGRect] = [:]
        for ink in inks {
            if case .path(let index) = ink.element {
                paths[index] = paths[index].map { $0.union(ink.box) } ?? ink.box
            }
        }
        for ink in inks where owners[ink.element] == nil {
            let box = paths[ink.element.pathIndex ?? -1] ?? ink.box
            let middle = Double(box.midY)
            let isUpper: Bool
            switch ink.element {
            case .glyph(let index) where upperGlyphs.contains(index): isUpper = true
            case .glyph(let index) where lowerGlyphs.contains(index): isUpper = false
            case .path where box.height < 1.5 && (lyricRows.map { $0.lowerBound - 1 <= middle && middle <= $0.upperBound + 2 } ?? false):
                isUpper = true
            case .glyph where upper == nil: isUpper = true
            case .path where upper == nil: isUpper = !isSystemMark(ink) && Double(box.maxY) < ownTop - 0.5
            default: isUpper = middle - top < bottom - middle
            }
            owners[ink.element] = isUpper
        }
        // Columns between the edges of the boxes, each with the lowest ink of the upper staff and the
        // highest of the lower one.
        let edges = Set(inks.flatMap { [Double($0.box.minX), Double($0.box.maxX)] }.filter { $0 > 0 && $0 < width } + [0, width]).sorted()
        var steps: [PageBands.Step] = []
        for (left, right) in zip(edges, edges.dropFirst()) where right - left > 0.001 {
            let column = inks.filter { Double($0.box.minX) < right && Double($0.box.maxX) > left }
            let upperBottom = column.filter { owners[$0.element] == true }.map { Double($0.box.maxY) }.reduce(top, max)
            let lowerTop = column.filter { owners[$0.element] == false }.map { Double($0.box.minY) }.reduce(bottom, min)
            guard lowerTop - upperBottom >= minimumFreeHeight else {
                return nil
            }
            let step = PageBands.Step(left: left, right: right, y: (upperBottom + lowerTop) / 2, free: upperBottom...lowerTop)
            if let last = steps.last, abs(last.free.lowerBound - step.free.lowerBound) < 0.01, abs(last.free.upperBound - step.free.upperBound) < 0.01 {
                steps[steps.count - 1].right = right
            } else {
                steps.append(step)
            }
        }
        return steps.isEmpty ? nil : PageBands.Cut(steps: steps)
    }
}

private extension PageEdit.Erased {
    var pathIndex: Int? {
        if case .path(let index) = self { index } else { nil }
    }
}
