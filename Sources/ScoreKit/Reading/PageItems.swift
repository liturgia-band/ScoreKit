import CoreGraphics

/// A glyph of a page with its coordinates as `Double` and its music font meaning resolved.
struct PlacedGlyph: Sendable {
    /// Index in `PageContent.glyphs`; identifies the glyph within its page.
    var id: Int
    var glyph: Glyph
    var x: Double
    var y: Double
    var width: Double
    var size: Double
    /// Set when the glyph is in a music font, whether or not the layout knows the glyph.
    var musicEntry: MusicFontLayout.Entry?
    var isMusic: Bool
    /// Whether a word space lies between this glyph and the one the page draws just before it.
    var followsWordSpace = false

    var text: String { glyph.text }
    var fontName: String { glyph.fontName }
    var right: Double { x + width }
    var symbol: MusicSymbol? { musicEntry?.symbol }

    var isAccidental: Bool {
        if case .accidental = symbol { true } else { false }
    }
}

/// A horizontal stroke: a candidate staff line when long, a candidate bar of a stacked chord
/// symbol when short.
struct HorizontalLine: Sendable, Equatable {
    var y: Double
    var left: Double
    var right: Double
    var lineWidth: Double
    /// Index into `PageContent.paths` of the path, when it draws nothing else.
    var pathIndex: Int?
}

/// A filled shape with curved edges: a candidate tie or slur.
struct CurveShape: Sendable {
    var left: Double
    var right: Double
    var midY: Double
}

/// The glyphs and the classified paths of one page.
struct PageItems: Sendable {
    var glyphs: [PlacedGlyph]
    var horizontalLines: [HorizontalLine] = []
    /// Horizontal strokes too short for staff lines, each a path of its own.
    var shortHorizontalLines: [HorizontalLine] = []
    /// Every horizontal stroked line, also those that are part of a longer path, such as the
    /// bracket of a volta.
    var horizontalSegments: [HorizontalLine] = []
    var verticalLines: [VerticalLine] = []
    var beams: [Beam] = []
    var curves: [CurveShape] = []
    /// The stroked paths that consist of straight lines only, by index in `PageContent.paths`, with
    /// for each segment whether it is horizontal, and its y if it is.
    var straightStrokes: [Int: [Double?]] = [:]

    /// Lines straighter than this (in points) count as exactly horizontal or vertical.
    private static let straightnessTolerance = 0.3
    /// A staff line is longer than this, as a short staff of one measure at the end of a piece is;
    /// shorter horizontal strokes are ledger lines and the like.
    private static let minimumStaffLineLength = 60.0
    /// Strokes longer than this are no beams.
    private static let maximumBeamLength = 150.0
    /// Beams are wider than this, which keeps flags and accent wedges out.
    private static let minimumBeamWidth = 2.5
    /// A beam drawn as a filled rectangle is at least this thick (points); ledger lines are thinner.
    private static let minimumFilledBeamThickness = 1.2
    /// A slanted stroke thicker than this is a beam drawn as a thick line.
    private static let minimumStrokedBeamThickness = 1.5
    /// Glyphs whose baselines differ by less than this (points) are on one line of text.
    private static let sameBaselineTolerance = 0.3
    /// A gap in this range of font sizes between two glyphs drawn one after the other is a word space.
    private static let wordSpaceRange = 0.15..<0.8

    init(page: PageContent, fonts: MusicFontTable) {
        glyphs = page.glyphs.enumerated().map { index, glyph in
            let layout = fonts.layout(forFont: glyph.fontName)
            return PlacedGlyph(
                id: index,
                glyph: glyph,
                x: Double(glyph.origin.x),
                y: Double(glyph.origin.y),
                width: Double(glyph.advance),
                size: Double(glyph.fontSize),
                musicEntry: layout?.entries[glyph.text],
                isMusic: layout != nil
            )
        }
        for index in glyphs.indices.dropFirst() {
            glyphs[index].followsWordSpace = Self.isWordSpace(between: glyphs[index - 1], and: glyphs[index])
        }
        for (index, path) in page.paths.enumerated() {
            switch path.paint {
            case .stroke:
                classifyStroke(path, at: index)
            case .fill:
                classifyFill(path, at: index)
            case .fillAndStroke:
                // The reference implementation ignores these; notation software does not use them for notation.
                break
            }
        }
    }

    private mutating func classifyStroke(_ path: VectorPath, at pathIndex: Int) {
        let lineWidth = Double(path.lineWidth)
        let rows = path.segments.map { segment -> Double?? in
            guard case .line(let a, let b) = segment else {
                return nil
            }
            return abs(a.y - b.y) < Self.straightnessTolerance ? Double(a.y) : .some(nil)
        }
        if !rows.isEmpty, rows.allSatisfy({ $0 != nil }) {
            straightStrokes[pathIndex] = rows.compactMap(\.self)
        }
        for (segmentIndex, segment) in path.segments.enumerated() {
            guard case .line(let a, let b) = segment else {
                continue
            }
            let (ax, ay, bx, by) = (Double(a.x), Double(a.y), Double(b.x), Double(b.y))
            let length = abs(ax - bx)
            if abs(ay - by) < Self.straightnessTolerance && length > Self.straightnessTolerance {
                horizontalSegments.append(HorizontalLine(y: ay, left: min(ax, bx), right: max(ax, bx), lineWidth: lineWidth, pathIndex: pathIndex))
            }
            if abs(ay - by) < Self.straightnessTolerance && length > Self.minimumStaffLineLength {
                horizontalLines.append(HorizontalLine(y: ay, left: min(ax, bx), right: max(ax, bx), lineWidth: lineWidth))
            }
            if abs(ay - by) < Self.straightnessTolerance && length > Self.maximumBeamLength {
                continue
            }
            if abs(ay - by) < Self.straightnessTolerance && length > Self.straightnessTolerance && path.segments.count == 1 {
                shortHorizontalLines.append(HorizontalLine(
                    y: ay, left: min(ax, bx), right: max(ax, bx), lineWidth: lineWidth, pathIndex: pathIndex
                ))
            } else if length < Self.straightnessTolerance {
                verticalLines.append(VerticalLine(
                    x: ax,
                    top: min(ay, by),
                    bottom: max(ay, by),
                    lineWidth: lineWidth,
                    pathIndex: pathIndex,
                    segmentIndex: segmentIndex
                ))
            } else if lineWidth > Self.minimumStrokedBeamThickness
                && Self.minimumBeamWidth < length && length < Self.maximumBeamLength {
                let (leftX, leftY, rightX, rightY) = ax < bx ? (ax, ay, bx, by) : (bx, by, ax, ay)
                beams.append(Beam(leftX: leftX, rightX: rightX, leftY: leftY, rightY: rightY, thickness: lineWidth, pathIndex: pathIndex))
            }
        }
    }

    private mutating func classifyFill(_ path: VectorPath, at pathIndex: Int) {
        if path.segments.count == 1, let beam = Self.beam(drawnAs: path.segments[0], pathIndex: pathIndex) {
            beams.append(beam)
            return
        }
        var points: [CGPoint] = []
        var onlyLines = true
        var hasCurve = false
        for segment in path.segments {
            switch segment {
            case .line(let from, let to):
                points += [from, to]
            case .curve(let from, let control1, let control2, let to):
                points += [from, control1, control2, to]
                onlyLines = false
                hasCurve = true
            case .rectangle, .quad:
                // A rectangle or quad among other pieces makes the shape no beam.
                onlyLines = false
            }
        }
        guard !points.isEmpty else {
            return
        }
        if onlyLines {
            let xs = points.map { Double($0.x) }
            guard let left = xs.min(), let right = xs.max(), right - left >= Self.minimumBeamWidth else {
                return
            }
            beams.append(Beam(
                leftX: left,
                rightX: right,
                leftY: Self.meanY(of: points, nearX: left),
                rightY: Self.meanY(of: points, nearX: right),
                thickness: Self.endHeight(of: points, nearX: left, and: right),
                pathIndex: pathIndex
            ))
        } else if hasCurve {
            curves.append(CurveShape(
                left: Double(path.bounds.minX),
                right: Double(path.bounds.maxX),
                midY: (Double(path.bounds.minY) + Double(path.bounds.maxY)) / 2
            ))
        }
    }

    /// Whether `glyph`, drawn right after `previous`, starts a new word.
    ///
    /// PDFs often leave out the space characters between words and position each word on its own
    /// instead. Like MuPDF, and so the reference implementation, a gap of between 0.15 and 0.8 font
    /// sizes after the previous glyph on the same baseline counts as a space. A wider gap is no space:
    /// the glyph is read as the start of another line of text, so hyphens or other glyphs drawn into
    /// the gap later can still join it to the word before.
    private static func isWordSpace(between previous: PlacedGlyph, and glyph: PlacedGlyph) -> Bool {
        let gap = glyph.x - previous.right
        return abs(glyph.y - previous.y) < sameBaselineTolerance
            && wordSpaceRange.lowerBound * glyph.size < gap && gap < wordSpaceRange.upperBound * glyph.size
    }

    /// A beam drawn as one rectangle or one slanted four-sided shape: wider than tall, and thicker
    /// than a ledger line.
    private static func beam(drawnAs segment: VectorPath.Segment, pathIndex: Int) -> Beam? {
        let beam: Beam
        switch segment {
        case .rectangle(let rect):
            beam = Beam(
                leftX: Double(rect.minX),
                rightX: Double(rect.maxX),
                leftY: Double(rect.midY),
                rightY: Double(rect.midY),
                thickness: Double(rect.height),
                pathIndex: pathIndex
            )
        case .quad(let a, let b, let c, let d):
            // The corners are named in drawing order, not by position: the two leftmost make the left end.
            let corners = [a, b, c, d].sorted { $0.x < $1.x }
            beam = Beam(
                leftX: Double(corners[0].x),
                rightX: Double(corners[3].x),
                leftY: Double(corners[0].y + corners[1].y) / 2,
                rightY: Double(corners[2].y + corners[3].y) / 2,
                thickness: Double(abs(corners[0].y - corners[1].y)),
                pathIndex: pathIndex
            )
        case .line, .curve:
            return nil
        }
        let width = beam.rightX - beam.leftX
        guard minimumBeamWidth <= width, width < maximumBeamLength,
              minimumFilledBeamThickness <= beam.thickness, beam.thickness < width else {
            return nil
        }
        return beam
    }

    /// The larger of the heights of the two ends of a shape.
    private static func endHeight(of points: [CGPoint], nearX left: Double, and right: Double) -> Double {
        [left, right].map { x in
            let ys = points.filter { abs(Double($0.x) - x) < straightnessTolerance }.map { Double($0.y) }
            return (ys.max() ?? 0) - (ys.min() ?? 0)
        }.max() ?? 0
    }

    private static func meanY(of points: [CGPoint], nearX x: Double) -> Double {
        let ys = points.filter { abs(Double($0.x) - x) < straightnessTolerance }.map { Double($0.y) }
        return ys.reduce(0, +) / Double(ys.count)
    }
}
