// Arithmetic that behaves exactly like the Python reference implementation, so that values on a
// rounding boundary land on the same side.

extension Double {
    /// Nearest integer, ties to even, like Python's `round(x)`.
    var roundedToEvenInteger: Int {
        Int(rounded(.toNearestOrEven))
    }

    /// Nearest multiple of 0.01, like Python's `round(x, 2)`: decided on the exact binary value,
    /// ties to even. Multiplying by 100 first would round some values like `107.595` the other way.
    var roundedToHundredths: Double {
        let scaled = self * 100
        // `scaled + error` is exactly `self * 100`.
        let error = (-scaled).addingProduct(self, 100)
        let floor = scaled.rounded(.down)
        // Exact: both are close to each other and `scaled` is a multiple of its own ulp.
        let distanceFromHalf = (scaled - floor) - 0.5
        let roundsUp: Bool
        if distanceFromHalf != 0 {
            roundsUp = distanceFromHalf > 0
        } else if error != 0 {
            roundsUp = error > 0
        } else {
            roundsUp = floor.truncatingRemainder(dividingBy: 2) != 0
        }
        return (roundsUp ? floor + 1 : floor) / 100
    }
}

extension Int {
    /// Division rounding towards minus infinity, like Python's `//`.
    func flooredDivision(by divisor: Int) -> Int {
        let quotient = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }

    /// Remainder with the sign of the divisor, like Python's `%`.
    func flooredModulo(_ divisor: Int) -> Int {
        let remainder = self % divisor
        return remainder != 0 && (remainder < 0) != (divisor < 0) ? remainder + divisor : remainder
    }
}

extension Fraction {
    /// The fraction closest to `value` whose denominator is at most `maxDenominator`, like Python's
    /// `Fraction(value).limit_denominator(maxDenominator)`. `value` must lie in `0...1`.
    static func closest(to value: Double, maxDenominator: Int) -> Fraction {
        guard value > 0 else {
            return .zero
        }
        // The exact binary value is numerator / 2^shift.
        var numerator = Int(value.significandBitPattern | (1 << 52))
        var shift = 52 - Int(value.exponent)
        let trailingZeros = min(numerator.trailingZeroBitCount, max(shift, 0))
        numerator >>= trailingZeros
        shift -= trailingZeros
        // Below 2^-10 the nearest candidate is always zero (anything under 1 / (2 * maxDenominator) is),
        // and the denominator would no longer fit in an Int.
        guard shift <= 62 else {
            return .zero
        }
        let denominator = 1 << max(shift, 0)
        if shift <= 0 || denominator <= maxDenominator {
            return Fraction(numerator << max(-shift, 0), denominator)
        }

        // Continued fraction expansion, as CPython does it.
        var (p0, q0, p1, q1) = (0, 1, 1, 0)
        var (n, d) = (numerator, denominator)
        while true {
            let a = n / d
            let q2 = q0 + a * q1
            if q2 > maxDenominator {
                break
            }
            (p0, q0, p1, q1) = (p1, q1, p0 + a * p1, q2)
            (n, d) = (d, n - a * d)
        }
        let k = (maxDenominator - q0) / q1
        let lower = Fraction(p0 + k * p1, q0 + k * q1)
        let upper = Fraction(p1, q1)
        // Distances in Double are exact for the dyadic ties that can occur here; other near-ties differ
        // by far more than the rounding error.
        return abs(upper.doubleValue - value) <= abs(lower.doubleValue - value) ? upper : lower
    }
}

extension Sequence {
    /// Sorted by a key, keeping the original order of equal elements, like Python's `sorted`.
    func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) {
                    return true
                }
                if areInIncreasingOrder(rhs.element, lhs.element) {
                    return false
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Sorted by a comparable key, keeping the original order of equal elements.
    func stableSorted<Key: Comparable>(on key: (Element) -> Key) -> [Element] {
        stableSorted { key($0) < key($1) }
    }
}
