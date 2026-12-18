import CoreGraphics

/// The music symbols the document itself prints, as outlines to draw new ones with.
///
/// For every symbol the transposer may have to draw (noteheads, flags, accidentals, the
/// augmentation dot), the first glyph of the document that prints it and has an outline serves as
/// its model. New symbols are drawn from these models, so that they match the ones around them;
/// a flag the document prints in one direction only is drawn in the other as its mirror image, and
/// any other symbol the document never prints is drawn in Bravura. The choice is made per document
/// and per symbol, never per note, so a page never shows two designs of one symbol.
struct DocumentGlyphs: Sendable {
    /// A symbol as the document prints it, at a font size of one point with its origin at zero.
    struct Model: Sendable {
        var outline: VectorPath
        /// The advance at a font size of one point.
        var advance: Double
        /// The glyph of the document's font program that draws the outline.
        var glyph: GlyphDrawing?

        /// A glyph of the page brought to a font size of one point with its origin at zero.
        init?(_ glyph: Glyph) {
            guard let outline = glyph.outline, glyph.fontSize > 0 else {
                return nil
            }
            let scale = 1 / Double(glyph.fontSize)
            let transform = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -glyph.origin.x, y: -glyph.origin.y)
            self.init(outline: outline.applying(transform), advance: Double(glyph.advance) * scale, glyph: glyph.drawing?.applying(transform))
        }

        init(outline: VectorPath, advance: Double, glyph: GlyphDrawing?) {
            self.outline = outline
            self.advance = advance
            self.glyph = glyph
        }

        /// The model as a shape of the given size and colour, with its origin at zero.
        func shape(size: Double, color: InkColor?, key: String) -> SharedShape {
            let scale = CGAffineTransform(scaleX: size, y: size)
            var outline = outline.applying(scale)
            outline.color = color
            return SharedShape(outline: outline, origin: .zero, key: "\(key) \(size)", glyph: glyph?.applying(scale))
        }
    }

    private(set) var models: [SMuFLGlyph: Model] = [:]
    /// Where a flag sits relative to the tip of its stem, at a font size of one point: the offset
    /// of its origin from the point where the middle of the stem ends.
    private(set) var flagAnchors: [SMuFLGlyph: CGVector] = [:]

    /// - Parameters:
    ///   - pages: Every page of the document.
    ///   - staves: The staves read from them, whose stems tell where flags attach.
    init(pages: [PageContent], staves: [Staff]) {
        for staff in staves {
            let stems = staff.events.compactMap(\.stem)
            for glyph in staff.source.glyphs {
                guard let symbol = glyph.symbol, case .flag = symbol, let flag = SMuFLGlyph(symbol),
                      flagAnchors[flag] == nil, glyph.size > 0,
                      let stem = stems.first(where: { abs($0.x - glyph.x) < 1.6 && abs($0.tip - glyph.y) < 3 * staff.lines.spacing })
                else {
                    continue
                }
                flagAnchors[flag] = CGVector(dx: (glyph.x - stem.x) / glyph.size, dy: (glyph.y - stem.tip) / glyph.size)
            }
        }
        for page in pages {
            for glyph in page.glyphs {
                guard let symbol = MusicFontTable.standard.layout(forFont: glyph.fontName)?.entries[glyph.text]?.symbol,
                      let smufl = SMuFLGlyph(symbol), models[smufl] == nil, let model = Model(glyph)
                else {
                    continue
                }
                // A flag is only of use with the place where it attaches.
                if case .flag = symbol, flagAnchors[smufl] == nil {
                    continue
                }
                models[smufl] = model
            }
        }
        // A flag for a stem down is the flag for a stem up turned upside down, and the other way
        // round; it hangs from the tip at the mirrored offset.
        for count in 1...Self.maximumFlagCount {
            for stemUp in [true, false] {
                guard let missing = SMuFLGlyph.flag(count: count, stemUp: stemUp), models[missing] == nil,
                      let present = SMuFLGlyph.flag(count: count, stemUp: !stemUp),
                      let model = models[present], let anchor = flagAnchors[present]
                else {
                    continue
                }
                let mirror = CGAffineTransform(scaleX: 1, y: -1)
                models[missing] = Model(outline: model.outline.applying(mirror), advance: model.advance, glyph: model.glyph?.applying(mirror))
                flagAnchors[missing] = CGVector(dx: anchor.dx, dy: -anchor.dy)
            }
        }
    }

    /// Flags are mirrored up to this many beams' worth.
    private static let maximumFlagCount = 5
}

/// How large a symbol is drawn: at the document's font size when the document's own design is
/// used, at the Bravura size that fits the staff otherwise.
struct SymbolSize {
    var document: Double
    var bravura: Double

    func scaled(by factor: Double) -> SymbolSize {
        SymbolSize(document: document * factor, bravura: bravura * factor)
    }
}

/// Draws music symbols from the document's own outlines where it has them, and in Bravura otherwise.
struct NotationGlyphs {
    let document: DocumentGlyphs
    let chords: DocumentChords
    let bravura: MusicFont

    /// Whether the document's own design of the symbol is used.
    func isFromDocument(_ symbol: SMuFLGlyph) -> Bool {
        document.models[symbol] != nil
    }

    /// The mark that draws a symbol with its origin at `origin`, in `ink`.
    func mark(_ symbol: SMuFLGlyph, at origin: CGPoint, size: SymbolSize, ink: InkColor?) -> PageEdit.Mark {
        guard let model = document.models[symbol] else {
            return .glyph(symbol, origin: origin, size: size.bravura)
        }
        return .shape(model.shape(size: size.document, color: ink, key: "\(symbol)"), at: origin)
    }

    /// The mark that draws a flag hanging from the tip of a stem whose middle is at `stemX`.
    func flagMark(_ flag: SMuFLGlyph, stemX: Double, tip: Double, stemWidth: Double, size: SymbolSize, ink: InkColor?) -> PageEdit.Mark {
        if let anchor = document.flagAnchors[flag], isFromDocument(flag) {
            let origin = CGPoint(x: stemX + anchor.dx * size.document, y: tip + anchor.dy * size.document)
            return mark(flag, at: origin, size: size, ink: ink)
        }
        // Bravura's flags attach with their left edge on the left edge of the stem.
        let width = stemWidth > 0 ? stemWidth : PageEdit.defaultLineWidth
        return .glyph(flag, origin: CGPoint(x: stemX - width / 2, y: tip), size: size.bravura)
    }

    /// The advance of a symbol at the given size.
    func advance(of symbol: SMuFLGlyph, size: SymbolSize) -> Double {
        guard let model = document.models[symbol] else {
            return Double(bravura.advance(of: symbol, size: size.bravura))
        }
        return model.advance * size.document
    }

    /// The ink box of a symbol drawn with its origin at `origin`.
    func inkBox(of symbol: SMuFLGlyph, at origin: CGPoint, size: SymbolSize) -> CGRect {
        guard let model = document.models[symbol] else {
            return bravura.inkBox(of: symbol, at: origin, size: size.bravura)
        }
        let box = model.outline.bounds
        return CGRect(
            x: origin.x + box.minX * size.document,
            y: origin.y + box.minY * size.document,
            width: box.width * size.document,
            height: box.height * size.document
        )
    }
}

extension SMuFLGlyph {
    /// The glyph for a symbol the reader found, when the transposer can draw it.
    init?(_ symbol: MusicSymbol) {
        switch symbol {
        case .notehead(let notehead):
            self = .notehead(notehead)
        case .flag(let count, let stemUp?):
            guard let flag = SMuFLGlyph.flag(count: count, stemUp: stemUp) else {
                return nil
            }
            self = flag
        case .accidental(let alter):
            guard (-1...1).contains(alter), let accidental = SMuFLGlyph.accidentals(alter: alter).first else {
                return nil
            }
            self = accidental
        case .dot:
            self = .augmentationDot
        default:
            return nil
        }
    }
}

extension VectorPath {
    /// The path with every point transformed; meant for transforms that scale both axes alike and
    /// move, under which rectangles stay rectangles.
    func applying(_ transform: CGAffineTransform) -> VectorPath {
        func point(_ p: CGPoint) -> CGPoint {
            p.applying(transform)
        }
        let segments = segments.map { segment -> Segment in
            switch segment {
            case let .line(from, to):
                .line(from: point(from), to: point(to))
            case let .curve(from, control1, control2, to):
                .curve(from: point(from), control1: point(control1), control2: point(control2), to: point(to))
            case let .rectangle(rect):
                .rectangle(rect.applying(transform).standardized)
            case let .quad(upperLeft, upperRight, lowerLeft, lowerRight):
                .quad(upperLeft: point(upperLeft), upperRight: point(upperRight), lowerLeft: point(lowerLeft), lowerRight: point(lowerRight))
            }
        }
        let scale = (abs(transform.a) + abs(transform.d)) / 2
        return VectorPath(
            paint: paint,
            lineWidth: lineWidth * scale,
            isClosed: isClosed,
            bounds: bounds.applying(transform).standardized,
            segments: segments,
            color: color
        )
    }
}
