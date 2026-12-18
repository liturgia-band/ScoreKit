/// How the glyphs of a family of music fonts map to symbols.
///
/// A new font layout is added as another `MusicFontLayout` in `MusicFontTable.standard`; the reader
/// itself only ever sees `MusicSymbol` values.
struct MusicFontLayout: Sendable {
    /// What one glyph of the layout means to the reader.
    struct Entry: Sendable {
        var symbol: MusicSymbol
        /// Clef glyphs are drawn at the size of the staff, so they give the music font size of a staff.
        var setsStaffSize = false
        /// Ordinary noteheads give the size against which cue notes are recognised as smaller.
        var setsNoteheadSize = false
    }

    /// The layout applies to fonts whose PostScript name starts with one of these...
    var fontNamePrefixes: [String]
    /// ...unless the name contains one of these: the text companions of music fonts share their prefix.
    var excludedFontNameFragments: [String]
    var entries: [String: Entry]

    func covers(fontName: String) -> Bool {
        fontNamePrefixes.contains { fontName.hasPrefix($0) }
            && !excludedFontNameFragments.contains { fontName.contains($0) }
    }

    /// The layout shared by the Maestro-compatible fonts (Maestro, Petrucci, Jazz, Broadway, Engraver),
    /// plus the `!` treble clef of Emmentaler.
    static let maestroCompatible: MusicFontLayout = {
        var entries: [String: Entry] = [
            "œ": Entry(symbol: .notehead(.black), setsNoteheadSize: true),
            "Ï": Entry(symbol: .notehead(.black)),
            "˙": Entry(symbol: .notehead(.half), setsNoteheadSize: true),
            "w": Entry(symbol: .notehead(.whole), setsNoteheadSize: true),
            "Œ": Entry(symbol: .rest(duration: Fraction(1, 4))),
            "‰": Entry(symbol: .rest(duration: Fraction(1, 8))),
            "≈": Entry(symbol: .rest(duration: Fraction(1, 16))),
            "Ó": Entry(symbol: .rest(duration: Fraction(1, 2))),
            "∑": Entry(symbol: .rest(duration: nil)),
            "®": Entry(symbol: .rest(duration: Fraction(1, 32))),
            "j": Entry(symbol: .flag(count: 1, stemUp: true)),
            "J": Entry(symbol: .flag(count: 1, stemUp: false)),
            "r": Entry(symbol: .flag(count: 2, stemUp: true)),
            "R": Entry(symbol: .flag(count: 2, stemUp: false)),
            "k": Entry(symbol: .flag(count: 1, stemUp: nil)),
            "K": Entry(symbol: .flag(count: 1, stemUp: nil)),
            "b": Entry(symbol: .accidental(alter: -1)),
            "#": Entry(symbol: .accidental(alter: 1)),
            "n": Entry(symbol: .accidental(alter: 0)),
            "&": Entry(symbol: .clef(.treble), setsStaffSize: true),
            "!": Entry(symbol: .clef(.treble), setsStaffSize: true),
            "?": Entry(symbol: .clef(.bass), setsStaffSize: true),
            // The alto clef is recognised but, as in the reference implementation, does not set the staff size.
            "B": Entry(symbol: .clef(.alto)),
            "c": Entry(symbol: .commonTime),
            ".": Entry(symbol: .dot),
            " ": Entry(symbol: .space),
            "’": Entry(symbol: .rhythmSlash),
            "q": Entry(symbol: .tempoNote(duration: Fraction(1, 4))),
            "h": Entry(symbol: .tempoNote(duration: Fraction(1, 2))),
            "e": Entry(symbol: .tempoNote(duration: Fraction(1, 8))),
            "U": Entry(symbol: .mark(.fermata)),
            "u": Entry(symbol: .mark(.fermata)),
            ">": Entry(symbol: .mark(.accent)),
            "^": Entry(symbol: .mark(.marcato)),
            "-": Entry(symbol: .mark(.tenuto)),
            ",": Entry(symbol: .mark(.breathMark)),
            "˝": Entry(symbol: .mark(.diamond)),
            "%": Entry(symbol: .segno),
            "ﬁ": Entry(symbol: .coda),
            "π": Entry(symbol: .dynamic("pp")),
            "p": Entry(symbol: .dynamic("p")),
            "P": Entry(symbol: .dynamic("mp")),
            "F": Entry(symbol: .dynamic("mf")),
            "f": Entry(symbol: .dynamic("f")),
            "ƒ": Entry(symbol: .dynamic("ff")),
        ]
        for digit in 0...9 {
            entries[String(digit)] = Entry(symbol: .timeSignatureDigit(digit))
        }
        MusicFontLayout.addPrivateUseAliases(to: &entries)
        return MusicFontLayout(
            fontNamePrefixes: ["Maestro", "Jazz", "Broadway", "Engraver", "Petrucci", "Emmentaler"],
            excludedFontNameFragments: ["Text", "Times"],
            entries: entries
        )
    }()
}

extension MusicFontLayout {
    /// Start of the private-use block where symbol fonts made for Windows put their characters: such
    /// a font's `/ToUnicode` map often sends code `c` to U+F000 + `c`.
    private static let symbolFontBase: UInt32 = 0xF000

    /// Adds, for every entry whose character has a Mac OS Roman code, the private-use character a
    /// symbol font assigns that code, so that both decodings of a Maestro-compatible font read alike.
    private static func addPrivateUseAliases(to entries: inout [String: Entry]) {
        let macRoman = BaseEncoding.macRoman.glyphNames
        for code in macRoman.indices {
            guard let name = macRoman[code], let character = GlyphNames.unicode(for: name),
                  let entry = entries[String(character)],
                  let alias = Unicode.Scalar(symbolFontBase + UInt32(code)) else {
                continue
            }
            entries[String(alias)] = entry
        }
    }
}

/// The music font layouts the reader knows.
struct MusicFontTable: Sendable {
    var layouts: [MusicFontLayout]

    static let standard = MusicFontTable(layouts: [.maestroCompatible])

    /// The layout of a font, or `nil` for a text font.
    func layout(forFont fontName: String) -> MusicFontLayout? {
        layouts.first { $0.covers(fontName: fontName) }
    }
}
