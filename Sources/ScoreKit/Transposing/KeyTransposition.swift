/// Which way `ScoreDocument.transpose(to:direction:)` moves the music to reach a key.
public enum TranspositionDirection: Sendable, Hashable {
    /// At most a tritone up or down; a tritone goes up.
    case nearest
    /// Up, by less than an octave; not at all when the new key sounds the same.
    case up
    /// Down, by less than an octave; not at all when the new key sounds the same.
    case down
}

/// How each key of a score is transposed: all by the same number of semitones, each spelled so
/// that its new key has the fewest sharps or flats, except the key that was asked to become a
/// chosen key signature.
struct KeyTransposition: Sendable, Equatable {
    /// A key of the score and the key signature it was asked to become.
    private struct Choice: Sendable, Equatable {
        var from: Int
        var to: Int
    }

    /// How far the score is transposed; positive is up.
    let semitones: Int
    private let choice: Choice?

    /// Every key by `semitones`, each spelled for the fewest sharps or flats.
    init(semitones: Int) {
        self.semitones = semitones
        choice = nil
    }

    /// `key` to exactly `target`, moving as `direction` says; other keys by the same number of
    /// semitones, spelled for the fewest sharps or flats and, between two spellings with as many,
    /// with the kind of accidentals `target` has.
    init(from key: KeySignature, to target: KeySignature, direction: TranspositionDirection) {
        semitones = Self.semitones(from: key, to: target, direction: direction)
        choice = Choice(from: key.fifths, to: target.fifths)
    }

    /// The semitones between the tonics of two keys, in `direction`.
    static func semitones(from key: KeySignature, to target: KeySignature, direction: TranspositionDirection) -> Int {
        // A fifth up is seven semitones.
        let up = (7 * (target.fifths - key.fifths)).flooredModulo(12)
        switch direction {
        case .nearest: return up > 6 ? up - 12 : up
        case .up: return up
        case .down: return up == 0 ? 0 : up - 12
        }
    }

    /// Whether nothing changes: no semitones, and no key spelled anew.
    var isIdentity: Bool {
        semitones == 0 && (choice.map { $0.from == $0.to } ?? true)
    }

    /// The transposition of a key of the score.
    func transposition(fromKey fifths: Int) -> Transposition {
        let key = KeySignature(clamping: fifths)
        if let choice, choice.from == key.fifths {
            // Each step moves the key twelve fifths back and each semitone seven on.
            return Transposition(diatonicSteps: (key.fifths + 7 * semitones - choice.to) / 12, semitones: semitones)
        }
        let kind = choice.flatMap { $0.to == 0 ? nil : $0.to > 0 }
        return Transposition(semitones: semitones, from: key, preferringSharps: kind)
    }

    /// The key signature a key of the score becomes.
    func newKey(fromKey fifths: Int) -> KeySignature {
        let key = KeySignature(clamping: fifths)
        if let choice, choice.from == key.fifths {
            return KeySignature(fifths: choice.to)
        }
        return key.transposed(by: transposition(fromKey: fifths))
    }
}
