import CoreGraphics

/// Turns a painted path into the segments of a `VectorPath`, in page space.
///
/// The rules mirror PyMuPDF's `get_drawings`, which the downstream readers were tuned on:
///
/// - Rectangles are walked as a move, three lines and a close. On a close that follows exactly
///   three lines, the lines become one `rectangle` when the first and third are horizontal and
///   the second vertical.
/// - Four consecutive lines that end where they started become one `quad`, but only in stroked
///   paths: filled shapes such as beams stay plain lines.
/// - Closing a subpath adds the closing line when it ends elsewhere than it started.
/// - `isClosed` is only set by a close that does not follow a move, which practically never
///   happens; this keeps the flag identical to the reference.
/// - The bounds include the first point and every later end and control point, but not the start
///   points of later subpaths.
struct PathTracer {
    private let transform: CGAffineTransform
    private let detectsQuads: Bool

    private(set) var segments: [VectorPath.Segment] = []
    private(set) var isClosed = false
    private var bounds: CGRect?
    private var lineCount = 0
    private var firstPoint = CGPoint.zero
    private var lastPoint = CGPoint.zero
    private var hasMove = false

    init(elements: [PathBuilder.Element], transform: CGAffineTransform, isStroke: Bool) {
        self.transform = transform
        detectsQuads = isStroke
        for element in elements {
            switch element {
            case .move(let point):
                move(to: point)
            case .line(let point):
                line(to: point)
            case .curve(let control1, let control2, let end):
                curve(control1, control2, end)
            case .rectangle(let x, let y, let width, let height):
                move(to: CGPoint(x: x, y: y))
                line(to: CGPoint(x: x + width, y: y))
                line(to: CGPoint(x: x + width, y: y + height))
                line(to: CGPoint(x: x, y: y + height))
                close()
            case .close:
                close()
            }
        }
    }

    var pathBounds: CGRect { bounds ?? .zero }

    private mutating func move(to point: CGPoint) {
        lastPoint = point.applying(transform)
        if bounds == nil {
            bounds = CGRect(origin: lastPoint, size: .zero)
        }
        firstPoint = lastPoint
        hasMove = true
        lineCount = 0
    }

    private mutating func line(to point: CGPoint) {
        let end = point.applying(transform)
        include(end)
        segments.append(.line(from: lastPoint, to: end))
        lastPoint = end
        lineCount += 1
        if lineCount == 4, detectsQuads {
            collapseQuad()
        }
    }

    private mutating func curve(_ control1: CGPoint, _ control2: CGPoint, _ end: CGPoint) {
        lineCount = 0
        let points = [control1, control2, end].map { $0.applying(transform) }
        points.forEach { include($0) }
        segments.append(.curve(from: lastPoint, control1: points[0], control2: points[1], to: points[2]))
        lastPoint = points[2]
    }

    private mutating func close() {
        if lineCount == 3, collapseRectangle() {
            return
        }
        lineCount = 0
        if hasMove {
            if lastPoint != firstPoint {
                segments.append(.line(from: lastPoint, to: firstPoint))
                lastPoint = firstPoint
            }
            hasMove = false
            isClosed = false
        } else {
            isClosed = true
        }
    }

    private mutating func include(_ point: CGPoint) {
        bounds = bounds.map { $0.union(CGRect(origin: point, size: .zero)) } ?? CGRect(origin: point, size: .zero)
    }

    /// Replaces the last four lines by a quad when they form a closed polygon.
    private mutating func collapseQuad() {
        let lines = segments.suffix(4).compactMap(\.lineEnds)
        guard lines.count == 4, lines[3].to == lines[0].from else { return }
        lineCount = 0
        segments.removeLast(4)
        segments.append(.quad(upperLeft: lines[0].from, upperRight: lines[3].from, lowerLeft: lines[1].from, lowerRight: lines[2].from))
    }

    /// Replaces the last three lines by a rectangle when they are horizontal, vertical, horizontal.
    private mutating func collapseRectangle() -> Bool {
        lineCount = 0
        let lines = segments.suffix(3).compactMap(\.lineEnds)
        guard lines.count == 3 else { return false }
        let (lowerLeft, lowerRight) = (lines[0].from, lines[0].to)
        let (upperRight, upperLeft) = (lines[2].from, lines[2].to)
        guard lowerLeft.y == lowerRight.y, lowerLeft.x == upperLeft.x, upperRight.y == upperLeft.y, upperRight.x == lowerRight.x else {
            return false
        }
        segments.removeLast(3)
        segments.append(.rectangle(CGRect(
            x: min(lowerLeft.x, upperRight.x),
            y: min(lowerLeft.y, upperRight.y),
            width: abs(upperRight.x - lowerLeft.x),
            height: abs(upperRight.y - lowerLeft.y)
        )))
        return true
    }
}

private extension VectorPath.Segment {
    var lineEnds: (from: CGPoint, to: CGPoint)? {
        if case .line(let from, let to) = self { (from, to) } else { nil }
    }
}
