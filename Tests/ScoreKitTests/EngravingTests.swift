import CoreGraphics
import Foundation
import Testing
@testable import ScoreKit

@Suite struct EngravingTests {
    @Test func bundledMusicFontIsReachable() throws {
        let font = try #require(BundledMusicFont.bravuraURL)
        let license = try #require(BundledMusicFont.bravuraLicenseURL)
        #expect(try Data(contentsOf: font).count > 100_000)
        #expect(try String(contentsOf: license, encoding: .utf8).contains("SIL OPEN FONT LICENSE"))
    }

    @Test func musicFontHasEveryGlyph() throws {
        let font = try MusicFont()
        for symbol in SMuFLGlyph.allCases {
            #expect(font.glyph(symbol) != 0, "no glyph for \(symbol)")
            #expect(font.advance(of: symbol, size: 20) > 0, "no advance for \(symbol)")
        }
        // A black notehead is 1.18 staff spaces wide in Bravura.
        #expect(abs(font.advance(of: .noteheadBlack, size: MusicFont.staffSpacesPerEm) - 1.18) < 0.001)
    }

    @Test func overlayKeepsPagesAndSizes() throws {
        let pageSize = CGSize(width: 300, height: 420)
        let source = try Self.makePDF(pageSize: pageSize, pageCount: 2)

        var drawnPages: [Int] = []
        var chordWidth: CGFloat = 0
        let chord = try #require(ChordSymbol("Bbmaj7/D"))
        let result = try PDFOverlay.render(source) { index, _ in
            drawnPages.append(index)
            return PDFOverlay.Page(bands: .identity) { canvas in
                #expect(canvas.size == pageSize)
                canvas.erase(CGPath(rect: CGRect(x: 40, y: 40, width: 100, height: 40), transform: nil))
                canvas.strokeLine(from: CGPoint(x: 40, y: 100), to: CGPoint(x: 260, y: 100), width: 0.8)
                canvas.draw(.noteheadBlack, at: CGPoint(x: 44, y: 106), size: 24)
                chordWidth = canvas.draw(chord, at: CGPoint(x: 80, y: 80), fontName: "Times New Roman", size: 11)
            }
        }

        #expect(drawnPages == [0, 1])
        #expect(chordWidth > 20)
        let document = try #require(CGDataProvider(data: result as CFData).flatMap(CGPDFDocument.init))
        #expect(document.numberOfPages == 2)
        for number in 1...document.numberOfPages {
            let page = try #require(document.page(at: number))
            #expect(page.getBoxRect(.mediaBox).size == pageSize)
        }
    }

    private static func makePDF(pageSize: CGSize, pageCount: Int) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for _ in 0..<pageCount {
            context.beginPage(mediaBox: &mediaBox)
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 30, y: 30, width: 240, height: 360))
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }
}
