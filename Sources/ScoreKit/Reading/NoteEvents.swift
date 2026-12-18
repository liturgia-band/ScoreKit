/// Notes and rests of one staff with their stems, beams, flags, accidentals, dots, ties and marks.
struct StaffNotes: Sendable {
    /// Vertical lines that may be stems, in page order.
    var stems: [VerticalLine]
    /// Notes and rests, left to right.
    var events: [StaffEvent]

    let main: [PlacedGlyph]
    let staff: StaffLines

    /// A cue note is set smaller than this share of the ordinary notehead size.
    static let cueSizeRatio = 0.85
    /// Stems are thinner than this (points); barlines and beams drawn as lines are thicker.
    private static let maximumStemWidth = 0.8
    /// Stems are longer than this many line spacings.
    private static let minimumStemLengthInSpacings = 1.8
    /// Notation further than this many line spacings from the staff belongs to another staff.
    private static let reachInSpacings = 6.0

    init(
        main: [PlacedGlyph],
        staff: StaffLines,
        signatures: StaffSignatures,
        repeatDotIndices: Set<Int>,
        noteheadFontSize: Double,
        page: PageItems,
        staves: PageStaves
    ) {
        self.main = main
        self.staff = staff
        let reach = Self.reachInSpacings * staff.spacing
        stems = page.verticalLines.filter {
            $0.lineWidth < Self.maximumStemWidth
                && $0.bottom - $0.top > Self.minimumStemLengthInSpacings * staff.spacing
                && !staves.isBarlineOfAnyStaff($0)
                && $0.bottom > staff.top - reach
                && $0.top < staff.bottom + reach
        }
        events = []
        collectEvents(after: signatures.keySignatureGlyphIndices.last.map { main[$0].x } ?? -1, noteheadFontSize: noteheadFontSize)
        attachStems()
        // A flag can reach beyond the band of glyphs that belongs to the staff, so flags come from the whole page.
        let flags = page.glyphs.filter { if case .flag = $0.symbol { true } else { false } }
        for index in events.indices {
            readNotehead(at: index, beams: page.beams, flags: flags, keySignature: signatures.keySignatureGlyphIndices)
        }
        attachRestsToBeams()
        let dots = main.indices.filter { main[$0].symbol == .dot && !repeatDotIndices.contains($0) }
        for index in events.indices {
            attachDot(to: index, dots: dots)
        }
        assignChordDots(dots)
        markTies(page.curves)
        let augmentationDots = Set(events.compactMap(\.dotGlyphIndex))
        attachMarks(staccatoCandidates: Set(dots).subtracting(augmentationDots))
        events = events.stableSorted(on: \.x)
    }

    /// Noteheads, rests and rhythm slashes in page order; those left of the last key signature accidental are ignored.
    private mutating func collectEvents(after keySignatureEnd: Double, noteheadFontSize: Double) {
        for (index, glyph) in main.enumerated() where glyph.x >= keySignatureEnd {
            guard let symbol = glyph.symbol else {
                continue
            }
            let staffPosition: Int?
            let duration: Fraction?
            switch symbol {
            case .notehead(let notehead):
                staffPosition = ((glyph.y - staff.top) / (staff.spacing / 2)).roundedToEvenInteger
                duration = notehead.baseDuration
            case .rest(let restDuration):
                staffPosition = nil
                duration = restDuration
            case .rhythmSlash:
                staffPosition = nil
                duration = nil
            default:
                continue
            }
            events.append(StaffEvent(
                glyphIndex: index,
                symbol: symbol,
                x: glyph.x,
                y: glyph.y,
                width: glyph.width,
                isCue: glyph.size < Self.cueSizeRatio * noteheadFontSize,
                staffPosition: staffPosition,
                stem: nil,
                beams: [],
                beamCount: 0,
                accidental: nil,
                accidentalGlyphIndex: nil,
                dots: 0,
                dotGlyphIndex: nil,
                duration: duration,
                tie: TieMarks()
            ))
        }
    }

    /// A stem carries the noteheads that touch it on their stem side: the right edge for a stem that
    /// rises, the left edge for one that falls. The heads sit at one end, which gives the direction.
    /// A head on the other side belongs to the stem only as the displaced head of a second. A head
    /// touched by two stems keeps the first. A whole note has no stem, even when the stem of a chord
    /// in another voice touches it.
    private mutating func attachStems() {
        // A head touches a stem when the stem is within a point of its left or right edge and the head
        // is no further than 0.7 line spacings beyond the stem's ends.
        let edgeTolerance = 1.0
        let endReach = 0.7 * staff.spacing
        for (lineIndex, line) in stems.enumerated() {
            let touching = events.indices.filter { index in
                let event = events[index]
                return !event.isRest && event.symbol != .notehead(.whole)
                    && line.top - endReach < event.y && event.y < line.bottom + endReach
            }
            let left = touching.filter { abs(line.x - events[$0].x) < edgeTolerance }
            let right = touching.filter { abs(line.x - (events[$0].x + events[$0].width)) < edgeTolerance }
            let all = left + right
            guard !all.isEmpty else {
                continue
            }
            let isUp = all.map { events[$0].y }.reduce(0, +) / Double(all.count) > (line.top + line.bottom) / 2
            let (stemSide, otherSide) = isUp ? (right, left) : (left, right)
            let carried = stemSide.isEmpty ? all : stemSide + otherSide.filter { index in
                stemSide.contains { abs((events[$0].staffPosition ?? 0) - (events[index].staffPosition ?? 0)) == 1 }
            }
            let stem = Stem(lineIndex: lineIndex, x: line.x, tip: isUp ? line.top : line.bottom, isUp: isUp)
            for index in carried where events[index].stem == nil {
                events[index].stem = stem
            }
        }
    }

    /// Beams and flags of a black notehead, and the accidental printed before any notehead.
    private mutating func readNotehead(at index: Int, beams: [Beam], flags: [PlacedGlyph], keySignature: [Int]) {
        guard case .notehead(let notehead) = events[index].symbol else {
            return
        }
        if let stem = events[index].stem, notehead == .black {
            let attached = beams.filter { attaches($0, to: stem) }
            var count = attached.count
            for glyph in flags {
                if case .flag(let flagCount, _) = glyph.symbol, isFlag(glyph, on: stem) {
                    count = max(count, flagCount)
                }
            }
            events[index].beams = attached
            events[index].beamCount = count
            events[index].duration = Fraction(1, 4 << count)
        }
        // An accidental sits just left of its notehead on the same baseline; the last one found wins.
        let event = events[index]
        for (glyphIndex, glyph) in main.enumerated() where !keySignature.contains(glyphIndex) {
            if case .accidental(let alter) = glyph.symbol,
               0 < event.x - glyph.x, event.x - glyph.x < 11, abs(glyph.y - event.y) < 1.2 {
                events[index].accidental = alter
                events[index].accidentalGlyphIndex = glyphIndex
            }
        }
    }

    /// A rest between the stems of a beamed group belongs to it: of the beams that span the rest, the
    /// one nearest to it picks the group, whose beams are all those on the stems that beam joins.
    private mutating func attachRestsToBeams() {
        let beamed = events.filter { !$0.beams.isEmpty }
        for index in events.indices where events[index].isRest && !events[index].isRhythmSlash {
            let rest = events[index]
            let center = rest.x + rest.width / 2
            let spanning = beamed.flatMap(\.beams).filter { $0.leftX < center && center < $0.rightX }
            guard let nearest = spanning.min(by: { abs($0.centerY(at: center) - rest.y) < abs($1.centerY(at: center) - rest.y) }) else {
                continue
            }
            var group: [Beam] = []
            for beam in beamed.filter({ $0.beams.contains(nearest) }).flatMap(\.beams) where !group.contains(beam) {
                group.append(beam)
            }
            events[index].beams = group
        }
    }

    /// Whether a beam ends on a stem: the stem's x lies within the beam, and the beam passes the stem
    /// near its tip (up to 1.2 spacings beyond it, up to 2.2 spacings towards the notehead, which leaves
    /// room for the second and third beam).
    private func attaches(_ beam: Beam, to stem: Stem) -> Bool {
        let overhang = 0.9
        guard beam.leftX - overhang <= stem.x, stem.x <= beam.rightX + overhang else {
            return false
        }
        let t = (stem.x - beam.leftX) / max(beam.rightX - beam.leftX, 0.01)
        let beamY = beam.leftY + t * (beam.rightY - beam.leftY)
        let inward = stem.isUp ? beamY - stem.tip : stem.tip - beamY
        return -1.2 * staff.spacing < inward && inward < 2.2 * staff.spacing
    }

    /// Whether a flag glyph hangs from a stem's tip.
    private func isFlag(_ glyph: PlacedGlyph, on stem: Stem) -> Bool {
        abs(glyph.x - stem.x) < 1.6 && abs(glyph.y - stem.tip) < 3 * staff.spacing
    }

    /// An augmentation dot lies just right of the head, within 0.8 spacings of its baseline, with no
    /// note or rest of another chord in between that it could belong to instead. Such a dot makes the
    /// note dotted; which dot is the note's own is decided per chord.
    private mutating func attachDot(to index: Int, dots: [Int]) {
        guard !dotsNear(events[index], among: dots).isEmpty else {
            return
        }
        events[index].dots = 1
        events[index].duration = events[index].duration.map { $0 * Fraction(3, 2) }
    }

    /// The dots that may be the augmentation dot of an event, in page order.
    private func dotsNear(_ event: StaffEvent, among dots: [Int]) -> [Int] {
        func isNear(_ dot: Int, after other: StaffEvent) -> Bool {
            let gap = main[dot].x - (other.x + other.width)
            return -1.5 < gap && gap < 9 && abs(main[dot].y - other.y) < staff.spacing * 0.8
        }
        return dots.filter { dot in
            isNear(dot, after: event) && !events.contains { other in
                other.x > event.x + 1 && isNear(dot, after: other) && !Self.isSameChord(event, other)
            }
        }
    }

    /// Gives each dotted note of a chord its own dot. A dot stands in a space: a note in a space owns
    /// the dot in that space, a note on a line the dot in the space above, else the one below. Dots
    /// left over go to the dotted notes still without one, nearest first; so can a dot up to one and
    /// a half spaces below or above a note that no other note owns, as where the dots of a second
    /// stand in the two spaces below its lower head. A note whose dot space it shares with the other
    /// head of a second keeps no dot of its own. Chords with their stems up choose first, as the
    /// upper voice keeps its dots in place.
    private mutating func assignChordDots(_ dots: [Int]) {
        // A leftover dot lies at most this many line spacings from its note.
        let leftoverReach = 1.75
        var done: Set<Int> = []
        var owned: Set<Int> = []
        let order = events.indices.stableSorted(on: { events[$0].stem?.isUp == false ? 1 : 0 })
        for index in order where events[index].dots > 0 && !done.contains(index) {
            let chord = events.indices.filter { other in
                other == index || (events[other].dots > 0 && Self.isSameChord(events[index], events[other]))
            }
            done.formUnion(chord)
            var free = Array(Set(chord.flatMap { dotsNear(events[$0], among: dots) }).subtracting(owned)).sorted()
            func position(ofDot dot: Int) -> Int {
                Int(((main[dot].y - staff.top) / (staff.spacing / 2)).rounded())
            }
            func take(_ note: Int, at wanted: [Int]) {
                let positions = free.map(position(ofDot:))
                guard let dot = wanted.compactMap({ p in positions.firstIndex(of: p).map { free[$0] } }).first else {
                    return
                }
                events[note].dotGlyphIndex = dot
                owned.insert(dot)
                free.removeAll { $0 == dot }
            }
            let notes = chord.filter { events[$0].staffPosition != nil }.sorted { events[$0].y < events[$1].y }
            for note in notes {
                if let position = events[note].staffPosition, !position.isMultiple(of: 2) {
                    take(note, at: [position])
                }
            }
            for note in notes {
                if let position = events[note].staffPosition, position.isMultiple(of: 2) {
                    take(note, at: [position - 1, position + 1])
                }
            }
            let column = dots.filter { dot in
                !owned.contains(dot) && chord.contains { note in
                    let gap = main[dot].x - (events[note].x + events[note].width)
                    return -1.5 < gap && gap < 9 && abs(main[dot].y - events[note].y) < staff.spacing * leftoverReach
                }
            }
            free = Array(Set(free + column)).sorted()
            for note in chord where events[note].dotGlyphIndex == nil {
                guard let dot = free.min(by: { abs(main[$0].y - events[note].y) < abs(main[$1].y - events[note].y) }) else {
                    continue
                }
                events[note].dotGlyphIndex = dot
                owned.insert(dot)
                free.removeAll { $0 == dot }
            }
        }
    }

    /// Whether two noteheads belong to one chord: they share a stem, or neither has one and they overlap.
    private static func isSameChord(_ a: StaffEvent, _ b: StaffEvent) -> Bool {
        if let stem = a.stem {
            return b.stem?.lineIndex == stem.lineIndex
        }
        return !a.isRest && !b.isRest && b.stem == nil && a.x < b.x + b.width && b.x < a.x + a.width
    }

    /// A curve from one head to a later head on the same staff position is a tie. A curve that only
    /// starts at a head near the end of the staff, or only ends at a head near its start, continues a
    /// tie across the line break.
    private mutating func markTies(_ curves: [CurveShape]) {
        let reach = Self.reachInSpacings * staff.spacing
        // The curve's ends lie within 6 points of the middle of a head.
        let endTolerance = 6.0
        let notes = events.indices.filter { !events[$0].isRest }.stableSorted(on: { events[$0].x })
        for curve in curves where staff.top - reach < curve.midY && curve.midY < staff.bottom + reach {
            let starts = notes.filter { abs((events[$0].x + events[$0].width / 2) - curve.left) < endTolerance }
            let ends = notes.filter { abs((events[$0].x + events[$0].width / 2) - curve.right) < endTolerance }
            for first in starts {
                for second in ends
                where first != second
                    && events[first].staffPosition == events[second].staffPosition
                    && events[first].x < events[second].x {
                    events[first].tie.startsTie = true
                    events[second].tie.endsTie = true
                }
            }
            if let first = starts.first, ends.isEmpty, curve.right > staff.right - 12 {
                events[first].tie.continuesOnNextStaff = true
            }
            if let last = ends.first, starts.isEmpty, curve.left < staff.left + 75 {
                events[last].tie.continuesFromPreviousStaff = true
            }
        }
    }
}
