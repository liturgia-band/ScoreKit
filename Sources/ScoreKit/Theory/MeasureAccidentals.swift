/// Decides which notes of one measure need a printed accidental.
///
/// An accidental holds for the rest of the measure, on the same line or space in the same octave
/// only; otherwise the key signature applies. Create one value per measure and feed it the measure's
/// notes in reading order.
public struct MeasureAccidentals: Sendable, Hashable {
    private struct Position: Hashable {
        var step: Step
        var octave: Int
    }

    /// The key signature in force for the measure.
    public let key: KeySignature
    private var current: [Position: Int] = [:]

    /// Starts a measure in the given key, with no accidentals seen yet.
    public init(key: KeySignature) {
        self.key = key
    }

    /// Records the next note of the measure and returns the alteration to print in front of it,
    /// or `nil` when the key signature or an earlier note of the measure already implies it.
    ///
    /// The result is 0 for a natural sign, ±1 for a sharp or flat and ±2 for a double sharp or flat.
    public mutating func accidental(for pitch: Pitch) -> Int? {
        let position = Position(step: pitch.step, octave: pitch.octave)
        let implied = current[position] ?? key.alteration(for: pitch.step)
        current[position] = pitch.alter
        return pitch.alter == implied ? nil : pitch.alter
    }
}
