import CoreGraphics

/// The standard Macintosh glyph order: the 258 glyphs a TrueType `post` table of format 1 names
/// implicitly, and that a table of format 2 refers to by index.
///
/// Fonts made for the Macintosh character set put their glyphs in this order: three special
/// glyphs, the printable ASCII characters, the upper half of Mac OS Roman in code order, and a few
/// more. The music fonts of the Maestro family are such fonts. When a PDF embeds a subset of one as
/// a CID font, keeping glyph indices as CIDs but dropping the `cmap` and `post` tables and adding no
/// `/ToUnicode` map, this order is the only remaining clue to which character a glyph is.
enum StandardMacintoshGlyphOrder {
    /// The Unicode value of the glyph at an index, when the standard order names one.
    static func unicode(forGlyph glyph: CGGlyph) -> Unicode.Scalar? {
        name(forGlyph: Int(glyph)).flatMap(GlyphNames.unicode(for:))
    }

    /// The glyph name the standard order gives an index.
    static func name(forGlyph glyph: Int) -> String? {
        switch glyph {
        case asciiGlyphs:
            BaseEncoding.asciiNames[glyph - asciiGlyphs.lowerBound]
        case macRomanUpperHalfGlyphs where glyph == nonBreakingSpaceGlyph:
            "nonbreakingspace"
        case macRomanUpperHalfGlyphs:
            BaseEncoding.macRoman.glyphNames[glyph - macRomanUpperHalfGlyphs.lowerBound + 128]
        case extraGlyphs:
            extraNames[glyph - extraGlyphs.lowerBound]
        default:
            nil
        }
    }

    /// Character codes 32 to 126.
    private static let asciiGlyphs = 3...97
    /// Mac OS Roman codes 128 to 255.
    private static let macRomanUpperHalfGlyphs = 98...225
    /// Where Mac OS Roman has its no-break space (code 202), which the order names apart from the space.
    private static let nonBreakingSpaceGlyph = 172
    private static let extraGlyphs = 226...257

    private static let extraNames = [
        "Lslash", "lslash", "Scaron", "scaron", "Zcaron", "zcaron", "brokenbar", "Eth",
        "eth", "Yacute", "yacute", "Thorn", "thorn", "minus", "multiply", "onesuperior",
        "twosuperior", "threesuperior", "onehalf", "onequarter", "threequarters", "franc", "Gbreve", "gbreve",
        "Idotaccent", "Scedilla", "scedilla", "Cacute", "cacute", "Ccaron", "ccaron", "dcroat",
    ]
}
