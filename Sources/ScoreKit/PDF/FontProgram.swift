import CoreGraphics
import CoreText
import Foundation

/// The embedded program of a PDF font, which gives the outline of each glyph the page shows.
///
/// TrueType programs (`/FontFile2`) and compact font format programs (`/FontFile3`) are read with
/// Core Graphics; Type 1 programs (`/FontFile`) and fonts that are not embedded have no outlines.
/// Character codes are mapped to glyphs as viewers do: TrueType fonts through their `cmap` table,
/// compact fonts through glyph names, composite TrueType fonts through `/CIDToGIDMap`.
///
/// Wraps a `CTFont`, which is not `Sendable`; a program lives only as long as one extraction.
final class FontProgram {
    /// How a character code (or CID) becomes a glyph of the program.
    enum GlyphMapping {
        /// A simple TrueType font: its `cmap` subtables, with the Unicode value the encoding gives a
        /// code; `isSymbolic` follows the font descriptor's flags.
        case trueType(cmap: TrueTypeCmap, unicode: [Unicode.Scalar?], isSymbolic: Bool)
        /// A simple compact or Type 1 font: glyph names per code.
        case glyphNames([String?])
        /// A composite TrueType font: CID to glyph, the identity when `nil`.
        case cidToGlyph([CGGlyph]?)
    }

    /// The font at a size of one point, so outlines come in text space units.
    private let font: CTFont
    private let graphicsFont: CGFont
    private let mapping: GlyphMapping
    private var outlines: [CGGlyph: CGPath?] = [:]
    /// The program as the PDF embeds it.
    let embedded: EmbeddedFont
    /// Whether the program carries neither a `cmap` nor a `post` table, so nothing in it says which
    /// character a glyph is. PDF producers strip both from the subsets they embed as CID fonts.
    let lacksCharacterNaming: Bool

    /// Reads the embedded program named by a font descriptor, or returns `nil` when there is none
    /// that Core Graphics can read.
    init?(descriptor: PDFDictionary?, mapping: (TrueTypeCmap?) -> GlyphMapping?) {
        guard let descriptor,
              let stream = descriptor.stream("FontFile2") ?? descriptor.stream("FontFile3"),
              let data = stream.data,
              let provider = CGDataProvider(data: data as CFData),
              let graphicsFont = CGFont(provider)
        else {
            return nil
        }
        let cmap = (graphicsFont.table(for: TrueTypeCmap.tag) as Data?).flatMap(TrueTypeCmap.init(data:))
        lacksCharacterNaming = cmap == nil && graphicsFont.table(for: Self.postTableTag) == nil
        guard let mapping = mapping(cmap) else {
            return nil
        }
        self.graphicsFont = graphicsFont
        self.mapping = mapping
        embedded = EmbeddedFont(data: data)
        font = CTFontCreateWithGraphicsFont(graphicsFont, 1, nil, nil)
    }

    /// The outline of the glyph for a code in text space units (y up), with the glyph, or `nil` for
    /// a code without a glyph and for a glyph without ink, such as a space.
    func outline(code: UInt32) -> (path: CGPath, glyph: CGGlyph)? {
        guard let glyph = glyph(for: code), glyph != 0 else {
            return nil
        }
        if let cached = outlines[glyph] {
            return cached.map { ($0, glyph) }
        }
        let path = CTFontCreatePathForGlyph(font, glyph, nil).flatMap { $0.isEmpty ? nil : $0 }
        outlines[glyph] = path
        return path.map { ($0, glyph) }
    }

    /// The tag of the TrueType `post` table, which holds the glyph names.
    private static let postTableTag: UInt32 = 0x706F_7374

    /// The glyph of the program a code (or CID) shows, as viewers find it.
    func glyph(for code: UInt32) -> CGGlyph? {
        switch mapping {
        case let .trueType(cmap, unicode, isSymbolic):
            let scalar = code < unicode.count ? unicode[Int(code)] : nil
            return cmap.glyph(for: code, unicode: scalar, isSymbolic: isSymbolic)
        case .glyphNames(let names):
            guard code < names.count, let name = names[Int(code)] else {
                return nil
            }
            return graphicsFont.getGlyphWithGlyphName(name: name as CFString)
        case .cidToGlyph(let map):
            guard let map else {
                return CGGlyph(exactly: code)
            }
            return code < map.count ? map[Int(code)] : nil
        }
    }
}

/// The bytes of a font program embedded in the PDF, shared by every glyph drawn with it.
final class EmbeddedFont: Sendable {
    let data: Data

    init(data: Data) {
        self.data = data
    }
}

/// A glyph of an embedded font program placed on the page: the glyph, and the transform from its
/// glyph space (a font size of one point, y up) to the page (y down).
struct GlyphDrawing: Sendable, Equatable {
    let font: EmbeddedFont
    let glyph: CGGlyph
    var transform: CGAffineTransform

    static func == (lhs: GlyphDrawing, rhs: GlyphDrawing) -> Bool {
        (lhs.font === rhs.font || lhs.font.data == rhs.font.data) && lhs.glyph == rhs.glyph && lhs.transform == rhs.transform
    }

    /// The same glyph with the page transformed after it.
    func applying(_ change: CGAffineTransform) -> GlyphDrawing {
        var changed = self
        changed.transform = transform.concatenating(change)
        return changed
    }

    /// The same glyph moved on the page.
    func translated(by offset: CGVector) -> GlyphDrawing {
        applying(CGAffineTransform(translationX: offset.dx, y: offset.dy))
    }
}

/// The subtables of a TrueType `cmap` table that PDF viewers use for simple fonts:
/// (3, 0) Windows symbol, (1, 0) Macintosh Roman and (3, 1) Windows Unicode.
struct TrueTypeCmap {
    static let tag: UInt32 = 0x636D_6170

    private var windowsSymbol: [UInt32: CGGlyph]?
    private var macintoshRoman: [UInt32: CGGlyph]?
    private var windowsUnicode: [UInt32: CGGlyph]?

    init?(data: Data) {
        let table = BigEndianBytes(data)
        guard let count = table.uint16(at: 2) else {
            return nil
        }
        for index in 0..<count {
            let record = 4 + 8 * index
            guard let platform = table.uint16(at: record), let encoding = table.uint16(at: record + 2),
                  let offset = table.uint32(at: record + 4)
            else {
                return nil
            }
            switch (platform, encoding) {
            case (3, 0): windowsSymbol = Self.subtable(of: table, at: offset)
            case (1, 0): macintoshRoman = Self.subtable(of: table, at: offset)
            case (3, 1): windowsUnicode = Self.subtable(of: table, at: offset)
            default: continue
            }
        }
    }

    /// The glyph for a code: symbolic fonts look the code up in the symbol subtable (also at the
    /// private use offsets symbol fonts are built with) and then in the Macintosh subtable; other
    /// fonts look up the code's Unicode value first.
    func glyph(for code: UInt32, unicode: Unicode.Scalar?, isSymbolic: Bool) -> CGGlyph? {
        let byUnicode = unicode.flatMap { windowsUnicode?[$0.value] }
        if !isSymbolic, let byUnicode {
            return byUnicode
        }
        if let windowsSymbol {
            for base: UInt32 in [0, 0xF000, 0xF100, 0xF200] {
                if let glyph = windowsSymbol[base + code] {
                    return glyph
                }
            }
        }
        return macintoshRoman?[code] ?? byUnicode
    }

    /// Reads a subtable of format 0, 4 or 6; other formats are left out.
    private static func subtable(of table: BigEndianBytes, at offset: Int) -> [UInt32: CGGlyph]? {
        guard let format = table.uint16(at: offset) else {
            return nil
        }
        var map: [UInt32: CGGlyph] = [:]
        switch format {
        case 0:
            for code in 0..<256 {
                guard let glyph = table.uint8(at: offset + 6 + code) else { return nil }
                map[UInt32(code)] = CGGlyph(glyph)
            }
        case 4:
            guard let doubledSegments = table.uint16(at: offset + 6) else { return nil }
            let ends = offset + 14
            let starts = ends + doubledSegments + 2
            let deltas = starts + doubledSegments
            let rangeOffsets = deltas + doubledSegments
            for segment in stride(from: 0, to: doubledSegments, by: 2) {
                guard let end = table.uint16(at: ends + segment), let start = table.uint16(at: starts + segment),
                      let delta = table.uint16(at: deltas + segment), let rangeOffset = table.uint16(at: rangeOffsets + segment),
                      start <= end, end != 0xFFFF
                else {
                    continue
                }
                for code in start...end {
                    let glyph: Int
                    if rangeOffset == 0 {
                        glyph = code + delta
                    } else {
                        guard let raw = table.uint16(at: rangeOffsets + segment + rangeOffset + 2 * (code - start)) else { continue }
                        glyph = raw == 0 ? 0 : raw + delta
                    }
                    map[UInt32(code)] = CGGlyph(truncatingIfNeeded: glyph)
                }
            }
        case 6:
            guard let first = table.uint16(at: offset + 6), let count = table.uint16(at: offset + 8) else { return nil }
            for index in 0..<count {
                guard let glyph = table.uint16(at: offset + 10 + 2 * index) else { return nil }
                map[UInt32(first + index)] = CGGlyph(glyph)
            }
        default:
            return nil
        }
        return map
    }
}

/// Bounds-checked big-endian reads from font table data.
private struct BigEndianBytes {
    private let bytes: [UInt8]

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    func uint8(at offset: Int) -> Int? {
        bytes.indices.contains(offset) ? Int(bytes[offset]) : nil
    }

    func uint16(at offset: Int) -> Int? {
        guard let high = uint8(at: offset), let low = uint8(at: offset + 1) else { return nil }
        return high << 8 | low
    }

    func uint32(at offset: Int) -> Int? {
        guard let high = uint16(at: offset), let low = uint16(at: offset + 2) else { return nil }
        return high << 16 | low
    }
}

extension VectorPath {
    /// A glyph outline as a filled path on the page. Quadratic curves of TrueType outlines become cubic.
    init(outline: CGPath, transform: CGAffineTransform) {
        var segments: [Segment] = []
        var start = CGPoint.zero
        var current = CGPoint.zero
        outline.applyWithBlock { pointer in
            let element = pointer.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint:
                start = points[0].applying(transform)
                current = start
            case .addLineToPoint:
                let end = points[0].applying(transform)
                segments.append(.line(from: current, to: end))
                current = end
            case .addQuadCurveToPoint:
                let (control, end) = (points[0].applying(transform), points[1].applying(transform))
                segments.append(.curve(
                    from: current,
                    control1: CGPoint(x: current.x + 2 / 3 * (control.x - current.x), y: current.y + 2 / 3 * (control.y - current.y)),
                    control2: CGPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y)),
                    to: end
                ))
                current = end
            case .addCurveToPoint:
                let end = points[2].applying(transform)
                segments.append(.curve(
                    from: current,
                    control1: points[0].applying(transform),
                    control2: points[1].applying(transform),
                    to: end
                ))
                current = end
            case .closeSubpath:
                if current != start {
                    segments.append(.line(from: current, to: start))
                }
                current = start
            @unknown default:
                break
            }
        }
        self.init(
            paint: .fill,
            lineWidth: 0,
            isClosed: true,
            bounds: outline.boundingBoxOfPath.applying(transform),
            segments: segments
        )
    }
}
