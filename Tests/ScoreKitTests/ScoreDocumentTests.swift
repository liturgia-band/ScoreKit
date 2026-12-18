import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import ScoreKit

@Suite struct ScoreDocumentTests {
    @Test func refusesPDFWithOnlyText() throws {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 200)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "Not a score", attributes: [.init(kCTFontAttributeName as String): font])
        )
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 40, y: 100)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()

        let error = #expect(throws: ScoreDocumentError.self) {
            try ScoreDocument(pdf: data as Data)
        }
        #expect(error == .noNotation)
    }

    /// Fixtures and transpositions whose plans are kept as approved snapshots: stems turned in
    /// lead sheets and in the vocal staff of a piano score, lines respaced for a wider key
    /// signature, chord rows raised and lyrics lowered, and keys that change at the end of a line,
    /// once into a key with sharps and once into one without any.
    static let snapshotCases: [(fixture: String, semitones: Int)] = [
        ("maestro-leadsheet-a", 4),
        ("maestro-leadsheet-a", -2),
        ("maestro-leadsheet-a", -3),
        ("maestro-leadsheet-b", 3),
        ("maestro-leadsheet-b", -4),
        ("maestro-leadsheet-b", 6),
        ("petrucci-leadsheet", 2),
        ("petrucci-leadsheet", 6),
        ("jazz-leadsheet", 2),
        ("jazz-leadsheet", -1),
        ("jazz-pianovocal", -2),
        ("petrucci-pianovocal", -2),
        ("petrucci-pianovocal", 3),
        ("petrucci-leadsheet-modulating", 2),
        ("petrucci-leadsheet-modulating-twice", -2),
    ]

    /// Transposes a fixture and compares what the transposer plans for every page with the approved
    /// snapshot, after checking the invariants.
    @Test(.enabled(if: Fixtures.isAvailable), arguments: snapshotCases)
    func matchesApprovedPlan(fixture: String, semitones: Int) throws {
        let (plans, result, musicFont) = try Self.plansHoldingInvariants(fixture: fixture, semitones: semitones)
        let summary = PlanSummary(plans: plans, warnings: result.warnings, musicFont: musicFont)
        try Snapshot.check(summary, named: "\(fixture).\(semitones)")
    }

    /// Every fixture and transposition up to a tritone either way.
    static let invariantCases: [(fixture: String, semitones: Int)] = PDFContentExtractorTests.fixtureNames.flatMap { fixture in
        (-6...6).filter { $0 != 0 }.map { (fixture, $0) }
    }

    /// Every fixture at every transposition up to a tritone either way holds the invariants.
    @Test(.enabled(if: Fixtures.isAvailable), arguments: invariantCases)
    func holdsInvariants(fixture: String, semitones: Int) throws {
        _ = try Self.plansHoldingInvariants(fixture: fixture, semitones: semitones)
    }

    /// Transposes a fixture, checks what must hold for every transposition, and returns the plans
    /// of its pages, as laid out with the room made between staves: the same pages at the same
    /// sizes, no erased area reaching into ink that stays, no new mark on ink that stays or on
    /// another new mark (a chord symbol not even touching it), and no warnings. Transposing by
    /// nothing returns the original data.
    private static func plansHoldingInvariants(
        fixture: String,
        semitones: Int
    ) throws -> (plans: [PagePlan], result: TranspositionResult, musicFont: MusicFont) {
        let original = try Data(contentsOf: Fixtures.pdf(fixture))
        let document = try ScoreDocument(pdf: original)
        let result = try document.transpose(by: semitones)

        #expect(try document.transpose(by: 0).pdf == original, "transposing by nothing returns the original")
        let originalSizes = try pageSizes(of: original)
        #expect(try pageSizes(of: result.pdf) == originalSizes)
        #expect(result.warnings.isEmpty, "\(result.warnings)")

        let transposer = Transposer(score: document.score, pages: document.pages, semitones: semitones)
        let musicFont = try MusicFont()
        let plans = try document.pages.indices.map { index in
            try #require(transposer.layout(ofPage: index, musicFont: musicFont)).plan
        }
        for (index, plan) in plans.enumerated() {
            #expect(plan.erasure.check.touched.isEmpty, "page \(index): erased areas reach into \(plan.erasure.check.touched)")
            #expect(plan.erasure.check.overlaps.isEmpty, "page \(index): \(plan.erasure.check.overlaps.map(\.description))")
        }

        // Each chord symbol of the result lies on its page and covers the ink drawn for it.
        let staves = document.score.staves
        #expect(result.chords.map { "\($0.staffIndex) \($0.staffChordIndex)" }
            == staves.indices.flatMap { index in staves[index].chords.indices.map { "\(index) \($0)" } })
        for chord in result.chords {
            let page = CGRect(origin: .zero, size: document.pageSizes[chord.pageIndex])
            #expect(page.contains(chord.bounds), "\(chord.text) lies on page \(chord.pageIndex)")
            let first = staves[chord.staffIndex].chords[chord.staffChordIndex].pageGlyphIndices.first
            let ink = plans[chord.pageIndex].erasure.edit.marks
                .filter { $0.replaces.contains { $0 == first.map(PageEdit.Erased.glyph) } }
                .flatMap { PageEdit.inkBoxes(of: $0.mark, musicFont: musicFont) }
            #expect(!ink.isEmpty && ink.allSatisfy { chord.bounds.insetBy(dx: -0.01, dy: -0.01).contains($0) }, "\(chord.text) covers its ink")
        }
        #expect(result.staves.map(\.barlinePositions.count) == staves.map(\.barlinePositions.count))
        // The measures are numbered as the score prints them.
        for measure in document.score.measures where measure.printedNumber != nil {
            #expect(measure.number == measure.printedNumber, "staff \(measure.staffIndex)")
        }
        return (plans, result, musicFont)
    }

    private static func pageSizes(of pdf: Data) throws -> [CGSize] {
        let provider = try #require(CGDataProvider(data: pdf as CFData))
        let document = try #require(CGPDFDocument(provider))
        return (0..<document.numberOfPages).compactMap { index in
            document.page(at: index + 1).map { $0.getBoxRect(.cropBox).size }
        }
    }

    @Test func refusesStaffWithoutMusicFont() throws {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 200)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "o o o o", attributes: [.init(kCTFontAttributeName as String): font])
        )
        context.beginPDFPage(nil)
        context.setLineWidth(0.5)
        for index in 0..<5 {
            let y = 80 + 7 * CGFloat(index)
            context.strokeLineSegments(between: [CGPoint(x: 30, y: y), CGPoint(x: 370, y: y)])
        }
        context.textPosition = CGPoint(x: 60, y: 90)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()

        let error = #expect(throws: ScoreDocumentError.self) {
            try ScoreDocument(pdf: data as Data)
        }
        guard case .unsupportedMusicFont = error else {
            Issue.record("Expected an unsupported music font, got \(String(describing: error))")
            return
        }
    }
}
