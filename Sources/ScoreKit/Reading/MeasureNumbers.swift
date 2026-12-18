/// Numbers the measures of each part as the score counts them: bar by bar between the barlines of
/// its staves, so that bars without notes count too, from the number printed at the start of a
/// staff where there is one. A pickup gets no number; the count starts at 1 after it, or after the
/// number printed on its staff. First and second endings are bars like any other, each with its
/// own number. A bar before the first barline of a staff that holds only the clef, key and time
/// signatures is no measure.
enum MeasureNumbers {
    static func assign(to measures: inout [Measure], staves: [Staff]) {
        var indices: [Int: [Double: Int]] = [:]
        for (index, measure) in measures.enumerated() {
            indices[measure.staffIndex, default: [:]][measure.left] = index
        }
        for part in Set(staves.map(\.partIndex)) {
            var next = 1
            var isFirstBar = true
            for (staffIndex, staff) in staves.enumerated() where staff.partIndex == part {
                if let printed = staff.printedMeasureNumber {
                    next = printed
                }
                for (barIndex, left) in staff.barlinePositions.dropLast().enumerated() {
                    let index = indices[staffIndex]?[left]
                    if barIndex == 0, index == nil, Self.holdsOnlySignatures(staff) {
                        continue
                    }
                    if isFirstBar, let index, measures[index].isPickup {
                        // The pickup counts only when its staff prints a number, which is its own.
                        next = staff.printedMeasureNumber.map { $0 + 1 } ?? next
                    } else {
                        if let index {
                            measures[index].number = next
                        }
                        next += 1
                    }
                    isFirstBar = false
                }
            }
        }
    }

    /// Whether the first bar of a staff is no measure but the clef, key and time signature before
    /// a barline, as a start repeat after the signatures draws one.
    private static func holdsOnlySignatures(_ staff: Staff) -> Bool {
        let source = staff.source
        let signatures = [source.clefGlyphIndex].compactMap(\.self) + source.keySignatureGlyphIndices
            + source.timeSignatureGlyphIndices + source.commonTimeGlyphIndices
        let end = signatures.map { Double(source.glyphs[$0].glyph.origin.x + source.glyphs[$0].glyph.advance) }.max() ?? staff.lines.left
        let positions = staff.barlinePositions
        return positions.count > 1 && positions[1] <= end + Self.signatureReach * staff.lines.spacing
    }

    /// A barline this many line spacings after the signatures at most closes no measure.
    private static let signatureReach = 2.0
}
