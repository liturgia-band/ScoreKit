import CoreGraphics
import Foundation

/// One glyph of a shown string, decoded through its font.
struct DecodedGlyph {
    var text: String
    /// Horizontal displacement in text space units (glyph width divided by 1000).
    var width: Double
    /// A single-byte code 32, the only code word spacing applies to.
    var isWordSpace: Bool
    /// The outline in text space units (y up), when the font program is embedded and readable...
    var outline: CGPath?
    /// ...and the glyph of the program that draws it, in text space.
    var drawing: GlyphDrawing?

    init(text: String, width: Double, isWordSpace: Bool, program: FontProgram?, code: UInt32) {
        self.text = text
        self.width = width
        self.isWordSpace = isWordSpace
        if let program, let found = program.outline(code: code) {
            outline = found.path
            drawing = GlyphDrawing(font: program.embedded, glyph: found.glyph, transform: .identity)
        }
    }
}

/// What the extractor needs to know about a PDF font: how to split strings into codes, the text
/// and width of each code, and the name to report.
///
/// Text follows MuPDF: `/ToUnicode` first, then the glyph names of the encoding, and when both
/// are silent the character code (the CID for composite fonts) is reported as the character.
/// Music fonts rely on that last rule; their glyphs rarely have Unicode values.
///
/// One case goes further than MuPDF: a composite TrueType font without `/ToUnicode` whose embedded
/// subset lost its `cmap` and `post` tables. Its CIDs are glyph indices of the original font and say
/// nothing about characters. Such a glyph is named by its place in the standard Macintosh glyph
/// order, which is the order of fonts built for the Macintosh character set, music fonts among them
/// (see `StandardMacintoshGlyphOrder`).
///
/// Composite fonts are read with an embedded encoding CMap or as `Identity-H`; other predefined
/// CMaps (`UniJIS-UCS2-H` and the like) are read as two-byte identity too, and vertical writing
/// is treated as horizontal.
struct PDFFont {
    /// Name without subset prefix.
    let name: String
    /// Bounding box of all glyphs in text space units (1/1000 of the font size).
    let boundingBox: CGRect

    private let kind: Kind
    private let toUnicode: CMap?
    private let program: FontProgram?
    /// Set for a composite font whose text can only come from the order of its glyphs: no
    /// `/ToUnicode` map, and a font program without `cmap` and `post` tables.
    private let namesGlyphsByStandardOrder: Bool

    private enum Kind {
        case simple(encoding: [Unicode.Scalar?], widths: [Double])
        case composite(encoding: CMap, widths: CIDWidths)
    }

    init(dictionary: PDFDictionary) {
        let subtype = dictionary.name("Subtype")
        toUnicode = dictionary.stream("ToUnicode")?.data.map(CMap.init(data:)).flatMap { $0.isEmpty ? nil : $0 }
        if subtype == "Type0", let descendant = dictionary.array("DescendantFonts")?.dictionary(at: 0) {
            let encoding: CMap = if let stream = dictionary.stream("Encoding"), let data = stream.data {
                CMap(data: data)
            } else {
                .identity
            }
            name = Self.displayName(descendant.name("BaseFont") ?? dictionary.name("BaseFont") ?? "")
            kind = .composite(encoding: encoding, widths: CIDWidths(font: descendant))
            boundingBox = Self.boundingBox(of: descendant.dictionary("FontDescriptor"), matrix: Self.thousandths)
            let program = FontProgram(descriptor: descendant.dictionary("FontDescriptor")) { _ in
                // Only TrueType based CID fonts map CIDs to glyphs by a table the PDF carries.
                guard descendant.name("Subtype") == "CIDFontType2" else { return nil }
                if let stream = descendant.stream("CIDToGIDMap"), let data = stream.data {
                    let bytes = [UInt8](data)
                    return .cidToGlyph(stride(from: 0, to: bytes.count - 1, by: 2).map { CGGlyph(bytes[$0]) << 8 | CGGlyph(bytes[$0 + 1]) })
                }
                return .cidToGlyph(nil)
            }
            self.program = program
            namesGlyphsByStandardOrder = toUnicode == nil && program?.lacksCharacterNaming == true
        } else {
            let names = Self.glyphNames(of: dictionary, subtype: subtype)
            let fontMatrix = Self.type3Matrix(of: dictionary, subtype: subtype)
            let encoding = names.map { $0.flatMap(GlyphNames.unicode(for:)) }
            name = Self.displayName(dictionary.name("BaseFont") ?? dictionary.name("Name") ?? "")
            namesGlyphsByStandardOrder = false
            kind = .simple(encoding: encoding, widths: Self.simpleWidths(of: dictionary, fontMatrix: fontMatrix))
            let descriptor = dictionary.dictionary("FontDescriptor")
            program = FontProgram(descriptor: descriptor) { cmap in
                if subtype == "TrueType" {
                    let flags = descriptor?.integer("Flags") ?? 0
                    return cmap.map { .trueType(cmap: $0, unicode: encoding, isSymbolic: flags & 4 != 0) }
                }
                return .glyphNames(names)
            }
            boundingBox = if let fontMatrix {
                Self.boundingBox(of: dictionary, matrix: fontMatrix)
            } else {
                Self.boundingBox(of: dictionary.dictionary("FontDescriptor"), matrix: Self.thousandths)
            }
        }
    }

    func glyphs(in bytes: [UInt8]) -> [DecodedGlyph] {
        switch kind {
        case .simple(let encoding, let widths):
            bytes.map { byte in
                let code = CharacterCode(value: UInt32(byte), length: 1)
                return DecodedGlyph(
                    text: text(for: code, cid: code.value, encoded: encoding[Int(byte)]),
                    width: widths[Int(byte)],
                    isWordSpace: byte == 32,
                    program: program,
                    code: code.value
                )
            }
        case .composite(let encoding, let widths):
            encoding.codes(in: bytes).map { code in
                let cid = encoding.cid(for: code) ?? 0
                let byOrder = namesGlyphsByStandardOrder
                    ? program?.glyph(for: cid).flatMap(StandardMacintoshGlyphOrder.unicode(forGlyph:))
                    : nil
                return DecodedGlyph(
                    text: text(for: code, cid: cid, encoded: byOrder),
                    width: widths.width(of: cid),
                    isWordSpace: code.length == 1 && code.value == 32,
                    program: program,
                    code: cid
                )
            }
        }
    }

    private func text(for code: CharacterCode, cid: UInt32, encoded: Unicode.Scalar?) -> String {
        if let mapped = toUnicode?.text(for: code), !mapped.isEmpty, mapped != "\u{0}" {
            return mapped
        }
        if let encoded {
            return String(Character(encoded))
        }
        return String(Character(Unicode.Scalar(cid) ?? "\u{FFFD}"))
    }

    /// Drops the six-letter subset tag of embedded subsets (`ABCDEF+Name`).
    private static func displayName(_ name: String) -> String {
        let parts = name.split(separator: "+", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 6, parts[0].allSatisfy(\.isUppercase) else { return name }
        return String(parts[1])
    }

    /// Glyph names per code: the base encoding (named, or StandardEncoding for non-symbolic
    /// fonts without one) with the `/Differences` applied.
    private static func glyphNames(of font: PDFDictionary, subtype: String?) -> [String?] {
        let flags = font.dictionary("FontDescriptor")?.integer("Flags") ?? 0
        let isSymbolic = flags & 4 != 0 && flags & 32 == 0
        let fallback: [String?] = (isSymbolic || subtype == "Type3")
            ? [String?](repeating: nil, count: 256)
            : BaseEncoding.standard.glyphNames
        if let name = font.name("Encoding") {
            return BaseEncoding(name: name)?.glyphNames ?? fallback
        }
        guard let encoding = font.dictionary("Encoding") else { return fallback }
        var names = encoding.name("BaseEncoding").flatMap(BaseEncoding.init(name:))?.glyphNames ?? fallback
        if let differences = encoding.array("Differences") {
            var code = 0
            for index in 0..<differences.count {
                if let number = differences.integer(at: index) {
                    code = number
                } else if let name = differences.name(at: index) {
                    if (0..<256).contains(code) {
                        names[code] = name
                    }
                    code += 1
                }
            }
        }
        return names
    }

    /// Type 3 glyph widths are in glyph space, which `/FontMatrix` maps to text space.
    private static func type3Matrix(of font: PDFDictionary, subtype: String?) -> CGAffineTransform? {
        guard subtype == "Type3" else { return nil }
        return font.array("FontMatrix")?.numbers.flatMap(CGAffineTransform.init(pdfValues:))
            ?? thousandths
    }

    /// Widths per code from `/Widths`, `/FirstChar` and `/MissingWidth`. Fonts without `/Widths`
    /// (the non-embedded standard 14 fonts) get zero widths, since their metrics are not bundled.
    private static func simpleWidths(of font: PDFDictionary, fontMatrix: CGAffineTransform?) -> [Double] {
        let scale = (fontMatrix ?? thousandths).a
        let missing = (font.dictionary("FontDescriptor")?.number("MissingWidth") ?? 0) * scale
        var widths = [Double](repeating: missing, count: 256)
        guard let array = font.array("Widths"), let first = font.integer("FirstChar") else { return widths }
        for index in 0..<array.count where (0..<256).contains(first + index) {
            if let width = array.number(at: index) {
                widths[first + index] = width * scale
            }
        }
        return widths
    }

    /// Glyph space of all fonts but Type 3: thousandths of text space.
    private static let thousandths = CGAffineTransform(scaleX: 0.001, y: 0.001)

    /// `/FontBBox` in text space. Without one, a box of one em by one em is assumed.
    private static func boundingBox(of dictionary: PDFDictionary?, matrix: CGAffineTransform) -> CGRect {
        guard let values = dictionary?.array("FontBBox")?.numbers, values.count == 4 else {
            return CGRect(x: 0, y: -0.25, width: 1, height: 1.25)
        }
        return CGRect(x: values[0], y: values[1], width: values[2] - values[0], height: values[3] - values[1])
            .standardized
            .applying(matrix)
    }
}

/// Widths of a CID font from `/W` and `/DW`, in text space units.
struct CIDWidths {
    private var single: [UInt32: Double] = [:]
    private var ranges: [(low: UInt32, high: UInt32, width: Double)] = []
    private let defaultWidth: Double

    init(font: PDFDictionary) {
        defaultWidth = (font.number("DW") ?? 1000) / 1000
        guard let array = font.array("W") else { return }
        var index = 0
        while index + 1 < array.count {
            guard let number = array.integer(at: index), (0..<0x100_0000).contains(number) else { break }
            let first = UInt32(number)
            if let list = array.array(at: index + 1) {
                for offset in 0..<list.count {
                    if let width = list.number(at: offset) {
                        single[first + UInt32(offset)] = width / 1000
                    }
                }
                index += 2
            } else if index + 2 < array.count, let last = array.integer(at: index + 1), (number..<0x100_0000).contains(last),
                      let width = array.number(at: index + 2) {
                ranges.append((first, UInt32(last), width / 1000))
                index += 3
            } else {
                break
            }
        }
    }

    func width(of cid: UInt32) -> Double {
        if let width = single[cid] {
            return width
        }
        return ranges.first { $0.low <= cid && cid <= $0.high }?.width ?? defaultWidth
    }
}
