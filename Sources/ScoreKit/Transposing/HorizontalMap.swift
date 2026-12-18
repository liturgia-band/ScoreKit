import CoreGraphics

/// How a system is respaced to make room for wider key signatures.
///
/// The map is made of spans, stretches of the line that move while everything between them stays.
/// A span at the start of a line or after a key change (`opening`) moves the key signature's
/// surroundings right and compresses the measures after it, so that a later barline stays where it
/// is. A span before a key signature at the end of a line (`closing`) compresses the measures before
/// it, so that the final barline and the key signature move left.
struct HorizontalMap: Equatable {
    /// A point of a span and how far it moves right; points between two knots move by the distance
    /// interpolated linearly between theirs.
    struct Knot: Equatable {
        var x: Double
        var shift: Double
    }

    /// A stretch that moves: from the first knot up to, not including, the last.
    struct Span: Equatable {
        var knots: [Knot]

        var start: Double { knots.first?.x ?? 0 }
        var end: Double { knots.last?.x ?? 0 }

        /// Everything from `start` up to `contentStart` (the time signature, an opening repeat
        /// sign) moves right by `shift`; the rest, up to `end`, is compressed linearly into the space
        /// that is left, so that the barline at `end` and everything after it stay where they are.
        static func opening(start: Double, contentStart: Double, shift: Double, end: Double) -> Span {
            Span(knots: [Knot(x: start, shift: shift), Knot(x: contentStart, shift: shift), Knot(x: end, shift: 0)])
        }

        /// Everything from `start` up to `contentEnd` is compressed linearly so that everything from
        /// `contentEnd` up to `end` (the final barline and what follows it) moves left by `shift`.
        static func closing(start: Double, contentEnd: Double, shift: Double, end: Double) -> Span {
            Span(knots: [Knot(x: start, shift: 0), Knot(x: contentEnd, shift: -shift), Knot(x: end, shift: -shift)])
        }

        /// How far `x` moves right; `nil` outside the span.
        func displacement(at x: Double) -> Double? {
            guard let first = knots.first, let last = knots.last, first.x <= x, x < last.x else {
                return nil
            }
            for (left, right) in zip(knots, knots.dropFirst()) where left.x <= x && x < right.x {
                return left.shift + (right.shift - left.shift) * (x - left.x) / (right.x - left.x)
            }
            return nil
        }
    }

    /// The spans, left to right; none of them overlap.
    private(set) var spans: [Span] = []

    /// The map that moves nothing.
    static let identity = HorizontalMap()

    private init() {}

    /// A map of the spans that move something.
    init(spans: [Span]) {
        self.spans = spans.filter { $0.knots.contains { $0.shift != 0 } }.sorted { $0.start < $1.start }
    }

    /// A map with one opening span (`Span.opening`), the identity when `shift` is not positive.
    init(start: Double, contentStart: Double, shift: Double, end: Double) {
        self.init(spans: shift > 0 ? [.opening(start: start, contentStart: contentStart, shift: shift, end: end)] : [])
    }

    var isIdentity: Bool {
        spans.isEmpty
    }

    /// The factor by which `contentStart ..< end` shrinks when it has to start `shift` later.
    static func compression(from contentStart: Double, to end: Double, shift: Double) -> Double {
        end > contentStart ? (end - contentStart - shift) / (end - contentStart) : 0
    }

    /// Whether `x` lies in a part that moves.
    func covers(_ x: Double) -> Bool {
        spans.contains { $0.start <= x && x < $0.end }
    }

    /// Where the span that `x` lies in starts; outside every span, where the next span to its right
    /// starts, or `nil` when there is none.
    func spanStart(at x: Double) -> Double? {
        spans.first { x < $0.end }?.start
    }

    /// Where `x` ends up.
    func x(_ x: Double) -> Double {
        x + displacement(at: x)
    }

    /// How far `x` moves right.
    func displacement(at x: Double) -> Double {
        spans.lazy.compactMap { $0.displacement(at: x) }.first ?? 0
    }
}

/// How an original path is drawn somewhere else: every point moves down by `dy` and right by an
/// amount that may depend on its x, after an optional mirroring to the other side of a line.
struct PathMove {
    /// How far a point moves right.
    enum Horizontal {
        /// Every point by the same distance.
        case constant(Double)
        /// Every point as the map moves its x.
        case map(HorizontalMap)
        /// Linearly from `leftShift` at `left` to `rightShift` at `right`, so that both ends of a
        /// tie stay with the notes they join.
        case between(left: Double, leftShift: Double, right: Double, rightShift: Double)

        func shift(at x: Double) -> Double {
            switch self {
            case .constant(let shift):
                shift
            case .map(let map):
                map.displacement(at: x)
            case let .between(left, leftShift, right, rightShift):
                right > left ? leftShift + (rightShift - leftShift) * min(max((x - left) / (right - left), 0), 1) : leftShift
            }
        }
    }

    /// A line through two points that a tie or slur is mirrored about, to the other side of the
    /// notes it joins.
    struct Mirror {
        var left: CGPoint
        var right: CGPoint

        func y(at x: Double) -> Double {
            let width = Double(right.x - left.x)
            guard width > 0 else {
                return Double(left.y)
            }
            let share = (x - Double(left.x)) / width
            return Double(left.y) + share * Double(right.y - left.y)
        }
    }

    /// The distance every point moves when the move is the same for all of them; `nil` otherwise.
    var translation: CGVector? {
        guard mirror == nil, case .constant(let dx) = horizontal, case .constant(let extraDx) = extra else {
            return nil
        }
        return CGVector(dx: dx + extraDx + self.dx, dy: dy)
    }

    var horizontal: Horizontal
    /// Added to `horizontal`: how far a flipped stem takes the beams it carries.
    var extra: Horizontal = .constant(0)
    /// Added to both: how far a mark set anew is moved right after it was placed, as a chord
    /// symbol is to clear its neighbour.
    var dx = 0.0
    var dy: Double
    /// Applied first, in the original position: every point goes to the other side of this line,
    /// as far from it as it was.
    var mirror: Mirror?

    /// A move by a fixed offset.
    init(dx: Double = 0, dy: Double = 0) {
        horizontal = .constant(dx)
        self.dy = dy
    }

    init(horizontal: Horizontal, extra: Horizontal = .constant(0), dy: Double = 0, mirror: Mirror? = nil) {
        self.horizontal = horizontal
        self.extra = extra
        self.dy = dy
        self.mirror = mirror
    }

    func apply(to point: CGPoint) -> CGPoint {
        let x = Double(point.x)
        var y = Double(point.y)
        if let mirror {
            y = 2 * mirror.y(at: x) - y
        }
        return CGPoint(x: x + horizontal.shift(at: x) + extra.shift(at: x) + dx, y: y + dy)
    }
}
