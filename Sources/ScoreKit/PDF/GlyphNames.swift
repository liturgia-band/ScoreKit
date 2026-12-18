/// Maps PostScript glyph names to Unicode, following the Adobe Glyph List conventions.
///
/// Covers every name of the predefined PDF encodings, Latin-1, Latin Extended-A, the common
/// ligatures and punctuation, and the `uniXXXX` and `uXXXX` forms. Names outside the table (for
/// example the private names of music fonts, such as `clefs.G`) have no Unicode value; the caller
/// then falls back to the character code.
enum GlyphNames {
    static func unicode(for name: String) -> Unicode.Scalar? {
        // A suffix after a period names a variant of the same character (`a.sc`, `one.oldstyle`).
        let base = name.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? name
        // Ligature names join their components with underscores; like MuPDF, use the first one.
        let component = base.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? base
        if let value = table[component] {
            return Unicode.Scalar(value)
        }
        return codePointName(component)
    }

    /// `uniXXXX` (exactly four hex digits) and `uXXXX` to `uXXXXXX`.
    private static func codePointName(_ name: String) -> Unicode.Scalar? {
        let digits: Substring
        if name.hasPrefix("uni"), name.count == 7 {
            digits = name.dropFirst(3)
        } else if name.hasPrefix("u"), (5...7).contains(name.count) {
            digits = name.dropFirst()
        } else {
            return nil
        }
        guard digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        return Unicode.Scalar(value)
    }

    private static let latinExtendedA: [String] = [
        "Amacron", "amacron", "Abreve", "abreve", "Aogonek", "aogonek", "Cacute", "cacute",
        "Ccircumflex", "ccircumflex", "Cdotaccent", "cdotaccent", "Ccaron", "ccaron", "Dcaron", "dcaron",
        "Dcroat", "dcroat", "Emacron", "emacron", "Ebreve", "ebreve", "Edotaccent", "edotaccent",
        "Eogonek", "eogonek", "Ecaron", "ecaron", "Gcircumflex", "gcircumflex", "Gbreve", "gbreve",
        "Gdotaccent", "gdotaccent", "Gcommaaccent", "gcommaaccent", "Hcircumflex", "hcircumflex", "Hbar", "hbar",
        "Itilde", "itilde", "Imacron", "imacron", "Ibreve", "ibreve", "Iogonek", "iogonek",
        "Idotaccent", "dotlessi", "IJ", "ij", "Jcircumflex", "jcircumflex", "Kcommaaccent", "kcommaaccent",
        "kgreenlandic", "Lacute", "lacute", "Lcommaaccent", "lcommaaccent", "Lcaron", "lcaron", "Ldot",
        "ldot", "Lslash", "lslash", "Nacute", "nacute", "Ncommaaccent", "ncommaaccent", "Ncaron",
        "ncaron", "napostrophe", "Eng", "eng", "Omacron", "omacron", "Obreve", "obreve",
        "Ohungarumlaut", "ohungarumlaut", "OE", "oe", "Racute", "racute", "Rcommaaccent", "rcommaaccent",
        "Rcaron", "rcaron", "Sacute", "sacute", "Scircumflex", "scircumflex", "Scedilla", "scedilla",
        "Scaron", "scaron", "Tcommaaccent", "tcommaaccent", "Tcaron", "tcaron", "Tbar", "tbar",
        "Utilde", "utilde", "Umacron", "umacron", "Ubreve", "ubreve", "Uring", "uring",
        "Uhungarumlaut", "uhungarumlaut", "Uogonek", "uogonek", "Wcircumflex", "wcircumflex", "Ycircumflex", "ycircumflex",
        "Ydieresis", "Zacute", "zacute", "Zdotaccent", "zdotaccent", "Zcaron", "zcaron", "longs",
    ]

    private static let others: [String: UInt32] = [
        "quoteleft": 0x2018, "quoteright": 0x2019, "quotesinglbase": 0x201A, "quotedblleft": 0x201C,
        "quotedblright": 0x201D, "quotedblbase": 0x201E, "guilsinglleft": 0x2039, "guilsinglright": 0x203A,
        "endash": 0x2013, "emdash": 0x2014, "dagger": 0x2020, "daggerdbl": 0x2021, "bullet": 0x2022,
        "ellipsis": 0x2026, "perthousand": 0x2030, "fraction": 0x2044, "Euro": 0x20AC, "trademark": 0x2122,
        "florin": 0x0192, "circumflex": 0x02C6, "caron": 0x02C7, "breve": 0x02D8, "dotaccent": 0x02D9,
        "ring": 0x02DA, "ogonek": 0x02DB, "tilde": 0x02DC, "hungarumlaut": 0x02DD,
        "ff": 0xFB00, "fi": 0xFB01, "fl": 0xFB02, "ffi": 0xFB03, "ffl": 0xFB04,
        "nbspace": 0x00A0, "nonbreakingspace": 0x00A0, "sfthyphen": 0x00AD, "softhyphen": 0x00AD,
        "minus": 0x2212, "notequal": 0x2260, "infinity": 0x221E, "lessequal": 0x2264, "greaterequal": 0x2265,
        "partialdiff": 0x2202, "summation": 0x2211, "product": 0x220F, "pi": 0x03C0, "integral": 0x222B,
        "Omega": 0x2126, "radical": 0x221A, "approxequal": 0x2248, "Delta": 0x2206, "lozenge": 0x25CA,
        "apple": 0xF8FF, "dotlessj": 0x0237, "Schwa": 0x018F, "schwa": 0x0259,
    ]

    private static let table: [String: UInt32] = {
        var table = others
        for (offset, name) in BaseEncoding.asciiNames.enumerated() {
            table[name] = UInt32(32 + offset)
        }
        // From 0xA1 on, WinAnsi follows Latin-1 except for the soft hyphen, which it calls `hyphen`.
        let winAnsi = BaseEncoding.winAnsi.glyphNames
        for code in 0xA1...0xFF where code != 0xAD {
            if let name = winAnsi[code] {
                table[name] = UInt32(code)
            }
        }
        for (offset, name) in latinExtendedA.enumerated() {
            table[name] = UInt32(0x100 + offset)
        }
        return table
    }()
}
