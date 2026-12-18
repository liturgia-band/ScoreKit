/// A spelled interval to transpose by: a number of diatonic steps and a number of semitones.
///
/// Up a minor third is three semitones over two steps (C to E♭); up an augmented second is three
/// semitones over one step (C to D♯). Both sound the same, but they spell notes and keys differently.
public struct Transposition: Sendable, Codable, Hashable, CustomStringConvertible {
    /// Letter names to move: 2 turns C into E, -1 turns C into B.
    public let diatonicSteps: Int
    /// Semitones to move; positive is up.
    public let semitones: Int

    /// Creates a transposition from an explicit spelling.
    public init(diatonicSteps: Int, semitones: Int) {
        self.diatonicSteps = diatonicSteps
        self.semitones = semitones
    }

    /// Creates the transposition by the given number of semitones whose spelling gives the new key the
    /// fewest sharps or flats.
    ///
    /// Every step count whose average size (12/7 semitones a step) lies within about two semitones of
    /// the requested distance is a candidate. The winner leaves `key` with the fewest accidentals,
    /// counted before an enharmonic wrap; on a tie the smaller step count wins. Up one semitone from
    /// C therefore gives D♭ (five flats) rather than C♯ (seven sharps), and zero semitones from C♯
    /// major gives D♭ major.
    public init(semitones: Int, from key: KeySignature) {
        self.init(semitones: semitones, from: key, preferringSharps: nil)
    }

    /// The transposition by `semitones` that gives `key` the fewest sharps or flats, as
    /// `init(semitones:from:)` chooses it, except that between two new keys with as many
    /// accidentals the one with sharps (`true`) or flats (`false`) wins, when a kind is given.
    init(semitones: Int, from key: KeySignature, preferringSharps: Bool?) {
        // The nearest step count is always within 6/7 of a semitone, so it is always a candidate.
        let nearest = Int((Double(semitones) * 7 / 12).rounded())
        let candidates = (nearest - 2...nearest + 2).filter { abs(Double($0) * 12 / 7 - Double(semitones)) < 2.1 }
        func cost(_ steps: Int) -> (Int, Int, Int) {
            let fifths = key.fifths + 7 * semitones - 12 * steps
            let otherKind = preferringSharps.map { fifths != 0 && (fifths > 0) != $0 } ?? false
            return (abs(fifths), otherKind ? 1 : 0, abs(steps))
        }
        let steps = candidates.min { cost($0) < cost($1) } ?? nearest
        self.init(diatonicSteps: steps, semitones: semitones)
    }

    /// How far a note head moves on the staff, in half staff spaces downwards (the direction staff
    /// positions count in). Negative means up.
    public var staffShift: Int {
        -diatonicSteps
    }

    /// The step and semitone counts, for debugging.
    public var description: String {
        "\(diatonicSteps) steps, \(semitones) semitones"
    }
}

extension Pitch {
    /// This pitch moved by an interval, spelled by the interval's step count.
    public func transposed(by transposition: Transposition) -> Pitch {
        let diatonic = diatonicIndex + transposition.diatonicSteps
        let chromatic = chromaticIndex + transposition.semitones
        // Floor division keeps the octave right for notes moved below C0.
        let octave = diatonic >= 0 ? diatonic / 7 : (diatonic - 6) / 7
        let step = Step.allCases[diatonic - octave * 7]
        return Pitch(step: step, alter: chromatic - (octave * 12 + step.semitones), octave: octave)
    }
}

extension ChordSymbol.Note {
    /// This note name moved by an interval.
    public func transposed(by transposition: Transposition) -> ChordSymbol.Note {
        let pitch = Pitch(step: step, alter: alter, octave: 4).transposed(by: transposition)
        return ChordSymbol.Note(step: pitch.step, alter: pitch.alter)
    }
}

extension ChordSymbol {
    /// This chord with its root and bass note moved by an interval; the suffix stays as it is.
    public func transposed(by transposition: Transposition) -> ChordSymbol {
        ChordSymbol(
            root: root.transposed(by: transposition),
            suffix: suffix,
            bass: bass?.transposed(by: transposition)
        )
    }
}

extension KeySignature {
    /// The major key with this signature: `C` for none, `F#` for six sharps, `Cb` for seven flats.
    public var majorTonic: ChordSymbol.Note {
        // Each sharp moves the tonic a fifth up: four steps and seven semitones.
        ChordSymbol.Note(step: .c).transposed(by: Transposition(diatonicSteps: 4 * fifths, semitones: 7 * fifths))
    }

    /// The minor key with this signature, a minor third below the major one: `A` for none.
    public var minorTonic: ChordSymbol.Note {
        majorTonic.transposed(by: Transposition(diatonicSteps: -2, semitones: -3))
    }

    /// The key signature after transposing by an interval.
    ///
    /// Each diatonic step moves the key twelve fifths back and each semitone seven fifths on. A result
    /// beyond six sharps or flats is written enharmonically (seven sharps becomes five flats), even when
    /// that no longer matches the interval's spelling of the notes. This only happens to keys other
    /// than the one the interval was chosen for.
    public func transposed(by transposition: Transposition) -> KeySignature {
        var fifths = fifths + 7 * transposition.semitones - 12 * transposition.diatonicSteps
        while fifths > 6 {
            fifths -= 12
        }
        while fifths < -6 {
            fifths += 12
        }
        return KeySignature(fifths: fifths)
    }
}
