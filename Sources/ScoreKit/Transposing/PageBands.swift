import CoreGraphics

/// A page cut into horizontal bands that each move up or down by their own distance, to make room
/// between staves without setting anything on the page again.
///
/// A cut runs across the page from edge to edge in steps, through rows without ink: where the lyrics
/// of a staff and the notes of the staff below stand side by side at the same height, it passes
/// between them. Only vertical strokes, such as barlines, and the brace or bracket at the start of a
/// system cross a cut. Everything inside a band moves with it; what crosses a cut is stretched over
/// the room the cut opens, or shortened where it closes.
struct PageBands: Equatable {
    /// A level stretch of a cut: from `left` to `right` at `y`, in the middle of the rows `free`
    /// that hold no ink there, in the original page's coordinates.
    struct Step: Equatable {
        var left: Double
        var right: Double
        var y: Double
        var free: ClosedRange<Double>
    }

    /// A cut across the page: its steps, left to right, from edge to edge.
    struct Cut: Equatable {
        var steps: [Step]

        /// The height of the cut at x.
        func y(at x: Double) -> Double {
            (steps.first { x < $0.right } ?? steps.last)?.y ?? 0
        }
    }

    /// The cuts, top to bottom.
    private(set) var cuts: [Cut]
    /// How far each band moves down (negative: up): one more than there are cuts.
    private(set) var offsets: [Double]

    /// The bands of a page that does not change.
    static let identity = PageBands(cuts: [], offsets: [0])

    /// Bands between `cuts`, moved by `offsets`; neighbouring bands that move alike are joined.
    init(cuts: [Cut], offsets: [Double]) {
        var joinedCuts: [Cut] = []
        var joinedOffsets = [offsets.first ?? 0]
        for (cut, offset) in zip(cuts, offsets.dropFirst()) where abs(offset - (joinedOffsets.last ?? 0)) > Self.tolerance {
            joinedCuts.append(cut)
            joinedOffsets.append(offset)
        }
        self.cuts = joinedCuts
        self.offsets = joinedOffsets
    }

    /// Offsets closer than this (points) count as the same.
    private static let tolerance = 0.01

    var isIdentity: Bool {
        cuts.isEmpty && abs(offsets.first ?? 0) <= Self.tolerance
    }

    /// The band a point of the original page lies in.
    private func band(at point: CGPoint) -> Int {
        cuts.firstIndex { Double(point.y) < $0.y(at: Double(point.x)) } ?? cuts.count
    }

    /// Where a point of the original page ends up.
    func moved(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: point.y + CGFloat(offsets[band(at: point)]))
    }

    /// The page as it looks with the bands moved: glyphs and paths moved with the band they lie
    /// in; the points of a path through a cut each with its own band.
    func moved(_ page: PageContent) -> PageContent {
        guard !isIdentity else {
            return page
        }
        var moved = page
        moved.glyphs = page.glyphs.map { glyph in
            let anchor = glyph.outline.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? glyph.origin
            let offset = CGFloat(offsets[band(at: anchor)])
            var glyph = glyph
            glyph.origin.y += offset
            glyph.outline = glyph.outline.map { $0.applying(CGAffineTransform(translationX: 0, y: offset)) }
            glyph.drawing = glyph.drawing?.translated(by: CGVector(dx: 0, dy: offset))
            return glyph
        }
        moved.paths = page.paths.map { path in
            let bands = Set(path.points.map(band(at:)))
            if bands.count == 1, let only = bands.first {
                return path.applying(CGAffineTransform(translationX: 0, y: CGFloat(offsets[only])))
            }
            return stretched(path)
        }
        return moved
    }

    /// A path through a cut, each point moved with its own band.
    private func stretched(_ path: VectorPath) -> VectorPath {
        var path = path
        path.segments = path.segments.map { segment in
            switch segment {
            case let .line(from, to):
                .line(from: moved(from), to: moved(to))
            case let .curve(from, control1, control2, to):
                .curve(from: moved(from), control1: moved(control1), control2: moved(control2), to: moved(to))
            case let .rectangle(rect):
                .rectangle(CGRect(
                    origin: moved(rect.origin),
                    size: CGSize(width: rect.width, height: moved(CGPoint(x: rect.minX, y: rect.maxY)).y - moved(rect.origin).y)
                ))
            case let .quad(upperLeft, upperRight, lowerLeft, lowerRight):
                .quad(upperLeft: moved(upperLeft), upperRight: moved(upperRight), lowerLeft: moved(lowerLeft), lowerRight: moved(lowerRight))
            }
        }
        let ys = path.points.map(\.y)
        let top = ys.min() ?? path.bounds.minY
        let bottom = ys.max() ?? path.bounds.maxY
        path.bounds = CGRect(x: path.bounds.minX, y: top, width: path.bounds.width, height: bottom - top)
        return path
    }

    // MARK: Drawing

    /// A band of the original page as it is drawn: moved down by `offset`, and shown only inside
    /// `area` of the moved page.
    struct Band {
        var area: CGPath
        var offset: Double
    }

    /// The bands as they are drawn on a page of the given size. Where a cut opens, each band is
    /// shown up to the cut, and seams fill the room between; where it closes, the bands meet in the
    /// middle of the free rows that remain between them.
    func bands(width: Double, height: Double) -> [Band] {
        // The line between two bands on the moved page, step by step: the upper band shows above
        // `upper`, the lower one below `lower`.
        let borders = cuts.indices.map { index -> [(left: Double, right: Double, upper: Double, lower: Double)] in
            let (above, below) = (offsets[index], offsets[index + 1])
            return cuts[index].steps.map { step in
                if below > above {
                    return (step.left, step.right, step.y + above, step.y + below)
                }
                let top = max(step.free.lowerBound + above, step.y + below)
                let bottom = min(step.free.upperBound + below, step.y + above)
                let middle = (top + bottom) / 2
                return (step.left, step.right, middle, middle)
            }
        }
        return offsets.indices.map { index in
            let area = CGMutablePath()
            if index == 0 {
                area.move(to: CGPoint(x: 0, y: 0))
                area.addLine(to: CGPoint(x: width, y: 0))
            } else {
                // Along the cut above, left to right.
                let steps = borders[index - 1]
                for (number, step) in steps.enumerated() {
                    let start = CGPoint(x: number == 0 ? 0 : step.left, y: step.lower)
                    if number == 0 {
                        area.move(to: start)
                    } else {
                        area.addLine(to: start)
                    }
                    area.addLine(to: CGPoint(x: number == steps.count - 1 ? width : step.right, y: step.lower))
                }
            }
            if index == cuts.count {
                area.addLine(to: CGPoint(x: width, y: height))
                area.addLine(to: CGPoint(x: 0, y: height))
            } else {
                // Along the cut below, right to left.
                let steps = borders[index]
                for (number, step) in steps.enumerated().reversed() {
                    area.addLine(to: CGPoint(x: number == steps.count - 1 ? width : step.right, y: step.upper))
                    area.addLine(to: CGPoint(x: number == 0 ? 0 : step.left, y: step.upper))
                }
            }
            area.closeSubpath()
            return Band(area: area, offset: offsets[index])
        }
    }

    /// A strip of the original page along a step of a cut that opens, and where it goes: stretched
    /// from just above the cut in the upper band to just below it in the lower one, so that vertical
    /// strokes through the cut run on without a gap.
    struct Seam {
        var left: Double
        var right: Double
        var source: ClosedRange<Double>
        var target: ClosedRange<Double>
    }

    /// The strips stretched over the cuts that open.
    var seams: [Seam] {
        cuts.indices.flatMap { index -> [Seam] in
            let (above, below) = (offsets[index], offsets[index + 1])
            guard below > above else {
                return []
            }
            return cuts[index].steps.map { step in
                let reach = min(Self.seamReach, (step.y - step.free.lowerBound) / 2, (step.free.upperBound - step.y) / 2)
                return Seam(
                    left: step.left,
                    right: step.right,
                    source: (step.y - reach)...(step.y + reach),
                    target: (step.y - reach + above)...(step.y + reach + below)
                )
            }
        }
    }

    /// How far (points) a seam reaches into the bands on either side of its cut, at most.
    private static let seamReach = 0.25
}
