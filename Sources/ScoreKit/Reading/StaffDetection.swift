/// Finding five-line staves among the horizontal lines of a page, and the relations between them.
struct PageStaves: Sendable {
    var staves: [StaffLines]
    private var verticalLines: [VerticalLine]

    /// Five lines form a staff when their gaps differ by less than this (points).
    private static let gapTolerance = 0.2
    /// Plausible distances between staff lines, in points.
    private static let spacingRange = 3.0...12.0
    /// A barline or bracket ends this close (points) to the outer line of a staff.
    static let edgeTolerance = 0.8

    init(items: PageItems) {
        staves = Self.detect(in: items.horizontalLines)
        verticalLines = items.verticalLines
    }

    /// Runs of five equally spaced horizontal lines, top to bottom.
    private static func detect(in lines: [HorizontalLine]) -> [StaffLines] {
        // Lines are grouped by y rounded to hundredths; when several share a y, the longest sets the
        // extent, and of equally long ones the last.
        var extents: [Double: HorizontalLine] = [:]
        for line in lines {
            let y = line.y.roundedToHundredths
            if extents[y].map({ $0.right - $0.left <= line.right - line.left }) ?? true {
                extents[y] = line
            }
        }
        let ys = extents.keys.sorted()
        var staves: [StaffLines] = []
        var index = 0
        while index + 4 < ys.count {
            let gaps = (0..<4).map { ys[index + $0 + 1] - ys[index + $0] }
            // Strict bounds, as in the reference: `3 < gap < 12`.
            if let widest = gaps.max(), let narrowest = gaps.min(), widest - narrowest < gapTolerance,
               gaps[0] > spacingRange.lowerBound, gaps[0] < spacingRange.upperBound,
               let first = extents[ys[index]] {
                staves.append(StaffLines(
                    top: ys[index],
                    spacing: gaps.reduce(0, +) / 4,
                    bottom: ys[index + 4],
                    left: first.left,
                    right: first.right,
                    lineWidth: first.lineWidth == 0 ? 0.4 : first.lineWidth
                ))
                index += 5
            } else {
                index += 1
            }
        }
        return staves
    }

    /// Whether a vertical line runs from the top to the bottom of `staff` and starts and ends on staff edges.
    func isBarline(_ line: VerticalLine, of staff: StaffLines) -> Bool {
        line.top <= staff.top + Self.edgeTolerance
            && line.bottom >= staff.bottom - Self.edgeTolerance
            && staves.contains { abs(line.top - $0.top) < Self.edgeTolerance }
            && staves.contains { abs(line.bottom - $0.bottom) < Self.edgeTolerance }
    }

    /// Whether a vertical line is a barline of any staff on the page.
    func isBarlineOfAnyStaff(_ line: VerticalLine) -> Bool {
        staves.contains { isBarline(line, of: $0) }
    }

    /// Part index of every staff: staves joined to the one above by a vertical line count up from 0.
    func partIndices() -> [Int] {
        var indices: [Int] = []
        for (index, staff) in staves.enumerated() {
            let joined = index > 0 && verticalLines.contains {
                $0.top <= staves[index - 1].top + Self.edgeTolerance && $0.bottom >= staff.bottom - Self.edgeTolerance
            }
            indices.append(joined ? (indices.last ?? 0) + 1 : 0)
        }
        return indices
    }

    /// The vertical band of the page whose glyphs belong to the staff at `index`: up to 45 points above
    /// and below, but not further than about half way to the neighbouring staves.
    func band(ofStaffAt index: Int) -> ClosedRange<Double> {
        let staff = staves[index]
        // How far into the gap above a staff its own chord symbols may reach, and how far into the gap
        // below its lyrics may reach; the rest of each gap belongs to the neighbour.
        let maximumReach = 45.0
        let reachAboveIntoGap = 34.0
        let reachBelowIntoGap = 22.0
        var top = staff.top - maximumReach
        if index > 0 {
            let gapAbove = staff.top - staves[index - 1].bottom
            top = max(top, staff.top - gapAbove + min(reachAboveIntoGap, gapAbove / 2))
        }
        var bottom = staff.bottom + maximumReach
        if index + 1 < staves.count {
            let gapBelow = staves[index + 1].top - staff.bottom
            bottom = min(bottom, staff.bottom + gapBelow - min(reachBelowIntoGap, gapBelow / 2))
        }
        return top...bottom
    }
}
