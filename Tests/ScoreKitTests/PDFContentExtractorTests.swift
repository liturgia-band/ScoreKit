import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import ScoreKit

@Suite struct PDFContentExtractorTests {
    @Test func readsGlyphsAndPathsOfGeneratedPage() throws {
        let pageSize = CGSize(width: 300, height: 200)
        let text = "Score"
        let font = CTFontCreateUIFontForLanguage(.system, 12, nil) ?? CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
        let textOrigin = CGPoint(x: 40, y: 150)

        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.textPosition = textOrigin
        CTLineDraw(line, context)
        context.setLineWidth(2)
        context.move(to: CGPoint(x: 20, y: 100))
        context.addLine(to: CGPoint(x: 280, y: 100))
        context.strokePath()
        context.move(to: CGPoint(x: 20, y: 20))
        context.addLine(to: CGPoint(x: 80, y: 20))
        context.addLine(to: CGPoint(x: 50, y: 70))
        context.closePath()
        context.fillPath()
        context.fill(CGRect(x: 120, y: 30, width: 40, height: 20))
        context.endPDFPage()
        context.closePDF()

        let pages = try PDFContentExtractor.pages(of: data as Data)
        let page = try #require(pages.first)
        #expect(pages.count == 1)
        #expect(page.size == pageSize)

        // Origins come from CoreText's layout of the line, which includes kerning; advances are
        // the nominal glyph widths a PDF font records.
        let run = try #require((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let count = CTRunGetGlyphCount(run)
        var positions = [CGPoint](repeating: .zero, count: count)
        var glyphIDs = [CGGlyph](repeating: 0, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphIDs)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphIDs, &advances, count)

        #expect(page.glyphs.map(\.text).joined() == text)
        try #require(page.glyphs.count == count)
        for (index, glyph) in page.glyphs.enumerated() {
            #expect(abs(glyph.origin.x - (textOrigin.x + positions[index].x)) < 0.01)
            #expect(abs(glyph.origin.y - (pageSize.height - textOrigin.y)) < 0.01)
            #expect(abs(glyph.advance - advances[index].width) < 0.01)
            #expect(abs(glyph.fontSize - 12) < 0.01)
            #expect(!glyph.fontName.isEmpty && !glyph.fontName.contains("+"))
        }

        func flipped(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: x, y: pageSize.height - y)
        }
        try #require(page.paths.count == 3)
        let stroke = page.paths[0]
        #expect(stroke.paint == .stroke)
        #expect(stroke.lineWidth == 2)
        #expect(stroke.segments == [.line(from: flipped(20, 100), to: flipped(280, 100))])

        let triangle = page.paths[1]
        #expect(triangle.paint == .fill)
        #expect(triangle.lineWidth == 0)
        #expect(triangle.segments == [
            .line(from: flipped(20, 20), to: flipped(80, 20)),
            .line(from: flipped(80, 20), to: flipped(50, 70)),
            .line(from: flipped(50, 70), to: flipped(20, 20)),
        ])
        #expect(triangle.bounds == CGRect(x: 20, y: 130, width: 60, height: 50))

        let rectangle = page.paths[2]
        #expect(rectangle.paint == .fill)
        #expect(rectangle.segments == [.rectangle(CGRect(x: 120, y: 150, width: 40, height: 20))])
    }

    static let fixtureNames = [
        "maestro-leadsheet-a", "maestro-leadsheet-b", "petrucci-leadsheet",
        "petrucci-pianovocal", "jazz-leadsheet", "jazz-pianovocal",
        "petrucci-leadsheet-modulating", "petrucci-leadsheet-modulating-twice",
    ]

    /// Compares with what PyMuPDF read from the same file. Glyphs are compared as a set because
    /// PyMuPDF orders them by text line and adds spaces of its own; paths are compared in order.
    @Test(.enabled(if: Fixtures.isAvailable), arguments: fixtureNames)
    func matchesReference(fixture: String) throws {
        let reference = try JSONDecoder().decode([PageContent].self, from: Data(contentsOf: Fixtures.pages(fixture)))
        let pages = try PDFContentExtractor.pages(of: Data(contentsOf: Fixtures.pdf(fixture)))
        try #require(pages.count == reference.count)

        for (number, (page, expected)) in zip(pages, reference).enumerated() {
            #expect(page.size == expected.size, "page \(number)")
            let glyphs = GlyphComparison(ours: page.glyphs, reference: expected.glyphs)
            #expect(glyphs.unmatched.isEmpty, "page \(number): reference glyphs without counterpart: \(glyphs.unmatched.prefix(5))")
            #expect(glyphs.extra.isEmpty, "page \(number): glyphs not in the reference: \(glyphs.extra.prefix(5))")

            try #require(page.paths.count == expected.paths.count, "page \(number)")
            for (index, (path, expectedPath)) in zip(page.paths, expected.paths).enumerated() {
                #expect(path.matches(expectedPath), "page \(number) path \(index): \(path) expected \(expectedPath)")
            }
        }
    }
}

private let positionTolerance = 0.05

private func separation(_ a: CGPoint, _ b: CGPoint) -> Double {
    max(abs(a.x - b.x), abs(a.y - b.y))
}

/// Pairs every reference glyph except spaces with the nearest unused glyph of the same text and
/// font, and keeps what stays unpaired on either side. Spaces of ours are never extra, since the
/// reference has its own idea of where spaces are.
///
/// Where a CID font has neither a `/ToUnicode` map nor character names in its program, the
/// reference reports the raw glyph code as text, and the extractor the character that the standard
/// Macintosh glyph order puts at that code; either text pairs.
private struct GlyphComparison {
    var unmatched: [Glyph] = []
    var extra: [Glyph] = []

    init(ours: [Glyph], reference: [Glyph]) {
        var candidates: [String: [Int]] = [:]
        for (index, glyph) in ours.enumerated() {
            candidates[glyph.text + "\u{0}" + glyph.fontName, default: []].append(index)
        }
        var used = Set<Int>()
        for expected in reference where expected.text != " " {
            let texts = [expected.text] + (Self.textByGlyphOrder(expected.text).map { [$0] } ?? [])
            let nearest = texts
                .flatMap { candidates[$0 + "\u{0}" + expected.fontName, default: []] }
                .filter { !used.contains($0) }
                .min { separation(ours[$0].origin, expected.origin) < separation(ours[$1].origin, expected.origin) }
            guard let nearest, Self.matches(ours[nearest], expected) else {
                unmatched.append(expected)
                continue
            }
            used.insert(nearest)
        }
        extra = ours.indices.filter { !used.contains($0) && ours[$0].text != " " }.map { ours[$0] }
    }

    /// The character the standard Macintosh glyph order gives a raw glyph code.
    private static func textByGlyphOrder(_ text: String) -> String? {
        guard text.unicodeScalars.count == 1, let code = text.unicodeScalars.first?.value, code <= UInt32(UInt16.max) else {
            return nil
        }
        return StandardMacintoshGlyphOrder.unicode(forGlyph: CGGlyph(code)).map { String($0) }
    }

    private static func matches(_ glyph: Glyph, _ expected: Glyph) -> Bool {
        separation(glyph.origin, expected.origin) <= positionTolerance
            && abs(glyph.advance - expected.advance) <= 0.1
            && abs(glyph.fontSize - expected.fontSize) <= 0.05
    }
}

private extension VectorPath {
    func matches(_ expected: VectorPath) -> Bool {
        paint == expected.paint
            && abs(lineWidth - expected.lineWidth) <= 0.01
            && isClosed == expected.isClosed
            && bounds.matches(expected.bounds)
            && segments.count == expected.segments.count
            && zip(segments, expected.segments).allSatisfy { $0.matches($1) }
    }
}

private extension VectorPath.Segment {
    func matches(_ expected: VectorPath.Segment) -> Bool {
        switch (self, expected) {
        case let (.line(from, to), .line(expectedFrom, expectedTo)):
            [from, to].matches([expectedFrom, expectedTo])
        case let (.curve(from, control1, control2, to), .curve(expectedFrom, expectedControl1, expectedControl2, expectedTo)):
            [from, control1, control2, to].matches([expectedFrom, expectedControl1, expectedControl2, expectedTo])
        case let (.rectangle(rect), .rectangle(expectedRect)):
            rect.matches(expectedRect)
        case let (.quad(upperLeft, upperRight, lowerLeft, lowerRight), .quad(expectedUL, expectedUR, expectedLL, expectedLR)):
            [upperLeft, upperRight, lowerLeft, lowerRight].matches([expectedUL, expectedUR, expectedLL, expectedLR])
        default:
            false
        }
    }
}

private extension [CGPoint] {
    func matches(_ expected: [CGPoint]) -> Bool {
        zip(self, expected).allSatisfy { separation($0, $1) <= positionTolerance }
    }
}

private extension CGRect {
    func matches(_ expected: CGRect) -> Bool {
        separation(origin, expected.origin) <= positionTolerance
            && abs(width - expected.width) <= positionTolerance
            && abs(height - expected.height) <= positionTolerance
    }
}
