/// The notes, rests and symbols between two barlines of one staff.
public struct Measure: Sendable, Equatable {
    /// Index into `Score.staves`.
    public var staffIndex: Int
    /// Zero-based page index, as `Staff.pageIndex`.
    public var pageIndex: Int
    /// As `Staff.partIndex`.
    public var partIndex: Int
    /// x of the barline on the left.
    public var left: Double
    /// x of the barline on the right.
    public var right: Double
    /// `Staff.printedMeasureNumber`, on the first measure of the staff only. Lost when the first bar of
    /// the staff holds no notes, as in the reference implementation.
    public var printedNumber: Int?
    /// The number of the measure in its part, counted barline by barline from the printed measure
    /// numbers, so that bars without notes count too; counted from 1 when the score prints none.
    /// `nil` for a pickup.
    public var number: Int?
    /// The key signature the pitches were spelled in: `Staff.fifths` of the measure's staff.
    public var fifths: Int
    /// The time signature in force: printed in this measure or before it in the same system, or on an
    /// earlier system; 4/4 when none was printed yet.
    public var timeSignature: TimeSignature
    /// Notes and rests in reading order, the events of both voices mixed. Notes of one chord share
    /// an onset.
    public var events: [MeasureEvent]
    /// Chord symbols with their onsets.
    public var chords: [MeasureChord]
    /// Section label that starts in this measure.
    public var label: String?
    /// Number of the volta bracket over this measure.
    public var volta: Int?
    /// Repeat signs at the start (`forward`) or end (`backward`) of the measure.
    public var repeats: [RepeatDirection]
    /// Sum of the durations that were read, in whole notes; with two voices, the length of the longer one.
    public var length: Fraction
    /// The length the time signature asks for, in whole notes.
    public var expectedLength: Fraction
    /// The length of each voice, voice 1 first: one entry, the same as `length`, for a measure with a
    /// single voice.
    public var voiceLengths: [Fraction]
    /// The measure is a pickup: the first measure of its part, shorter than the time signature.
    public var isPickup: Bool
    /// The measure is shorter than the time signature by just the length of the pickup, and ends the
    /// part or the passage that a repeat sends back to the start.
    public var completesPickup: Bool

    /// Whether every voice adds up to the time signature, or the measure is a pickup or the measure
    /// that completes one.
    public var isComplete: Bool {
        isPickup || completesPickup || voiceLengths.allSatisfy { $0 == expectedLength }
    }

    /// Creates a measure from its parts.
    public init(
        staffIndex: Int,
        pageIndex: Int,
        partIndex: Int,
        left: Double,
        right: Double,
        printedNumber: Int? = nil,
        number: Int? = nil,
        fifths: Int,
        timeSignature: TimeSignature,
        events: [MeasureEvent],
        chords: [MeasureChord] = [],
        label: String? = nil,
        volta: Int? = nil,
        repeats: [RepeatDirection] = [],
        length: Fraction,
        expectedLength: Fraction,
        voiceLengths: [Fraction] = [],
        isPickup: Bool = false,
        completesPickup: Bool = false
    ) {
        self.staffIndex = staffIndex
        self.pageIndex = pageIndex
        self.partIndex = partIndex
        self.left = left
        self.right = right
        self.printedNumber = printedNumber
        self.number = number
        self.fifths = fifths
        self.timeSignature = timeSignature
        self.events = events
        self.chords = chords
        self.label = label
        self.volta = volta
        self.repeats = repeats
        self.length = length
        self.expectedLength = expectedLength
        self.voiceLengths = voiceLengths
        self.isPickup = isPickup
        self.completesPickup = completesPickup
    }
}

/// A note or rest placed in time.
public struct MeasureEvent: Sendable, Equatable {
    /// Index into the staff's `events`, where the glyph, stem, accidental and dot of the event are.
    public var staffEventIndex: Int
    /// x of the notehead or rest glyph.
    public var x: Double
    /// Start from the beginning of the measure, in whole notes.
    public var onset: Fraction
    /// Length in whole notes, dots included. A whole-measure rest lasts the full measure.
    public var duration: Fraction
    /// Number of augmentation dots: 0 or 1.
    public var dots: Int
    /// The note, or `nil` for a rest or a rhythm slash.
    public var note: Note?
    /// 1 for the only voice of the measure, or for the upper of two voices on the staff, whose stems
    /// point up; 2 for the lower one, whose stems point down. Each voice adds up to the time signature
    /// on its own, and the stems of a measure with two voices show which voice a note is in.
    public var voice: Int
    /// Whether this is a rhythm slash: one beat without a pitch.
    public var isRhythmSlash: Bool

    /// Whether this is a rest (or a rhythm slash).
    public var isRest: Bool {
        note == nil
    }

    /// Creates a note or rest placed in time.
    public init(
        staffEventIndex: Int,
        x: Double,
        onset: Fraction,
        duration: Fraction,
        dots: Int = 0,
        note: Note?,
        voice: Int = 1,
        isRhythmSlash: Bool = false
    ) {
        self.staffEventIndex = staffEventIndex
        self.x = x
        self.onset = onset
        self.duration = duration
        self.dots = dots
        self.note = note
        self.voice = voice
        self.isRhythmSlash = isRhythmSlash
    }
}

/// The musical content of a notehead.
public struct Note: Sendable, Equatable {
    /// The pitch as written, with the key signature and earlier accidentals in the measure applied.
    public var pitch: Pitch
    /// Whether an accidental is printed before the note, as opposed to coming from the key signature
    /// or from an earlier accidental in the measure.
    public var hasAccidental: Bool
    /// Number of beams or flags: 1 for an eighth note.
    public var beamCount: Int
    /// Whether the stem points up; `false` also for a note without a stem.
    public var stemUp: Bool
    /// Whether the note is set smaller than the ordinary notes.
    public var isCue: Bool
    /// A tie starts at this note, possibly continuing on the next staff.
    public var tieStart: Bool
    /// A tie ends at this note, possibly coming from the previous staff.
    public var tieStop: Bool
    /// The lyric sung on this note, if any.
    public var lyric: Lyric?

    /// Creates the content of a notehead.
    public init(
        pitch: Pitch,
        hasAccidental: Bool = false,
        beamCount: Int = 0,
        stemUp: Bool = false,
        isCue: Bool = false,
        tieStart: Bool = false,
        tieStop: Bool = false,
        lyric: Lyric? = nil
    ) {
        self.pitch = pitch
        self.hasAccidental = hasAccidental
        self.beamCount = beamCount
        self.stemUp = stemUp
        self.isCue = isCue
        self.tieStart = tieStart
        self.tieStop = tieStop
        self.lyric = lyric
    }
}

/// A lyric syllable attached to a note.
public struct Lyric: Sendable, Equatable {
    /// The syllable without hyphens.
    public var text: String
    /// Where the syllable stands in its word.
    public var syllabic: Syllabic

    /// Creates a syllable.
    public init(text: String, syllabic: Syllabic) {
        self.text = text
        self.syllabic = syllabic
    }
}

/// The place of a syllable in its word, as in MusicXML.
public enum Syllabic: String, Sendable, Hashable {
    /// A word of one syllable.
    case single
    /// The first syllable of a word.
    case begin
    /// A syllable inside a word.
    case middle
    /// The last syllable of a word.
    case end
}

/// A chord symbol placed in time.
public struct MeasureChord: Sendable, Equatable {
    /// The parsed symbol.
    public var symbol: ChordSymbol
    /// The text as printed.
    public var text: String
    /// Start from the beginning of the measure, in whole notes.
    public var onset: Fraction
    /// Index into the staff's `chords`.
    public var staffChordIndex: Int

    /// Creates a chord symbol placed in time.
    public init(symbol: ChordSymbol, text: String, onset: Fraction, staffChordIndex: Int) {
        self.symbol = symbol
        self.text = text
        self.onset = onset
        self.staffChordIndex = staffChordIndex
    }
}
