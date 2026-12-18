import CoreGraphics

/// How a page is painted over: the erased areas, shaped so that they leave everything that stays
/// untouched, and then the page edit's marks.
///
/// Where an erased area crosses a staff line or barline that stays, the area erases the line too,
/// and the line is painted again over the stretch, which reaches `lineOverlap` beyond the area on
/// both sides. Erasing the line with the element keeps its smoothed edges from paling along the
/// stretch; reaching beyond the area keeps the line whole where the smoothed edge of the area
/// crosses it. All stretches of one colour are filled at once, so that where they meet or overlap
/// no pixel is painted twice.
struct ErasurePlan {
    /// What is painted white: an erased element's own shape when nothing that stays is near it,
    /// otherwise the area left after shaping it around what stays.
    enum Region {
        case shape(ErasedShape)
        case area(CGPath)
    }

    /// Areas painted white.
    private(set) var regions: [Region] = []
    /// Stretches of staff lines and barlines inside the regions, painted again after them, one
    /// shape per colour.
    private(set) var restoredLines: [(area: CGPath, color: InkColor?)] = []
    /// What the erasing would have touched without shaping, and what it still touches.
    private(set) var check = ErasureCheck()
    let edit: PageEdit

    /// Everything that stays keeps this much room (points) around its ink.
    static let protectionMargin = 0.3
    /// A line painted again reaches this far (points) along the line beyond the erased area.
    static let lineOverlap = 0.15
    /// A new mark may reach this far (points) into other ink and still only touch it.
    static let touchDepth = 0.15

    /// - Parameters:
    ///   - lines: Indices into `page.paths` of all staff lines and barlines, also those that move.
    ///     Those that stay are restored where an erased area crosses them; the overlap check
    ///     leaves all of them out, since ties, stems and beams cross them by design.
    ///   - musicFont: The font new symbols are drawn in, for the overlap check.
    init(edit: PageEdit, page: PageContent, lines: Set<Int>, musicFont: MusicFont) {
        self.edit = edit
        let erased = edit.erased
        // Blank glyphs without an outline, such as spaces, have no ink to keep.
        let staticGlyphs = page.glyphs.indices.filter { index in
            let glyph = page.glyphs[index]
            return !erased.contains(.glyph(index)) && !(glyph.outline == nil && glyph.text.allSatisfy(\.isWhitespace))
        }
        let staticPaths = page.paths.indices.filter { !erased.contains(.path($0)) && !lines.contains($0) }
        let staying = staticGlyphs.map { StayingElement(glyph: page.glyphs[$0]) }
            + staticPaths.map { StayingElement(path: page.paths[$0]) }
        let stayingLines = lines.sorted().filter { !erased.contains(.path($0)) }.map { StayingElement(path: page.paths[$0], margin: 0) }

        var stretches: [Stretch] = []
        for erasure in edit.erasures {
            let area = erasure.shape.area
            let bounds = area.boundingBoxOfPath
            let near = staying.filter { $0.reach.intersects(bounds) }
            let touched = near.filter { area.intersects($0.ink) }
            for element in touched {
                check.shapedAround[element.kind, default: 0] += 1
            }
            let region = Self.union(of: touched.map(\.protection)).map { area.subtracting($0) } ?? area
            guard !region.isEmpty else {
                continue
            }
            check.touched += near.filter { region.intersects($0.ink) }.map(\.kind)
            regions.append(touched.isEmpty ? .shape(erasure.shape) : .area(region))
            for line in stayingLines where line.reach.intersects(bounds) {
                restore(line, in: region, into: &stretches)
            }
        }
        restoredLines = Self.combined(stretches)
        check.overlaps = Self.overlaps(
            of: edit,
            on: page,
            staying: staticGlyphs.map(PageEdit.Erased.glyph) + staticPaths.map(PageEdit.Erased.path),
            lines: lines,
            musicFont: musicFont
        )
    }

    /// A piece of a staff line or barline painted again: a span along a straight line, or the
    /// crossing itself on any other line.
    private struct Stretch {
        var color: InkColor?
        /// The ink box of the straight line, which tells lines apart.
        var line: CGRect?
        var span: ClosedRange<CGFloat>
        var crossing: CGPath?
    }

    /// Paints a line again where the region crosses it, from `lineOverlap` before the crossing to
    /// as far after it.
    private func restore(_ line: StayingElement, in region: CGPath, into stretches: inout [Stretch]) {
        let crossing = region.intersection(line.ink)
        guard !crossing.isEmpty else {
            return
        }
        let ink = line.inkBounds
        let box = crossing.boundingBoxOfPath
        guard line.isStraight else {
            stretches.append(Stretch(color: line.color, line: nil, span: 0...0, crossing: crossing))
            return
        }
        // A straight line is painted again as a rectangle along it.
        let overlap = CGFloat(Self.lineOverlap)
        let span = ink.width >= ink.height
            ? max(box.minX - overlap, ink.minX)...min(box.maxX + overlap, ink.maxX)
            : max(box.minY - overlap, ink.minY)...min(box.maxY + overlap, ink.maxY)
        stretches.append(Stretch(color: line.color, line: ink, span: span, crossing: nil))
    }

    /// One shape per colour; the stretches of one straight line that meet or overlap become one
    /// rectangle, which paints the same pixels in fewer bytes.
    private static func combined(_ stretches: [Stretch]) -> [(area: CGPath, color: InkColor?)] {
        var areas: [(area: CGMutablePath, color: InkColor?)] = []
        func area(for color: InkColor?) -> CGMutablePath {
            if let known = areas.first(where: { $0.color == color }) {
                return known.area
            }
            let area = CGMutablePath()
            areas.append((area, color))
            return area
        }
        for stretch in stretches {
            if let crossing = stretch.crossing {
                area(for: stretch.color).addPath(crossing)
            }
        }
        let straight = stretches.filter { $0.line != nil }
        let lines = Dictionary(grouping: straight.indices) { index in
            LineKey(color: straight[index].color, line: straight[index].line ?? .null)
        }
        for key in lines.keys.sorted(by: { ($0.line.minY, $0.line.minX) < ($1.line.minY, $1.line.minX) }) {
            let spans = (lines[key] ?? []).map { straight[$0].span }.sorted { $0.lowerBound < $1.lowerBound }
            var merged: [ClosedRange<CGFloat>] = []
            for span in spans {
                if let last = merged.last, span.lowerBound <= last.upperBound {
                    merged[merged.count - 1] = last.lowerBound...max(last.upperBound, span.upperBound)
                } else {
                    merged.append(span)
                }
            }
            let ink = key.line
            let target = area(for: key.color)
            for span in merged {
                target.addRect(ink.width >= ink.height
                    ? CGRect(left: span.lowerBound, top: ink.minY, right: span.upperBound, bottom: ink.maxY)
                    : CGRect(left: ink.minX, top: span.lowerBound, right: ink.maxX, bottom: span.upperBound))
            }
        }
        return areas.map { ($0.area.copy() ?? $0.area, $0.color) }
    }

    private struct LineKey: Hashable {
        var color: InkColor?
        var line: CGRect
    }

    private static func union(of shapes: [CGPath]) -> CGPath? {
        shapes.first.map { first in shapes.dropFirst().reduce(first) { $0.union($1) } }
    }

    /// The marks whose ink falls on ink that stays, other than staff lines and barlines, or on
    /// another mark, as "mark over element at x,y". A pair is left out when what they stand in for
    /// already touched on the original page, such as a notehead and its stem.
    private static func overlaps(
        of edit: PageEdit,
        on page: PageContent,
        staying: [PageEdit.Erased],
        lines: Set<Int>,
        musicFont: MusicFont
    ) -> [Overlap] {
        struct Ink {
            /// The ink, or for a new mark the ink before its rim is taken off.
            var shape: CGPath
            var bounds: CGRect
            var kind: String
            /// The original elements, for telling an old overlap from a new one.
            var originals: [PageEdit.Erased]
            var isNew: Bool
            var isNotehead = false
            var isFlag = false
            var isLedgerLine = false
            /// A chord symbol, which may not even touch other ink.
            var isChord = false
            /// Drawn by a path of the page, as lines, beams, ties and slurs are.
            var isPath = false
        }
        var elements: [PageEdit.Erased: StayingElement] = [:]
        func element(_ erased: PageEdit.Erased) -> StayingElement {
            if let known = elements[erased] {
                return known
            }
            let made = switch erased {
            case .glyph(let index): StayingElement(glyph: page.glyphs[index])
            case .path(let index): StayingElement(path: page.paths[index])
            }
            elements[erased] = made
            return made
        }
        var inks = staying.map { id in
            let stays = element(id)
            return Ink(
                shape: stays.ink,
                bounds: stays.inkBounds,
                kind: stays.kind,
                originals: [id],
                isNew: false,
                isNotehead: stays.isNotehead,
                isFlag: stays.isFlag,
                isPath: { if case .path = id { true } else { false } }()
            )
        }
        for drawn in edit.marks {
            let isLine = drawn.replaces.contains { if case .path(let index) = $0 { lines.contains(index) } else { false } }
            guard !isLine, let shape = PageEdit.ink(of: drawn.mark, musicFont: musicFont) else {
                continue
            }
            let original = drawn.replaces.first.map(element)
            let kind = drawn.isLedgerLine ? "ledger line" : original?.kind ?? Self.kind(of: drawn.mark)
            inks.append(Ink(
                shape: shape,
                bounds: shape.boundingBoxOfPath,
                kind: kind,
                originals: drawn.replaces,
                isNew: true,
                isNotehead: original?.isNotehead ?? false,
                isFlag: original?.isFlag ?? false,
                isLedgerLine: drawn.isLedgerLine,
                isChord: { if case .chord = drawn.mark { true } else { false } }(),
                isPath: { if case .path = drawn.replaces.first { true } else { false } }()
            ))
        }
        // Marks that only touch, such as the noteheads of a chord of thirds, do not overlap: a new
        // mark counts without its rim, worked out only for marks whose box meets another. A chord
        // symbol counts whole.
        var cores: [Int: CGPath] = [:]
        func core(_ index: Int) -> CGPath {
            if let known = cores[index] {
                return known
            }
            let shape = inks[index].shape
            let made = inks[index].isNew && !inks[index].isChord
                ? shape.subtracting(shape.copy(strokingWithWidth: 2 * Self.touchDepth, lineCap: .round, lineJoin: .round, miterLimit: 10))
                : shape
            cores[index] = made
            return made
        }
        var originalsTouch: [[PageEdit.Erased]: Bool] = [:]
        func touchedBefore(_ first: Ink, _ second: Ink) -> Bool {
            // A ledger line is a short staff line: it crosses the noteheads on it, joins its
            // neighbours, and lines such as stems, beams and ties cross it, as do the flags on stems.
            for (line, other) in [(first, second), (second, first)] where line.isLedgerLine {
                if other.isNotehead || other.isLedgerLine || other.isPath || other.isFlag {
                    return true
                }
            }
            return first.originals.contains { one in
                second.originals.contains { other in
                    if one == other {
                        return true
                    }
                    let key = [one, other]
                    if let known = originalsTouch[key] {
                        return known
                    }
                    let (a, b) = (element(one), element(other))
                    let touch = a.inkBounds.intersects(b.inkBounds) && a.ink.intersects(b.ink)
                    originalsTouch[key] = touch
                    originalsTouch[[other, one]] = touch
                    return touch
                }
            }
        }
        var overlaps: [Overlap] = []
        for (index, mark) in inks.enumerated() where mark.isNew {
            for otherIndex in inks.indices[..<index] where inks[otherIndex].bounds.intersects(mark.bounds) {
                let other = inks[otherIndex]
                if !touchedBefore(mark, other), core(index).intersects(core(otherIndex)) {
                    overlaps.append(Overlap(
                        description: "\(mark.kind) over \(other.kind) at \(Int(mark.bounds.midX.rounded())),\(Int(mark.bounds.midY.rounded()))",
                        elements: mark.originals + other.originals
                    ))
                }
            }
        }
        return overlaps
    }

    private static func kind(of mark: PageEdit.Mark) -> String {
        switch mark {
        case .glyph(let glyph, _, _): "\(glyph)"
        case .line: "line"
        case .path: "path"
        case .chord: "chord symbol"
        case .shape: "symbol"
        }
    }

    func paint(on canvas: PageCanvas) {
        canvas.erase(regions)
        for line in restoredLines {
            canvas.paint(line.area, color: line.color)
        }
        edit.paintMarks(on: canvas)
    }

}

/// A glyph or path of the page that is not erased.
private struct StayingElement {
    private enum Source {
        case glyph(Glyph)
        case path(VectorPath)
    }

    private let source: Source
    /// The room kept around the ink.
    private let margin: Double
    /// Bounds of `protection`, for a quick test before the exact one.
    let reach: CGRect
    /// Bounds of `ink`.
    var inkBounds: CGRect {
        reach.insetBy(dx: margin, dy: margin)
    }
    /// What kind of element it is, for `ErasureCheck`.
    let kind: String
    let isNotehead: Bool
    /// A flag, which hangs from a stem and crosses the ledger lines the stem crosses.
    let isFlag: Bool
    /// The colour of a path; black for a glyph.
    var color: InkColor? {
        switch source {
        case .glyph: .black
        case .path(let path): path.color
        }
    }

    init(glyph: Glyph) {
        source = .glyph(glyph)
        margin = ErasurePlan.protectionMargin
        reach = (glyph.outline?.bounds ?? Self.estimatedInkBox(of: glyph))
            .insetBy(dx: -ErasurePlan.protectionMargin, dy: -ErasurePlan.protectionMargin)
        let symbol = MusicFontTable.standard.layout(forFont: glyph.fontName)?.entries[glyph.text]?.symbol
        kind = MusicFontTable.standard.layout(forFont: glyph.fontName).map { _ in
            symbol.map { "\($0)" } ?? "unknown music glyph"
        } ?? "text"
        if case .notehead = symbol {
            isNotehead = true
        } else {
            isNotehead = false
        }
        if case .flag = symbol {
            isFlag = true
        } else {
            isFlag = false
        }
    }

    /// - Parameter margin: The room kept around the path's ink.
    init(path: VectorPath, margin: Double = ErasurePlan.protectionMargin) {
        source = .path(path)
        self.margin = margin
        let reachOfStroke = (path.lineWidth > 0 ? path.lineWidth : PageEdit.defaultLineWidth) / 2 + margin
        reach = path.bounds.insetBy(dx: -reachOfStroke, dy: -reachOfStroke)
        kind = "\(path.paint) path"
        isNotehead = false
        isFlag = false
    }

    /// What the element paints.
    var ink: CGPath {
        switch source {
        case .glyph(let glyph):
            glyph.outline?.cgPath() ?? CGPath(rect: Self.estimatedInkBox(of: glyph), transform: nil)
        case .path(let path) where path.paint == .stroke:
            // Butt caps: a line drawn again over part of its length ends where the stretch ends.
            path.cgPath(closesSubpaths: path.isClosed).copy(
                strokingWithWidth: path.lineWidth > 0 ? path.lineWidth : PageEdit.defaultLineWidth,
                lineCap: .butt,
                lineJoin: .miter,
                miterLimit: 10
            )
        case .path(let path):
            PageEdit.area(of: path, grownBy: 0)
        }
    }

    /// Whether the element is a single straight stroked line, horizontal or vertical.
    var isStraight: Bool {
        guard case .path(let path) = source, path.paint == .stroke, path.segments.count == 1,
              case .line(let start, let end) = path.segments[0]
        else {
            return false
        }
        return start.x == end.x || start.y == end.y
    }

    /// The ink with the protection margin around it.
    var protection: CGPath {
        switch source {
        case .glyph(let glyph):
            if let outline = glyph.outline {
                PageEdit.grown(outline.cgPath(), by: ErasurePlan.protectionMargin)
            } else {
                CGPath(rect: reach, transform: nil)
            }
        case .path(let path):
            PageEdit.area(of: path, grownBy: margin)
        }
    }

    /// A generous box for a glyph without an outline: its advance, one font size above the baseline
    /// and half of one below.
    private static func estimatedInkBox(of glyph: Glyph) -> CGRect {
        CGRect(x: glyph.origin.x, y: glyph.origin.y - glyph.fontSize, width: max(glyph.advance, 0.1), height: 1.5 * glyph.fontSize)
    }
}

/// The ink checks of a page plan: which glyphs and paths that stay would have been touched
/// by the erasing, and which still are after shaping. `touched` must be empty: anything listed
/// there loses ink on the page.
struct ErasureCheck: Equatable {
    /// Kinds of static elements the erased areas were shaped around, with their counts.
    var shapedAround: [String: Int] = [:]
    /// Kinds of static elements whose ink the shaped erased areas still touch, one entry each.
    var touched: [String] = []
    /// New marks that fall on ink that stays or on other new marks; must be empty too.
    var overlaps: [Overlap] = []
}

/// A new mark that falls on other ink.
struct Overlap: Equatable {
    /// "mark over element at x,y", with the kinds of both and the middle of the mark.
    var description: String
    /// The original elements of both.
    var elements: [PageEdit.Erased]
}
