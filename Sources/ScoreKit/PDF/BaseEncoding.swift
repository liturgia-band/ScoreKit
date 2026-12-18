/// The predefined single-byte encodings of PDF (ISO 32000-1, Annex D) as glyph names per code.
///
/// Fonts name their encoding by one of these and may override single codes with `/Differences`.
/// Glyph names rather than Unicode values are kept because the differences are glyph names too,
/// and both go through the same name-to-Unicode lookup.
enum BaseEncoding {
    case standard
    case macRoman
    case winAnsi

    init?(name: String) {
        switch name {
        case "StandardEncoding": self = .standard
        case "MacRomanEncoding": self = .macRoman
        case "WinAnsiEncoding": self = .winAnsi
        default: return nil
        }
    }

    /// Glyph names indexed by code; `nil` for codes the encoding leaves undefined.
    var glyphNames: [String?] {
        switch self {
        case .standard: Self.standardNames
        case .macRoman: Self.macRomanNames
        case .winAnsi: Self.winAnsiNames
        }
    }

    /// Names of the printable ASCII codes 32 to 126 as Mac Roman and WinAnsi define them.
    static let asciiNames: [String] = [
        "space", "exclam", "quotedbl", "numbersign", "dollar", "percent", "ampersand", "quotesingle",
        "parenleft", "parenright", "asterisk", "plus", "comma", "hyphen", "period", "slash",
        "zero", "one", "two", "three", "four", "five", "six", "seven",
        "eight", "nine", "colon", "semicolon", "less", "equal", "greater", "question",
        "at", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O",
        "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
        "bracketleft", "backslash", "bracketright", "asciicircum", "underscore",
        "grave", "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o",
        "p", "q", "r", "s", "t", "u", "v", "w", "x", "y", "z",
        "braceleft", "bar", "braceright", "asciitilde",
    ]

    private static func table(upperHalf: [String?], lowerOverrides: [Int: String] = [:]) -> [String?] {
        var names = [String?](repeating: nil, count: 256)
        for (offset, name) in asciiNames.enumerated() {
            names[32 + offset] = name
        }
        for (code, name) in lowerOverrides {
            names[code] = name
        }
        for (offset, name) in upperHalf.enumerated() {
            names[128 + offset] = name
        }
        return names
    }

    private static let standardNames: [String?] = table(
        upperHalf: [
            nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
            nil, "exclamdown", "cent", "sterling", "fraction", "yen", "florin", "section",
            "currency", "quotesingle", "quotedblleft", "guillemotleft", "guilsinglleft", "guilsinglright", "fi", "fl",
            nil, "endash", "dagger", "daggerdbl", "periodcentered", nil, "paragraph", "bullet",
            "quotesinglbase", "quotedblbase", "quotedblright", "guillemotright", "ellipsis", "perthousand", nil, "questiondown",
            nil, "grave", "acute", "circumflex", "tilde", "macron", "breve", "dotaccent",
            "dieresis", nil, "ring", "cedilla", nil, "hungarumlaut", "ogonek", "caron",
            "emdash", nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
            nil, "AE", nil, "ordfeminine", nil, nil, nil, nil,
            "Lslash", "Oslash", "OE", "ordmasculine", nil, nil, nil, nil,
            nil, "ae", nil, nil, nil, "dotlessi", nil, nil,
            "lslash", "oslash", "oe", "germandbls", nil, nil, nil, nil,
        ],
        lowerOverrides: [39: "quoteright", 96: "quoteleft"]
    )

    private static let macRomanNames: [String?] = table(upperHalf: [
        "Adieresis", "Aring", "Ccedilla", "Eacute", "Ntilde", "Odieresis", "Udieresis", "aacute",
        "agrave", "acircumflex", "adieresis", "atilde", "aring", "ccedilla", "eacute", "egrave",
        "ecircumflex", "edieresis", "iacute", "igrave", "icircumflex", "idieresis", "ntilde", "oacute",
        "ograve", "ocircumflex", "odieresis", "otilde", "uacute", "ugrave", "ucircumflex", "udieresis",
        "dagger", "degree", "cent", "sterling", "section", "bullet", "paragraph", "germandbls",
        "registered", "copyright", "trademark", "acute", "dieresis", "notequal", "AE", "Oslash",
        "infinity", "plusminus", "lessequal", "greaterequal", "yen", "mu", "partialdiff", "summation",
        "product", "pi", "integral", "ordfeminine", "ordmasculine", "Omega", "ae", "oslash",
        "questiondown", "exclamdown", "logicalnot", "radical", "florin", "approxequal", "Delta", "guillemotleft",
        "guillemotright", "ellipsis", "space", "Agrave", "Atilde", "Otilde", "OE", "oe",
        "endash", "emdash", "quotedblleft", "quotedblright", "quoteleft", "quoteright", "divide", "lozenge",
        "ydieresis", "Ydieresis", "fraction", "currency", "guilsinglleft", "guilsinglright", "fi", "fl",
        "daggerdbl", "periodcentered", "quotesinglbase", "quotedblbase", "perthousand", "Acircumflex", "Ecircumflex", "Aacute",
        "Edieresis", "Egrave", "Iacute", "Icircumflex", "Idieresis", "Igrave", "Oacute", "Ocircumflex",
        "apple", "Ograve", "Uacute", "Ucircumflex", "Ugrave", "dotlessi", "circumflex", "tilde",
        "macron", "breve", "dotaccent", "ring", "cedilla", "hungarumlaut", "ogonek", "caron",
    ])

    /// WinAnsi maps every unused code above 127 to the bullet, as the PDF specification notes.
    private static let winAnsiNames: [String?] = table(
        upperHalf: [
            "Euro", "bullet", "quotesinglbase", "florin", "quotedblbase", "ellipsis", "dagger", "daggerdbl",
            "circumflex", "perthousand", "Scaron", "guilsinglleft", "OE", "bullet", "Zcaron", "bullet",
            "bullet", "quoteleft", "quoteright", "quotedblleft", "quotedblright", "bullet", "endash", "emdash",
            "tilde", "trademark", "scaron", "guilsinglright", "oe", "bullet", "zcaron", "Ydieresis",
            "space", "exclamdown", "cent", "sterling", "currency", "yen", "brokenbar", "section",
            "dieresis", "copyright", "ordfeminine", "guillemotleft", "logicalnot", "hyphen", "registered", "macron",
            "degree", "plusminus", "twosuperior", "threesuperior", "acute", "mu", "paragraph", "periodcentered",
            "cedilla", "onesuperior", "ordmasculine", "guillemotright", "onequarter", "onehalf", "threequarters", "questiondown",
            "Agrave", "Aacute", "Acircumflex", "Atilde", "Adieresis", "Aring", "AE", "Ccedilla",
            "Egrave", "Eacute", "Ecircumflex", "Edieresis", "Igrave", "Iacute", "Icircumflex", "Idieresis",
            "Eth", "Ntilde", "Ograve", "Oacute", "Ocircumflex", "Otilde", "Odieresis", "multiply",
            "Oslash", "Ugrave", "Uacute", "Ucircumflex", "Udieresis", "Yacute", "Thorn", "germandbls",
            "agrave", "aacute", "acircumflex", "atilde", "adieresis", "aring", "ae", "ccedilla",
            "egrave", "eacute", "ecircumflex", "edieresis", "igrave", "iacute", "icircumflex", "idieresis",
            "eth", "ntilde", "ograve", "oacute", "ocircumflex", "otilde", "odieresis", "divide",
            "oslash", "ugrave", "uacute", "ucircumflex", "udieresis", "yacute", "thorn", "ydieresis",
        ],
        lowerOverrides: [127: "bullet"]
    )
}
