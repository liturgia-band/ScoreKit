import CoreGraphics

/// One five-line staff on one line of a page, with everything the reader found on and around it.
///
/// All coordinates are in page points, y growing downwards, as in `PageContent`.
public struct Staff: Sendable, Equatable {
    /// Zero-based index of the page in the pages that were read.
    public var pageIndex: Int
    /// Position within a group of staves joined by a barline: 0 for the top staff (in a piano-vocal score,
    /// the voice), 1 and 2 for the staves below it (the piano). A staff on its own has index 0.
    public var partIndex: Int
    /// Where the five lines are.
    public var lines: StaffLines
    /// Measure boundaries from left to right: the barlines, with the start of the staff added when the
    /// first barline is not there. Barlines closer together than a double barline count once.
    public var barlinePositions: [Double]
    /// The clef printed at the start of the staff, if any.
    public var clef: Clef?
    /// Sharps (positive) or flats (negative) in the key signature printed on this staff.
    public var printedFifths: Int
    /// The key signature in force at the start of this staff: the printed one, or, when the staff
    /// prints none, the last one of the previous staff with the same part index, a key change on that
    /// staff included.
    public var fifths: Int
    /// Key signatures printed after a barline, left to right: a change of key inside the staff, or one
    /// after its last barline that announces the key of the next staff.
    public var keyChanges: [KeyChange]
    /// The time signature printed at the start of this staff, before its first note or rest, if any.
    public var timeSignature: TimeSignature?
    /// Every time signature printed on this staff, left to right, the one at its start included. A
    /// signature printed after a barline holds from there on, for all staves of the system.
    public var timeSignatures: [PlacedTimeSignature]
    /// The measure number printed in italics below the start of the staff, if any.
    public var printedMeasureNumber: Int?
    /// Chord symbols above the staff, left to right.
    public var chords: [PlacedChord]
    /// Section labels above the staff, such as rehearsal marks.
    public var labels: [SectionLabel]
    /// Numbers of volta brackets above the staff.
    public var voltas: [Volta]
    /// Repeat signs on the staff, left to right.
    public var repeats: [RepeatSign]
    /// Lyric syllables and hyphens below the staff.
    public var lyrics: [LyricSyllable]
    /// The lines of lyrics below the staff, top to bottom.
    public var lyricLines: [LyricLine]
    /// Notes, rests and rhythm slashes, left to right.
    public var events: [StaffEvent]
    /// The page geometry the staff was read from.
    public var source: StaffSource

    /// Creates a staff from its parts; one built by hand has no page geometry unless it is given
    /// the `source` of a staff that was read.
    public init(
        pageIndex: Int,
        partIndex: Int = 0,
        lines: StaffLines,
        barlinePositions: [Double],
        clef: Clef? = nil,
        printedFifths: Int = 0,
        fifths: Int = 0,
        keyChanges: [KeyChange] = [],
        timeSignature: TimeSignature? = nil,
        timeSignatures: [PlacedTimeSignature] = [],
        printedMeasureNumber: Int? = nil,
        chords: [PlacedChord] = [],
        labels: [SectionLabel] = [],
        voltas: [Volta] = [],
        repeats: [RepeatSign] = [],
        lyrics: [LyricSyllable] = [],
        lyricLines: [LyricLine] = [],
        events: [StaffEvent] = [],
        source: StaffSource = .empty
    ) {
        self.pageIndex = pageIndex
        self.partIndex = partIndex
        self.lines = lines
        self.barlinePositions = barlinePositions
        self.clef = clef
        self.printedFifths = printedFifths
        self.fifths = fifths
        self.keyChanges = keyChanges
        self.timeSignature = timeSignature
        self.timeSignatures = timeSignatures
        self.printedMeasureNumber = printedMeasureNumber
        self.chords = chords
        self.labels = labels
        self.voltas = voltas
        self.repeats = repeats
        self.lyrics = lyrics
        self.lyricLines = lyricLines
        self.events = events
        self.source = source
    }
}

/// The five lines of a staff.
public struct StaffLines: Sendable, Equatable {
    /// y of the top line.
    public var top: Double
    /// Distance between two adjacent lines.
    public var spacing: Double
    /// y of the bottom line.
    public var bottom: Double
    /// x where the lines start.
    public var left: Double
    /// x where the lines end.
    public var right: Double
    /// Stroke width of the lines.
    public var lineWidth: Double

    /// Creates the lines of a staff.
    public init(top: Double, spacing: Double, bottom: Double, left: Double, right: Double, lineWidth: Double) {
        self.top = top
        self.spacing = spacing
        self.bottom = bottom
        self.left = left
        self.right = right
        self.lineWidth = lineWidth
    }

    /// y of a staff position: 0 is the top line, each step down is half a line spacing.
    public func y(ofStaffPosition position: Int) -> Double {
        top + Double(position) * spacing / 2
    }
}

/// A time signature such as 3/4.
public struct TimeSignature: Sendable, Hashable {
    /// The upper number.
    public var beats: Int
    /// The lower number: 4 for quarter notes, 8 for eighth notes.
    public var beatUnit: Int

    /// Creates a time signature; `beatUnit` must not be zero.
    public init(beats: Int, beatUnit: Int) {
        self.beats = beats
        self.beatUnit = beatUnit
    }

    /// Length of a full measure in whole notes.
    public var measureLength: Fraction {
        Fraction(beats, beatUnit)
    }
}

/// A time signature where a staff prints it.
public struct PlacedTimeSignature: Sendable, Equatable {
    /// x of the leftmost glyph.
    public var x: Double
    /// The signature.
    public var signature: TimeSignature
}

/// A key signature printed after a barline, where the key changes.
public struct KeyChange: Sendable, Equatable {
    /// x of the barline the signature follows: the new key holds from there on. A change after the
    /// last barline of a staff announces the key of the next staff.
    public var x: Double
    /// Sharps (positive) or flats (negative) of the new key; 0 for a signature of naturals only.
    public var fifths: Int
    /// Indices into `StaffSource.glyphs` of its accidentals, left to right, naturals that cancel the
    /// old key included.
    public var glyphIndices: [Int]

    /// Creates a key change.
    public init(x: Double, fifths: Int, glyphIndices: [Int] = []) {
        self.x = x
        self.fifths = fifths
        self.glyphIndices = glyphIndices
    }
}

/// A chord symbol above a staff.
public struct PlacedChord: Sendable, Equatable {
    /// The parsed symbol.
    public var symbol: ChordSymbol
    /// The text as printed, with accidentals written `b` and `#`.
    public var text: String
    /// x of the first glyph.
    public var x: Double
    /// Middle of the printed symbol, which is what the reader aligns with the notes.
    public var centerX: Double
    /// The glyphs that print the symbol, text font and music font accidentals alike.
    public var glyphs: [Glyph]
    /// Indices of `glyphs` in `PageContent.glyphs` of the staff's page.
    var pageGlyphIndices: [Int]
    /// For a bass note printed under the rest of the symbol, how.
    var stack: ChordStack?

    /// The ink box of the whole symbol on the page, a stacked bass note and its bar included.
    public var bounds: CGRect {
        let bar = stack?.bar.map { line in
            CGRect(x: line.left, y: line.y - line.lineWidth / 2, width: line.right - line.left, height: line.lineWidth)
        }
        return (glyphs.compactMap(\.inkBox) + [bar].compactMap(\.self)).reduce(CGRect.null) { $0.union($1) }
    }
}

extension PlacedChord {
    /// Creates a chord symbol printed by `glyphs`.
    public init(symbol: ChordSymbol, text: String, x: Double, centerX: Double, glyphs: [Glyph]) {
        self.init(symbol: symbol, text: text, x: x, centerX: centerX, glyphs: glyphs, pageGlyphIndices: [], stack: nil)
    }
}

extension Glyph {
    /// The box of the glyph's outline; for a glyph without one, its advance from the baseline up
    /// to its ascent and down to its descent, taken as 0.8 and 0.2 of the font size. Nil for a space.
    var inkBox: CGRect? {
        if let outline {
            return outline.bounds
        }
        guard !text.allSatisfy(\.isWhitespace) else {
            return nil
        }
        return CGRect(x: origin.x, y: origin.y - 0.8 * fontSize, width: advance, height: fontSize)
    }
}

/// A chord symbol printed in two rows, the bass note under the root and suffix, usually with a bar
/// between them.
struct ChordStack: Sendable, Equatable {
    /// Index into `PlacedChord.glyphs` of the first glyph of the bass note.
    var bassStart: Int
    /// The bar, with the index of its path in `PageContent.paths`.
    var bar: HorizontalLine?
}

/// A bold or italic text above a staff that is no chord symbol, such as a rehearsal mark or a section name.
public struct SectionLabel: Sendable, Equatable {
    /// x of the first glyph.
    public var x: Double
    /// The text, with a space wherever the glyphs leave a visible gap.
    public var text: String
    /// Set in a bold face; only bold labels mark the start of a section in `Measure.label`.
    public var isBold: Bool
}

/// The number of a volta bracket (first or second ending), printed as `1.` or `2.`.
public struct Volta: Sendable, Equatable {
    /// x of the number.
    public var x: Double
    /// The ending: 1 for the first time, 2 for the second.
    public var number: Int
    /// Indices into `PageContent.glyphs` of the number and the full stop after it.
    var pageGlyphIndices: [Int] = []
}

/// One line of lyrics below a staff, set in one face, with the verse number that leads into it.
public struct LyricLine: Sendable, Equatable {
    /// Baseline.
    public var y: Double
    /// The verse number, such as `2.`, if the line starts with one.
    public var verseNumber: String?
    /// Indices into `PageContent.glyphs` of the glyphs of the line, verse number included.
    var pageGlyphIndices: [Int]
}

/// Which way a repeat sign points.
public enum RepeatDirection: Sendable, Hashable {
    /// Dots right of a heavy barline: the repeated passage starts here.
    case forward
    /// Dots left of a heavy barline: play from the forward repeat again.
    case backward
}

/// The dots of a repeat sign.
public struct RepeatSign: Sendable, Equatable {
    /// x of the dots.
    public var x: Double
    /// Which way the repeat points.
    public var direction: RepeatDirection
}

/// A word, syllable or hyphen of lyrics below a staff.
public struct LyricSyllable: Sendable, Equatable {
    /// The syllable, or `-` for a hyphen between syllables.
    public var text: String
    /// x where the first glyph starts.
    public var left: Double
    /// x where the last glyph ends.
    public var right: Double
    /// Baseline.
    public var y: Double
}

/// A note or rest as found on the staff, before it is placed in a measure.
public struct StaffEvent: Sendable, Equatable {
    /// Index into `StaffSource.glyphs` of the notehead or rest glyph.
    public var glyphIndex: Int
    /// The notehead, rest or rhythm slash the glyph stands for.
    public var symbol: MusicSymbol
    /// Glyph origin.
    public var x: Double
    /// Glyph origin (baseline).
    public var y: Double
    /// Glyph advance.
    public var width: Double
    /// Set in a noticeably smaller size than the ordinary noteheads of the staff.
    public var isCue: Bool
    /// Staff position of a notehead: 0 is the top line, each step down is half a line spacing.
    /// `nil` for a rest or a rhythm slash.
    public var staffPosition: Int?
    /// The stem the notehead hangs from; `nil` for rests, whole notes and unstemmed heads.
    public var stem: Stem?
    /// For a note, the beams that end on its stem; for a rest, the beams of the beamed group it
    /// stands in, if any.
    public var beams: [Beam]
    /// Number of beams or flags, whichever is larger: 1 for an eighth note.
    public var beamCount: Int
    /// The accidental printed before the note: -1 flat, 0 natural, 1 sharp.
    public var accidental: Int?
    /// Index into `StaffSource.glyphs` of that accidental.
    public var accidentalGlyphIndex: Int?
    /// Number of augmentation dots: 0 or 1.
    public var dots: Int
    /// Index into `StaffSource.glyphs` of this note's own augmentation dot. Each dotted note of a
    /// chord has its own, except a note whose dot space it shares with the other head of a second:
    /// that note is dotted, with `dotGlyphIndex` `nil`.
    public var dotGlyphIndex: Int?
    /// Length in whole notes; `nil` for a rest that fills the whole measure, and for a rhythm slash,
    /// which lasts one beat of the measure's time signature.
    public var duration: Fraction?
    /// The ties the note takes part in; always empty for a rest.
    public var tie: TieMarks
    /// Articulations, fermatas and breath marks that belong to this note or rest. On a chord they go
    /// to the notehead nearest to them.
    public var marks: [AttachedMark] = []

    /// Whether this is a rest or a rhythm slash rather than a notehead.
    public var isRest: Bool {
        staffPosition == nil
    }

    /// Whether this is a rhythm slash: a beat without a pitch.
    public var isRhythmSlash: Bool {
        symbol == .rhythmSlash
    }
}

/// A mark printed with a note or rest.
public struct AttachedMark: Sendable, Equatable {
    /// What the mark means.
    public var mark: NoteMark
    /// Index into `StaffSource.glyphs` of the glyph that prints it.
    public var glyphIndex: Int
}

/// The ties a note takes part in.
public struct TieMarks: Sendable, Equatable {
    /// A tie runs from this note to a later note on the same staff.
    public var startsTie = false
    /// A tie arrives at this note from an earlier note on the same staff.
    public var endsTie = false
    /// A tie leaves this note towards the end of the staff, continuing on the next one.
    public var continuesOnNextStaff = false
    /// A tie arrives at this note from the start of the staff, coming from the previous one.
    public var continuesFromPreviousStaff = false
}

/// A note stem.
public struct Stem: Sendable, Equatable {
    /// Index into `StaffSource.stems` of the line drawn for it; notes of one chord share the stem.
    public var lineIndex: Int
    /// x of the stem line.
    public var x: Double
    /// y of the end away from the noteheads, where beams and flags attach.
    public var tip: Double
    /// Whether the stem rises from the noteheads.
    public var isUp: Bool
}

/// A beam, drawn as a filled shape or a thick stroke.
public struct Beam: Sendable, Equatable {
    /// x of the left end.
    public var leftX: Double
    /// x of the right end.
    public var rightX: Double
    /// y of the middle of the left end.
    public var leftY: Double
    /// y of the middle of the right end.
    public var rightY: Double
    /// Height of the beam, or the width of its stroke.
    public var thickness: Double
    /// Index into `PageContent.paths` of the path that draws it.
    var pathIndex: Int

    /// y of the middle of the beam at `x`, on the line through its ends.
    public func centerY(at x: Double) -> Double {
        rightX > leftX ? leftY + (rightY - leftY) * (x - leftX) / (rightX - leftX) : leftY
    }
}

/// A vertical stroked line: a barline or a stem.
public struct VerticalLine: Sendable, Equatable {
    /// x of the line.
    public var x: Double
    /// y of the upper end.
    public var top: Double
    /// y of the lower end.
    public var bottom: Double
    /// Stroke width; zero when the PDF leaves it at its default.
    public var lineWidth: Double
    /// Index into `PageContent.paths` of the path that draws it, and of the segment in that path.
    var pathIndex = 0
    var segmentIndex = 0
}

/// A music font glyph that belongs to a staff, with its meaning when the reader knows it.
public struct SourceGlyph: Sendable, Equatable {
    /// The glyph as the page shows it.
    public var glyph: Glyph
    /// `nil` for a glyph the font layout does not describe.
    public var symbol: MusicSymbol?
    /// Index of the glyph in `PageContent.glyphs` of the staff's page.
    var pageGlyphIndex: Int
}

/// The geometry a staff was read from, kept so that a page can be redrawn without reading it again.
public struct StaffSource: Sendable, Equatable {
    /// The music font glyphs of the staff at full size, in page order: clef, signatures, noteheads,
    /// rests, flags, accidentals, dots. Small music glyphs such as chord symbol accidentals are not included.
    public var glyphs: [SourceGlyph]
    /// Index into `glyphs` of the clef.
    public var clefGlyphIndex: Int?
    /// Indices into `glyphs` of the key signature accidentals, left to right.
    public var keySignatureGlyphIndices: [Int]
    /// Indices into `glyphs` of the digits of the time signatures on the staff, signature by signature
    /// from left to right, each top first; empty when the digits did not form one.
    public var timeSignatureGlyphIndices: [Int]
    /// Indices into `glyphs` of common time signs on the middle line.
    public var commonTimeGlyphIndices: [Int]
    /// Indices into `glyphs` of the dots of repeat signs.
    public var repeatDotGlyphIndices: [Int]
    /// Font size of the treble or bass clef, which is the size of the music font for this staff; without
    /// such a clef, the size of the largest music glyph near the staff.
    public var musicFontSize: Double
    /// Font size of the largest ordinary notehead of the staves set in the same music font size, or
    /// `musicFontSize` when there is none. Cue notes are measured against it.
    public var noteheadFontSize: Double
    /// Thin vertical lines that may be stems.
    public var stems: [VerticalLine]
    /// Vertical lines that run exactly from the top to the bottom of a staff.
    public var barlines: [VerticalLine]
    /// Indices into `PageContent.paths` of the paths that draw only this staff's lines, or its
    /// lines together with barlines.
    var staffLinePathIndices: Set<Int> = []
    /// Indices into `PageContent.paths` of the paths that draw only barlines, at least one of them
    /// this staff's.
    var barlinePathIndices: Set<Int> = []

    /// The geometry of a staff built by hand: none.
    @usableFromInline static let empty = StaffSource(
        glyphs: [],
        clefGlyphIndex: nil,
        keySignatureGlyphIndices: [],
        timeSignatureGlyphIndices: [],
        commonTimeGlyphIndices: [],
        repeatDotGlyphIndices: [],
        musicFontSize: 0,
        noteheadFontSize: 0,
        stems: [],
        barlines: []
    )
}
