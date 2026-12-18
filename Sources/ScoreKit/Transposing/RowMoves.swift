import CoreGraphics

/// Chord rows raised and lyrics lowered, so that the moved notation does not run into them.
///
/// The chord row of a staff moves as a whole, together with its volta brackets and their numbers,
/// so that a chord inside a bracket stays inside it. Section labels, measure numbers and other text
/// stay where they are and, like everything above the row, bound how far it can rise where they
/// stand above one of its symbols. All lyric lines
/// of a staff move down together, hyphens and extender lines included, bounded by what lies below
/// them; where the notes of the staff below rise into them instead, they move up. Staves are handled top to bottom, so a row raised towards the lyrics of the staff above
/// sees them where they ended up.
struct RowMoves {
    /// How far each element of the page moves down (negative: up), keyed by element.
    private(set) var verticalMoves: [PageEdit.Erased: Double] = [:]
    /// How far the chord row of each staff rises (negative: sinks), keyed by index in `Score.staves`.
    private(set) var raises: [Int: Double] = [:]
    /// How far the lyrics of each staff move down (negative: up), keyed by index in `Score.staves`.
    private(set) var drops: [Int: Double] = [:]
    /// Staves whose chord row or lyrics could not move far enough.
    private(set) var warnings: [(staffIndex: Int, kind: TranspositionWarning.Kind)] = []
    /// How much more room (points) the rows of each gap between staves would need to move as far
    /// as they should with their full clearances, where the page did not give it.
    private(set) var wantedRoom: [Gap: Double] = [:]
    /// How much more room (points) they would need with the least clearances.
    private(set) var leastRoom: [Gap: Double] = [:]

    /// Room a row wants: to keep its full clearances, and at the least.
    struct Want {
        var full: Double
        var least: Double

        static let none = Want(full: 0, least: 0)
    }

    /// The space above or below a staff, by index in `Score.staves`.
    enum Gap: Hashable {
        case above(Int)
        case below(Int)
    }
    /// Volta brackets whose legs end higher than before, so that they keep clear of the notation
    /// below them: the bracket redrawn so, before its vertical move, keyed by index in
    /// `PageContent.paths`.
    private(set) var shortenedBrackets: [Int: VectorPath] = [:]

    /// Room (line spacings) kept between moved notation and the chord row it pushes up...
    private static let chordClearance = 0.75
    /// ...and the lyrics it pushes down, and between a moved row or a shortened bracket leg and
    /// what bounds it.
    private static let clearance = 0.5
    /// Where the room is short, the clearance shrinks to no less than this (line spacings).
    private static let minimumClearance = 0.15
    /// Moved rows keep this far (points) from the edges of the page.
    private static let pageMargin = 5.0
    /// Boxes closer than this (points) count as joined: lines that touch a volta number or each
    /// other form its bracket.
    static let touchDistance = 1.5
    /// A shortened volta leg keeps at least this many line spacings.
    private static let minimumLegLength = 0.6

    /// What a box on the page belongs to.
    private enum Owner: Hashable {
        case element(PageEdit.Erased)
        case notation(staffIndex: Int)
        case chord(staffIndex: Int)
    }

    private struct Occupant {
        var box: CGRect
        var owner: Owner
        /// Whether notation running into the box moves its group; the legs of a volta bracket
        /// end higher instead.
        var pushes = true
    }

    /// - Parameters:
    ///   - staves: The staves of the page, top to bottom, with their indices in `Score.staves`.
    ///   - erased: Elements of the page that the transposition erases.
    ///   - horizontalMoves: How the respacing of a system moves elements of the page sideways;
    ///     rows are cleared where the elements end up.
    ///   - notation: Ink boxes of the key signature and notes drawn for each staff, which bound
    ///     how far rows can move.
    ///   - movedNotation: Those of them drawn elsewhere than the original stood, which push chords,
    ///     volta brackets, lyrics and directions away; what stands in place stays as close to them
    ///     as it was.
    ///   - originalNotation: Ink boxes of the elements the drawn notation replaces, where they
    ///     stood: a chord row the original already set closer to them than the clearance is not
    ///     warned about for falling short by as much.
    ///   - chords: The new chord symbols of each staff.
    ///   - staffLines: Indices in `page.paths` of the staff lines.
    init(
        staves: [(index: Int, staff: Staff)],
        page: PageContent,
        erased: Set<PageEdit.Erased>,
        horizontalMoves: [PageEdit.Erased: PathMove.Horizontal],
        notation: [Int: [CGRect]],
        movedNotation: [Int: [CGRect]],
        originalNotation: [Int: [CGRect]],
        chords: [Int: [ChordPlacement]],
        staffLines: Set<Int>
    ) {
        var occupants: [Occupant] = []
        var staticBoxes: [PageEdit.Erased: [CGRect]] = [:]
        func moved(_ boxes: [CGRect], of element: PageEdit.Erased) -> [CGRect] {
            guard let move = horizontalMoves[element] else {
                return boxes
            }
            return boxes.map { $0.offsetBy(dx: move.shift(at: Double($0.midX)), dy: 0) }
        }
        for (index, glyph) in page.glyphs.enumerated() where !erased.contains(.glyph(index)) {
            if let box = glyph.outline?.bounds {
                staticBoxes[.glyph(index)] = moved([box], of: .glyph(index))
            }
        }
        for (index, path) in page.paths.enumerated() where !erased.contains(.path(index)) {
            staticBoxes[.path(index)] = moved(path.segmentInkBoxes, of: .path(index))
        }
        occupants += staticBoxes.flatMap { element, boxes in boxes.map { Occupant(box: $0, owner: .element(element)) } }
        for (staffIndex, boxes) in notation {
            occupants += boxes.map { Occupant(box: $0, owner: .notation(staffIndex: staffIndex)) }
        }
        for (staffIndex, placements) in chords {
            occupants += placements.map { Occupant(box: $0.box, owner: .chord(staffIndex: staffIndex)) }
        }

        // Elements that may move with a row: glyphs and straight lines, not staff lines. Directions
        // may also be framed, by paths that end where they start.
        let movable = Set(staticBoxes.keys.filter { element in
            switch element {
            case .glyph: true
            case .path(let index): !staffLines.contains(index) && page.paths[index].isStraight
            }
        })
        let movableDirections = movable.union(staticBoxes.keys.filter { element in
            guard case .path(let index) = element else {
                return false
            }
            let path = page.paths[index]
            let ends = path.points
            let meets = ends.first.flatMap { first in ends.last.map { hypot(first.x - $0.x, first.y - $0.y) < 0.5 } } ?? false
            return !staffLines.contains(index) && (path.isClosed || meets)
        })
        // The volta brackets of each staff's chord row, which move with it.
        var assigned = Set<PageEdit.Erased>()
        var rowMembers: [Int: Set<PageEdit.Erased>] = [:]
        for (staffIndex, staff) in staves {
            if let placements = chords[staffIndex], !placements.isEmpty {
                let members = Self.voltas(of: staff, placements: placements, page: page, boxes: staticBoxes, movable: movable.subtracting(assigned))
                assigned.formUnion(members)
                rowMembers[staffIndex] = members
            }
        }
        func rowGroup(of staffIndex: Int) -> Set<Owner> {
            Set((rowMembers[staffIndex] ?? []).map(Owner.element)).union([.chord(staffIndex: staffIndex)])
        }
        // Moves a group of elements, as far as `move` or `shift` took it, adding to earlier moves.
        func record(_ cluster: Set<PageEdit.Erased>, by distance: Double, upwards: Bool) {
            guard distance > 0 else {
                return
            }
            for member in cluster {
                verticalMoves[member, default: 0] += upwards ? -distance : distance
            }
        }
        // Directions make way for the notes of their staff that run into them; where those leave
        // them be, for the notes of the neighbouring staff on their other side, towards their own.
        func makeWay(_ cluster: Set<PageEdit.Erased>, gap: Gap, upwards: Bool, for staffIndex: Int, otherwise neighbour: Int?, spacing: Double) {
            let group = Set(cluster.map(Owner.element))
            let clearance = Self.clearance * spacing
            let minimum = Self.minimumClearance * spacing
            func push(by staff: Int, upwards: Bool) -> Double {
                let push = Self.move(
                    group: group,
                    pushedBy: movedNotation[staff] ?? [],
                    standing: notation[staff] ?? [],
                    ignoring: .notation(staffIndex: staff),
                    upwards: upwards,
                    clearance: clearance,
                    roomAround: clearance,
                    minimum: minimum,
                    pageHeight: Double(page.size.height),
                    occupants: &occupants
                )
                record(cluster, by: push.done, upwards: upwards)
                want(push.wanted, at: gap)
                return push.needed - push.done
            }
            var shortfall = push(by: staffIndex, upwards: upwards)
            if shortfall <= 0, let neighbour {
                shortfall = push(by: neighbour, upwards: !upwards)
            }
            if shortfall > minimum {
                warnings.append((staffIndex, .directionsNotCleared))
            }
        }
        for (staffIndex, staff) in staves {
            let ownNotation = movedNotation[staffIndex] ?? []
            let ownStanding = notation[staffIndex] ?? []
            let clearance = Self.clearance * staff.lines.spacing
            let minimum = Self.minimumClearance * staff.lines.spacing
            let pageHeight = Double(page.size.height)
            // Directions above the staff make way for notes that rise into them.
            let above = Self.directions(of: staff, among: staves.map(\.staff.lines), below: false, boxes: staticBoxes, movable: movableDirections.subtracting(assigned), page: page)
            assigned.formUnion(above.joined())
            let previous = staves.last(where: { $0.index < staffIndex })?.index
            let next = staves.first(where: { $0.index > staffIndex })?.index
            for cluster in above {
                makeWay(cluster, gap: .above(staffIndex), upwards: true, for: staffIndex, otherwise: previous, spacing: staff.lines.spacing)
            }
            if let members = rowMembers[staffIndex] {
                let group = rowGroup(of: staffIndex)
                // The legs of a bracket do not push it up: where the notation reaches them, they
                // end higher instead.
                var legs: [(index: Int, segment: Int)] = []
                for case .path(let index) in members {
                    for segment in Self.legSegments(of: page.paths[index]) {
                        legs.append((index, segment))
                        let box = staticBoxes[.path(index)]?[segment]
                        for occupant in occupants.indices where occupants[occupant].owner == .element(.path(index)) && occupants[occupant].box == box {
                            occupants[occupant].pushes = false
                        }
                    }
                }
                func raiseRow() -> (needed: Double, done: Double, wanted: Want) {
                    Self.move(
                        group: group,
                        pushedBy: ownNotation,
                        standing: ownStanding,
                        ignoring: .notation(staffIndex: staffIndex),
                        upwards: true,
                        clearance: Self.chordClearance * staff.lines.spacing,
                        roomAround: clearance,
                        minimum: minimum,
                        pageHeight: pageHeight,
                        occupants: &occupants
                    )
                }
                var raise = raiseRow()
                if raise.needed > raise.done + 0.01 {
                    // Directions right above the row make way for it as far as they can, and those
                    // right above them for them in turn, the highest first.
                    let shortfall = raise.needed - raise.done
                    func boxes(of owners: Set<Owner>) -> [CGRect] {
                        occupants.filter { owners.contains($0.owner) }.map(\.box)
                    }
                    func blocks(_ cluster: Set<PageEdit.Erased>, _ lower: [CGRect]) -> Bool {
                        boxes(of: Set(cluster.map(Owner.element))).contains { upper in
                            lower.contains { box in
                                upper.maxX > box.minX && upper.minX < box.maxX && upper.maxY <= box.minY + 0.5
                                    && box.minY - upper.maxY < shortfall + clearance
                            }
                        }
                    }
                    var making: [Set<PageEdit.Erased>] = []
                    var front = boxes(of: group)
                    while let next = above.first(where: { cluster in !making.contains(cluster) && blocks(cluster, front) }) {
                        making.append(next)
                        front += boxes(of: Set(next.map(Owner.element)))
                    }
                    for cluster in making.reversed() {
                        let lift = Self.shift(
                            group: Set(cluster.map(Owner.element)), by: shortfall, upwards: true, ignoring: nil,
                            clearance: clearance, pageHeight: pageHeight, occupants: &occupants
                        )
                        record(cluster, by: lift, upwards: true)
                    }
                    let more = raiseRow()
                    raise = (raise.done + more.needed, raise.done + more.done, more.wanted)
                }
                let oldRow = (chords[staffIndex] ?? []).flatMap(\.oldGlyphIndices).compactMap { page.glyphs[$0].outline?.bounds }
                let originalShortfall = Self.shortfall(
                    of: oldRow,
                    from: originalNotation[staffIndex] ?? [],
                    clearance: Self.chordClearance * staff.lines.spacing
                )
                // A row that falls short by less than the least clearance still keeps clear of the notation.
                if raise.needed - originalShortfall > raise.done + minimum {
                    warnings.append((staffIndex, .chordsNotCleared))
                }
                want(raise.wanted, at: .above(staffIndex))
                if raise.needed > 0.01, let previous, let above = movedNotation[previous] {
                    // A row squeezed between its own notes and those of the staff above, so that their
                    // boxes run into each other by more than the least clearance.
                    let row = occupants.filter { group.contains($0.owner) }.map { $0.box.insetBy(dx: 0, dy: minimum) }
                    let squeeze = row.flatMap { box in
                        above.filter { $0.intersects(box) }.map { Double($0.maxY - box.minY) + 2 * minimum }
                    }.max()
                    if let squeeze {
                        warnings.append((staffIndex, .chordsNotCleared))
                        want(Want(full: squeeze, least: squeeze), at: .above(staffIndex))
                    }
                } else if let previous, let above = movedNotation[previous] {
                    // Notes of the staff above that sink into the row push it down instead.
                    let drop = Self.move(
                        group: group,
                        pushedBy: above,
                        standing: notation[previous] ?? [],
                        ignoring: .notation(staffIndex: previous),
                        upwards: false,
                        clearance: clearance,
                        roomAround: clearance,
                        minimum: minimum,
                        pageHeight: pageHeight,
                        occupants: &occupants
                    )
                    let originalDeficit = Self.shortfall(of: oldRow, from: originalNotation[previous] ?? [], upwards: false, clearance: clearance)
                    if drop.needed - originalDeficit > drop.done + minimum {
                        warnings.append((staffIndex, .chordsNotCleared))
                    }
                    want(drop.wanted, at: .above(staffIndex))
                    raise.done = -drop.done
                }
                if raise.done != 0 {
                    raises[staffIndex] = raise.done
                    for member in members {
                        verticalMoves[member] = -raise.done
                    }
                }
                for (index, segment) in legs {
                    if let bracket = Self.bracket(
                        page.paths[index],
                        shortening: segment,
                        shiftedBy: horizontalMoves[.path(index)],
                        raisedBy: raise.done,
                        clearOf: Array(notation.values.joined()),
                        clearance: clearance,
                        minimumLength: Self.minimumLegLength * staff.lines.spacing,
                        current: shortenedBrackets[index]
                    ) {
                        shortenedBrackets[index] = bracket
                    }
                }
            }
            let lyrics = Self.lyrics(of: staff, page: page, boxes: staticBoxes, movable: movable.subtracting(assigned))
            if !lyrics.isEmpty {
                assigned.formUnion(lyrics)
                let drop = Self.move(
                    group: Set(lyrics.map(Owner.element)),
                    pushedBy: ownNotation,
                    standing: ownStanding,
                    ignoring: .notation(staffIndex: staffIndex),
                    upwards: false,
                    clearance: clearance,
                    roomAround: clearance,
                    minimum: minimum,
                    pageHeight: Double(page.size.height),
                    occupants: &occupants
                )
                var shortfall = drop.needed - drop.done
                want(drop.wanted, at: .below(staffIndex))
                if drop.done > 0 {
                    drops[staffIndex] = drop.done
                    for member in lyrics {
                        verticalMoves[member] = drop.done
                    }
                } else if let next, let below = movedNotation[next] {
                    // Notes of the staff below that rise into the lyrics push them up instead.
                    let lift = Self.move(
                        group: Set(lyrics.map(Owner.element)),
                        pushedBy: below,
                        standing: notation[next] ?? [],
                        ignoring: .notation(staffIndex: next),
                        upwards: true,
                        clearance: clearance,
                        roomAround: clearance,
                        minimum: minimum,
                        pageHeight: Double(page.size.height),
                        occupants: &occupants
                    )
                    shortfall = max(shortfall, lift.needed - lift.done)
                    want(lift.wanted, at: .below(staffIndex))
                    if lift.done > 0 {
                        drops[staffIndex] = -lift.done
                        for member in lyrics {
                            verticalMoves[member] = -lift.done
                        }
                    }
                }
                if shortfall > minimum {
                    warnings.append((staffIndex, .lyricsNotCleared))
                }
            }
            // Directions below the staff make way for notes that sink into them.
            let below = Self.directions(of: staff, among: staves.map(\.staff.lines), below: true, boxes: staticBoxes, movable: movableDirections.subtracting(assigned), page: page)
            assigned.formUnion(below.joined())
            for cluster in below {
                makeWay(cluster, gap: .below(staffIndex), upwards: false, for: staffIndex, otherwise: next, spacing: staff.lines.spacing)
            }
        }
    }

    /// Records that a gap would need `room` more points.
    private mutating func want(_ room: Want, at gap: Gap) {
        if room.full > Self.wantedRoomThreshold {
            wantedRoom[gap] = max(wantedRoom[gap] ?? 0, room.full)
        }
        if room.least > Self.wantedRoomThreshold {
            leastRoom[gap] = max(leastRoom[gap] ?? 0, room.least)
        }
    }

    /// Room wanted is not recorded below this many points.
    private static let wantedRoomThreshold = 0.05

    /// Moves a group of boxes away from the notation that runs into them, keeping `clearance` from
    /// it, `minimum` from `standing` notation, and `around` from the boxes on the other side as far
    /// as they allow, and returns how far it had to move, how far it did, and how much more room on
    /// the far side it would take to move with the full clearances, and with the least. Where the
    /// room is short, the group keeps less on both sides, down to `minimum`, rather than touch either.
    private static func move(
        group: Set<Owner>,
        pushedBy notation: [CGRect],
        standing: [CGRect],
        ignoring ignored: Owner,
        upwards: Bool,
        clearance: Double,
        roomAround around: Double,
        minimum: Double,
        pageHeight: Double,
        occupants: inout [Occupant]
    ) -> (needed: Double, done: Double, wanted: Want) {
        let members = occupants.indices.filter { group.contains(occupants[$0].owner) }
        // How far the group must move to keep `clearance` from the notation; the moves needed
        // and allowed change by the change in clearance, in opposite directions.
        var needed = 0.0
        for member in members where occupants[member].pushes {
            let box = occupants[member].box
            // Notation closer than half the clearance, also diagonally, counts as running into the box.
            let reach = box.insetBy(dx: -clearance / 2, dy: -clearance / 2)
            for mark in notation where mark.intersects(reach) {
                needed = max(needed, upwards ? box.maxY + clearance - mark.minY : mark.maxY + clearance - box.minY)
            }
            // Notation that stands where it stood only keeps the group from touching it.
            let touch = box.insetBy(dx: -minimum / 2, dy: -minimum / 2)
            for mark in standing where mark.intersects(touch) {
                needed = max(needed, upwards ? box.maxY + minimum - mark.minY : mark.maxY + minimum - box.minY)
            }
        }
        guard needed > 0 else {
            return (0, 0, .none)
        }
        let allowed = room(for: members, upwards: upwards, ignoring: ignored, clearance: around, pageHeight: pageHeight, occupants: occupants)
        let full = max(0, needed - allowed)
        let wanted = Want(full: full, least: max(0, full - (clearance - minimum) - (around - minimum)))
        var tight = around
        if needed > allowed {
            // The clearance from the notation gives way first, down to the room on the other
            // side; then both shrink alike, down to the minimum.
            let first = min(needed - allowed, max(0, clearance - around))
            let second = max(0, min((needed - allowed - first) / 2, around - minimum))
            tight = around - second
            needed -= first + second
        }
        let done = shift(
            group: group,
            by: needed,
            upwards: upwards,
            ignoring: ignored,
            clearance: tight,
            pageHeight: pageHeight,
            occupants: &occupants
        )
        return (needed, done, wanted)
    }

    /// Moves a group of boxes up or down by at most `distance`, as far as the boxes on that side
    /// allow, and returns how far it moved.
    private static func shift(
        group: Set<Owner>,
        by distance: Double,
        upwards: Bool,
        ignoring ignored: Owner?,
        clearance: Double,
        pageHeight: Double,
        occupants: inout [Occupant]
    ) -> Double {
        let members = occupants.indices.filter { group.contains(occupants[$0].owner) }
        let allowed = room(for: members, upwards: upwards, ignoring: ignored, clearance: clearance, pageHeight: pageHeight, occupants: occupants)
        let done = max(0, min(distance, allowed))
        for member in members {
            occupants[member].box = occupants[member].box.offsetBy(dx: 0, dy: upwards ? -done : done)
        }
        return done
    }

    /// How far the boxes `members` of `occupants` can move up or down, keeping `clearance` from
    /// the other boxes on that side and the page margin from the page's edge.
    private static func room(
        for members: [Int],
        upwards: Bool,
        ignoring ignored: Owner?,
        clearance: Double,
        pageHeight: Double,
        occupants: [Occupant]
    ) -> Double {
        let owners = Set(members.map { occupants[$0].owner })
        var allowed = Double.infinity
        for member in members {
            let box = occupants[member].box
            allowed = min(allowed, upwards ? box.minY - pageMargin : pageHeight - pageMargin - box.maxY)
            for other in occupants where !owners.contains(other.owner) && other.owner != ignored
                && other.box.maxX > box.minX && other.box.minX < box.maxX {
                if upwards, other.box.maxY <= box.minY + 0.5 {
                    allowed = min(allowed, box.minY - other.box.maxY - clearance)
                } else if !upwards, other.box.minY >= box.maxY - 0.5 {
                    allowed = min(allowed, other.box.minY - box.maxY - clearance)
                }
            }
        }
        return allowed
    }

    /// How far boxes would have to rise, or sink, to keep `clearance` from the notation below, or
    /// above, them that comes closer, as `move` measures it.
    private static func shortfall(of boxes: [CGRect], from notation: [CGRect], upwards: Bool = true, clearance: Double) -> Double {
        var needed = 0.0
        for box in boxes {
            let reach = box.insetBy(dx: -clearance / 2, dy: -clearance / 2)
            for mark in notation where mark.intersects(reach) {
                needed = max(needed, upwards ? box.maxY + clearance - mark.minY : mark.maxY + clearance - box.minY)
            }
        }
        return needed
    }

    /// Text, dynamics and lines that stand on their own above or below a staff, such as directions
    /// and hairpins: groups of what stands close together on one line, starting within eight line
    /// spacings of the staff and nearer to it than to any other staff. Vertical lines, such as barlines, and
    /// lines longer than half the staff stay out.
    private static func directions(
        of staff: Staff,
        among others: [StaffLines],
        below: Bool,
        boxes: [PageEdit.Erased: [CGRect]],
        movable: Set<PageEdit.Erased>,
        page: PageContent
    ) -> [Set<PageEdit.Erased>] {
        let lines = staff.lines
        let reach = 8 * lines.spacing
        let candidates = movable.compactMap { element -> (element: PageEdit.Erased, box: CGRect)? in
            guard let parts = boxes[element], let box = parts.reduce(parts.first, { $0?.union($1) }) else {
                return nil
            }
            if case .path = element, box.width < lines.spacing || box.width > (lines.right - lines.left) / 2 {
                return nil
            }
            let inBand = below
                ? box.minY > lines.bottom && box.minY < lines.bottom + reach
                : box.maxY < lines.top && box.maxY > lines.top - reach
            func distance(to staff: StaffLines) -> Double {
                Double(box.midY) < staff.top ? staff.top - Double(box.midY) : max(0, Double(box.midY) - staff.bottom)
            }
            let isNearest = others.allSatisfy { distance(to: $0) >= distance(to: lines) }
            return inBand && isNearest && box.maxX > lines.left && box.minX < lines.right ? (element, box) : nil
        }
        // Elements closer than a line spacing side by side, or touching, form one group.
        var parent = Array(candidates.indices)
        func root(_ index: Int) -> Int {
            var current = index
            while parent[current] != current {
                current = parent[current]
            }
            return current
        }
        for first in candidates.indices {
            let reachOut = candidates[first].box.insetBy(dx: -lines.spacing, dy: -touchDistance)
            for second in candidates.indices where second > first && reachOut.intersects(candidates[second].box) {
                parent[root(second)] = root(first)
            }
        }
        return Dictionary(grouping: candidates.indices, by: root).values.map { Set($0.map { candidates[$0].element }) }
    }

    /// The segments of a bracket that are legs: vertical lines whose lower end is free.
    private static func legSegments(of path: VectorPath) -> [Int] {
        guard path.paint == .stroke else {
            return []
        }
        let ends = path.segments.flatMap { segment -> [CGPoint] in
            guard case let .line(start, end) = segment else {
                return []
            }
            return [start, end]
        }
        return path.segments.indices.filter { index in
            guard case let .line(start, end) = path.segments[index], abs(start.x - end.x) < 0.1, abs(start.y - end.y) > 0.1 else {
                return false
            }
            let lower = start.y > end.y ? start : end
            return ends.filter { abs($0.x - lower.x) < 0.1 && abs($0.y - lower.y) < 0.1 }.count == 1
        }
    }

    /// A bracket with one leg ending higher, where notation below it would come closer than
    /// `clearance` once the bracket moves sideways by `move` and rises by `raise`; `nil` when the
    /// leg can stay, or would get shorter than `minimumLength`.
    private static func bracket(
        _ path: VectorPath,
        shortening segment: Int,
        shiftedBy move: PathMove.Horizontal?,
        raisedBy raise: Double,
        clearOf notation: [CGRect],
        clearance: Double,
        minimumLength: Double,
        current: VectorPath?
    ) -> VectorPath? {
        var bracket = current ?? path
        guard case let .line(start, end) = bracket.segments[segment] else {
            return nil
        }
        let x = Double(start.x) + (move?.shift(at: Double(start.x)) ?? 0)
        let top = Double(min(start.y, end.y)) - raise
        let bottom = Double(max(start.y, end.y)) - raise
        let reach = Double(path.lineWidth) / 2 + clearance
        guard let limit = notation
            .filter({ $0.minX < x + reach && $0.maxX > x - reach && $0.maxY > top && $0.minY < bottom + clearance })
            .map({ Double($0.minY) - clearance })
            .min(),
            limit < bottom, limit - top >= minimumLength
        else {
            return nil
        }
        let newEnd = CGFloat(limit + raise)
        bracket.segments[segment] = start.y > end.y
            ? .line(from: CGPoint(x: start.x, y: newEnd), to: end)
            : .line(from: start, to: CGPoint(x: end.x, y: newEnd))
        return bracket
    }

    /// The volta numbers in the chord row of a staff and the brackets that hang from them: they move
    /// with the row, so that a chord symbol inside a bracket stays inside it.
    private static func voltas(
        of staff: Staff,
        placements: [ChordPlacement],
        page: PageContent,
        boxes: [PageEdit.Erased: [CGRect]],
        movable: Set<PageEdit.Erased>
    ) -> Set<PageEdit.Erased> {
        let oldBoxes = placements.flatMap(\.oldGlyphIndices).compactMap { page.glyphs[$0].outline?.bounds }
        let rows = oldBoxes.isEmpty ? placements.map(\.box) : oldBoxes
        guard !staff.voltas.isEmpty, let rowTop = rows.map(\.minY).min() else {
            return []
        }
        let lines = staff.lines
        // The number and the full stop after it.
        var members = Set(staff.voltas.flatMap(\.pageGlyphIndices).map(PageEdit.Erased.glyph)).intersection(movable)
        // The bracket: the line over the number, and straight lines that touch the number or each other.
        let lowest = lines.top + lines.spacing
        let numberTop = members.compactMap { boxes[$0]?.map(\.minY).min() }.min() ?? rowTop
        let highest = min(rowTop, numberTop) - 3 * lines.spacing
        let candidates = movable.compactMap { element -> (PageEdit.Erased, [CGRect])? in
            guard case .path = element, let parts = boxes[element], let box = parts.reduce(parts.first, { $0?.union($1) }),
                  box.maxY < lowest, box.minY > highest
            else {
                return nil
            }
            return (element, parts)
        }
        var memberBoxes = members.flatMap { boxes[$0] ?? [] }
        for number in memberBoxes {
            for (element, parts) in candidates where parts.contains(where: { part in
                part.minX <= number.minX && part.maxX >= number.maxX
                    && part.maxY <= number.minY && number.minY - part.maxY < lines.spacing
            }) {
                members.insert(element)
            }
        }
        memberBoxes = members.flatMap { boxes[$0] ?? [] }
        var grew = true
        while grew {
            grew = false
            for (element, parts) in candidates where !members.contains(element) {
                let touches = parts.contains { part in
                    let reach = part.insetBy(dx: -touchDistance, dy: -touchDistance)
                    return memberBoxes.contains { $0.intersects(reach) }
                }
                if touches {
                    members.insert(element)
                    memberBoxes += parts
                    grew = true
                }
            }
        }
        return members
    }

    /// The glyphs on the lyric lines of a staff and the extender lines between them.
    private static func lyrics(
        of staff: Staff,
        page: PageContent,
        boxes: [PageEdit.Erased: [CGRect]],
        movable: Set<PageEdit.Erased>
    ) -> Set<PageEdit.Erased> {
        let lines = staff.lines
        let inStaffWidth = { (box: CGRect) in box.maxX > lines.left - 40 && box.minX < lines.right + 10 }
        let members = Set(staff.lyricLines.flatMap(\.pageGlyphIndices).map(PageEdit.Erased.glyph)).intersection(movable)
        let memberBoxes = members.flatMap { boxes[$0] ?? [] }
        guard let top = memberBoxes.map(\.minY).min(), let bottom = memberBoxes.map(\.maxY).max() else {
            return []
        }
        var lyrics = members
        for element in movable {
            guard case .path = element, let parts = boxes[element], let box = parts.reduce(parts.first, { $0?.union($1) }),
                  inStaffWidth(box), box.height < 1.5, box.minY > top - 0.5, box.maxY < bottom + 2
            else {
                continue
            }
            lyrics.insert(element)
        }
        return lyrics
    }
}
