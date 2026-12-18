import CoreGraphics

/// What the staves of one page change: the original elements to erase, and what to draw instead.
///
/// Only elements that move or change are erased, each by its own shape. `ErasurePlan` then shapes
/// the erased areas around everything that stays, staff lines and barlines included.
struct PageEdit {
    /// Something drawn on top of the page.
    enum Mark {
        case glyph(SMuFLGlyph, origin: CGPoint, size: Double)
        case line(from: CGPoint, to: CGPoint, width: Double)
        /// A path of the original page, or a glyph's outline, drawn again in its own colour and
        /// paint mode somewhere else.
        case path(VectorPath, move: PathMove)
        case chord(ChordSymbol, origin: CGPoint, fontName: String, size: Double, layout: ChordLayout)
        /// A glyph outline that may be drawn many times, with its origin at a point.
        case shape(SharedShape, at: CGPoint)

        /// The mark moved right by `dx` and down by `dy` points.
        func moved(dx: Double = 0, dy: Double) -> Mark {
            func moving(_ point: CGPoint) -> CGPoint {
                CGPoint(x: point.x + dx, y: point.y + dy)
            }
            switch self {
            case let .glyph(glyph, origin, size):
                return .glyph(glyph, origin: moving(origin), size: size)
            case let .line(start, end, width):
                return .line(from: moving(start), to: moving(end), width: width)
            case let .path(path, move):
                var moved = move
                moved.dx += dx
                moved.dy += dy
                return .path(path, move: moved)
            case let .chord(chord, origin, fontName, size, layout):
                return .chord(chord, origin: moving(origin), fontName: fontName, size: size, layout: layout)
            case let .shape(shape, origin):
                return .shape(shape, at: moving(origin))
            }
        }
    }

    /// The original element an erasure removes.
    enum Erased: Hashable {
        /// An index into `PageContent.glyphs`.
        case glyph(Int)
        /// An index into `PageContent.paths`.
        case path(Int)
    }

    /// The white shape that removes an element.
    struct Erasure {
        var element: Erased
        var shape: ErasedShape
    }

    /// The erased area reaches this far (points) beyond an element's outline. Viewers draw small
    /// glyphs a little bolder than their outline and smooth every edge, both by up to a device pixel;
    /// at the resolution of a page shown whole on a tablet, less than this leaves a faint ghost.
    static let erasureMargin = 0.8
    /// Stroke width assumed for a line the PDF strokes at its default width.
    static let defaultLineWidth = 0.4

    private(set) var erasures: [Erasure] = []
    /// A mark with the colour it is drawn in and the original elements it stands in for, whose
    /// overlaps with what stays the page already had.
    struct DrawnMark {
        var mark: Mark
        var ink: InkColor?
        var replaces: [Erased]
        /// A ledger line, which crosses the noteheads on it and may join the ledger lines of
        /// neighbouring notes.
        var isLedgerLine = false
    }

    private(set) var marks: [DrawnMark] = []
    /// The colour of the marks added from now on, as the original painted what they replace.
    var ink: InkColor?
    /// The elements erased on purpose, whether they are drawn anew, moved or left out.
    private(set) var erased: Set<Erased> = []

    /// Erases a glyph of the page by its outline, or by `fallback` when the PDF gives no outline.
    mutating func erase(glyphAt index: Int, of glyphs: [Glyph], fallback: @autoclosure () -> CGRect) {
        guard glyphs.indices.contains(index), !erased.contains(.glyph(index)) else {
            return
        }
        let shape = glyphs[index].outline.map { ErasedShape(hullOf: $0, margin: Self.erasureMargin) }
            ?? ErasedShape(rect: fallback())
        erasures.append(Erasure(element: .glyph(index), shape: shape))
        erased.insert(.glyph(index))
    }

    /// Erases a path of the page by its own shape.
    mutating func erase(pathAt index: Int, of paths: [VectorPath]) {
        guard paths.indices.contains(index), !erased.contains(.path(index)) else {
            return
        }
        erasures.append(Erasure(element: .path(index), shape: ErasedShape(path: paths[index], margin: Self.erasureMargin)))
        erased.insert(.path(index))
    }

    /// Erases a glyph of the page and fills its outline again, in its own colour, where `move`
    /// takes it. A glyph without an outline cannot be drawn again and stays.
    ///
    /// - Parameter related: Original elements the glyph may touch wherever it goes, such as the
    ///   other noteheads of a chord.
    mutating func move(glyphAt index: Int, of glyphs: [Glyph], by move: PathMove, related: [Erased] = []) {
        guard glyphs.indices.contains(index), !erased.contains(.glyph(index)), glyphs[index].outline != nil else {
            return
        }
        erase(glyphAt: index, of: glyphs, fallback: .null)
        copy(glyphAt: index, of: glyphs, by: move, related: related)
    }

    /// Fills the outline of a glyph of the page again, in its own colour, where `move` takes it,
    /// leaving the original as it is. A glyph without an outline cannot be drawn again.
    mutating func copy(glyphAt index: Int, of glyphs: [Glyph], by move: PathMove, related: [Erased] = []) {
        guard glyphs.indices.contains(index), var outline = glyphs[index].outline else {
            return
        }
        let glyph = glyphs[index]
        outline.color = glyph.color
        let mark: Mark = if let delta = move.translation, let shape = SharedShape(glyph: glyph) {
            .shape(shape, at: CGPoint(x: glyph.origin.x + delta.dx, y: glyph.origin.y + delta.dy))
        } else {
            .path(outline, move: move)
        }
        marks.append(DrawnMark(mark: mark, ink: outline.color, replaces: [.glyph(index)] + related))
    }

    /// Erases a path of the page and draws it again where `move` takes it.
    mutating func move(pathAt index: Int, of paths: [VectorPath], by move: PathMove) {
        guard paths.indices.contains(index), !erased.contains(.path(index)) else {
            return
        }
        erase(pathAt: index, of: paths)
        marks.append(DrawnMark(mark: .path(paths[index], move: move), ink: paths[index].color, replaces: [.path(index)]))
    }

    /// Adds a mark in the current ink, standing in for the original elements it `replaces`.
    mutating func draw(_ mark: Mark, replacing replaced: [Erased] = []) {
        marks.append(DrawnMark(mark: mark, ink: ink, replaces: replaced))
    }

    mutating func drawLine(from start: CGPoint, to end: CGPoint, width: Double, replacing replaced: [Erased] = []) {
        draw(.line(from: start, to: end, width: width), replacing: replaced)
    }

    /// Adds a ledger line for the notes whose noteheads are `notes`.
    mutating func drawLedgerLine(from start: CGPoint, to end: CGPoint, width: Double, notes: [Erased]) {
        marks.append(DrawnMark(mark: .line(from: start, to: end, width: width), ink: ink, replaces: notes, isLedgerLine: true))
    }

    func paintMarks(on canvas: PageCanvas) {
        for drawn in marks {
            canvas.ink = drawn.ink
            switch drawn.mark {
            case let .glyph(glyph, origin, size):
                canvas.draw(glyph, at: origin, size: size)
            case let .line(start, end, width):
                canvas.strokeLine(from: start, to: end, width: width)
            case let .path(path, move):
                canvas.redraw(path, moved: move)
            case let .chord(chord, origin, fontName, size, layout):
                canvas.draw(chord, at: origin, fontName: fontName, size: size, layout: layout)
            case let .shape(shape, origin):
                canvas.draw(shape, at: origin)
            }
        }
    }

    /// Boxes that cover the ink of a mark more closely than its ink box: a path, such as a slur or
    /// a slanted beam, by pieces along its outline, so that what lies under its arch or beside its
    /// slant is not taken as covered.
    static func inkBoxes(of mark: Mark, musicFont: MusicFont) -> [CGRect] {
        guard case let .path(path, move) = mark, path.bounds.width > path.bounds.height else {
            return inkBox(of: mark, musicFont: musicFont).map { [$0] } ?? []
        }
        // Each segment is covered by this many pieces.
        let pieces = 8
        let half = path.paint == .fill ? 0 : (path.lineWidth > 0 ? path.lineWidth : defaultLineWidth) / 2
        func box(_ points: [CGPoint]) -> CGRect {
            let moved = points.map(move.apply(to:))
            let xs = moved.map(\.x)
            let ys = moved.map(\.y)
            let (left, top) = (xs.min() ?? 0, ys.min() ?? 0)
            return CGRect(x: left - half, y: top - half, width: (xs.max() ?? 0) - left + 2 * half, height: (ys.max() ?? 0) - top + 2 * half)
        }
        return path.segments.flatMap { segment -> [CGRect] in
            switch segment {
            case let .line(from, to):
                let points = (0...pieces).map { step in
                    let t = CGFloat(step) / CGFloat(pieces)
                    return CGPoint(x: from.x + t * (to.x - from.x), y: from.y + t * (to.y - from.y))
                }
                return zip(points, points.dropFirst()).map { box([$0, $1]) }
            case let .curve(from, control1, control2, to):
                let points = (0...pieces).map { step in
                    let t = CGFloat(step) / CGFloat(pieces)
                    let u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    return CGPoint(
                        x: a * from.x + b * control1.x + c * control2.x + d * to.x,
                        y: a * from.y + b * control1.y + c * control2.y + d * to.y
                    )
                }
                return zip(points, points.dropFirst()).map { box([$0, $1]) }
            case let .rectangle(rect):
                return [box([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)])]
            case let .quad(upperLeft, upperRight, lowerLeft, lowerRight):
                return [box([upperLeft, upperRight, lowerLeft, lowerRight])]
            }
        }
    }

    /// The ink box of a mark.
    static func inkBox(of mark: Mark, musicFont: MusicFont) -> CGRect? {
        switch mark {
        case let .glyph(glyph, origin, size):
            musicFont.inkBox(of: glyph, at: origin, size: size)
        case let .line(start, end, width):
            CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
                .insetBy(dx: start.x == end.x ? -width / 2 : 0, dy: start.y == end.y ? -width / 2 : 0)
        case let .path(path, move):
            path.cgPath(moved: move).boundingBoxOfPath
                .insetBy(dx: path.paint == .fill ? 0 : -path.lineWidth / 2, dy: path.paint == .fill ? 0 : -path.lineWidth / 2)
        case .chord:
            ink(of: mark, musicFont: musicFont)?.boundingBoxOfPath
        case let .shape(shape, origin):
            shape.outline.bounds.offsetBy(dx: origin.x, dy: origin.y)
        }
    }

    /// The area a mark paints.
    static func ink(of mark: Mark, musicFont: MusicFont) -> CGPath? {
        switch mark {
        case let .glyph(glyph, origin, size):
            return musicFont.outline(of: glyph, at: origin, size: size)
        case let .line(start, end, width):
            let line = CGMutablePath()
            line.move(to: start)
            line.addLine(to: end)
            return line.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
        case let .path(path, move):
            let shape = path.cgPath(moved: move, closesSubpaths: path.paint != .stroke || path.isClosed)
            let stroke = { shape.copy(strokingWithWidth: path.lineWidth > 0 ? path.lineWidth : defaultLineWidth, lineCap: .butt, lineJoin: .miter, miterLimit: 10) }
            switch path.paint {
            case .fill: return shape
            case .stroke: return stroke()
            case .fillAndStroke: return shape.union(stroke())
            }
        case let .chord(chord, origin, fontName, size, layout):
            return layout.ink(of: chord, at: origin, fontName: fontName, size: size, musicFont: musicFont)
        case let .shape(shape, origin):
            return shape.outline.cgPath(moved: PathMove(dx: origin.x, dy: origin.y))
        }
    }

    /// The area a path paints, grown by `margin` on every side.
    static func area(of path: VectorPath, grownBy margin: Double) -> CGPath {
        ErasedShape(path: path, margin: margin).area
    }

    /// A filled shape grown by `margin` on every side.
    static func grown(_ shape: CGPath, by margin: Double) -> CGPath {
        shape.union(shape.copy(strokingWithWidth: 2 * margin, lineCap: .round, lineJoin: .round, miterLimit: 10))
    }
}

/// The white shape that erases an element: its own geometry, filled, stroked wider than the
/// element, or both. Painting it this way keeps the output small; `area` is the same shape as a
/// filled path, for testing what it covers.
struct ErasedShape {
    /// The element's geometry.
    var path: CGPath
    var fills: Bool
    /// Width of the white stroke along `path`; zero for none.
    var strokeWidth: Double
    /// Round for a grown outline, square for a stroked line.
    var lineCap: CGLineCap
    /// The area painted, as a filled path.
    let area: CGPath
    /// A filled outline grown by `margin` on every side.
    init(path outline: VectorPath, margin: Double) {
        let width = outline.lineWidth > 0 ? Double(outline.lineWidth) : PageEdit.defaultLineWidth
        switch outline.paint {
        case .fill:
            path = outline.cgPath()
            fills = true
            strokeWidth = 2 * margin
            lineCap = .round
            area = PageEdit.grown(path, by: margin)
        case .stroke, .fillAndStroke:
            path = outline.cgPath(closesSubpaths: outline.isClosed)
            fills = outline.paint == .fillAndStroke
            strokeWidth = width + 2 * margin
            lineCap = .square
            let stroke = path.copy(strokingWithWidth: strokeWidth, lineCap: .square, lineJoin: .miter, miterLimit: 10)
            area = fills ? stroke.union(outline.cgPath()) : stroke
        }
    }

    /// The convex hull of a glyph's outline grown by `margin` on every side. It covers the glyph
    /// with a few points where the outline needs many, which keeps the output small.
    ///
    /// Corners of the hull that stick out less than `hullTolerance` are cut off; the margin grows by
    /// as much, so the glyph stays covered as far as before.
    init(hullOf outline: VectorPath, margin: Double) {
        let hull = CGMutablePath()
        hull.addLines(between: Self.simplified(Self.convexHull(of: outline.points), tolerance: Self.hullTolerance))
        hull.closeSubpath()
        path = hull
        fills = true
        strokeWidth = 2 * (margin + Self.hullTolerance)
        lineCap = .round
        area = PageEdit.grown(hull, by: margin + Self.hullTolerance)
    }

    /// How far (points) a simplified hull may cut into the convex hull of a glyph.
    static let hullTolerance = 0.2

    /// A convex polygon without the corners that stick out less than `tolerance`: every corner left
    /// out lies within `tolerance` of the side that replaces it.
    static func simplified(_ polygon: [CGPoint], tolerance: Double) -> [CGPoint] {
        func distance(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> Double {
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 0 else {
                return hypot(point.x - start.x, point.y - start.y)
            }
            return abs((end.x - start.x) * (start.y - point.y) - (start.x - point.x) * (end.y - start.y)) / length
        }
        let count = polygon.count
        var kept = Array(polygon.indices)
        var position = 0
        while kept.count > 3, position < kept.count {
            let previous = kept[(position + kept.count - 1) % kept.count]
            let next = kept[(position + 1) % kept.count]
            // The corners between the neighbours, those left out before included.
            var covered = true
            var index = (previous + 1) % count
            while index != next {
                if distance(polygon[index], from: polygon[previous], to: polygon[next]) >= tolerance {
                    covered = false
                    break
                }
                index = (index + 1) % count
            }
            if covered {
                kept.remove(at: position)
            } else {
                position += 1
            }
        }
        return kept.map { polygon[$0] }
    }

    /// A filled rectangle.
    init(rect: CGRect) {
        path = CGPath(rect: rect, transform: nil)
        fills = true
        strokeWidth = 0
        lineCap = .butt
        area = path
    }

    /// The convex hull of points, counterclockwise in a y-up space (Andrew's monotone chain).
    static func convexHull(of points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count > 2 else {
            return sorted
        }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [CGPoint] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        var upper: [CGPoint] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        return lower.dropLast() + upper.dropLast()
    }
}

extension CGRect {
    /// A rectangle from its edges in page space.
    init(left: Double, top: Double, right: Double, bottom: Double) {
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// A filled glyph outline with its origin at zero, which the page draws wherever a mark asks for it
/// but stores once: outlines with the same key are the same shape.
struct SharedShape {
    /// The outline, filled, in its own colour, relative to its origin.
    let outline: VectorPath
    /// The glyph of the document's own font program that draws the outline, relative to its origin.
    let glyph: GlyphDrawing?
    /// Tells shapes apart; the colour is added to it.
    let key: String

    /// - Parameters:
    ///   - outline: The outline as it lies on the page...
    ///   - origin: ...with its origin here.
    ///   - key: The same for every outline of the same shape, such as a font, glyph and size.
    ///   - glyph: The glyph that draws the outline where it lies on the page.
    init(outline: VectorPath, origin: CGPoint, key: String, glyph: GlyphDrawing? = nil) {
        let toOrigin = CGAffineTransform(translationX: -origin.x, y: -origin.y)
        self.outline = outline.applying(toOrigin)
        self.glyph = glyph?.translated(by: CGVector(dx: -origin.x, dy: -origin.y))
        let color = outline.color.map { "\($0.space) \($0.components)" } ?? "none"
        self.key = "\(key) \(color)"
    }

    /// A glyph of the page in its own colour, or `nil` for a glyph without an outline.
    init?(glyph: Glyph) {
        guard var outline = glyph.outline else {
            return nil
        }
        outline.color = glyph.color
        self.init(outline: outline, origin: glyph.origin, key: "\(glyph.fontName) \(glyph.text) \(glyph.fontSize)", glyph: glyph.drawing)
    }
}
