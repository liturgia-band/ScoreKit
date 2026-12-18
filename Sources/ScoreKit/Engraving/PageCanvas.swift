import CoreGraphics
import CoreText
import Foundation

/// A drawing surface over one page, in the coordinate space of `PageContent`: points, origin at the
/// top-left corner of the visible page, y growing downwards.
///
/// Everything is painted in `ink` on top of what is already there, except the erasing operations,
/// which paint white. The canvas wraps a `CGContext`, which is not `Sendable`, so a canvas only lives
/// for the synchronous drawing call that receives it; do not keep it.
final class PageCanvas {
    /// Size of the visible page in points.
    let size: CGSize
    let musicFont: MusicFont
    /// The colour drawing operations paint with; black when `nil`.
    var ink: InkColor?
    private let context: CGContext
    private var textFonts: [TextFontKey: CTFont] = [:]
    /// The layers that hold shared shapes, by key, with the offset of their content.
    private var layers: [String: (layer: CGLayer, origin: CGPoint)] = [:]

    private struct TextFontKey: Hashable {
        var name: String
        var size: CGFloat
    }

    private static let white = CGColor(gray: 1, alpha: 1)

    private var inkColor: CGColor {
        Self.cgColor(ink ?? .black)
    }

    /// The colour in the device space it names, so that the output paints with the same values.
    private static func cgColor(_ ink: InkColor) -> CGColor {
        let space = switch ink.space {
        case .gray: CGColorSpaceCreateDeviceGray()
        case .rgb: CGColorSpaceCreateDeviceRGB()
        case .cmyk: CGColorSpaceCreateDeviceCMYK()
        }
        return CGColor(colorSpace: space, components: (ink.components + [1]).map { CGFloat($0) })
            ?? CGColor(gray: 0, alpha: 1)
    }

    /// The document's font programs as Core Graphics reads them, shared by the pages of one output.
    private let documentFonts: DocumentFonts

    /// Wraps a context whose current transformation already maps page coordinates (y down) to the device.
    ///
    /// - Parameter documentFonts: The fonts glyphs of the document are drawn with; pass the same to
    ///   every page of one output, so that it embeds each font once.
    init(context: CGContext, size: CGSize, musicFont: MusicFont, documentFonts: DocumentFonts = DocumentFonts()) {
        self.context = context
        self.size = size
        self.musicFont = musicFont
        self.documentFonts = documentFonts
    }

    // MARK: Erasing

    /// Paints a shape white with the nonzero winding rule, hiding what the original page shows there.
    func erase(_ path: CGPath) {
        context.addPath(path)
        context.setFillColor(Self.white)
        context.fillPath()
    }

    /// Paints white shapes that erase elements: their geometry filled, stroked wide, or both.
    private func paintWhite(_ path: CGPath, style: ShapeStyle) {
        context.saveGState()
        context.addPath(path)
        context.setFillColor(Self.white)
        context.setStrokeColor(Self.white)
        context.setLineWidth(style.strokeWidth)
        let lineCap = CGLineCap(rawValue: style.lineCap) ?? .butt
        context.setLineCap(lineCap)
        context.setLineJoin(lineCap == .round ? .round : .miter)
        switch (style.fills, style.strokeWidth > 0) {
        case (true, true): context.drawPath(using: .fillStroke)
        case (true, false): context.fillPath()
        case (false, _): context.strokePath()
        }
        context.restoreGState()
    }

    /// Paints erased regions white. Since all of them are white, shapes painted alike go into one
    /// path, and the areas into another, which keeps the output small.
    func erase(_ regions: [ErasurePlan.Region]) {
        var shapes: [ShapeStyle: CGMutablePath] = [:]
        var order: [ShapeStyle] = []
        let areas = CGMutablePath()
        for region in regions {
            switch region {
            case .shape(let shape):
                let style = ShapeStyle(shape)
                if shapes[style] == nil {
                    shapes[style] = CGMutablePath()
                    order.append(style)
                }
                shapes[style]?.addPath(shape.path)
            case .area(let area):
                areas.addPath(area)
            }
        }
        for style in order {
            if let path = shapes[style] {
                paintWhite(path, style: style)
            }
        }
        if !areas.isEmpty {
            erase(areas)
        }
    }

    /// How an erased shape is painted.
    private struct ShapeStyle: Hashable {
        var fills: Bool
        var strokeWidth: Double
        var lineCap: Int32

        init(_ shape: ErasedShape) {
            fills = shape.fills
            strokeWidth = shape.strokeWidth
            lineCap = shape.lineCap.rawValue
        }
    }

    /// Paints a path of the original page again in its own colour and paint mode, moved by `move`.
    func redraw(_ path: VectorPath, moved move: PathMove? = nil) {
        context.saveGState()
        let color = Self.cgColor(path.color ?? .black)
        context.setFillColor(color)
        context.setStrokeColor(color)
        context.setLineWidth(path.lineWidth > 0 ? path.lineWidth : PageEdit.defaultLineWidth)
        context.setLineCap(.butt)
        if let dash = path.dash {
            context.setLineDash(phase: dash.phase, lengths: dash.lengths.map { CGFloat($0) })
        }
        context.addPath(path.cgPath(moved: move, closesSubpaths: path.paint != .stroke || path.isClosed))
        switch path.paint {
        case .fill: context.fillPath()
        case .stroke: context.strokePath()
        case .fillAndStroke: context.drawPath(using: .fillStroke)
        }
        context.restoreGState()
    }

    // MARK: Drawing

    /// Fills a shape in `color`, black when `nil`, with the nonzero winding rule.
    func paint(_ area: CGPath, color: InkColor?) {
        context.addPath(area)
        context.setFillColor(Self.cgColor(color ?? .black))
        context.fillPath()
    }

    /// Strokes a straight line with butt caps.
    func strokeLine(from start: CGPoint, to end: CGPoint, width: CGFloat) {
        context.setStrokeColor(inkColor)
        context.setLineWidth(width)
        context.setLineCap(.butt)
        context.strokeLineSegments(between: [start, end])
    }

    /// Draws a SMuFL glyph with its origin at `origin` on the baseline.
    ///
    /// - Parameter size: The font size in points; `4 * staffSpace` draws the glyph at staff size.
    func draw(_ symbol: SMuFLGlyph, at origin: CGPoint, size: CGFloat) {
        var glyph = musicFont.glyph(symbol)
        var position = CGPoint.zero
        let font = musicFont.font(size: size)
        context.setFillColor(inkColor)
        upright(at: origin) {
            CTFontDrawGlyphs(font, &glyph, &position, 1, context)
        }
    }

    /// The horizontal advance of a SMuFL glyph at the given font size.
    func advance(of symbol: SMuFLGlyph, size: CGFloat) -> CGFloat {
        musicFont.advance(of: symbol, size: size)
    }

    /// Draws text in a font installed on the system, with the start of its baseline at `origin`,
    /// and returns its advance width.
    ///
    /// Core Text substitutes a default font when no font has the given PostScript or family name.
    @discardableResult
    func drawText(_ text: String, at origin: CGPoint, fontName: String, size: CGFloat) -> CGFloat {
        let line = self.line(text, fontName: fontName, size: size)
        context.setFillColor(inkColor)
        upright(at: origin) {
            context.textPosition = .zero
            CTLineDraw(line, context)
        }
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    /// Fills a shared shape with its origin at `origin`: as its glyph in the document's own font
    /// program, which the output embeds as a subset, or else as an outline, which a PDF context
    /// stores once and refers to wherever it is drawn again. Both keep pages with many moved
    /// glyphs small.
    func draw(_ shape: SharedShape, at origin: CGPoint) {
        if let glyph = shape.glyph, let font = documentFonts.font(drawing: glyph, as: shape.outline) {
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            context.concatenate(glyph.transform)
            context.setFont(font)
            context.setFontSize(1)
            context.textMatrix = .identity
            context.setTextDrawingMode(.fill)
            context.setFillColor(Self.cgColor(shape.outline.color ?? .black))
            context.showGlyphs([glyph.glyph], at: [.zero])
            context.restoreGState()
            return
        }
        guard let (layer, offset) = layer(for: shape) else {
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            fill(shape.outline, in: context)
            context.restoreGState()
            return
        }
        context.draw(layer, at: CGPoint(x: origin.x + offset.x, y: origin.y + offset.y))
    }

    private func layer(for shape: SharedShape) -> (CGLayer, CGPoint)? {
        if let known = layers[shape.key] {
            return known
        }
        // The layer clips to its own bounds; a little room keeps anti-aliased edges whole.
        let bounds = shape.outline.bounds.insetBy(dx: -1, dy: -1).integral
        guard bounds.width > 0, bounds.height > 0,
              let layer = CGLayer(context, size: bounds.size, auxiliaryInfo: nil), let layerContext = layer.context
        else {
            return nil
        }
        layerContext.translateBy(x: -bounds.minX, y: -bounds.minY)
        fill(shape.outline, in: layerContext)
        layers[shape.key] = (layer, bounds.origin)
        return (layer, bounds.origin)
    }

    private func fill(_ outline: VectorPath, in context: CGContext) {
        context.setFillColor(Self.cgColor(outline.color ?? .black))
        context.addPath(outline.cgPath())
        context.fillPath()
    }

    // MARK: Helpers

    /// The advance of text set in a system font, as `drawText` sets it.
    static func textAdvance(of text: String, fontName: String, size: CGFloat) -> CGFloat {
        CTLineGetTypographicBounds(line(text, font: CTFontCreateWithName(fontName as CFString, size, nil)), nil, nil, nil)
    }

    /// The outlines of text set in a system font with the start of its baseline at `origin`, as
    /// `drawText` sets it, on a page whose y grows downwards.
    static func textOutline(of text: String, at origin: CGPoint, fontName: String, size: CGFloat) -> CGPath {
        let outline = CGMutablePath()
        let line = line(text, font: CTFontCreateWithName(fontName as CFString, size, nil))
        for case let run as CTRun in CTLineGetGlyphRuns(line) as? [Any] ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String].map({ $0 as AnyObject }),
                  CFGetTypeID(value) == CTFontGetTypeID()
            else {
                continue
            }
            let font = unsafeDowncast(value, to: CTFont.self)
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                var transform = CGAffineTransform(translationX: origin.x + position.x, y: origin.y - position.y).scaledBy(x: 1, y: -1)
                if let path = CTFontCreatePathForGlyph(font, glyph, &transform) {
                    outline.addPath(path)
                }
            }
        }
        return outline
    }

    private func line(_ text: String, fontName: String, size: CGFloat) -> CTLine {
        Self.line(text, font: textFont(name: fontName, size: size))
    }

    private static func line(_ text: String, font: CTFont) -> CTLine {
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            // Take the fill colour from the context instead of Core Text's default.
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
        return CTLineCreateWithAttributedString(string as CFAttributedString)
    }

    private func textFont(name: String, size: CGFloat) -> CTFont {
        let key = TextFontKey(name: name, size: size)
        if let font = textFonts[key] {
            return font
        }
        let font = CTFontCreateWithName(name as CFString, size, nil)
        textFonts[key] = font
        return font
    }

    /// Runs drawing code in a space with its origin at `origin` and y growing upwards, the orientation
    /// Core Text draws glyphs in. Without this, text in the y-down page space would be mirrored.
    private func upright(at origin: CGPoint, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        draw()
        context.restoreGState()
    }
}

/// The font programs embedded in a document, read by Core Graphics once for a whole output.
final class DocumentFonts {
    private var fonts: [ObjectIdentifier: (embedded: EmbeddedFont, font: CGFont?)] = [:]
    /// The same, by program: pages that each name the same program share one font.
    private var programs: [Data: CGFont?] = [:]
    private var matches: [MatchKey: Bool] = [:]

    private struct MatchKey: Hashable {
        var font: ObjectIdentifier
        var glyph: CGGlyph
        var transform: [CGFloat]
    }

    /// The font that draws a glyph as its outline shows it, or `nil` when Core Graphics cannot read
    /// the program or the glyph it draws has other bounds than the outline.
    func font(drawing glyph: GlyphDrawing, as outline: VectorPath) -> CGFont? {
        let id = ObjectIdentifier(glyph.font)
        let font: CGFont?
        if let known = fonts[id] {
            font = known.font
        } else {
            let data = glyph.font.data
            font = programs[data] ?? CGDataProvider(data: data as CFData).flatMap(CGFont.init)
            programs[data] = font
            fonts[id] = (glyph.font, font)
        }
        guard let font else {
            return nil
        }
        let transform = glyph.transform
        let key = MatchKey(font: ObjectIdentifier(font), glyph: glyph.glyph, transform: [transform.a, transform.b, transform.c, transform.d])
        if let known = matches[key] {
            return known ? font : nil
        }
        // The translation of the transform moves the glyph and its outline alike.
        var shape = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: 0, ty: 0)
        let drawn = CTFontCreatePathForGlyph(CTFontCreateWithGraphicsFont(font, 1, nil, nil), glyph.glyph, &shape)?.boundingBoxOfPath
        let expected = outline.bounds.offsetBy(dx: -transform.tx, dy: -transform.ty)
        let matches = drawn.map { box in
            abs(box.minX - expected.minX) < Self.tolerance && abs(box.minY - expected.minY) < Self.tolerance
                && abs(box.maxX - expected.maxX) < Self.tolerance && abs(box.maxY - expected.maxY) < Self.tolerance
        } ?? false
        self.matches[key] = matches
        return matches ? font : nil
    }

    /// Bounds closer than this (points) count as the same.
    private static let tolerance = 0.01
}
