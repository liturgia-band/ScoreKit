/// Sheet music as read from the pages of a vector PDF.
public struct Score: Sendable, Equatable {
    /// Every five-line staff, page by page and top to bottom.
    public var staves: [Staff]
    /// Every measure that holds at least one note or rest, staff by staff and left to right.
    public var measures: [Measure]
    /// What the reader could not make sense of.
    public var diagnostics: ScoreDiagnostics
    /// Text that states the key, such as `Key: F` in a header.
    var keyStatements: [KeyStatement] = []

    /// Creates a score from its parts.
    public init(staves: [Staff], measures: [Measure], diagnostics: ScoreDiagnostics) {
        self.staves = staves
        self.measures = measures
        self.diagnostics = diagnostics
    }
}

/// Problems found while reading that did not stop the reader.
public struct ScoreDiagnostics: Sendable, Equatable {
    /// Measures whose notes and rests do not add up to the length the time signature asks for.
    public var durationMismatches: [DurationMismatch]
    /// Glyphs of a music font that the font layout does not describe, in order of first appearance.
    public var unknownGlyphs: [UnknownGlyph]

    /// Creates diagnostics; both lists default to empty.
    public init(durationMismatches: [DurationMismatch] = [], unknownGlyphs: [UnknownGlyph] = []) {
        self.durationMismatches = durationMismatches
        self.unknownGlyphs = unknownGlyphs
    }
}

/// A measure whose contents are longer or shorter than its time signature.
public struct DurationMismatch: Sendable, Equatable {
    /// Index into `Score.measures`.
    public var measureIndex: Int
    /// Length the time signature asks for, in whole notes.
    public var expected: Fraction
    /// Length of the notes and rests that were read, in whole notes.
    public var actual: Fraction

    /// Creates a mismatch report for one measure.
    public init(measureIndex: Int, expected: Fraction, actual: Fraction) {
        self.measureIndex = measureIndex
        self.expected = expected
        self.actual = actual
    }
}

/// A glyph of a music font that the reader skipped.
public struct UnknownGlyph: Sendable, Hashable {
    /// The glyph as Unicode text, as the font's encoding decodes it.
    public var text: String
    /// PostScript name of the music font.
    public var fontName: String
    /// How often the glyph was seen. A glyph between two staves can be counted once for each.
    public var count: Int

    /// Creates a count for one unknown glyph.
    public init(text: String, fontName: String, count: Int) {
        self.text = text
        self.fontName = fontName
        self.count = count
    }
}

/// Why pages could not be read as sheet music.
public enum ScoreReadingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// No page holds a five-line staff drawn as vector lines; a scanned page looks like this.
    case noStaves
    /// The pages have staves, but no glyph is set in a music font the reader knows.
    case noMusicFont(staffCount: Int)
    /// The pages have staves and music font glyphs, but not a single note or rest was recognised:
    /// the music font is laid out differently from what the reader knows.
    case noNotesRecognized(staffCount: Int, unknownGlyphs: [UnknownGlyph])

    /// A sentence describing the problem.
    public var description: String {
        switch self {
        case .noStaves:
            "The pages hold no staves drawn as vector lines."
        case .noMusicFont(let staffCount):
            "The pages hold \(staffCount) staves but no glyphs of a known music font."
        case .noNotesRecognized(let staffCount, let unknownGlyphs):
            "The pages hold \(staffCount) staves but no recognisable notes or rests "
                + "(\(unknownGlyphs.count) kinds of unknown music glyphs)."
        }
    }
}
