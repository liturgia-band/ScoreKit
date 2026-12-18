import CoreGraphics

/// Where the stems and beams of one staff go after transposing, and which of them change direction.
///
/// A notation program reconsiders stem directions when notes move. This does the same, but only
/// where the original followed the plain rule for one voice, so that deliberate choices of the
/// engraver survive:
///
/// - A note below the middle line gets a stem up, one above it a stem down. A chord or a beamed
///   group goes by its note farthest from the middle line. Notes as far above as below it, or all
///   on it, leave the choice to the engraver: the rule gives no direction.
/// - A stem or beamed group is flipped only when the rule gives the other direction at the new
///   positions, its original direction does not go against the rule at the original positions,
///   and the staff holds a single voice there, as the reader assigned voices.
/// - Groups that would run into other ink when turned keep their direction. Tied notes may end up
///   with stems in different directions; their tie then goes above (`StaffTransposition`).
///
/// A flipped stem moves to the other side of its noteheads and keeps the length it had beyond
/// the outermost one; heads a second apart are seated on both sides of the stem as engraving
/// rules have it. A flipped beamed group takes its beams to the other side with their slant,
/// secondary beams on the inner side at their original distance, and no stem shorter than the
/// shortest was before.
///
/// Horizontal positions are in the original layout, before the respacing map; vertical positions
/// are the new ones.
struct StemLayout {
    /// A stem as it is drawn after transposing.
    struct PlannedStem {
        var x: Double
        var top: Double
        var bottom: Double
        var isUp: Bool
        var isFlipped: Bool

        /// The end away from the noteheads.
        var tip: Double {
            isUp ? top : bottom
        }
    }

    /// How a beam is drawn after transposing.
    struct BeamMove {
        /// How far it moves right with its flipped stems.
        var horizontal: PathMove.Horizontal
        var dy: Double
    }

    /// The stems by their index in `StaffSource.stems`.
    private(set) var stems: [Int: PlannedStem] = [:]
    /// How far noteheads move sideways to their side of a flipped stem, by index in `StaffSource.glyphs`.
    private(set) var headShifts: [Int: Double] = [:]
    /// The beams by their index in `PageContent.paths`.
    private(set) var beams: [Int: BeamMove] = [:]
    /// The beams of groups that keep their direction, for the rests among their notes, by index in
    /// `PageContent.paths`.
    private(set) var beamSpans: [Int: BeamSpan] = [:]
    /// The beamed groups that change direction, for the rests among their notes, by the index in
    /// `PageContent.paths` of each of their beams.
    private(set) var turnedBeams: [Int: TurnedBeams] = [:]
    /// For every stem that changes direction, and every beam of its group, the stem whose group it
    /// is: stems by index in `StaffSource.stems`, beams by index in `PageContent.paths`.
    private(set) var flippedStemGroups: [Int: Int] = [:]
    private(set) var flippedBeamGroups: [Int: Int] = [:]

    /// A beam that moves up or down with its notes.
    struct BeamSpan {
        var geometry: Beam
        var dy: Double
    }

    /// The beams of a group that changes direction, where they are drawn.
    struct TurnedBeams {
        var beams: [(geometry: Beam, dy: Double)]
        var isUp: Bool

        /// The highest and lowest y the beams reach between two x positions.
        func extent(from minX: Double, to maxX: Double) -> (top: Double, bottom: Double)? {
            let ys = beams.flatMap { beam in
                [minX, maxX].flatMap { x in
                    let y = beam.geometry.centerY(at: min(max(x, beam.geometry.leftX), beam.geometry.rightX)) + beam.dy
                    return [y - beam.geometry.thickness / 2, y + beam.geometry.thickness / 2]
                }
            }
            guard let top = ys.min(), let bottom = ys.max() else {
                return nil
            }
            return (top, bottom)
        }
    }

    /// The middle line of a staff.
    private static let middlePosition = 4

    /// The tip of an unbeamed stem, lengthened where it would end short of the middle line, as the
    /// stems of notes far outside the staff do.
    private static func reachingMiddleLine(_ tip: Double, isUp: Bool, staff: Staff) -> Double {
        let middle = staff.lines.y(ofStaffPosition: middlePosition)
        return isUp ? min(tip, middle) : max(tip, middle)
    }

    /// - Parameters:
    ///   - staffShift: How many staff positions the notes at an x move; positive is down. A group of
    ///     stems moves as its leftmost note does.
    ///   - keeping: Stems, by index in `StaffSource.stems`, whose groups keep their direction
    ///     whatever the rule says, because turning them would run into other ink.
    ///   - isSingleVoice: Whether the staff holds a single voice between two x positions.
    init(
        staff: Staff,
        notes: [StaffEvent],
        staffShift: (Double) -> Int,
        keeping: Set<Int> = [],
        isSingleVoice: (Double, Double) -> Bool
    ) {
        var chords: [Int: [StaffEvent]] = [:]
        var stemOf: [Int: Stem] = [:]
        for event in notes {
            if let stem = event.stem {
                chords[stem.lineIndex, default: []].append(event)
                stemOf[stem.lineIndex] = stem
            }
        }
        let metrics = StemMetrics(staff: staff, chords: chords, stems: stemOf)

        // Beams, and the stems each joins, as the reader found them.
        var beamList: [(index: Int, geometry: Beam, stems: [Int])] = []
        for event in notes {
            guard let stem = event.stem else {
                continue
            }
            for beam in event.beams {
                if let listed = beamList.firstIndex(where: { $0.index == beam.pathIndex }) {
                    if !beamList[listed].stems.contains(stem.lineIndex) {
                        beamList[listed].stems = (beamList[listed].stems + [stem.lineIndex]).sorted()
                    }
                } else {
                    beamList.append((beam.pathIndex, beam, [stem.lineIndex]))
                }
            }
        }

        // Stems joined by beams form a group, which keeps one direction.
        var parent = Dictionary(uniqueKeysWithValues: stemOf.keys.map { ($0, $0) })
        func root(_ stem: Int) -> Int {
            var current = stem
            while let next = parent[current], next != current {
                current = next
            }
            return current
        }
        for beam in beamList {
            for stem in beam.stems.dropFirst() {
                parent[root(stem)] = root(beam.stems[0])
            }
        }
        let groups = Dictionary(grouping: stemOf.keys.sorted(), by: root)
        var shifts: [Int: Int] = [:]
        for (key, group) in groups {
            shifts[key] = staffShift(group.flatMap { chords[$0] ?? [] }.map(\.x).min() ?? 0)
        }

        // Which groups the rule turns round.
        var turning: Set<Int> = []
        for (key, group) in groups {
            let staffShift = shifts[key] ?? 0
            let events = group.flatMap { chords[$0] ?? [] }
            let directions = Set(group.compactMap { stemOf[$0]?.isUp })
            let positions = events.compactMap(\.staffPosition)
            let left = events.map(\.x).min() ?? 0
            let right = events.map { $0.x + $0.width }.max() ?? 0
            if directions.count == 1, let isUp = directions.first, !positions.isEmpty, keeping.isDisjoint(with: group),
               (Self.ruleSaysUp(positions) ?? isUp) == isUp, Self.ruleSaysUp(positions.map { $0 + staffShift }) == !isUp,
               isSingleVoice(left, right) {
                turning.insert(key)
            }
        }
        for (key, group) in groups {
            let offset = Double(shifts[key] ?? 0) * staff.lines.spacing / 2
            let groupBeams = beamList.filter { $0.stems.contains { group.contains($0) } }
            var flipped = false
            if turning.contains(key), let isUp = group.compactMap({ stemOf[$0]?.isUp }).first {
                flipped = flip(
                    group: group, isUp: isUp, beams: groupBeams, chords: chords, stems: stemOf,
                    staff: staff, metrics: metrics, offset: offset
                )
            }
            guard !flipped else {
                for lineIndex in group {
                    flippedStemGroups[lineIndex] = key
                }
                for beam in groupBeams {
                    flippedBeamGroups[beam.index] = key
                }
                if let isUp = stems[key]?.isUp {
                    let turned = TurnedBeams(
                        beams: groupBeams.compactMap { beam in beams[beam.index].map { (beam.geometry, $0.dy) } },
                        isUp: isUp
                    )
                    for beam in groupBeams {
                        turnedBeams[beam.index] = turned
                    }
                }
                continue
            }
            for lineIndex in group {
                guard let stem = stemOf[lineIndex], staff.source.stems.indices.contains(lineIndex) else {
                    continue
                }
                let line = staff.source.stems[lineIndex]
                var (top, bottom) = (line.top + offset, line.bottom + offset)
                if groupBeams.isEmpty {
                    let tip = Self.reachingMiddleLine(stem.isUp ? top : bottom, isUp: stem.isUp, staff: staff)
                    (top, bottom) = stem.isUp ? (tip, bottom) : (top, tip)
                }
                stems[lineIndex] = PlannedStem(x: stem.x, top: top, bottom: bottom, isUp: stem.isUp, isFlipped: false)
            }
            for beam in groupBeams where beams[beam.index] == nil {
                beams[beam.index] = BeamMove(horizontal: .constant(0), dy: offset)
                beamSpans[beam.index] = BeamSpan(geometry: beam.geometry, dy: offset)
            }
        }
    }

    /// The direction the rule for one voice gives notes at these staff positions: up when the note
    /// farthest from the middle line lies below it, down when it lies above it, and none when the
    /// farthest notes lie as far above as below, or all on the middle line.
    static func ruleSaysUp(_ positions: [Int]) -> Bool? {
        let farthest = positions.map { abs($0 - middlePosition) }.max() ?? 0
        let below = positions.contains { $0 - middlePosition == farthest }
        let above = positions.contains { middlePosition - $0 == farthest }
        guard farthest > 0, below != above else {
            return nil
        }
        return below
    }

    /// Plans a group of stems in the other direction; returns false, planning nothing, when the
    /// group's shape is not understood.
    private mutating func flip(
        group: [Int],
        isUp: Bool,
        beams groupBeams: [(index: Int, geometry: Beam, stems: [Int])],
        chords: [Int: [StaffEvent]],
        stems stemOf: [Int: Stem],
        staff: Staff,
        metrics: StemMetrics,
        offset: Double
    ) -> Bool {
        let newUp = !isUp
        struct Seated {
            var x: Double
            var highest: Double
            var lowest: Double
            var reach: Double
            var headShifts: [Int: Double]
        }
        var seated: [Int: Seated] = [:]
        for lineIndex in group {
            guard let stem = stemOf[lineIndex], let heads = chords[lineIndex], !heads.isEmpty,
                  let seat = Self.seat(heads, stem: stem, newUp: newUp, metrics: metrics)
            else {
                return false
            }
            let ys = heads.map(\.y)
            guard let highest = ys.min(), let lowest = ys.max() else {
                return false
            }
            // The length of the stem beyond the head nearest its tip.
            let reach = isUp ? highest - stem.tip : stem.tip - lowest
            seated[lineIndex] = Seated(x: seat.stemX, highest: highest + offset, lowest: lowest + offset, reach: reach, headShifts: seat.headShifts)
        }

        var tips: [Int: Double] = [:]
        if groupBeams.isEmpty {
            for (lineIndex, seat) in seated {
                let tip = newUp ? seat.highest - seat.reach : seat.lowest + seat.reach
                tips[lineIndex] = Self.reachingMiddleLine(tip, isUp: newUp, staff: staff)
            }
        } else {
            // The primary beam is the one the stems end on; it moves to the other side so that no
            // stem gets shorter than the shortest was, and the other beams follow on its inner side.
            func tipDistance(_ beam: (index: Int, geometry: Beam, stems: [Int])) -> Double {
                beam.stems.compactMap { stemOf[$0].map { abs(beam.geometry.centerY(at: $0.x) - $0.tip) } }.min() ?? .infinity
            }
            guard let primary = groupBeams.min(by: { first, second in
                let (a, b) = (tipDistance(first), tipDistance(second))
                return abs(a - b) > 0.1 ? a < b : first.geometry.rightX - first.geometry.leftX > second.geometry.rightX - second.geometry.leftX
            }) else {
                return false
            }
            let shortest = seated.values.map(\.reach).min() ?? 0
            let shifts = group.compactMap { lineIndex -> Double? in
                guard let stem = stemOf[lineIndex], let seat = seated[lineIndex] else {
                    return nil
                }
                let center = primary.geometry.centerY(at: stem.x) + offset
                return newUp ? seat.highest - shortest - center : seat.lowest + shortest - center
            }
            guard let move = newUp ? shifts.min() : shifts.max() else {
                return false
            }
            for lineIndex in group {
                if let stem = stemOf[lineIndex] {
                    tips[lineIndex] = primary.geometry.centerY(at: stem.x) + offset + move
                }
            }
            // Beams move sideways with the stems they join.
            let stemShifts = group.compactMap { lineIndex in
                stemOf[lineIndex].flatMap { stem in seated[lineIndex].map { (x: stem.x, shift: $0.x - stem.x) } }
            }.sorted { $0.x < $1.x }
            guard let first = stemShifts.first, let last = stemShifts.last else {
                return false
            }
            let horizontal: PathMove.Horizontal = abs(first.shift - last.shift) < 0.05
                ? .constant(first.shift)
                : .between(left: first.x, leftShift: first.shift, right: last.x, rightShift: last.shift)
            for beam in groupBeams {
                let middle = (beam.geometry.leftX + beam.geometry.rightX) / 2
                let distance = beam.geometry.centerY(at: middle) - primary.geometry.centerY(at: middle)
                beams[beam.index] = BeamMove(horizontal: horizontal, dy: offset + move - 2 * distance)
            }
        }

        for (lineIndex, seat) in seated {
            guard let tip = tips[lineIndex] else {
                continue
            }
            let (top, bottom) = newUp
                ? (tip, seat.lowest - metrics.upAttach)
                : (seat.highest + metrics.downAttach, tip)
            stems[lineIndex] = PlannedStem(x: seat.x, top: top, bottom: bottom, isUp: newUp, isFlipped: true)
            headShifts.merge(seat.headShifts) { $1 }
        }
        return true
    }

    /// Where the stem of a chord goes in the new direction, and how its heads move sideways: heads
    /// sit on the normal side of the stem (left of a stem up, right of a stem down), except the
    /// upper head of a second on a stem up and the lower one on a stem down, which go to the other.
    private static func seat(
        _ heads: [StaffEvent],
        stem: Stem,
        newUp: Bool,
        metrics: StemMetrics
    ) -> (stemX: Double, headShifts: [Int: Double])? {
        // The column of heads on the normal side of the original stem.
        let normal = heads.filter { head in
            stem.isUp ? head.x + head.width <= stem.x + 1 : head.x >= stem.x - 1
        }
        guard let column = normal.min(by: { $0.x < $1.x }) ?? heads.first else {
            return nil
        }
        let width = column.width
        let stemX = newUp ? column.x + width - metrics.upInset : column.x + metrics.downInset
        // Seats from the end at the stem's base: the lowest head on a stem up, the highest on a stem down.
        let ordered = heads.compactMap { head in head.staffPosition.map { (head, $0) } }
            .sorted { newUp ? $0.1 > $1.1 : $0.1 < $1.1 }
        var shifts: [Int: Double] = [:]
        var previous: (position: Int, onNormalSide: Bool)?
        for (head, position) in ordered {
            let displaced = previous.map { abs($0.position - position) == 1 && $0.onNormalSide } ?? false
            let x: Double
            if displaced {
                x = newUp ? stemX - metrics.downInset : stemX - head.width + metrics.upInset
            } else {
                x = column.x
            }
            if abs(x - head.x) > 0.01 {
                shifts[head.glyphIndex] = x - head.x
            }
            previous = (position, !displaced)
        }
        return (stemX, shifts)
    }
}

/// How a document attaches stems to noteheads, learned from the stems of a staff: how far inside
/// the edge of the head the stem stands, and how far past the head's centre it starts.
private struct StemMetrics {
    var upInset: Double
    var downInset: Double
    var upAttach: Double
    var downAttach: Double

    init(staff: Staff, chords: [Int: [StaffEvent]], stems: [Int: Stem]) {
        var upInsets: [Double] = []
        var downInsets: [Double] = []
        var upAttaches: [Double] = []
        var downAttaches: [Double] = []
        for (lineIndex, heads) in chords {
            guard let stem = stems[lineIndex], staff.source.stems.indices.contains(lineIndex),
                  let highest = heads.map(\.y).min(), let lowest = heads.map(\.y).max()
            else {
                continue
            }
            let line = staff.source.stems[lineIndex]
            if stem.isUp {
                if let head = heads.filter({ $0.x + $0.width <= stem.x + 1 }).max(by: { $0.x < $1.x }) {
                    upInsets.append(head.x + head.width - stem.x)
                }
                upAttaches.append(lowest - line.bottom)
            } else {
                if let head = heads.filter({ $0.x >= stem.x - 1 }).min(by: { $0.x < $1.x }) {
                    downInsets.append(stem.x - head.x)
                }
                downAttaches.append(line.top - highest)
            }
        }
        let halfLine = (staff.source.stems.first?.lineWidth ?? PageEdit.defaultLineWidth) / 2
        upInset = Self.median(upInsets) ?? Self.median(downInsets) ?? halfLine
        downInset = Self.median(downInsets) ?? upInset
        upAttach = Self.median(upAttaches) ?? Self.median(downAttaches) ?? 0
        downAttach = Self.median(downAttaches) ?? upAttach
    }

    private static func median(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }
}
