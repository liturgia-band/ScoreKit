import CoreGraphics
import Foundation
import Testing
@testable import ScoreKit

@Suite struct ScoreReaderTests {
    /// One treble staff in F major with three measures: B♭4 A4 G4 (complete, with an F chord over the A);
    /// a quarter rest, B♮4 and D5 (a quarter short); and two voices, two half notes D5 with stems up
    /// over four quarter notes G4 with stems down.
    @Test func readsHandMadeStaff() throws {
        func glyph(_ text: String, x: CGFloat, y: CGFloat, font: String = "Maestro", size: CGFloat = 32, advance: CGFloat = 9) -> Glyph {
            Glyph(text: text, origin: CGPoint(x: x, y: y), advance: advance, fontName: font, fontSize: size)
        }
        func line(from: CGPoint, to: CGPoint, width: CGFloat = 0.8) -> VectorPath {
            VectorPath(
                paint: .stroke,
                lineWidth: width,
                isClosed: false,
                bounds: CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y)),
                segments: [.line(from: from, to: to)]
            )
        }
        let staffLines = (0..<5).map { line(from: CGPoint(x: 50, y: 100 + 8 * $0), to: CGPoint(x: 650, y: 100 + 8 * $0)) }
        let barlines = [50, 250, 450, 650].map { line(from: CGPoint(x: $0, y: 100), to: CGPoint(x: $0, y: 132)) }
        // Stems rise from the right edge of the half notes and fall from the left edge of the quarters.
        let stems = [479, 569].map { line(from: CGPoint(x: $0, y: 80), to: CGPoint(x: $0, y: 108), width: 0.5) }
            + [470, 515, 560, 605].map { line(from: CGPoint(x: $0, y: 124), to: CGPoint(x: $0, y: 152), width: 0.5) }
        let glyphs = [
            glyph("&", x: 55, y: 124, advance: 8),
            glyph("b", x: 66, y: 116, advance: 6),
            glyph("4", x: 80, y: 108),
            glyph("4", x: 80, y: 124),
            glyph("œ", x: 100, y: 116),
            glyph("œ", x: 130, y: 120),
            glyph("˙", x: 160, y: 124),
            glyph("Œ", x: 270, y: 116),
            glyph("n", x: 295, y: 116, advance: 4),
            glyph("œ", x: 300, y: 116),
            glyph("œ", x: 330, y: 108),
            glyph("F", x: 128, y: 85, font: "TimesNewRomanPSMT", size: 12, advance: 7),
            glyph("˙", x: 470, y: 108),
            glyph("˙", x: 560, y: 108),
        ] + [470, 515, 560, 605].map { glyph("œ", x: $0, y: 124) }
        let page = PageContent(size: CGSize(width: 500, height: 300), glyphs: glyphs, paths: staffLines + barlines + stems)

        let score = try ScoreReader().read([page])

        let staff = try #require(score.staves.first)
        #expect(score.staves.count == 1)
        #expect(staff.clef == .treble)
        #expect(staff.printedFifths == -1)
        #expect(staff.timeSignature == TimeSignature(beats: 4, beatUnit: 4))
        #expect(score.measures.count == 3)
        let notes = score.measures.prefix(2).map { measure in
            measure.events.map { event in
                event.note.map { "\($0.pitch.step.name)\($0.pitch.alter)/\($0.pitch.octave)" } ?? "rest"
            }
        }
        #expect(notes == [["B-1/4", "A0/4", "G0/4"], ["rest", "B0/4", "D0/5"]])
        let quarter = Fraction(1, 4)
        #expect(score.measures[0].events.map(\.duration) == [quarter, quarter, Fraction(1, 2)])
        #expect(score.measures[0].events.map(\.onset) == [.zero, quarter, Fraction(1, 2)])
        #expect(score.measures[1].events.map(\.duration) == [quarter, quarter, quarter])
        #expect(score.measures[1].events[1].note?.hasAccidental == true)
        #expect(score.measures[0].chords.map(\.text) == ["F"])
        #expect(score.measures[0].chords.first?.onset == quarter)
        #expect(score.measures[0].isComplete)
        #expect(score.diagnostics.durationMismatches == [DurationMismatch(measureIndex: 1, expected: Fraction(1), actual: Fraction(3, 4))])

        let twoVoices = score.measures[2]
        let upper = twoVoices.events.filter { $0.voice == 1 }
        let lower = twoVoices.events.filter { $0.voice == 2 }
        #expect(upper.map { $0.note?.pitch.step } == [.d, .d])
        #expect(upper.map(\.onset) == [.zero, Fraction(1, 2)])
        #expect(lower.map { $0.note?.pitch.step } == [.g, .g, .g, .g])
        #expect(lower.map(\.onset) == [.zero, quarter, Fraction(1, 2), Fraction(3, 4)])
        #expect(twoVoices.voiceLengths == [Fraction(1), Fraction(1)])
        #expect(twoVoices.isComplete)
        #expect(score.diagnostics.unknownGlyphs.isEmpty)
    }

    @Test(.enabled(if: Fixtures.isAvailable), arguments: [
        "maestro-leadsheet-a", "maestro-leadsheet-b", "petrucci-leadsheet",
        "petrucci-pianovocal", "jazz-leadsheet", "jazz-pianovocal",
    ])
    func matchesApprovedReading(fixture: String) throws {
        let pages = try PDFContentExtractor.pages(of: Data(contentsOf: Fixtures.pdf(fixture)))
        let summary: ScoreSummary
        do {
            summary = ScoreSummary(try ScoreReader().read(pages))
        } catch {
            summary = ScoreSummary(error: error)
        }
        try Snapshot.check(summary, named: "reading/\(fixture)")
    }
}

/// A compact, readable account of a reading: one line per event, chord and diagnostic.
private struct ScoreSummary: Codable, Equatable {
    struct Measure: Codable, Equatable {
        var staff: Int
        var page: Int
        var printedNumber: Int?
        var fifths: Int
        var time: String
        var length: String
        var expectedLength: String
        /// Length of each voice, when there are two.
        var voiceLengths: [String]?
        /// `pickup`, or `completes pickup`.
        var pickup: String?
        var label: String?
        var volta: Int?
        var repeats: [String]
        /// `text @onset`.
        var chords: [String]
        /// `pitch-or-rest duration @onset`, then the voice when it is not 1, ties, cue size, marks and lyric.
        var events: [String]
    }

    var error: String?
    var measures: [Measure] = []
    /// `measure index: length of expected`.
    var mismatches: [String] = []
    /// `U+code font ×count`.
    var unknownGlyphs: [String] = []

    init(error: ScoreReadingError) {
        self.error = "\(error)"
    }

    init(_ score: Score) {
        measures = score.measures.map { measure in
            Measure(
                staff: measure.staffIndex,
                page: measure.pageIndex + 1,
                printedNumber: measure.printedNumber,
                fifths: measure.fifths,
                time: "\(measure.timeSignature.beats)/\(measure.timeSignature.beatUnit)",
                length: "\(measure.length)",
                expectedLength: "\(measure.expectedLength)",
                voiceLengths: measure.voiceLengths.count > 1 ? measure.voiceLengths.map { "\($0)" } : nil,
                pickup: measure.isPickup ? "pickup" : measure.completesPickup ? "completes pickup" : nil,
                label: measure.label,
                volta: measure.volta,
                repeats: measure.repeats.map { $0 == .forward ? "forward" : "backward" },
                chords: measure.chords.map { "\($0.text) @\($0.onset)" },
                events: measure.events.map { Self.describe($0, marks: score.staves[measure.staffIndex].events[$0.staffEventIndex].marks) }
            )
        }
        mismatches = score.diagnostics.durationMismatches.map { "\($0.measureIndex): \($0.actual) of \($0.expected)" }
        unknownGlyphs = score.diagnostics.unknownGlyphs.map { glyph in
            let codes = glyph.text.unicodeScalars.map { "U+" + String($0.value, radix: 16, uppercase: true) }
            return "\(codes.joined(separator: " ")) \(glyph.fontName) ×\(glyph.count)"
        }
    }

    private static func describe(_ event: MeasureEvent, marks: [AttachedMark]) -> String {
        var parts: [String] = []
        if let note = event.note {
            let accidental = note.pitch.alter < 0 ? String(repeating: "b", count: -note.pitch.alter) : String(repeating: "#", count: note.pitch.alter)
            parts.append("\(note.pitch.step.name)\(accidental)\(note.pitch.octave)")
        } else {
            parts.append(event.isRhythmSlash ? "slash" : "rest")
        }
        parts.append("\(event.duration)")
        parts.append("@\(event.onset)")
        if event.voice != 1 {
            parts.append("v\(event.voice)")
        }
        if let note = event.note {
            if note.tieStop { parts.append("tie-stop") }
            if note.tieStart { parts.append("tie-start") }
            if note.isCue { parts.append("cue") }
        }
        parts += marks.map { "\($0.mark)" }
        if let lyric = event.note?.lyric {
            parts.append("'\(lyric.text)' \(lyric.syllabic.rawValue)")
        }
        return parts.joined(separator: " ")
    }
}
