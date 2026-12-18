/// Lyrics and the printed measure number below a staff.
struct TextBelow: Sendable {
    var lyrics: [LyricSyllable] = []
    var lyricLines: [LyricLine] = []
    var printedMeasureNumber: Int?

    /// Text this far (points) below the bottom line is below the staff rather than on it.
    private static let clearance = 4.0
    /// Glyphs further apart than this (points) start a new token...
    private static let tokenGap = 2.5
    /// ...as do glyphs whose baselines differ by more than this (points).
    private static let baselineTolerance = 2.0
    /// A measure number starts within this distance (points) of the start of the staff.
    private static let numberReach = 12.0
    /// Hyphens and extenders that may lead a token; they are split off as separate hyphens.
    private static let leadingHyphens: Set<String> = ["-", "\u{2013}", "_"]
    /// Hyphens that may end a token.
    private static let trailingHyphens: Set<String> = ["-", "\u{2013}"]
    /// Glyphs within this distance (points) of a line's baseline are on that line.
    private static let lineTolerance = 0.75
    /// A line of lyrics reaches this far (points) before the start of the staff and after its end.
    private static let lineReach = (before: 40.0, after: 10.0)
    /// A verse number ends at most this many of its font sizes before the syllable it leads into.
    private static let verseNumberGap = 1.0

    /// - Parameter extra: Glyphs below the staff's band that are read with it.
    init(glyphs: StaffGlyphs, staff: StaffLines, extra: [PlacedGlyph] = []) {
        // Lines of text are told apart by baselines rounded to 4 points, then read left to right.
        let below = (glyphs.band + extra)
            .filter { $0.y > staff.bottom + Self.clearance && !$0.isMusic }
            .stableSorted { lhs, rhs in
                let (lhsLine, rhsLine) = ((lhs.y / 4).roundedToEvenInteger, (rhs.y / 4).roundedToEvenInteger)
                return lhsLine != rhsLine ? lhsLine < rhsLine : lhs.x < rhs.x
            }
        var token: [PlacedGlyph] = []
        for glyph in below {
            if let last = token.last,
               glyph.text == " " || glyph.followsWordSpace || glyph.x - last.right > Self.tokenGap
                || abs(glyph.y - last.y) > Self.baselineTolerance {
                read(token, staff: staff)
                token.removeAll()
            }
            if glyph.text != " " {
                token.append(glyph)
            }
        }
        if !token.isEmpty {
            read(token, staff: staff)
        }
        lyricLines = Self.lines(of: lyrics, among: below, staff: staff)
    }

    /// The lines of lyrics: the glyphs on the baselines of syllables, within the width of the staff,
    /// in the face most syllables start in, so that other text read as syllables, such as a section
    /// label, is left out; and the verse number that leads into a line, in another face: digits and a
    /// full stop, each followed closely by a syllable or another of them.
    private static func lines(of syllables: [LyricSyllable], among glyphs: [PlacedGlyph], staff: StaffLines) -> [LyricLine] {
        struct Face: Hashable {
            var name: String
            var size: Double
        }
        func face(of glyph: PlacedGlyph) -> Face {
            Face(name: glyph.fontName, size: glyph.size.rounded())
        }
        let candidates = glyphs.filter { $0.right > staff.left - lineReach.before && $0.x < staff.right + lineReach.after }
        let starts = syllables.compactMap { syllable in
            candidates.first { abs($0.y - syllable.y) < 0.1 && abs($0.x - syllable.left) < 1 }
        }
        var counts: [Face: Int] = [:]
        for glyph in starts {
            counts[face(of: glyph), default: 0] += 1
        }
        guard let lyricFace = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key.name > $1.key.name) })?.key else {
            return []
        }
        var baselines: [Double] = []
        for y in starts.filter({ face(of: $0) == lyricFace }).map(\.y).sorted()
        where baselines.last.map({ y - $0 >= lineTolerance }) ?? true {
            baselines.append(y)
        }
        return baselines.map { baseline in
            let onLine = candidates.filter { abs($0.y - baseline) < lineTolerance }
            var members = onLine.filter { face(of: $0) == lyricFace }
            var verse: [PlacedGlyph] = []
            let others = onLine.filter { face(of: $0) != lyricFace && !$0.text.isEmpty && $0.text.allSatisfy { $0.isNumber || $0 == "." } }
            for glyph in others.sorted(by: { $0.x > $1.x }) {
                let leads = members.contains { other in
                    let gap = other.x - glyph.right
                    return gap > -0.5 && gap < verseNumberGap * glyph.size
                }
                if leads {
                    members.append(glyph)
                    verse.insert(glyph, at: 0)
                }
            }
            return LyricLine(
                y: baseline,
                verseNumber: verse.isEmpty ? nil : verse.map(\.text).joined(),
                pageGlyphIndices: members.map(\.id).sorted()
            )
        }
    }

    /// An italic number at the start of the staff is the measure number; other text, unless it is
    /// italic and not in a lyrics font, is a lyric.
    private mutating func read(_ token: [PlacedGlyph], staff: StaffLines) {
        let text = token.map(\.text).joined()
        let font = token[0].fontName
        if font.contains("Italic"), !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
           token[0].x < staff.left + Self.numberReach, let number = Int(text) {
            printedMeasureNumber = number
        } else if font.contains("Lyric") || !font.contains("Italic") {
            readSyllables(token[...])
        }
    }

    /// Splits hyphens off both ends of a token; the trailing ones come after the syllable, last first.
    private mutating func readSyllables(_ token: ArraySlice<PlacedGlyph>) {
        var token = token
        while token.count > 1, let first = token.first, Self.leadingHyphens.contains(first.text) {
            lyrics.append(Self.hyphen(first))
            token = token.dropFirst()
        }
        var trailing: [LyricSyllable] = []
        while token.count > 1, let last = token.last, Self.trailingHyphens.contains(last.text) {
            trailing.append(Self.hyphen(last))
            token = token.dropLast()
        }
        guard let first = token.first, let last = token.last else {
            return
        }
        lyrics.append(LyricSyllable(text: token.map(\.text).joined(), left: first.x, right: last.right, y: first.y))
        lyrics += trailing
    }

    private static func hyphen(_ glyph: PlacedGlyph) -> LyricSyllable {
        LyricSyllable(text: "-", left: glyph.x, right: glyph.right, y: glyph.y)
    }
}
