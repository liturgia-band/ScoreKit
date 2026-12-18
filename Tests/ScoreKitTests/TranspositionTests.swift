import Testing
@testable import ScoreKit

@Suite struct TranspositionTests {
    @Test func spellsIntervalForFewestAccidentals() {
        let cases: [(key: Int, semitones: Int, steps: Int, newKey: Int)] = [
            (0, 1, 1, -5),   // C up a semitone: D-flat, not C-sharp
            (1, 2, 1, 3),    // G up a tone: A
            (-1, -2, -1, -3), // F down a tone: E-flat
            (5, 1, 1, 0),    // B up a semitone: C
            (0, 6, 3, 6),    // C up a tritone: F-sharp and G-flat tie, the smaller step count wins
            (7, 0, 1, -5),   // C-sharp respelled as D-flat
        ]
        for item in cases {
            let transposition = Transposition(semitones: item.semitones, from: KeySignature(fifths: item.key))
            #expect(transposition.diatonicSteps == item.steps)
            #expect(transposition.semitones == item.semitones)
            #expect(transposition.staffShift == -item.steps)
            #expect(KeySignature(fifths: item.key).transposed(by: transposition).fifths == item.newKey)
        }

        // An interval chosen for D-flat (an augmented unison) takes B to B-sharp, twelve sharps, written as C.
        let fromDFlat = Transposition(semitones: 1, from: KeySignature(fifths: -5))
        #expect(fromDFlat.diatonicSteps == 0)
        #expect(KeySignature(fifths: 5).transposed(by: fromDFlat).fifths == 0)

        #expect(KeySignature(fifths: 3).alteredSteps == [.f, .c, .g])
        #expect(KeySignature(fifths: -2).alteration(for: .e) == -1)
        #expect(KeySignature(fifths: -2).alteration(for: .a) == 0)
        #expect(KeySignature(fifths: 2).accidentalPositions(for: .treble) == [0, 3])
        #expect(KeySignature(fifths: -3).accidentalPositions(for: .bass) == [6, 3, 7])
    }

    @Test func transposesPitchesAndChordSymbols() throws {
        let upTone = Transposition(semitones: 2, from: KeySignature(fifths: 0))
        #expect(Pitch(step: .b, alter: -1, octave: 2).transposed(by: upTone) == Pitch(step: .c, octave: 3))
        #expect(Pitch(step: .f, alter: 1, octave: 4).transposed(by: upTone) == Pitch(step: .g, alter: 1, octave: 4))
        #expect(Pitch(step: .c, octave: 0).transposed(by: Transposition(diatonicSteps: -1, semitones: -1))
            == Pitch(step: .b, octave: -1))

        let slashChord = try #require(ChordSymbol("F#m7/C#"))
        #expect(slashChord.transposed(by: upTone).description == "G#m7/D#")

        let upSemitone = Transposition(semitones: 1, from: KeySignature(fifths: 0))
        let plain = try #require(ChordSymbol("Csus4/E"))
        #expect(plain.transposed(by: upSemitone).description == "Dbsus4/F")
    }

    @Test func printsAccidentalsOnlyWhenNeeded() {
        var measure = MeasureAccidentals(key: KeySignature(fifths: 2))
        #expect(measure.accidental(for: Pitch(step: .f, alter: 1, octave: 4)) == nil)  // in the key
        #expect(measure.accidental(for: Pitch(step: .f, octave: 4)) == 0)               // natural sign
        #expect(measure.accidental(for: Pitch(step: .f, octave: 4)) == nil)             // still natural
        #expect(measure.accidental(for: Pitch(step: .f, alter: 1, octave: 5)) == nil)   // other octave
        #expect(measure.accidental(for: Pitch(step: .f, alter: 1, octave: 4)) == 1)     // sharp again
        #expect(measure.accidental(for: Pitch(step: .b, alter: -1, octave: 3)) == -1)
        #expect(measure.accidental(for: Pitch(step: .b, alter: -1, octave: 3)) == nil)

        var next = MeasureAccidentals(key: KeySignature(fifths: 2))
        #expect(next.accidental(for: Pitch(step: .f, alter: 1, octave: 4)) == nil)
    }
}
