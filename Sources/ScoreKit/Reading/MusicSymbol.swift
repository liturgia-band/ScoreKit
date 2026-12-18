/// What a glyph of a music font stands for, as far as the reader understands it.
public enum MusicSymbol: Sendable, Hashable {
    /// A notehead; its stem, flags and beams decide the final length.
    case notehead(Notehead)
    /// A rest. `duration` is `nil` for the rest that fills a whole measure, whatever its length.
    case rest(duration: Fraction?)
    /// One or more flags on a stem: `count` is 1 for an eighth note, 2 for a sixteenth note.
    /// `stemUp` tells which stem direction the glyph is drawn for, or `nil` when the font layout does not say.
    case flag(count: Int, stemUp: Bool?)
    /// A flat (-1), natural (0) or sharp (1).
    case accidental(alter: Int)
    /// A clef at the start of a staff.
    case clef(Clef)
    /// The C that stands for 4/4 time.
    case commonTime
    /// An augmentation dot or one of the two dots of a repeat sign.
    case dot
    /// One digit of a time signature.
    case timeSignatureDigit(Int)
    /// A space character set in the music font.
    case space
    /// A slash on the middle of the staff that stands for one beat without a pitch, as in a part
    /// that only shows the rhythm or tells the player to keep time.
    case rhythmSlash
    /// The note of a tempo marking such as ♩ = 80; it is no part of the music. `duration` is the
    /// note value it shows.
    case tempoNote(duration: Fraction)
    /// A mark that belongs to the note or rest it stands above or below.
    case mark(NoteMark)
    /// The segno sign that a *dal segno* jumps back to.
    case segno
    /// The coda sign: where a *to coda* jumps, and the jump itself.
    case coda
    /// A dynamic such as `mp`, written in the music font's own letters.
    case dynamic(String)
}

/// A sign printed above or below a note or rest that changes how it is played.
public enum NoteMark: Sendable, Hashable {
    /// A dot above or below the notehead: short.
    case staccato
    /// A short horizontal line: held for the full value.
    case tenuto
    /// A wedge opening to the left (`>`): stressed.
    case accent
    /// A wedge pointing up or down (`^`): strongly stressed.
    case marcato
    /// An arc with a dot: held longer than written. Also on rests and barlines.
    case fermata
    /// A comma above the staff: a short breath or break after the note.
    case breathMark
    /// A hollow diamond above or below the note, as some fonts mark a note to let ring.
    case diamond
}

/// The shape of a notehead, which gives the length of a note before flags, beams and dots.
public enum Notehead: Sendable, Hashable {
    /// A filled notehead: a quarter note, or shorter with flags or beams.
    case black
    /// A hollow notehead with a stem.
    case half
    /// A hollow notehead without a stem.
    case whole

    /// Length of the note without flags, beams or dots, in whole notes.
    public var baseDuration: Fraction {
        switch self {
        case .black: Fraction(1, 4)
        case .half: Fraction(1, 2)
        case .whole: Fraction(1)
        }
    }
}

/// A clef, identified by the line it fixes.
public enum Clef: Sendable, Codable, Hashable {
    /// G clef on the second line.
    case treble
    /// F clef on the fourth line.
    case bass
    /// C clef on the middle line.
    case alto

    /// Diatonic index (`octave * 7 + step`) of the pitch on the top line of the staff.
    var topLineDiatonicIndex: Int {
        switch self {
        case .treble: 38
        case .bass: 26
        case .alto: 32
        }
    }
}
