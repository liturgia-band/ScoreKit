import CoreGraphics

/// The parts of the PDF graphics state that affect where glyphs and paths end up.
struct GraphicsState {
    /// User space to page space (top-left origin, y down), including the page transform.
    var transform: CGAffineTransform
    var lineWidth: Double = 1
    /// The dash pattern of strokes, in user space; `nil` for solid lines.
    var dash: LineDash?
    var text = TextState()
    /// Colours for filling and stroking; `nil` in a colour space the extractor does not follow.
    var fillColor: InkColor? = .black
    var strokeColor: InkColor? = .black
}

/// Text state parameters (ISO 32000-1, 9.3). They belong to the graphics state, so `q` and `Q`
/// save and restore them; the text and line matrices do not.
struct TextState {
    var font: PDFFont?
    var fontSize: Double = 0
    var characterSpacing: Double = 0
    var wordSpacing: Double = 0
    /// `Tz` divided by 100.
    var horizontalScaling: Double = 1
    var leading: Double = 0
    var rise: Double = 0
}

extension CGAffineTransform {
    /// A matrix written as the six numbers `a b c d e f`.
    init?(pdfValues values: [Double]) {
        guard values.count == 6 else { return nil }
        self.init(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
    }

    /// The factor by which the transform scales areas, as a length: MuPDF's `fz_matrix_expansion`.
    var expansion: Double {
        (abs(a * d - b * c)).squareRoot()
    }
}
