/// Chord symbols, section labels and volta numbers above a staff.
struct TextAbove: Sendable {
    var chords: [PlacedChord]
    /// For every chord, the text font it is set in (its first text glyph's font), or an empty string.
    var chordFaces: [String]
    var labels: [SectionLabel]
    var voltas: [Volta]

    /// Glyphs whose baselines are this close (points) form one row.
    private static let rowTolerance = 3.6
    /// A raised glyph that follows another closely is set at most this share of the other's font size
    /// above it, as the 7 of a chord symbol is.
    private static let maximumSuperscriptRise = 0.5
    /// Glyphs of one row further apart than this (points) start a new word.
    private static let wordGap = 5.5
    /// Within a label, glyphs further apart than this (points) are separated by a space.
    private static let spaceGap = 1.6
    /// Label words of one style closer than this (points) to the end of the previous one join it.
    private static let labelJoinDistance = 60.0
    /// Rough advance of a label character, used to estimate where a label ends.
    private static let labelCharacterWidth = 6.0

    /// - Parameters:
    ///   - rowBaselines: For music font glyphs, the baseline of the text glyph they follow,
    ///     keyed by page glyph index. It is shared by all staves of a page: a baseline found for one staff
    ///     stays with the glyph when a later staff sees it, as in the reference implementation.
    ///   - overhang: Text glyphs above the staff's band. One that is the raised suffix of a glyph in the
    ///     band, as the 6 of a chord symbol whose letter is at the top of the band, joins it.
    ///   - bandTop: The top of the staff's band.
    init(
        glyphs: StaffGlyphs,
        staff: StaffLines,
        overhang: [PlacedGlyph],
        bandTop: Double,
        rowBaselines: inout [Int: Double]
    ) {
        let inBand = Self.glyphsAbove(glyphs: glyphs, staff: staff)
        let raised = Self.loweringSuperscripts(of: (inBand + overhang).stableSorted(on: \.x), baselines: rowBaselines)
        let suffixes = overhang.filter { raised[$0.id].map { $0 >= bandTop } ?? false }
        let above = (inBand + suffixes).stableSorted(on: \.x)
        for glyph in above where glyph.isMusic {
            // An accidental is raised above the baseline of its letter or level with it, never lowered:
            // of the letters it follows, the nearest one not above it is its own.
            let letters = above.filter { !$0.isMusic && StaffGlyphs.follows(glyph, $0) }
            let lower = letters.filter { $0.y >= glyph.y }
            if let letter = lower.min(by: { $0.y - glyph.y < $1.y - glyph.y }) ?? letters.first {
                rowBaselines[glyph.id] = letter.y
            }
        }
        let baselines = Self.loweringSuperscripts(of: above, baselines: rowBaselines)
        let groups = Self.words(in: Self.rows(of: above, baselines: baselines))

        var chords: [PlacedChord] = []
        var chordFaces: [String] = []
        var labels: [SectionLabel] = []
        var voltas: [Volta] = []
        for group in groups {
            var group = group[...]
            var text = group.map(\.text).joined()
            let spaced = Self.spacedText(of: Array(group))
            if let match = text.wholeMatch(of: /(\d)\.(.*)/), let number = match.1.first?.wholeNumberValue,
               let first = group.first {
                voltas.append(Volta(x: first.x, number: number, pageGlyphIndices: group.prefix(2).map(\.id)))
                text = String(match.2)
                group = group.dropFirst(2)
                guard !text.isEmpty else {
                    continue
                }
            }
            guard let first = group.first else {
                continue
            }
            if let parts = Self.chordParts(of: Array(group)) {
                for (part, symbol) in parts {
                    chords.append(Self.chord(symbol, printedBy: part))
                    chordFaces.append(part.first { !$0.isMusic }?.fontName ?? "")
                }
            } else if first.fontName.contains("Bold") || first.fontName.contains("Italic") {
                // The label keeps the volta number in front, as in the reference.
                labels.append(SectionLabel(x: first.x, text: spaced, isBold: first.fontName.contains("Bold")))
            }
        }
        (self.chords, self.chordFaces) = Self.joiningStackedBasses(chords, faces: chordFaces)
        self.labels = Self.joinedLabels(labels)
        self.voltas = voltas
    }

    /// The chord symbols a word prints: one, or several set so close together that they form one
    /// word, as two chords sharing a beat often are. A new chord starts at a root letter that does
    /// not follow a slash; the word is split only when every part is a chord symbol.
    private static func chordParts(of word: [PlacedGlyph]) -> [([PlacedGlyph], ChordSymbol)]? {
        let word = followingTheirLetters(word)
        if let symbol = ChordSymbol(word.map(\.text).joined()) {
            return [(word, symbol)]
        }
        let starts = word.indices.filter { index in
            index > 0 && !word[index].isMusic && rootLetters.contains(word[index].text) && word[index - 1].text != "/"
        }
        guard !starts.isEmpty else {
            return nil
        }
        var parts: [([PlacedGlyph], ChordSymbol)] = []
        for (start, end) in zip([0] + starts, starts + [word.count]) {
            let part = Array(word[start..<end])
            guard let symbol = ChordSymbol(part.map(\.text).joined()) else {
                return nil
            }
            parts.append((part, symbol))
        }
        return parts
    }

    private static let rootLetters: Set<String> = ["A", "B", "C", "D", "E", "F", "G"]

    /// The glyphs of a word with each music font accidental right after the letter it belongs to.
    /// Where two chord symbols are set so close that the next letter starts under the accidental of
    /// the one before, the accidental sorts after that letter by x, though it starts where the
    /// letter before ends and the next letter has hardly begun.
    private static func followingTheirLetters(_ word: [PlacedGlyph]) -> [PlacedGlyph] {
        var word = word
        for index in word.indices.dropFirst(2) where word[index].isAccidental {
            let (owner, overlapping) = (word[index - 2], word[index - 1])
            if !owner.isMusic, !overlapping.isMusic, abs(word[index].x - owner.right) < accidentalJoin,
               word[index].x - overlapping.x < overlapping.width / 2 {
                word.swapAt(index - 1, index)
            }
        }
        return word
    }

    /// An accidental starts within this distance (points) of the end of its letter.
    private static let accidentalJoin = 1.5

    /// A bare note name set just below a chord symbol is the chord's bass, stacked instead of written
    /// after a slash: `A6` over `C#` reads as `A6/C#`.
    private static func joiningStackedBasses(_ chords: [PlacedChord], faces: [String]) -> ([PlacedChord], [String]) {
        var chords = chords
        var faces = faces
        for bassIndex in chords.indices.reversed() {
            let bass = chords[bassIndex]
            guard bass.symbol.suffix.isEmpty, bass.symbol.bass == nil,
                  let upperIndex = chords.indices.first(where: { isStacked(bass, under: chords[$0]) }) else {
                continue
            }
            let upper = chords[upperIndex]
            var symbol = upper.symbol
            symbol.bass = bass.symbol.root
            chords[upperIndex] = PlacedChord(
                symbol: symbol,
                text: upper.text + "/" + bass.text,
                x: upper.x,
                centerX: upper.centerX,
                glyphs: upper.glyphs + bass.glyphs,
                pageGlyphIndices: upper.pageGlyphIndices + bass.pageGlyphIndices,
                stack: ChordStack(bassStart: upper.glyphs.count)
            )
            chords.remove(at: bassIndex)
            faces.remove(at: bassIndex)
        }
        return (chords, faces)
    }

    /// Whether `bass` stands right under `upper`: overlapping it horizontally, its baseline between
    /// 0.6 and 1.6 of its font size lower.
    private static func isStacked(_ bass: PlacedChord, under upper: PlacedChord) -> Bool {
        guard upper.symbol.bass == nil, let bassGlyph = bass.glyphs.first, let upperGlyph = upper.glyphs.first else {
            return false
        }
        func right(_ chord: PlacedChord) -> Double {
            chord.glyphs.map { Double($0.origin.x + $0.advance) }.max() ?? chord.x
        }
        let drop = Double(bassGlyph.origin.y - upperGlyph.origin.y) / Double(bassGlyph.fontSize)
        return bass.x < right(upper) && upper.x < right(bass) && 0.6 < drop && drop < 1.6
    }

    private static func chord(_ symbol: ChordSymbol, printedBy glyphs: [PlacedGlyph]) -> PlacedChord {
        PlacedChord(
            symbol: symbol,
            text: glyphs.map(\.text).joined(),
            x: glyphs[0].x,
            centerX: (glyphs[0].x + glyphs[glyphs.count - 1].right) / 2,
            glyphs: glyphs.map(\.glyph),
            pageGlyphIndices: glyphs.map(\.id)
        )
    }

    /// Text above the staff, left to right, plus small music font accidentals and those that follow a
    /// chord letter.
    private static func glyphsAbove(glyphs: StaffGlyphs, staff: StaffLines) -> [PlacedGlyph] {
        // A music font accidental at most this share of the staff's music font size is too small to be a note's.
        let chordAccidentalSizeRatio = 0.78
        return glyphs.band
            .filter { glyph in
                guard glyph.y < staff.top - 2, glyph.text != " " else {
                    return false
                }
                guard glyph.isMusic else {
                    return true
                }
                return glyph.isAccidental
                    && (glyph.size <= chordAccidentalSizeRatio * glyphs.musicFontSize || glyphs.isChordAccidental(glyph))
            }
            .stableSorted(on: \.x)
    }

    /// The baselines with every raised suffix put on the baseline of the glyph it follows: a text glyph
    /// no larger than the one before it, set right after it and less than half its size higher.
    private static func loweringSuperscripts(of above: [PlacedGlyph], baselines: [Int: Double]) -> [Int: Double] {
        var baselines = baselines
        let text = above.filter { !$0.isMusic }
        for (index, glyph) in text.enumerated() {
            let base = baselines[glyph.id] ?? glyph.y
            let previous = text[..<index].last { other in
                let gap = glyph.x - other.right
                let rise = (baselines[other.id] ?? other.y) - base
                return -0.5 <= gap && gap < 1.5 && other.size >= glyph.size
                    && 0 < rise && rise < maximumSuperscriptRise * other.size
            }
            if let previous {
                baselines[glyph.id] = baselines[previous.id] ?? previous.y
            }
        }
        return baselines
    }

    /// Glyphs grouped into rows by baseline, top to bottom; each row left to right.
    private static func rows(of above: [PlacedGlyph], baselines: [Int: Double]) -> [[PlacedGlyph]] {
        func baseline(_ glyph: PlacedGlyph) -> Double {
            baselines[glyph.id] ?? glyph.y
        }
        var rows: [[PlacedGlyph]] = []
        for glyph in above.stableSorted(on: baseline) {
            if let previous = rows.last?.last, baseline(glyph) - baseline(previous) < rowTolerance {
                rows[rows.count - 1].append(glyph)
            } else {
                rows.append([glyph])
            }
        }
        return rows.map { $0.stableSorted(on: \.x) }
    }

    /// Words: runs of closely spaced glyphs in one style, sorted by their first glyph's x.
    /// Music font glyphs join any word.
    private static func words(in rows: [[PlacedGlyph]]) -> [[PlacedGlyph]] {
        var words: [[PlacedGlyph]] = []
        for row in rows {
            var previous: PlacedGlyph?
            for glyph in row {
                if let previous, glyph.x - previous.right < wordGap,
                   glyph.isMusic || previous.isMusic || Self.sameStyle(glyph.fontName, previous.fontName) {
                    words[words.count - 1].append(glyph)
                } else {
                    words.append([glyph])
                }
                previous = glyph
            }
        }
        return words.stableSorted(on: { $0[0].x })
    }

    private static func sameStyle(_ a: String, _ b: String) -> Bool {
        a.contains("Bold") == b.contains("Bold") && a.contains("Italic") == b.contains("Italic")
    }

    private static func spacedText(of glyphs: [PlacedGlyph]) -> String {
        var text = ""
        for (index, glyph) in glyphs.enumerated() {
            if index > 0 && glyph.x - glyphs[index - 1].right > spaceGap {
                text += " "
            }
            text += glyph.text
        }
        return text
    }

    /// Label words of one weight that follow each other closely on a line form one label.
    private static func joinedLabels(_ labels: [SectionLabel]) -> [SectionLabel] {
        var joined: [SectionLabel] = []
        var end = 0.0
        for label in labels {
            if let last = joined.last, label.x - end < labelJoinDistance, label.isBold == last.isBold {
                joined[joined.count - 1].text += " " + label.text
            } else {
                joined.append(label)
            }
            end = label.x + labelCharacterWidth * Double(label.text.unicodeScalars.count)
        }
        return joined
    }
}

/// Chord symbols in a face that few other chord symbols use are not chords: boxed section letters such
/// as "A" or "B" are set in another face than the chords. They become bold section labels instead.
struct ChordFaceFilter {
    /// A face used by fewer than this share of the most common chord face's symbols is not a chord face.
    private static let minimumShareOfMainFace = 0.2

    static func apply(to readings: inout [StaffReading]) {
        var counts: [String: Int] = [:]
        for face in readings.flatMap(\.chordFaces) {
            counts[face, default: 0] += 1
        }
        guard let mainCount = counts.values.max() else {
            return
        }
        let threshold = minimumShareOfMainFace * Double(mainCount)
        for index in readings.indices {
            var kept: [PlacedChord] = []
            for (chord, face) in zip(readings[index].staff.chords, readings[index].chordFaces) {
                if Double(counts[face] ?? 0) >= threshold {
                    kept.append(chord)
                } else {
                    readings[index].staff.labels.append(SectionLabel(x: chord.x, text: chord.text, isBold: true))
                }
            }
            readings[index].staff.chords = kept
        }
    }
}
