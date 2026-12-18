/// Everything read for one staff, before staves are combined into measures.
struct StaffReading: Sendable {
    var staff: Staff
    /// Parallel to `staff.chords`: the text font of each chord symbol.
    var chordFaces: [String]
    /// Main music glyphs the font layout does not describe, in page order.
    var unknownGlyphs: [Glyph]

    /// Reads every staff of a page.
    ///
    /// - Parameter pageIndex: Zero-based index of the page.
    static func readStaves(on page: PageContent, pageIndex: Int, fonts: MusicFontTable) -> [StaffReading] {
        let items = PageItems(page: page, fonts: fonts)
        let staves = PageStaves(items: items)
        let partIndices = staves.partIndices()
        var rowBaselines: [Int: Double] = [:]
        var readings = staves.staves.indices.map { index in
            StaffReading(
                staffAt: index,
                pageIndex: pageIndex,
                partIndex: partIndices[index],
                items: items,
                staves: staves,
                fonts: fonts,
                rowBaselines: &rowBaselines
            )
        }
        assignLinePaths(of: items, to: &readings)
        readingLyricsBelowBands(of: items, staves: staves, partIndices: partIndices, into: &readings)
        releasingChordGlyphs(of: items, from: &readings)
        return readings
    }

    /// Reads the lyrics of a staff again with the text between its band and the next staff of its
    /// system: where staves stand close, as the voices of a vocal score do, the band of the next
    /// staff starts above the lyrics. What the next staff reads as its chord symbols or volta
    /// numbers stays with it.
    private static func readingLyricsBelowBands(
        of items: PageItems,
        staves: PageStaves,
        partIndices: [Int],
        into readings: inout [StaffReading]
    ) {
        // Text below a staff ends this far (points) above the next staff.
        let clearance = 2.0
        for index in readings.indices.dropLast() where partIndices[index + 1] > 0 {
            let band = staves.band(ofStaffAt: index)
            let lines = staves.staves[index]
            let next = readings[index + 1].staff
            let claimed = Set(next.chords.flatMap(\.pageGlyphIndices) + next.voltas.flatMap(\.pageGlyphIndices))
            let extra = items.glyphs.filter { glyph in
                glyph.y > band.upperBound && glyph.y < next.lines.top - clearance && !glyph.isMusic && glyph.text != " "
                    && !claimed.contains(glyph.id)
            }
            guard !extra.isEmpty else {
                continue
            }
            let below = TextBelow(glyphs: StaffGlyphs(page: items, staff: lines, band: band), staff: lines, extra: extra)
            readings[index].staff.lyrics = below.lyrics
            readings[index].staff.lyricLines = below.lyricLines
        }
    }

    /// Takes the glyphs of chord symbols out of the lyrics of other staves: a raised chord suffix
    /// above the band of its staff lies in the band of the staff above, which reads it as a syllable.
    private static func releasingChordGlyphs(of items: PageItems, from readings: inout [StaffReading]) {
        let claimed = Set(readings.flatMap { $0.staff.chords.flatMap(\.pageGlyphIndices) })
        let claimedGlyphs = items.glyphs.filter { claimed.contains($0.id) }
        guard !claimedGlyphs.isEmpty else {
            return
        }
        for index in readings.indices {
            readings[index].staff.lyrics.removeAll { syllable in
                claimedGlyphs.contains { glyph in
                    abs(glyph.x - syllable.left) < 0.01 && abs(glyph.right - syllable.right) < 0.01
                        && abs(glyph.y - syllable.y) < 0.01
                }
            }
            readings[index].staff.lyricLines = readings[index].staff.lyricLines.compactMap { line in
                var line = line
                line.pageGlyphIndices.removeAll { claimed.contains($0) }
                return line.pageGlyphIndices.isEmpty ? nil : line
            }
        }
    }

    /// The bar of each stacked chord symbol: a short horizontal stroke between the baseline of the
    /// upper row and the top of the bass, overlapping both rows.
    private static func findingBars(of chords: [PlacedChord], among lines: [HorizontalLine]) -> [PlacedChord] {
        chords.map { chord in
            guard var stack = chord.stack, chord.glyphs.indices.contains(stack.bassStart) else {
                return chord
            }
            let upper = chord.glyphs[..<stack.bassStart]
            let bass = chord.glyphs[stack.bassStart...]
            guard let upperBaseline = upper.map({ Double($0.origin.y) }).max(),
                  let bassGlyph = bass.first,
                  let left = upper.map({ Double($0.origin.x) }).min(),
                  let right = upper.map({ Double($0.origin.x + $0.advance) }).max()
            else {
                return chord
            }
            let bassTop = Double(bassGlyph.origin.y) - 0.75 * Double(bassGlyph.fontSize)
            stack.bar = lines.first { line in
                line.y > upperBaseline - 0.5 && line.y < bassTop && line.left < right && left < line.right
            }
            var chord = chord
            chord.stack = stack
            return chord
        }
    }

    /// The paths that draw nothing but staff lines and barlines: stroked straight lines, each on a
    /// line of a staff or a barline the reading found. A path goes to every staff whose lines or
    /// barlines it draws.
    private static func assignLinePaths(of items: PageItems, to readings: inout [StaffReading]) {
        // A horizontal line lies on a staff line within this distance (points).
        let tolerance = 0.3
        let barlineSegments = readings.map { reading in
            Set(reading.staff.source.barlines.map { [$0.pathIndex, $0.segmentIndex] })
        }
        let allBarlineSegments = barlineSegments.reduce(into: Set<[Int]>()) { $0.formUnion($1) }
        for (pathIndex, rows) in items.straightStrokes {
            let onStaves = rows.map { y in
                y.map { y in
                    readings.indices.filter { index in
                        let lines = readings[index].staff.lines
                        return (0..<5).contains { abs(lines.y(ofStaffPosition: 2 * $0) - y) < tolerance }
                    }
                }
            }
            let isLinesOnly = rows.indices.allSatisfy { segment in
                if let staves = onStaves[segment] {
                    return !staves.isEmpty
                }
                return allBarlineSegments.contains([pathIndex, segment])
            }
            guard isLinesOnly else {
                continue
            }
            let hasStaffLine = rows.contains { $0 != nil }
            for index in readings.indices {
                let drawsLine = onStaves.contains { $0?.contains(index) ?? false }
                let drawsBarline = rows.indices.contains { barlineSegments[index].contains([pathIndex, $0]) }
                if hasStaffLine, drawsLine || drawsBarline {
                    readings[index].staff.source.staffLinePathIndices.insert(pathIndex)
                } else if !hasStaffLine, drawsBarline {
                    readings[index].staff.source.barlinePathIndices.insert(pathIndex)
                }
            }
        }
    }

    /// Whether a volta number has the line of its bracket over it, which tells it from a verse
    /// number in front of the lyrics of the staff above.
    private static func hasBracket(_ volta: Volta, among items: PageItems, spacing: Double) -> Bool {
        guard let number = volta.pageGlyphIndices.first.map({ items.glyphs[$0] }) else {
            return false
        }
        let middle = number.x + number.width / 2
        let top = number.y - number.size
        return items.horizontalSegments.contains { line in
            line.left <= middle && middle <= line.right && line.y < number.y - number.size / 2 && line.y > top - Self.bracketReach * spacing
        }
    }

    /// The line of a volta bracket lies at most this many line spacings above the top of its number.
    private static let bracketReach = 1.5

    private init(
        staffAt index: Int,
        pageIndex: Int,
        partIndex: Int,
        items: PageItems,
        staves: PageStaves,
        fonts: MusicFontTable,
        rowBaselines: inout [Int: Double]
    ) {
        let lines = staves.staves[index]
        let band = staves.band(ofStaffAt: index)
        let glyphs = StaffGlyphs(page: items, staff: lines, band: band)
        let main = glyphs.main
        let barlines = StaffBarlines(staff: lines, page: items, staves: staves)
        let signatures = StaffSignatures(main: main, staff: lines, barlines: barlines.positions)
        let repeats = RepeatDots(main: main, staff: lines, thickLinePositions: barlines.thickLinePositions)
        let notes = StaffNotes(
            main: main,
            staff: lines,
            signatures: signatures,
            repeatDotIndices: repeats.glyphIndices,
            noteheadFontSize: glyphs.noteheadFontSize,
            page: items,
            staves: staves
        )
        // Raised chord suffixes reach at most this far (points) above the band of their letter.
        let overhangReach = 12.0
        let overhang = items.glyphs.filter { glyph in
            !glyph.isMusic && glyph.text != " " && glyph.y < band.lowerBound && glyph.y > band.lowerBound - overhangReach
        }
        let above = TextAbove(
            glyphs: glyphs,
            staff: lines,
            overhang: overhang,
            bandTop: band.lowerBound,
            rowBaselines: &rowBaselines
        )
        let below = TextBelow(glyphs: glyphs, staff: lines)

        staff = Staff(
            pageIndex: pageIndex,
            partIndex: partIndex,
            lines: lines,
            barlinePositions: barlines.positions,
            clef: signatures.clef,
            printedFifths: signatures.fifths,
            fifths: signatures.fifths,
            keyChanges: signatures.keyChanges,
            timeSignature: signatures.timeSignature(before: notes.events.first?.x ?? lines.right),
            timeSignatures: signatures.timeSignatures,
            printedMeasureNumber: below.printedMeasureNumber,
            chords: Self.findingBars(of: above.chords, among: items.shortHorizontalLines),
            labels: above.labels,
            voltas: above.voltas.filter { Self.hasBracket($0, among: items, spacing: lines.spacing) },
            repeats: repeats.signs,
            lyrics: below.lyrics,
            lyricLines: below.lyricLines,
            events: notes.events,
            source: StaffSource(
                glyphs: main.map { SourceGlyph(glyph: $0.glyph, symbol: $0.symbol, pageGlyphIndex: $0.id) },
                clefGlyphIndex: signatures.clefGlyphIndex,
                keySignatureGlyphIndices: signatures.keySignatureGlyphIndices,
                timeSignatureGlyphIndices: signatures.timeSignatureGlyphIndices,
                commonTimeGlyphIndices: signatures.commonTimeGlyphIndices,
                repeatDotGlyphIndices: repeats.glyphIndices.sorted(),
                musicFontSize: glyphs.musicFontSize,
                noteheadFontSize: glyphs.noteheadFontSize,
                stems: notes.stems,
                barlines: barlines.lines
            )
        )
        chordFaces = above.chordFaces
        unknownGlyphs = main.filter { $0.symbol == nil }.map(\.glyph)
    }
}
