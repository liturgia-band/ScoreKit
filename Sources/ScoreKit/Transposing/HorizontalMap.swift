import CoreGraphics

/// How the start of a system is respaced to make room for a wider key signature.
///
/// Everything from `start` up to `contentStart` (the time signature, an opening repeat sign) moves
/// right by `shift`. The rest of the first measure, from `contentStart` up to `end`, is compressed
/// linearly into the space that is left, so that the barline at `end` and everything after it stay
/// where they are. Left of `start` nothing moves.
struct HorizontalMap: Equatable {
    /// Where the moving part begins: just after the clef.
    var start: Double
    /// Where the compressed part begins.
    var contentStart: Double
    /// How far (points) everything between `start` and `contentStart` moves right.
    var shift: Double
    /// Where the compressed part ends, just before a barline.
    var end: Double

    /// The map that moves nothing.
    static let identity = HorizontalMap(start: 0, contentStart: 0, shift: 0, end: 0)

    var isIdentity: Bool {
        shift <= 0
    }

    /// The factor by which the compressed part shrinks.
    var compression: Double {
        Self.compression(from: contentStart, to: end, shift: shift)
    }

    /// The factor by which `contentStart ..< end` shrinks when it has to start `shift` later.
    static func compression(from contentStart: Double, to end: Double, shift: Double) -> Double {
        end > contentStart ? (end - contentStart - shift) / (end - contentStart) : 0
    }

    /// Whether `x` lies in the part that moves.
    func covers(_ x: Double) -> Bool {
        !isIdentity && x >= start && x < end
    }

    /// Where `x` ends up.
    func x(_ x: Double) -> Double {
        guard covers(x) else {
            return x
        }
        if x < contentStart {
            return x + shift
        }
        return contentStart + shift + (x - contentStart) * compression
    }

    /// How far `x` moves right.
    func displacement(at x: Double) -> Double {
        self.x(x) - x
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
        return CGVector(dx: dx + extraDx, dy: dy)
    }

    var horizontal: Horizontal
    /// Added to `horizontal`: how far a flipped stem takes the beams it carries.
    var extra: Horizontal = .constant(0)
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
        return CGPoint(x: x + horizontal.shift(at: x) + extra.shift(at: x), y: y + dy)
    }
}
