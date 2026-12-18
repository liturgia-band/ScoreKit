/// One of the seven note names.
public enum Step: Int, Sendable, Codable, CaseIterable, Comparable {
    case c, d, e, f, g, a, b

    /// Semitones above C of the natural note.
    public var semitones: Int {
        [0, 2, 4, 5, 7, 9, 11][rawValue]
    }

    /// The letter as it is written: `C` to `B`.
    public var name: String {
        String("CDEFGAB".dropFirst(rawValue).prefix(1))
    }

    public static func < (lhs: Step, rhs: Step) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// A spelled pitch: C♯4 and D♭4 sound the same but are different values.
public struct Pitch: Sendable, Codable, Hashable {
    /// The note name.
    public var step: Step
    /// Chromatic alteration in semitones: -1 for a flat, 1 for a sharp, 0 for a natural.
    public var alter: Int
    /// Scientific octave number; middle C is C4.
    public var octave: Int

    /// Creates a pitch; middle C is `Pitch(step: .c, octave: 4)`.
    public init(step: Step, alter: Int = 0, octave: Int) {
        self.step = step
        self.alter = alter
        self.octave = octave
    }

    /// Position on the staff independent of accidentals: `octave * 7 + step`.
    public var diatonicIndex: Int {
        octave * 7 + step.rawValue
    }

    /// Semitones above C0.
    public var chromaticIndex: Int {
        octave * 12 + step.semitones + alter
    }
}
