import CoreGraphics

/// The current path of a content stream, in user space, as its construction operators build it.
///
/// Degenerate pieces are simplified the way MuPDF simplifies them, because the reference the
/// readers were tuned on comes from MuPDF: a repeated move replaces the previous one, a line to
/// the current point is dropped unless it follows a move, a curve whose control points coincide
/// with its ends becomes a line, and a close right after a close or a rectangle does nothing.
struct PathBuilder {
    enum Element: Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case rectangle(x: Double, y: Double, width: Double, height: Double)
        case close
    }

    private(set) var elements: [Element] = []
    private var current = CGPoint.zero
    private var start = CGPoint.zero

    var isEmpty: Bool { elements.isEmpty }

    mutating func removeAll() {
        elements.removeAll(keepingCapacity: true)
    }

    mutating func move(to point: CGPoint) {
        if case .move = elements.last {
            elements[elements.count - 1] = .move(point)
        } else {
            elements.append(.move(point))
        }
        current = point
        start = point
    }

    mutating func line(to point: CGPoint) {
        guard let last = elements.last else { return }
        if point == current, last.isMove == false {
            return
        }
        elements.append(.line(point))
        current = point
    }

    /// The `c` operator.
    mutating func curve(control1: CGPoint, control2: CGPoint, to end: CGPoint) {
        guard !elements.isEmpty else { return }
        if current == control1 {
            if control2 == end {
                if control1 == control2, elements.last?.isMove == false {
                    return
                }
                line(to: end)
            } else if control1 == control2 {
                line(to: end)
            } else {
                appendCurve(control1, control2, end)
            }
        } else if control2 == end {
            if control1 == control2 {
                line(to: end)
            } else {
                appendCurve(control1, control2, end)
            }
        } else {
            appendCurve(control1, control2, end)
        }
    }

    /// The `v` operator: the first control point is the current point.
    mutating func curve(control2: CGPoint, to end: CGPoint) {
        guard !elements.isEmpty else { return }
        if control2 == end {
            if current == control2, elements.last?.isMove == false {
                return
            }
            line(to: end)
        } else if current == control2 {
            line(to: end)
        } else {
            appendCurve(current, control2, end)
        }
    }

    /// The `y` operator: the second control point is the end point.
    mutating func curve(control1: CGPoint, toEnd end: CGPoint) {
        guard !elements.isEmpty else { return }
        if current == control1 {
            if control1 == end, elements.last?.isMove == false {
                return
            }
            line(to: end)
        } else if control1 == end {
            line(to: end)
        } else {
            appendCurve(control1, end, end)
        }
    }

    mutating func rectangle(x: Double, y: Double, width: Double, height: Double) {
        if case .move = elements.last {
            elements.removeLast()
        }
        elements.append(.rectangle(x: x, y: y, width: width, height: height))
        current = CGPoint(x: x, y: y)
        start = current
    }

    mutating func close() {
        switch elements.last {
        case nil, .close, .rectangle: return
        default: break
        }
        elements.append(.close)
        current = start
    }

    private mutating func appendCurve(_ control1: CGPoint, _ control2: CGPoint, _ end: CGPoint) {
        elements.append(.curve(control1, control2, end))
        current = end
    }
}

private extension PathBuilder.Element {
    var isMove: Bool {
        if case .move = self { true } else { false }
    }
}
