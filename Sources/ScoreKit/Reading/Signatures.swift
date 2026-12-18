/// Clef and key signature at the start of a staff, and the time signatures printed on it.
struct StaffSignatures: Sendable {
    var clef: Clef?
    /// Index into the main glyphs.
    var clefGlyphIndex: Int?
    /// Indices into the main glyphs, left to right.
    var keySignatureGlyphIndices: [Int]
    var fifths: Int
    /// Every time signature printed on the staff, left to right.
    var timeSignatures: [PlacedTimeSignature]
    /// Indices into the main glyphs of the digits of those time signatures, each signature top first.
    var timeSignatureGlyphIndices: [Int]
    var commonTimeGlyphIndices: [Int]

    /// A clef starts within this distance (points) of the start of the staff.
    private static let clefReach = 30.0
    /// Each key signature accidental follows the previous one (or the clef) within this distance (points)...
    private static let keySignatureStep = 9.0
    /// ...and the whole key signature starts within this distance of the start of the staff.
    private static let keySignatureReach = 80.0
    /// Time signature digits sit on the staff, give or take this much (points).
    private static let digitTolerance = 1.0

    init(main: [PlacedGlyph], staff: StaffLines) {
        let byX = main.indices.stableSorted(on: { main[$0].x })

        clefGlyphIndex = byX.first { index in
            if case .clef = main[index].symbol, main[index].x < staff.left + Self.clefReach { true } else { false }
        }
        clef = clefGlyphIndex.flatMap { index in
            if case .clef(let clef) = main[index].symbol { clef } else { nil }
        }

        var keySignature: [Int] = []
        var lastX = clefGlyphIndex.map { main[$0].right } ?? staff.left
        for index in byX where main[index].isAccidental {
            let x = main[index].x
            if 0 <= x - lastX && x - lastX < Self.keySignatureStep && x < staff.left + Self.keySignatureReach {
                keySignature.append(index)
                lastX = x
            }
        }
        keySignatureGlyphIndices = keySignature
        fifths = keySignature.reduce(0) { sum, index in
            if case .accidental(let alter) = main[index].symbol { sum + alter.signum() } else { sum }
        }

        let middleLine = staff.top + 2 * staff.spacing
        let digits = main.indices.filter { index in
            guard case .timeSignatureDigit = main[index].symbol else {
                return false
            }
            return staff.top - Self.digitTolerance <= main[index].y && main[index].y <= staff.bottom + Self.digitTolerance
        }
        var placed: [PlacedTimeSignature] = []
        var digitIndices: [Int] = []
        for stack in Self.stacks(of: digits, in: main) {
            // The upper number above the middle of the stack, the lower one below it.
            let ys = stack.map { main[$0].y }
            let middle = ((ys.min() ?? 0) + (ys.max() ?? 0)) / 2
            let upper = stack.filter { main[$0].y < middle }
            let lower = stack.filter { main[$0].y > middle }
            guard let beats = Self.number(from: upper, in: main), let beatUnit = Self.number(from: lower, in: main), beatUnit > 0,
                  let x = stack.map({ main[$0].x }).min() else {
                continue
            }
            placed.append(PlacedTimeSignature(x: x, signature: TimeSignature(beats: beats, beatUnit: beatUnit)))
            digitIndices += upper + lower
        }
        commonTimeGlyphIndices = main.indices.filter {
            main[$0].symbol == .commonTime && abs(main[$0].y - middleLine) < Self.digitTolerance
        }
        for index in commonTimeGlyphIndices {
            placed.append(PlacedTimeSignature(x: main[index].x, signature: TimeSignature(beats: 4, beatUnit: 4)))
        }
        timeSignatures = placed.stableSorted(on: \.x)
        timeSignatureGlyphIndices = digitIndices
    }

    /// The time signature printed at the start of the staff, before `firstEventX`.
    func timeSignature(before firstEventX: Double) -> TimeSignature? {
        timeSignatures.first.flatMap { $0.x < firstEventX ? $0.signature : nil }
    }

    /// Digits grouped into the columns that time signatures stack them in: a digit belongs to the
    /// column of the digits it overlaps horizontally.
    private static func stacks(of digits: [Int], in main: [PlacedGlyph]) -> [[Int]] {
        var stacks: [[Int]] = []
        for index in digits.stableSorted(on: { main[$0].x }) {
            if let last = stacks.last, let right = last.map({ main[$0].right }).max(), main[index].x < right - digitTolerance {
                stacks[stacks.count - 1].append(index)
            } else {
                stacks.append([index])
            }
        }
        return stacks
    }

    /// The number the digits print from left to right, such as 12 for `1` followed by `2`.
    private static func number(from digits: [Int], in main: [PlacedGlyph]) -> Int? {
        guard !digits.isEmpty else {
            return nil
        }
        return digits.stableSorted(on: { main[$0].x }).reduce(0) { number, index in
            if case .timeSignatureDigit(let digit) = main[index].symbol { number * 10 + digit } else { number }
        }
    }
}
