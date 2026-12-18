import CoreGraphics

/// Stems, beams, ties and ledger lines: the parts of the notation that are vector paths on the page.
extension StaffTransposition {
    /// Lines straighter than this (points) count as exactly vertical or horizontal.
    private static let straightnessTolerance = 0.3
    /// A path end this close (points) to a barline or stem the reader found is that line.
    private static let sameLineTolerance = 0.05
    /// Ties are wider than this (points), which keeps accent wedges and the like out.
    private static let minimumTieWidth = 2.5
    /// A tie ends within this distance (points) of the middle of a notehead...
    private static let tieEndReach = 10.0
    /// ...and runs within this many line spacings of its baseline.
    private static let tieReach = 2.2
    /// A tie keeps this far (points) from a time signature or clef...
    private static let tieClearance = 0.3
    /// ...drawing its end back in steps of this many points, by at most this share of its width.
    private static let tieShorteningStep = 0.25
    private static let maximumTieShortening = 0.3

    /// Moves every stem that carries a note of this staff where `stemLayout` puts it: by the notes'
    /// offset, and to the other side of its noteheads when it changes direction.
    func moveStems(in edit: inout PageEdit) {
        for (index, path) in page.paths.enumerated() {
            guard let (start, end) = path.singleStrokedLine,
                  abs(start.x - end.x) < Self.straightnessTolerance,
                  !isBarline(x: start.x, top: min(start.y, end.y))
            else {
                continue
            }
            let (x, top) = (start.x, min(start.y, end.y))
            guard let lineIndex = staff.source.stems.indices.first(where: { line in
                abs(staff.source.stems[line].x - x) < Self.sameLineTolerance && abs(staff.source.stems[line].top - top) < Self.sameLineTolerance
            }), let planned = stemLayout.stems[lineIndex] else {
                continue
            }
            edit.erase(pathAt: index, of: page.paths)
            edit.ink = path.color
            let newX = planned.x + map.displacement(at: x)
            edit.drawLine(
                from: CGPoint(x: newX, y: planned.top),
                to: CGPoint(x: newX, y: planned.bottom),
                width: path.lineWidth > 0 ? path.lineWidth : PageEdit.defaultLineWidth,
                replacing: [.path(index)]
            )
        }
    }

    /// Erases the ledger lines of the notes of this staff; new ones are drawn with the moved notes.
    ///
    /// A ledger line is a short horizontal stroke on a line position outside the five lines, under
    /// or over a notehead of this staff that lies at least as far out.
    func eraseLedgerLines(in edit: inout PageEdit) {
        // Strokes shorter than this (points) are ledger lines; longer ones are staff lines or brackets.
        let maximumLength = 25.0
        // A ledger line lies within this share of a line spacing from a line position.
        let linePositionTolerance = 0.08
        for (index, path) in page.paths.enumerated() {
            guard let (start, end) = path.singleStrokedLine,
                  abs(start.y - end.y) < Self.straightnessTolerance,
                  abs(start.x - end.x) >= Self.straightnessTolerance, abs(start.x - end.x) < maximumLength
            else {
                continue
            }
            let linesFromTop = (start.y - lines.top) / spacing
            let line = Int(linesFromTop.rounded())
            guard abs(linesFromTop - Double(line)) < linePositionTolerance, line < 0 || line > 4 else {
                continue
            }
            let position = 2 * line
            let (left, right) = (min(start.x, end.x), max(start.x, end.x))
            let carriesNote = notes.contains { note in
                guard let notePosition = note.event.staffPosition,
                      note.event.x < right, note.event.x + note.event.width > left
                else {
                    return false
                }
                return line < 0 ? notePosition <= position : notePosition >= position
            }
            if carriesNote {
                edit.erase(pathAt: index, of: page.paths)
            }
        }
    }

    /// Moves the beams and ties near the staff with the notes they belong to. Both are erased
    /// by their own shape. A beam moves as the map moves its points, which keeps it on its stems,
    /// and to the other side of the notes with stems that change direction. A tie moves with the
    /// notes at its ends, so that it stays joined to both, also when one of them lies beyond the
    /// respaced measure; when the stems of those notes change direction, it moves to the other side
    /// of the noteheads, away from the stems. Slurs are found and treated as ties.
    func moveBeamsAndTies(in edit: inout PageEdit) {
        // Ties lie within this many line spacings of the staff, horizontally from 2 points before its
        // start to 14 after its end, where a tie into the next system may reach.
        let verticalReach = 7.0 * spacing
        let signGlyphBoxes = glyphs.filter { glyph in
            switch glyph.symbol {
            case .timeSignatureDigit, .clef: true
            default: false
            }
        }.map { inkBox(of: $0).insetBy(dx: -Self.tieClearance, dy: -Self.tieClearance) }
        for (index, path) in page.paths.enumerated() {
            if let beam = stemLayout.beams[index] {
                edit.erase(pathAt: index, of: page.paths)
                edit.draw(.path(path, move: PathMove(horizontal: .map(map), extra: beam.horizontal, dy: beam.dy)), replacing: [.path(index)])
                continue
            }
            let bounds = path.bounds
            let midY = Double(bounds.midY)
            guard lines.top - verticalReach < midY, midY < lines.bottom + verticalReach,
                  lines.left - 2 < bounds.minX, bounds.maxX < lines.right + 14,
                  isTie(path), let ends = path.curveEnds
            else {
                continue
            }
            let left = Double(bounds.minX)
            let right = Double(bounds.maxX)
            // A slur that arches over its notes ends nearer to them than its middle does.
            let leftNote = note(nearTieEnd: left, y: Double(ends.left.y))
            let rightNote = note(nearTieEnd: right, y: Double(ends.right.y))
            let rightShift = rightNote.map { headShift(of: $0.event) } ?? map.displacement(at: right)
            // A tie that arrives from the previous system has no note at its left end, which lies
            // between the key signature and the first note; it starts after the new key instead.
            let arrives = left < (map.spanStart(at: right) ?? -.infinity) && rightShift > 0
            let leftShift = leftNote.map { headShift(of: $0.event) } ?? (arrives ? rightShift : map.displacement(at: left))
            let mirror = tieMirror(bounds: bounds, ends: [leftNote, rightNote].compactMap(\.self))
            // A tie moves with the note it starts from; one that runs into a key change whose
            // transposition moves notes by another step count is reported by the `Transposer`.
            let tieOffset = offset(at: (leftNote ?? rightNote)?.event.x ?? left)
            var move = PathMove(
                horizontal: .between(left: left, leftShift: leftShift, right: right, rightShift: rightShift),
                dy: tieOffset,
                mirror: mirror
            )
            // An end that runs into a time signature, a clef or the stem of its note, which it kept
            // clear of, draws back from it step by step. A tie above a note whose stem turned up
            // starts beside that stem.
            let width = right - left
            let original = path.cgPath()
            let endNotes = [leftNote, rightNote].compactMap(\.self)
            let turned = endNotes.contains { plannedStem(of: $0.event)?.isFlipped == true }
            let stems = turned ? endNotes.compactMap(stemBox) : []
            let signs = signGlyphBoxes.map { CGPath(rect: $0, transform: nil) }.filter { !original.intersects($0) }
                + stems.map { CGPath(rect: $0, transform: nil) }
            var shortening = (left: 0.0, right: 0.0)
            while let blocking = signs.first(where: { path.cgPath(moved: move).intersects($0) })?.boundingBoxOfPath,
                  shortening.left + shortening.right < Self.maximumTieShortening * width {
                if blocking.midX > (left + leftShift + right + rightShift) / 2 {
                    shortening.right += Self.tieShorteningStep
                } else {
                    shortening.left += Self.tieShorteningStep
                }
                move = PathMove(
                    horizontal: .between(left: left, leftShift: leftShift + shortening.left, right: right, rightShift: rightShift - shortening.right),
                    dy: tieOffset,
                    mirror: mirror
                )
            }
            edit.erase(pathAt: index, of: page.paths)
            edit.draw(.path(path, move: move), replacing: [.path(index)])
        }
    }

    /// The line a tie is mirrored about when a stem at one of its ends changes direction and the tie
    /// now lies on the side of the stems: the line through the middles of the noteheads at its ends.
    ///
    /// A tie goes opposite the stems: below where they all go up, above where they all go down, and
    /// above where they differ. Ties of chords keep their side, which depends on the other notes.
    private func tieMirror(bounds: CGRect, ends: [PlacedNote]) -> PathMove.Mirror? {
        guard let first = ends.first, let last = ends.last else {
            return nil
        }
        let stems = ends.compactMap { plannedStem(of: $0.event) }
        guard stems.contains(where: \.isFlipped), !ends.contains(where: isInChord) else {
            return nil
        }
        let belongsBelow = !stems.isEmpty && stems.allSatisfy(\.isUp)
        let isBelow = Double(bounds.midY) > (first.event.y + last.event.y) / 2
        guard isBelow != belongsBelow else {
            return nil
        }
        return PathMove.Mirror(
            left: CGPoint(x: bounds.minX, y: first.event.y),
            right: CGPoint(x: bounds.maxX, y: last.event.y)
        )
    }

    /// The stem of a note as it is drawn after transposing, widened by the clearance a tie keeps.
    private func stemBox(of note: PlacedNote) -> CGRect? {
        guard let stem = note.event.stem, let planned = plannedStem(of: note.event) else {
            return nil
        }
        let lineWidth = staff.source.stems.indices.contains(stem.lineIndex) ? staff.source.stems[stem.lineIndex].lineWidth : 0
        let x = planned.x + map.displacement(at: stem.x)
        return CGRect(x: x - lineWidth / 2, y: planned.top, width: lineWidth, height: planned.bottom - planned.top)
            .insetBy(dx: -Self.tieClearance, dy: 0)
    }

    /// Whether a note shares its stem with other notes.
    private func isInChord(_ note: PlacedNote) -> Bool {
        guard let stem = note.event.stem else {
            return false
        }
        return notes.contains { $0.event.glyphIndex != note.event.glyphIndex && $0.event.stem?.lineIndex == stem.lineIndex }
    }

    /// The note of this staff closest to an end of a tie at `x` and `y`, or nil when none is near
    /// that end. A note beyond a time signature from the end is not its note: a tie broken before a
    /// change of time signature ends there.
    private func note(nearTieEnd x: Double, y: Double) -> PlacedNote? {
        let timeSignatures = glyphs.filter { glyph in
            if case .timeSignatureDigit = glyph.symbol { true } else { false }
        }.map { ($0.x + $0.right) / 2 }
        let near = notes
            .filter { note in
                let middle = note.event.x + note.event.width / 2
                return abs(note.event.y - y) < Self.tieReach * spacing
                    && !timeSignatures.contains { min(x, middle) < $0 && $0 < max(x, middle) }
            }
            .min { abs($0.event.x + $0.event.width / 2 - x) < abs($1.event.x + $1.event.width / 2 - x) }
        guard let near, abs(near.event.x + near.event.width / 2 - x) < Self.tieEndReach else {
            return nil
        }
        return near
    }

    // MARK: Classification

    /// Whether a vertical line starting at `top` is one of the staff's barlines.
    private func isBarline(x: Double, top: Double) -> Bool {
        staff.source.barlines.contains {
            abs(x - $0.x) < Self.sameLineTolerance && abs(top - $0.top) < Self.sameLineTolerance
        }
    }

    /// A tie: a flat shape of two curves, or a stroked single curve such as a dashed slur, that
    /// starts or ends near a notehead of this staff.
    private func isTie(_ path: VectorPath) -> Bool {
        let bounds = path.bounds
        // A long slur arches higher than a tie.
        guard path.segments.count(where: \.isCurve) == (path.paint == .stroke ? 1 : 2),
              bounds.width > Self.minimumTieWidth,
              bounds.height < 3 * spacing + 0.15 * bounds.width
        else {
            return false
        }
        // The centre of a notehead is taken as its origin plus 3 points; a tie ends within 7 points of
        // it and runs within 2.2 line spacings of its baseline.
        let headCentreOffset = 3.0
        let endReach = 7.0
        // A slur may also start or end at the tip of a stem. A curve whose ends lie more than a space
        // apart in height, one of them at the top or the bottom of a barline, is the wing of a
        // repeat sign instead.
        let barlineReach = 2.0
        if let (leftEnd, rightEnd) = path.curveEnds,
           abs(Double(leftEnd.y - rightEnd.y)) > spacing,
           staff.source.barlines.contains(where: { line in
               [leftEnd, rightEnd].contains { end in
                   abs(Double(end.x) - line.x) < barlineReach + line.lineWidth
                       && (abs(Double(end.y) - line.top) < barlineReach || abs(Double(end.y) - line.bottom) < barlineReach)
               }
           }) {
            return false
        }
        func atHead(_ x: Double) -> Bool {
            notes.contains { note in
                abs(note.event.x + headCentreOffset - x) < endReach && abs(note.event.y - Double(bounds.midY)) < Self.tieReach * spacing
            }
        }
        func atStemTip(_ x: Double) -> Bool {
            notes.contains { note in
                guard let stem = note.event.stem else {
                    return false
                }
                return abs(stem.x - x) < endReach && abs(stem.tip - Double(bounds.midY)) < Self.tieReach * spacing
            }
        }
        let (left, right) = (Double(bounds.minX), Double(bounds.maxX))
        return atHead(left) || atHead(right) || atStemTip(left) || atStemTip(right)
    }
}

extension VectorPath {
    /// The leftmost and rightmost ends of the curves of the path, or nil when it has no curve.
    var curveEnds: (left: CGPoint, right: CGPoint)? {
        let ends = segments.flatMap { segment -> [CGPoint] in
            if case let .curve(from, _, _, to) = segment { [from, to] } else { [] }
        }
        guard let left = ends.min(by: { $0.x < $1.x }), let right = ends.max(by: { $0.x < $1.x }) else {
            return nil
        }
        return (left, right)
    }

    /// The ends of a stroked path made of exactly one straight line.
    var singleStrokedLine: (CGPoint, CGPoint)? {
        guard paint == .stroke, segments.count == 1, case let .line(start, end) = segments[0] else {
            return nil
        }
        return (start, end)
    }
}

extension VectorPath.Segment {
    var isLine: Bool {
        if case .line = self { true } else { false }
    }

    var isCurve: Bool {
        if case .curve = self { true } else { false }
    }
}
