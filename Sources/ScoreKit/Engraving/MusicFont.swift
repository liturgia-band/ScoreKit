import CoreText
import Foundation

/// Why the bundled music font could not be used.
enum MusicFontError: Error, Equatable {
    case missingResource
    case unreadableFont
    case missingGlyph(SMuFLGlyph)
}

/// Bravura, the SMuFL reference font, loaded from the package bundle.
///
/// The font is created from its data rather than registered with the system, so it is private to
/// ScoreKit and cannot clash with another copy of Bravura the host has installed. A `CTFont` is not
/// `Sendable`, so neither is this type: create one where you draw.
struct MusicFont {
    /// SMuFL fonts are drawn at four staff spaces to the em: a font size of `4 * staffSpace` fits the staff.
    static let staffSpacesPerEm: CGFloat = 4

    private static let fontData: Result<Data, MusicFontError> = {
        guard let url = Bundle.module.url(forResource: "Bravura", withExtension: "otf") else {
            return .failure(.missingResource)
        }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(.unreadableFont)
        }
        return .success(data)
    }()

    /// The font at a size of one point; `font(size:)` derives other sizes from it.
    private let unitFont: CTFont
    private let glyphs: [SMuFLGlyph: CGGlyph]

    /// Loads the font and checks that it has every glyph in `SMuFLGlyph`.
    init() throws(MusicFontError) {
        let data = try Self.fontData.get()
        guard let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData) else {
            throw .unreadableFont
        }
        let font = CTFontCreateWithFontDescriptor(descriptor, 1, nil)
        var glyphs: [SMuFLGlyph: CGGlyph] = [:]
        for symbol in SMuFLGlyph.allCases {
            var character = symbol.utf16
            var glyph = CGGlyph()
            // Core Text reports a missing glyph both through the result and as glyph 0 (.notdef).
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), glyph != 0 else {
                throw .missingGlyph(symbol)
            }
            glyphs[symbol] = glyph
        }
        self.unitFont = font
        self.glyphs = glyphs
    }

    /// The font at the given size in points.
    func font(size: CGFloat) -> CTFont {
        CTFontCreateCopyWithAttributes(unitFont, size, nil, nil)
    }

    /// The font's glyph for a SMuFL symbol.
    func glyph(_ symbol: SMuFLGlyph) -> CGGlyph {
        // The initializer has verified every case, so the fallback (.notdef) is never used.
        glyphs[symbol] ?? 0
    }

    /// The horizontal advance of a symbol at the given font size, in points.
    func advance(of symbol: SMuFLGlyph, size: CGFloat) -> CGFloat {
        var glyph = glyph(symbol)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(unitFont, .horizontal, &glyph, &advance, 1)
        return advance.width * size
    }

    /// The ink box of a symbol drawn with its origin at `origin` on a page whose y grows downwards.
    func inkBox(of symbol: SMuFLGlyph, at origin: CGPoint, size: CGFloat) -> CGRect {
        var glyph = glyph(symbol)
        var box = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(unitFont, .horizontal, &glyph, &box, 1)
        // The font's y grows upwards from the baseline.
        return CGRect(x: origin.x + box.minX * size, y: origin.y - box.maxY * size, width: box.width * size, height: box.height * size)
    }

    /// The outline of a symbol drawn with its origin at `origin` on a page whose y grows downwards.
    func outline(of symbol: SMuFLGlyph, at origin: CGPoint, size: CGFloat) -> CGPath {
        var transform = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: size, y: -size)
        return CTFontCreatePathForGlyph(unitFont, glyph(symbol), &transform) ?? CGMutablePath()
    }
}
