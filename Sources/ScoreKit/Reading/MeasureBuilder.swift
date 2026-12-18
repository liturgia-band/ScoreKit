/// Cuts staves into measures and places their notes, rests and chord symbols in time and in voices.
struct MeasureBuilder {
    private(set) var measures: [Measure] = []

    /// Clef carries over from staff to staff in reading order until a staff prints a new one. The key
    /// comes from `Staff.fifths`, which carries it over within a part, and from the staff's key
    /// changes for the measures after them.
    private var fifths = 0
    private var clef = Clef.treble
    /// The time signature in force at the start of the current system.
    private var timeSignature = TimeSignature(beats: 4, beatUnit: 4)
    /// A tie left the end of an earlier staff and has not arrived yet.
    private var tieIsPending = false

    /// Events further than this (points) left of a barline already belong to the next measure.
    private static let barlineTolerance = 1.0

    init(staves: [Staff]) {
        for system in Self.systems(of: staves) {
            // A time signature printed on any staff of the system holds from there on for all of them.
            let changes = system.flatMap { staves[$0].timeSignatures }.stableSorted(on: \.x)
            for index in system {
                let staff = staves[index]
                fifths = staff.fifths
                clef = staff.clef ?? clef
                let firstMeasure = measures.count
                addMeasures(of: staff, at: index, timeSignatures: changes)
                LyricAttachment.attach(staff.lyrics, to: &measures[firstMeasure...])
            }
            timeSignature = changes.last?.signature ?? timeSignature
        }
        PickupMeasures.mark(in: &measures)
        MeasureNumbers.assign(to: &measures, staves: staves)
    }

    /// Runs of staves that are read together: a staff of part index 0 and the staves joined to it below.
    private static func systems(of staves: [Staff]) -> [Range<Int>] {
        var starts = staves.indices.filter { $0 == 0 || staves[$0].partIndex == 0 }
        starts.append(staves.count)
        return zip(starts, starts.dropFirst()).map { $0..<$1 }
    }

    private mutating func addMeasures(of staff: Staff, at staffIndex: Int, timeSignatures: [PlacedTimeSignature]) {
        let bars = staff.barlinePositions
        for barIndex in bars.indices.dropLast() {
            let (left, right) = (bars[barIndex], bars[barIndex + 1])
            let eventIndices = staff.events.indices.filter {
                left - Self.barlineTolerance <= staff.events[$0].x && staff.events[$0].x < right - Self.barlineTolerance
            }
            guard !eventIndices.isEmpty else {
                continue
            }
            fifths = staff.keyChanges.last { $0.x < right - Self.barlineTolerance }?.fifths ?? staff.fifths
            let signature = timeSignatures.last { $0.x < right - Self.barlineTolerance }?.signature ?? timeSignature
            let voices = MeasureVoices(
                events: eventIndices,
                of: staff,
                measureLength: signature.measureLength,
                beat: Self.beat(of: signature)
            )
            var measure = Measure(
                staffIndex: staffIndex,
                pageIndex: staff.pageIndex,
                partIndex: staff.partIndex,
                left: left,
                right: right,
                // Only the first bar of the staff carries the number, even when it holds no notes.
                printedNumber: barIndex == 0 ? staff.printedMeasureNumber : nil,
                fifths: fifths,
                timeSignature: signature,
                events: placeEvents(eventIndices, of: staff, voices: voices),
                chords: [],
                label: nil,
                volta: nil,
                repeats: [],
                length: voices.voiceLengths.max() ?? .zero,
                expectedLength: signature.measureLength,
                voiceLengths: voices.voiceLengths
            )
            measure.chords = ChordOnsets.place(staff.chords, in: measure)
            measure.label = label(in: staff, left: left, right: right, isFirstBar: barIndex == 0)
            measure.volta = staff.voltas.last { left - 10 <= $0.x && $0.x < right - 10 }?.number
            measure.repeats = repeats(in: staff, measure: measure, staffIndex: staffIndex, previousBar: bars[max(barIndex - 1, 0)])
            measures.append(measure)
        }
    }

    /// The length of one beat, which a rhythm slash stands for: a dotted quarter in compound
    /// eighth-note metres such as 6/8, the lower number's note value otherwise.
    private static func beat(of signature: TimeSignature) -> Fraction {
        let unit = Fraction(1, signature.beatUnit)
        return signature.beatUnit == 8 && signature.beats > 3 && signature.beats % 3 == 0 ? unit * Fraction(3) : unit
    }

    /// Onsets, voices and pitches, left to right.
    private mutating func placeEvents(_ indices: [Int], of staff: Staff, voices: MeasureVoices) -> [MeasureEvent] {
        let topLine = clef.topLineDiatonicIndex
        let key = KeySignature(clamping: fifths)
        var accidentals: [Int: Int] = [:]
        return indices.compactMap { index in
            guard let placement = voices.placements[index] else {
                return nil
            }
            let event = staff.events[index]
            var measureEvent = MeasureEvent(
                staffEventIndex: index,
                x: event.x,
                onset: placement.onset,
                duration: placement.duration,
                dots: event.dots,
                note: nil,
                voice: placement.voice,
                isRhythmSlash: event.isRhythmSlash
            )
            if let position = event.staffPosition {
                measureEvent.note = note(for: event, at: position, topLine: topLine, key: key, accidentals: &accidentals)
            }
            return measureEvent
        }
    }

    /// The pitch of a notehead. An accidental holds for the rest of the measure on the same staff position.
    private mutating func note(
        for event: StaffEvent,
        at position: Int,
        topLine: Int,
        key: KeySignature,
        accidentals: inout [Int: Int]
    ) -> Note {
        let diatonic = topLine - position
        let step = Step.allCases[diatonic.flooredModulo(7)]
        if let accidental = event.accidental {
            accidentals[position] = accidental
        }
        let tie = event.tie
        let note = Note(
            pitch: Pitch(step: step, alter: accidentals[position] ?? key.alteration(for: step), octave: diatonic.flooredDivision(by: 7)),
            hasAccidental: event.accidental != nil,
            beamCount: event.beamCount,
            stemUp: event.stem?.isUp ?? false,
            isCue: event.isCue,
            tieStart: tie.startsTie || tie.continuesOnNextStaff,
            tieStop: tie.endsTie || (tie.continuesFromPreviousStaff && tieIsPending),
            lyric: nil
        )
        if tie.continuesOnNextStaff {
            tieIsPending = true
        } else if tie.continuesFromPreviousStaff {
            tieIsPending = false
        }
        return note
    }

    /// The first bold label that starts in the measure, or up to 60 points before it on the first bar
    /// (labels are often set over the clef), or up to 20 points before it elsewhere.
    private func label(in staff: Staff, left: Double, right: Double, isFirstBar: Bool) -> String? {
        staff.labels.first {
            $0.isBold && left - 60 <= $0.x && $0.x < right - 20 && (isFirstBar || $0.x >= left - 20)
        }?.text
    }

    /// A forward repeat at the start of the measure, or between the previous barline and the first
    /// note when no earlier measure of the staff reaches past it; a backward repeat at its end.
    private func repeats(in staff: Staff, measure: Measure, staffIndex: Int, previousBar: Double) -> [RepeatDirection] {
        // Repeat dots sit within this distance (points) of their barline.
        let reach = 14.0
        var directions: [RepeatDirection] = []
        for sign in staff.repeats {
            switch sign.direction {
            case .forward:
                let atStart = abs(sign.x - measure.left) < reach
                let beforeFirstEvent = measure.events.first.map { first in
                    previousBar - 1 <= sign.x && sign.x < first.x
                        && !measures.contains { $0.staffIndex == staffIndex && $0.right > sign.x }
                } ?? false
                if atStart || beforeFirstEvent {
                    directions.append(.forward)
                }
            case .backward:
                if abs(sign.x - measure.right) < reach {
                    directions.append(.backward)
                }
            }
        }
        return directions
    }
}
