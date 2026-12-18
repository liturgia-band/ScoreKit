/// Reads sheet music from the contents of vector PDF pages exported by notation software.
///
/// Staves, barlines, stems and beams come from the vector paths; clefs, noteheads, rests, flags,
/// accidentals and dots from the glyphs of a music font; chord symbols, labels and lyrics from text.
/// There is no image recognition, so a scanned page cannot be read.
public struct ScoreReader: Sendable {
    private let fonts = MusicFontTable.standard

    /// Creates a reader for the music font layouts it knows.
    public init() {}

    /// Reads the pages of one score.
    ///
    /// Measures whose notes do not add up to the time signature are no error; they are listed in
    /// `Score.diagnostics`, together with music font glyphs the reader does not know.
    ///
    /// - Throws: `ScoreReadingError` when the pages hold no notation the reader understands.
    public func read(_ pages: [PageContent]) throws(ScoreReadingError) -> Score {
        var readings = pages.enumerated().flatMap { pageIndex, page in
            StaffReading.readStaves(on: page, pageIndex: pageIndex, fonts: fonts)
        }
        guard !readings.isEmpty else {
            throw .noStaves
        }
        guard pages.contains(where: { $0.glyphs.contains { fonts.layout(forFont: $0.fontName) != nil } }) else {
            throw .noMusicFont(staffCount: readings.count)
        }
        let unknownGlyphs = Self.count(readings.flatMap(\.unknownGlyphs))
        guard readings.contains(where: { !$0.staff.events.isEmpty }) else {
            throw .noNotesRecognized(staffCount: readings.count, unknownGlyphs: unknownGlyphs)
        }

        ChordFaceFilter.apply(to: &readings)
        CueSizes.apply(to: &readings)
        var staves = readings.map(\.staff)
        Self.carryKeySignatures(in: &staves)
        let measures = MeasureBuilder(staves: staves).measures
        let mismatches = measures.indices
            .filter { !measures[$0].isComplete }
            .map { DurationMismatch(measureIndex: $0, expected: measures[$0].expectedLength, actual: measures[$0].length) }
        var score = Score(
            staves: staves,
            measures: measures,
            diagnostics: ScoreDiagnostics(durationMismatches: mismatches, unknownGlyphs: unknownGlyphs)
        )
        score.keyStatements = pages.enumerated().flatMap { pageIndex, page in
            KeyStatement.find(on: page, pageIndex: pageIndex, fonts: fonts)
        }
        return score
    }

    /// A staff that prints no key signature keeps the last one of the previous staff with the same
    /// part index, which may be a key change on that staff. A key signature of only naturals counts as
    /// printed: it cancels the previous key.
    private static func carryKeySignatures(in staves: inout [Staff]) {
        var keys: [Int: Int] = [:]
        for index in staves.indices {
            let staff = staves[index]
            if staff.printedFifths != 0 || !staff.source.keySignatureGlyphIndices.isEmpty || keys[staff.partIndex] == nil {
                keys[staff.partIndex] = staff.printedFifths
            }
            staves[index].fifths = keys[staff.partIndex] ?? staff.printedFifths
            if let change = staff.keyChanges.last {
                keys[staff.partIndex] = change.fifths
            }
        }
    }

    /// Unknown glyphs counted by text and font, in order of first appearance.
    private static func count(_ glyphs: [Glyph]) -> [UnknownGlyph] {
        var counted: [UnknownGlyph] = []
        var positions: [[String]: Int] = [:]
        for glyph in glyphs {
            let key = [glyph.text, glyph.fontName]
            if let position = positions[key] {
                counted[position].count += 1
            } else {
                positions[key] = counted.count
                counted.append(UnknownGlyph(text: glyph.text, fontName: glyph.fontName, count: 1))
            }
        }
        return counted
    }
}
