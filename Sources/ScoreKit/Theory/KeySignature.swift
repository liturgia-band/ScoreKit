/// A key signature, counted on the circle of fifths: positive for sharps, negative for flats.
public struct KeySignature: Sendable, Codable, Hashable, CustomStringConvertible {
    /// Number of sharps (positive) or flats (negative), from -7 to 7.
    public let fifths: Int

    /// The order in which sharps are added to a key signature.
    public static let sharpOrder: [Step] = [.f, .c, .g, .d, .a, .e, .b]
    /// The order in which flats are added to a key signature.
    public static let flatOrder: [Step] = [.b, .e, .a, .d, .g, .c, .f]

    /// Staff positions of the sharps on a treble staff, in half staff spaces downwards from the top line.
    private static let trebleSharpPositions = [0, 3, -1, 2, 5, 1, 4]
    /// Staff positions of the flats on a treble staff, in half staff spaces downwards from the top line.
    private static let trebleFlatPositions = [4, 1, 5, 2, 6, 3, 7]

    /// Creates a key signature with the given number of sharps (positive) or flats (negative).
    ///
    /// - Precondition: `fifths` lies between -7 and 7.
    public init(fifths: Int) {
        precondition((-7...7).contains(fifths), "A key signature has at most seven sharps or flats")
        self.fifths = fifths
    }

    /// Decodes a key signature, rejecting more than seven sharps or flats instead of trapping.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fifths = try container.decode(Int.self, forKey: .fifths)
        guard (-7...7).contains(fifths) else {
            throw DecodingError.dataCorruptedError(
                forKey: .fifths, in: container, debugDescription: "A key signature has at most seven sharps or flats"
            )
        }
        self.fifths = fifths
    }

    /// The steps the signature alters, in the order they are written.
    public var alteredSteps: [Step] {
        fifths >= 0 ? Array(Self.sharpOrder.prefix(fifths)) : Array(Self.flatOrder.prefix(-fifths))
    }

    /// The alteration the signature gives a step: 1 for a sharp, -1 for a flat, 0 otherwise.
    public func alteration(for step: Step) -> Int {
        guard alteredSteps.contains(step) else {
            return 0
        }
        return fifths > 0 ? 1 : -1
    }

    /// Staff positions of the signature's accidentals in writing order, in half staff spaces downwards
    /// from the top line (0 is the top line, 8 the bottom line).
    public func accidentalPositions(for clef: Clef) -> [Int] {
        let positions = fifths >= 0 ? Self.trebleSharpPositions : Self.trebleFlatPositions
        // The other staves show the same pattern lower: the top line is F on a treble staff, G on an
        // alto staff and A on a bass staff.
        let offset = switch clef {
        case .treble: 0
        case .alto: 1
        case .bass: 2
        }
        return positions.prefix(abs(fifths)).map { $0 + offset }
    }

    /// The number of sharps or flats, such as `3#` or `2b`.
    public var description: String {
        fifths == 0 ? "no accidentals" : fifths > 0 ? "\(fifths)#" : "\(-fifths)b"
    }
}

extension KeySignature {
    /// A key signature with the given number of sharps or flats, limited to seven: more accidentals
    /// read at the start of a staff are no key signature, and extra ones alter no further steps.
    init(clamping fifths: Int) {
        self.init(fifths: min(max(fifths, -7), 7))
    }
}
