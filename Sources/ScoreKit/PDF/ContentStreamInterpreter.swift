import CoreGraphics

/// Runs the content stream of one page and collects its glyphs and painted paths.
///
/// `CGPDFScanner` parses the stream and calls back per operator (see `OperatorTable.swift`); this
/// class keeps the state those callbacks share. An instance serves a single page on a single
/// thread and is reached from the C callbacks through an unretained pointer that is only valid
/// during `run(_:)`.
final class ContentStreamInterpreter {
    private(set) var glyphs: [Glyph] = []
    private(set) var paths: [VectorPath] = []

    var state: GraphicsState
    private var savedStates: [GraphicsState] = []
    var path = PathBuilder()
    var textMatrix = CGAffineTransform.identity
    var textLineMatrix = CGAffineTransform.identity

    /// The visible page in page space; glyphs entirely outside it are not reported.
    let pageBounds: CGRect
    private var fonts: [CGPDFDictionaryRef: PDFFont] = [:]
    /// The page's content stream followed by the forms being run, innermost last.
    private var contentStreams: [CGPDFContentStreamRef] = []
    private var activeForms: Set<CGPDFStreamRef> = []
    private let operatorTable: CGPDFOperatorTableRef?

    init(pageTransform: CGAffineTransform, pageBounds: CGRect) {
        state = GraphicsState(transform: pageTransform)
        self.pageBounds = pageBounds
        operatorTable = Self.makeOperatorTable()
    }

    deinit {
        if let operatorTable {
            CGPDFOperatorTableRelease(operatorTable)
        }
    }

    func run(_ contentStream: CGPDFContentStreamRef) {
        guard let operatorTable else { return }
        let scanner = CGPDFScannerCreate(contentStream, operatorTable, Unmanaged.passUnretained(self).toOpaque())
        contentStreams.append(contentStream)
        defer {
            contentStreams.removeLast()
            CGPDFScannerRelease(scanner)
        }
        CGPDFScannerScan(scanner)
    }

    // MARK: Graphics state

    func saveState() {
        savedStates.append(state)
    }

    func restoreState() {
        if let saved = savedStates.popLast() {
            state = saved
        }
    }

    func concatenate(_ matrix: CGAffineTransform) {
        state.transform = matrix.concatenating(state.transform)
    }

    func applyGraphicsStateParameters(named name: String) {
        guard let parameters = resource(category: "ExtGState", name: name)?.dictionary else { return }
        if let lineWidth = parameters.number("LW") {
            state.lineWidth = lineWidth
        }
        if let dash = parameters.array("D"), let lengths = dash.array(at: 0), let phase = dash.number(at: 1) {
            state.dash = LineDash(lengths: lengths, phase: phase)
        }
        if let font = parameters.array("Font"), let dictionary = font.dictionary(at: 0), let size = font.number(at: 1) {
            state.text.font = self.font(for: dictionary)
            state.text.fontSize = size
        }
    }

    /// Sets the colour space for filling or stroking and its initial colour, black.
    ///
    /// Device spaces are named directly; others come from the `ColorSpace` resources. An ICC based
    /// space counts as the device space with as many components, a calibrated space as its device
    /// counterpart. Any other space (patterns, separations, indexed colours) is not followed.
    func setColorSpace(named name: String, stroking: Bool) {
        let space: InkColor.Space? = switch name {
        case "DeviceGray", "G", "CalGray": .gray
        case "DeviceRGB", "RGB", "CalRGB": .rgb
        case "DeviceCMYK", "CMYK": .cmyk
        default: resource(category: "ColorSpace", name: name).flatMap(Self.colorSpace(of:))
        }
        setColor(space.map(InkColor.black(in:)), stroking: stroking)
    }

    /// Sets a colour in the current colour space for filling or stroking, from as many operands as
    /// the space has components. In a space the extractor does not follow, the colour stays unknown
    /// and the operands are left alone.
    func setColor(from operands: Operands, stroking: Bool) {
        guard let space = (stroking ? state.strokeColor : state.fillColor)?.space else {
            return
        }
        setColor(operands.numbers(space.componentCount).map { InkColor(space: space, components: $0) }, stroking: stroking)
    }

    func setColor(_ color: InkColor?, stroking: Bool) {
        if stroking {
            state.strokeColor = color
        } else {
            state.fillColor = color
        }
    }

    private static func colorSpace(of object: PDFObject) -> InkColor.Space? {
        guard let array = object.array, let family = array.name(at: 0) else {
            return nil
        }
        switch family {
        case "CalGray": return .gray
        case "CalRGB": return .rgb
        case "ICCBased":
            var stream: CGPDFStreamRef?
            guard CGPDFArrayGetStream(array.ref, 1, &stream), let stream,
                  let components = PDFStream(ref: stream).dictionary?.integer("N")
            else {
                return nil
            }
            return InkColor.Space.allCases.first { $0.componentCount == components }
        default: return nil
        }
    }

    // MARK: Painting

    /// Paints the current path and starts a new one, as the painting operators do.
    func paintPath(fill: Bool, stroke: Bool, close: Bool) {
        if close {
            path.close()
        }
        if fill {
            let trace = PathTracer(elements: path.elements, transform: state.transform, isStroke: false)
            append(trace, paint: .fill, lineWidth: 0, color: state.fillColor, dash: nil)
        }
        if stroke {
            let trace = PathTracer(elements: path.elements, transform: state.transform, isStroke: true)
            append(trace, paint: .stroke, lineWidth: state.lineWidth * strokeScale, color: state.strokeColor, dash: state.dash?.scaled(by: strokeScale))
        }
        path.removeAll()
    }

    func endPath() {
        path.removeAll()
    }

    /// The factor line widths are scaled by. Like PyMuPDF, only uniform scales and rotations by
    /// multiples of 90 degrees are taken into account; anything else keeps the width as written.
    private var strokeScale: Double {
        let matrix = state.transform
        if matrix.a != 0, abs(matrix.a) == abs(matrix.d) {
            return abs(matrix.a)
        }
        if matrix.b != 0, abs(matrix.b) == abs(matrix.c) {
            return abs(matrix.b)
        }
        return 1
    }

    private func append(_ trace: PathTracer, paint: VectorPath.Paint, lineWidth: Double, color: InkColor?, dash: LineDash?) {
        guard !trace.segments.isEmpty else { return }
        // A stroke of exactly the segments just filled is one fill-and-stroke path, whether it
        // came from `B` or from separate `f` and `S` operators.
        if paint == .stroke, let previous = paths.last, previous.paint == .fill, previous.segments == trace.segments {
            paths[paths.count - 1].paint = .fillAndStroke
            paths[paths.count - 1].lineWidth = lineWidth
            paths[paths.count - 1].dash = dash
            return
        }
        var path = VectorPath(
            paint: paint,
            lineWidth: lineWidth,
            isClosed: trace.isClosed,
            bounds: trace.pathBounds,
            segments: trace.segments,
            color: color
        )
        path.dash = dash
        paths.append(path)
    }

    // MARK: Resources

    func font(named name: String) -> PDFFont? {
        guard let dictionary = resource(category: "Font", name: name)?.dictionary else { return nil }
        return font(for: dictionary)
    }

    /// Looks a resource up in the innermost stream first. Forms without resources of their own
    /// use those of the stream that draws them, as viewers do; `CGPDFContentStreamGetResource`
    /// does not look in the parent stream by itself.
    private func resource(category: String, name: String) -> PDFObject? {
        for contentStream in contentStreams.reversed() {
            if let object = CGPDFContentStreamGetResource(contentStream, category, name) {
                return PDFObject(ref: object)
            }
        }
        return nil
    }

    private func font(for dictionary: PDFDictionary) -> PDFFont {
        if let font = fonts[dictionary.ref] {
            return font
        }
        let font = PDFFont(dictionary: dictionary)
        fonts[dictionary.ref] = font
        return font
    }

    /// Runs a form XObject with its own matrix and resources. Images are ignored.
    func drawXObject(named name: String) {
        guard
            let contentStream = contentStreams.last,
            let stream = resource(category: "XObject", name: name)?.stream,
            let dictionary = stream.dictionary,
            dictionary.name("Subtype") == "Form",
            !activeForms.contains(stream.ref)
        else { return }

        // A form without resources is given its own dictionary, which holds none, and finds them
        // through `resource(category:name:)`.
        let resources = dictionary.dictionary("Resources") ?? dictionary
        let formStream = CGPDFContentStreamCreateWithStream(stream.ref, resources.ref, contentStream)
        defer { CGPDFContentStreamRelease(formStream) }

        // The form runs on a fresh save stack, so an unbalanced `Q` inside it cannot reach the
        // states of the stream that draws it.
        let outer = (state, savedStates, path, textMatrix, textLineMatrix)
        savedStates = []
        path = PathBuilder()
        if let matrix = dictionary.array("Matrix")?.numbers.flatMap(CGAffineTransform.init(pdfValues:)) {
            concatenate(matrix)
        }
        activeForms.insert(stream.ref)
        run(formStream)
        activeForms.remove(stream.ref)
        (state, savedStates, path, textMatrix, textLineMatrix) = outer
    }

    // MARK: Text

    func beginText() {
        textMatrix = .identity
        textLineMatrix = .identity
    }

    func moveTextLine(x: Double, y: Double) {
        textLineMatrix = CGAffineTransform(translationX: x, y: y).concatenating(textLineMatrix)
        textMatrix = textLineMatrix
    }

    func setTextMatrix(_ matrix: CGAffineTransform) {
        textMatrix = matrix
        textLineMatrix = matrix
    }

    func nextTextLine() {
        moveTextLine(x: 0, y: -state.text.leading)
    }

    /// Moves the text position by a `TJ` adjustment, given in thousandths of the font size.
    func adjustText(by thousandths: Double) {
        let text = state.text
        advanceText(by: -thousandths / 1000 * text.fontSize * text.horizontalScaling)
    }

    func showText(_ bytes: [UInt8]) {
        let text = state.text
        guard let font = text.font else { return }
        let size = CGAffineTransform(a: text.fontSize * text.horizontalScaling, b: 0, c: 0, d: text.fontSize, tx: 0, ty: text.rise)
        for glyph in font.glyphs(in: bytes) {
            let rendering = size.concatenating(textMatrix).concatenating(state.transform)
            if isVisible(font: font, rendering: rendering) {
                var placed = Glyph(
                    text: glyph.text,
                    origin: CGPoint(x: rendering.tx, y: rendering.ty),
                    advance: glyph.width * (rendering.a * rendering.a + rendering.b * rendering.b).squareRoot(),
                    fontName: font.name,
                    fontSize: rendering.expansion,
                    color: state.fillColor,
                    outline: glyph.outline.map { VectorPath(outline: $0, transform: rendering) }
                )
                placed.drawing = glyph.drawing.map { GlyphDrawing(font: $0.font, glyph: $0.glyph, transform: rendering) }
                glyphs.append(placed)
            }
            let spacing = text.characterSpacing + (glyph.isWordSpace ? text.wordSpacing : 0)
            advanceText(by: (glyph.width * text.fontSize + spacing) * text.horizontalScaling)
        }
    }

    private func advanceText(by distance: Double) {
        textMatrix = CGAffineTransform(translationX: distance, y: 0).concatenating(textMatrix)
    }

    /// Whether any part of the font's bounding box, placed at the glyph, lies on the page.
    private func isVisible(font: PDFFont, rendering: CGAffineTransform) -> Bool {
        font.boundingBox.applying(rendering).intersects(pageBounds)
    }
}
