/// An exact rational number, always stored in lowest terms with a positive denominator.
///
/// Note lengths and onsets are fractions of a whole note: a quarter note is `1/4`.
public struct Fraction: Sendable, Codable, Hashable, Comparable, AdditiveArithmetic, CustomStringConvertible {
    /// The numerator in lowest terms; carries the sign.
    public let numerator: Int
    /// The denominator in lowest terms; always positive.
    public let denominator: Int

    /// Zero, as `0/1`.
    public static let zero = Fraction(0, 1)

    /// Creates the fraction `numerator / denominator`, reduced to lowest terms.
    ///
    /// - Precondition: `denominator` is not zero.
    public init(_ numerator: Int, _ denominator: Int = 1) {
        precondition(denominator != 0, "A fraction needs a denominator other than zero")
        let divisor = Self.greatestCommonDivisor(abs(numerator), abs(denominator)) * (denominator < 0 ? -1 : 1)
        self.numerator = numerator / divisor
        self.denominator = denominator / divisor
    }

    /// The fraction as `3/4`, or as a whole number when the denominator is one.
    public var description: String {
        denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)"
    }

    /// The nearest floating-point value.
    public var doubleValue: Double {
        Double(numerator) / Double(denominator)
    }

    public static func + (lhs: Fraction, rhs: Fraction) -> Fraction {
        Fraction(lhs.numerator * rhs.denominator + rhs.numerator * lhs.denominator, lhs.denominator * rhs.denominator)
    }

    public static func - (lhs: Fraction, rhs: Fraction) -> Fraction {
        Fraction(lhs.numerator * rhs.denominator - rhs.numerator * lhs.denominator, lhs.denominator * rhs.denominator)
    }

    public static func * (lhs: Fraction, rhs: Fraction) -> Fraction {
        Fraction(lhs.numerator * rhs.numerator, lhs.denominator * rhs.denominator)
    }

    public static func / (lhs: Fraction, rhs: Fraction) -> Fraction {
        Fraction(lhs.numerator * rhs.denominator, lhs.denominator * rhs.numerator)
    }

    public static func < (lhs: Fraction, rhs: Fraction) -> Bool {
        lhs.numerator * rhs.denominator < rhs.numerator * lhs.denominator
    }

    private static func greatestCommonDivisor(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (a, b)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return max(a, 1)
    }
}
