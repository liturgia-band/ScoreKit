/// Barlines of a staff and the measure boundaries they make.
struct StaffBarlines: Sendable {
    /// The vertical lines that are barlines of this staff, in page order.
    var lines: [VerticalLine]
    /// Measure boundaries, left to right.
    var positions: [Double]
    /// x of thick vertical lines across the staff: the heavy line of a repeat or final barline.
    var thickLinePositions: [Double]

    /// Barlines closer than this (points) are one double or final barline.
    private static let doubleBarlineWidth = 7.0
    /// A first barline further than this from the start of the staff leaves a measure before it.
    private static let staffStartTolerance = 3.0
    /// Vertical lines thicker than this are heavy barlines.
    private static let thickLineWidth = 1.5

    init(staff: StaffLines, page: PageItems, staves: PageStaves) {
        lines = page.verticalLines.filter { staves.isBarline($0, of: staff) }
        var positions: [Double] = []
        for x in lines.map(\.x).sorted() where positions.last.map({ x - $0 >= Self.doubleBarlineWidth }) ?? true {
            positions.append(x)
        }
        if positions.first.map({ $0 > staff.left + Self.staffStartTolerance }) ?? true {
            positions.insert(staff.left, at: 0)
        }
        self.positions = positions
        thickLinePositions = page.verticalLines
            .filter {
                $0.lineWidth > Self.thickLineWidth
                    && $0.top < staff.top + staff.spacing
                    && $0.bottom > staff.bottom - staff.spacing
            }
            .map(\.x)
    }
}

/// Repeat signs: two dots in the middle two spaces of the staff, beside a thick barline.
///
/// The dots of a dotted chord can stand in the same two spaces, so the thick line decides; a third dot
/// right above or below the pair also marks the dots of a chord.
struct RepeatDots: Sendable {
    /// Indices into the main glyphs of the dots that form repeat signs.
    var glyphIndices: Set<Int>
    var signs: [RepeatSign]

    /// The dots of a pair share their x within this (points)...
    private static let alignmentTolerance = 0.3
    /// ...and lie within this share of a line spacing of the middle of their space.
    private static let spaceTolerance = 0.3
    /// The dots stand within this many line spacings of the thick line of the repeat barline.
    private static let thickLineReachInSpacings = 3.0

    init(main: [PlacedGlyph], staff: StaffLines, thickLinePositions: [Double]) {
        let dots = main.indices.filter { main[$0].symbol == .dot }
        func isAligned(_ a: Int, _ b: Int) -> Bool {
            abs(main[a].x - main[b].x) < Self.alignmentTolerance
        }
        func isInSpace(_ dot: Int, spacesBelowTop space: Double) -> Bool {
            abs((main[dot].y - staff.top) / staff.spacing - space) < Self.spaceTolerance
        }
        var glyphIndices = Set<Int>()
        var signs: [RepeatSign] = []
        for upper in dots where isInSpace(upper, spacesBelowTop: 1.5) {
            let x = main[upper].x
            guard let lower = dots.first(where: { isAligned($0, upper) && isInSpace($0, spacesBelowTop: 2.5) }),
                  let nearest = thickLinePositions.min(by: { abs($0 - x) < abs($1 - x) }),
                  abs(nearest - x) < Self.thickLineReachInSpacings * staff.spacing,
                  !dots.contains(where: { isAligned($0, upper) && $0 != upper && $0 != lower }),
                  !signs.contains(where: { abs(x - $0.x) < Self.alignmentTolerance }) else {
                continue
            }
            glyphIndices.formUnion([upper, lower])
            // Dots to the right of the thick line open a repeat; dots to its left close one.
            signs.append(RepeatSign(x: x, direction: x > nearest ? .forward : .backward))
        }
        self.glyphIndices = glyphIndices
        self.signs = signs
    }
}
