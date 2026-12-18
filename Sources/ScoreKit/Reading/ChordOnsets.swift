/// When a chord symbol starts within its measure.
enum ChordOnsets {
    /// A chord symbol belongs to the measure its centre is in, measured from 4 points left of each barline.
    private static let barlineOffset = 4.0
    /// The centre of a notehead or rest is taken as its origin plus this (points).
    private static let glyphCentreOffset = 3.0
    /// A chord symbol centred this close (points) to an event starts with it.
    private static let alignmentTolerance = 9.0

    static func place(_ chords: [PlacedChord], in measure: Measure) -> [MeasureChord] {
        chords.indices.compactMap { index in
            let chord = chords[index]
            guard measure.left - barlineOffset <= chord.centerX, chord.centerX < measure.right - barlineOffset else {
                return nil
            }
            return MeasureChord(
                symbol: chord.symbol,
                text: chord.text,
                onset: onset(ofChordAt: chord.centerX, in: measure),
                staffChordIndex: index
            )
        }
    }

    /// The onset of the event under the chord symbol; failing that, an onset interpolated between the
    /// events around it and rounded to a beat.
    private static func onset(ofChordAt centerX: Double, in measure: Measure) -> Fraction {
        let events = measure.events
        func distance(_ event: MeasureEvent) -> Double {
            abs(event.x + glyphCentreOffset - centerX)
        }
        guard let nearest = events.min(by: { distance($0) < distance($1) }) else {
            return .zero
        }
        if distance(nearest) < alignmentTolerance {
            return nearest.onset
        }
        guard let before = events.last(where: { $0.x + glyphCentreOffset <= centerX }) ?? events.first else {
            return .zero
        }
        let nextX = events.first { $0.x > before.x }?.x ?? measure.right
        let share = min(max((centerX - glyphCentreOffset - before.x) / max(nextX - before.x, 1), 0), 1)
        let beat = beatLength(of: measure.timeSignature)
        let offset = before.duration * Fraction.closest(to: share, maxDenominator: 64)
        let beats = (offset.doubleValue / beat.doubleValue).roundedToEvenInteger
        return before.onset + Fraction(beats) * beat
    }

    /// The grid chord symbols are rounded to: the denominator's note value, except in eighth-note
    /// meters, where the reference uses a dotted eighth (beats divisible by 3) or a sixteenth.
    private static func beatLength(of timeSignature: TimeSignature) -> Fraction {
        let unit = Fraction(1, timeSignature.beatUnit)
        guard timeSignature.beatUnit == 8 else {
            return unit
        }
        return timeSignature.beats % 3 == 0 ? unit * Fraction(3, 2) : unit / Fraction(2)
    }
}
