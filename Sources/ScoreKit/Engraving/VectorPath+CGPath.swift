import CoreGraphics

extension VectorPath {
    /// The path as a `CGPath` in page coordinates, ready to erase or redraw on a `PageCanvas`.
    ///
    /// A segment that does not start where the previous one ended begins a new subpath. Every subpath
    /// is closed, as filling would close it anyway, unless `closesSubpaths` is false: a stroked line
    /// stays open, so that its stroke has caps at both ends.
    ///
    /// - Parameter move: Where the path is drawn instead; `nil` keeps it where it is.
    func cgPath(moved move: PathMove? = nil, closesSubpaths: Bool = true) -> CGPath {
        let path = CGMutablePath()
        func moved(_ point: CGPoint) -> CGPoint {
            move?.apply(to: point) ?? point
        }
        func start(at point: CGPoint) {
            if path.isEmpty {
                path.move(to: point)
            } else if path.currentPoint != point {
                if closesSubpaths {
                    path.closeSubpath()
                }
                path.move(to: point)
            }
        }
        for segment in segments {
            switch segment {
            case let .line(from, to):
                start(at: moved(from))
                path.addLine(to: moved(to))
            case let .curve(from, control1, control2, to):
                start(at: moved(from))
                path.addCurve(to: moved(to), control1: moved(control1), control2: moved(control2))
            case let .rectangle(rect):
                // Opposite corners stay opposite; a mirror only swaps which one is on top.
                let (first, second) = (moved(CGPoint(x: rect.minX, y: rect.minY)), moved(CGPoint(x: rect.maxX, y: rect.maxY)))
                path.addRect(CGRect(x: first.x, y: first.y, width: second.x - first.x, height: second.y - first.y).standardized)
            case let .quad(upperLeft, upperRight, lowerLeft, lowerRight):
                path.addLines(between: [upperLeft, upperRight, lowerRight, lowerLeft].map(moved))
                path.closeSubpath()
            }
        }
        if closesSubpaths, !path.isEmpty {
            path.closeSubpath()
        }
        return path
    }

    /// Every end and control point of the path. A curve lies within the hull of its points, so the
    /// hull of these contains the whole path.
    var points: [CGPoint] {
        segments.flatMap { segment -> [CGPoint] in
            switch segment {
            case let .line(from, to): [from, to]
            case let .curve(from, control1, control2, to): [from, control1, control2, to]
            case let .rectangle(rect): [rect.origin, CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
            case let .quad(upperLeft, upperRight, lowerLeft, lowerRight): [upperLeft, upperRight, lowerLeft, lowerRight]
            }
        }
    }

    /// Whether the path is made of straight pieces only.
    var isStraight: Bool {
        segments.allSatisfy { segment in
            if case .curve = segment { false } else { true }
        }
    }

    /// The area the path paints, including half the stroke on either side of a stroked path.
    var inkBounds: CGRect {
        guard paint != .fill else {
            return bounds
        }
        let half = (lineWidth > 0 ? lineWidth : PageEdit.defaultLineWidth) / 2
        return bounds.insetBy(dx: -half, dy: -half)
    }

    /// The ink of the path as one box per piece for a stroked path, so that an L-shaped bracket
    /// does not seem to cover the corner it encloses; one box for a filled path.
    var segmentInkBoxes: [CGRect] {
        guard paint == .stroke else {
            return [inkBounds]
        }
        let half = (lineWidth > 0 ? lineWidth : PageEdit.defaultLineWidth) / 2
        return segments.map { segment in
            let points = VectorPath(paint: paint, lineWidth: lineWidth, isClosed: false, bounds: bounds, segments: [segment]).points
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            return CGRect(
                x: (xs.min() ?? 0) - half,
                y: (ys.min() ?? 0) - half,
                width: (xs.max() ?? 0) - (xs.min() ?? 0) + 2 * half,
                height: (ys.max() ?? 0) - (ys.min() ?? 0) + 2 * half
            )
        }
    }
}
