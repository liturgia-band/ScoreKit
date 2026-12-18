import CoreGraphics

/// Everything a PDF page paints that matters for reading notation: its glyphs and its vector paths.
///
/// Coordinates are in points, in a space whose origin is the top-left corner of the visible page
/// (crop box, page rotation applied) with y growing downwards.
public struct PageContent: Sendable, Codable, Equatable {
    /// Size of the visible page in points.
    public var size: CGSize
    /// Glyphs in the order the page shows them.
    public var glyphs: [Glyph]
    /// Painted paths in the order the page paints them. Clipping paths are not included.
    public var paths: [VectorPath]

    /// Creates the content of one page.
    public init(size: CGSize, glyphs: [Glyph], paths: [VectorPath]) {
        self.size = size
        self.glyphs = glyphs
        self.paths = paths
    }
}

/// One glyph shown on a page.
public struct Glyph: Sendable, Codable, Equatable {
    /// The glyph as Unicode text, decoded through the font's encoding. Usually a single character.
    public var text: String
    /// Position of the glyph origin on the baseline.
    public var origin: CGPoint
    /// Horizontal advance of the glyph at its rendered size.
    public var advance: CGFloat
    /// PostScript name of the font without the subset prefix (`Maestro`, not `ABCDEF+Maestro`).
    public var fontName: String
    /// Rendered font size in points, after the text and page transforms.
    public var fontSize: CGFloat
    /// The colour the glyph is filled with; `nil` when the page uses a colour space the extractor
    /// does not follow.
    public var color: InkColor?
    /// The glyph's outline as a filled path on the page, when the PDF embeds a font program that
    /// can be read; `nil` for glyphs without ink, such as spaces. Its bounds are the glyph's ink box.
    public var outline: VectorPath?
    /// The glyph of the embedded font program that draws the outline, and where; set with `outline`.
    var drawing: GlyphDrawing?

    private enum CodingKeys: String, CodingKey {
        case text, origin, advance, fontName, fontSize, color, outline
    }

    /// Creates a glyph from its decoded text, placement and font.
    public init(
        text: String,
        origin: CGPoint,
        advance: CGFloat,
        fontName: String,
        fontSize: CGFloat,
        color: InkColor? = .black,
        outline: VectorPath? = nil
    ) {
        self.text = text
        self.origin = origin
        self.advance = advance
        self.fontName = fontName
        self.fontSize = fontSize
        self.color = color
        self.outline = outline
    }
}

/// One painted path: everything between the start of a path and its paint operator.
public struct VectorPath: Sendable, Codable, Equatable {
    /// How a path is painted.
    public enum Paint: String, Sendable, Codable {
        /// Filled, not stroked.
        case fill
        /// Stroked along its outline.
        case stroke
        /// Filled, then stroked.
        case fillAndStroke
    }

    /// A piece of a path.
    ///
    /// Four connected straight edges are reported as one `rectangle` when they are parallel to the
    /// axes, and as one `quad` otherwise. Anything else is reported edge by edge.
    public enum Segment: Sendable, Codable, Equatable {
        /// A straight edge.
        case line(from: CGPoint, to: CGPoint)
        /// A cubic Bézier curve.
        case curve(from: CGPoint, control1: CGPoint, control2: CGPoint, to: CGPoint)
        /// Four straight edges parallel to the axes.
        case rectangle(CGRect)
        /// Four connected straight edges that are not parallel to the axes.
        case quad(upperLeft: CGPoint, upperRight: CGPoint, lowerLeft: CGPoint, lowerRight: CGPoint)
    }

    /// Whether the path is filled, stroked or both.
    public var paint: Paint
    /// Stroke width in points; zero for a path that is only filled.
    public var lineWidth: CGFloat
    /// Whether the path was closed explicitly before painting.
    public var isClosed: Bool
    /// Smallest rectangle that contains every point of the path.
    public var bounds: CGRect
    /// The pieces of the path in drawing order.
    public var segments: [Segment]
    /// The colour of the stroke for a stroked path, of the fill otherwise; `nil` when the page uses
    /// a colour space the extractor does not follow.
    public var color: InkColor?
    /// The dash pattern of the stroke; `nil` for a solid line.
    var dash: LineDash?

    /// Creates a painted path.
    public init(paint: Paint, lineWidth: CGFloat, isClosed: Bool, bounds: CGRect, segments: [Segment], color: InkColor? = .black) {
        self.paint = paint
        self.lineWidth = lineWidth
        self.isClosed = isClosed
        self.bounds = bounds
        self.segments = segments
        self.color = color
    }
}

/// The dash pattern of a stroke (ISO 32000-1, 8.4.3.6): alternating lengths of dashes and gaps,
/// and how far into the pattern the stroke starts, in points.
struct LineDash: Sendable, Codable, Equatable {
    var lengths: [Double]
    var phase: Double

    /// The pattern of a `d` operator or a `D` entry, or nil for a solid line: an empty array, or
    /// lengths that are all zero.
    init?(lengths array: PDFArray, phase: Double) {
        let lengths = (0..<array.count).compactMap { array.number(at: $0) }
        guard lengths.contains(where: { $0 > 0 }), lengths.allSatisfy({ $0 >= 0 }) else {
            return nil
        }
        self.lengths = lengths
        self.phase = phase
    }

    private init(lengths: [Double], phase: Double) {
        self.lengths = lengths
        self.phase = phase
    }

    /// The pattern with every length multiplied by `factor`.
    func scaled(by factor: Double) -> LineDash {
        LineDash(lengths: lengths.map { $0 * factor }, phase: phase * factor)
    }
}

/// A colour a page paints with, in the device colour space it stands for.
public struct InkColor: Sendable, Codable, Hashable {
    /// A device colour space.
    public enum Space: String, Sendable, Codable, CaseIterable {
        /// One component: 0 is black, 1 white.
        case gray
        /// Red, green and blue from 0 to 1.
        case rgb
        /// Cyan, magenta, yellow and black from 0 to 1.
        case cmyk

        /// How many components a colour of the space has.
        public var componentCount: Int {
            switch self {
            case .gray: 1
            case .rgb: 3
            case .cmyk: 4
            }
        }
    }

    /// The colour space.
    public var space: Space
    /// One value per component of the space, from 0 to 1.
    public var components: [Double]

    /// Creates a colour; `components` must have as many values as the space has components.
    public init(space: Space, components: [Double]) {
        self.space = space
        self.components = components
    }

    /// Black in device gray, the initial colour of a PDF page.
    public static let black = InkColor(space: .gray, components: [0])

    /// Black in the given space: full black ink in CMYK, zero light otherwise.
    public static func black(in space: Space) -> InkColor {
        InkColor(space: space, components: space == .cmyk ? [0, 0, 0, 1] : Array(repeating: 0, count: space.componentCount))
    }
}
