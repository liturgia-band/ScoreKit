import CoreGraphics

/// The moved notes: noteheads, flags, accidentals decided anew per measure, augmentation dots and
/// ledger lines; and the new key signatures.
extension StaffTransposition {
    /// Without an original accidental, a new one ends this many line spacings before the notehead.
    private static let accidentalGap = 0.2
    /// Ledger lines stick out this many line spacings on either side of the notehead.
    private static let ledgerLineExtension = 0.32
    /// Staff positions of the top, middle and bottom staff lines.
    private static let topLinePosition = 0
    private static let middlePosition = 4
    private static let bottomLinePosition = 8
    /// A rest keeps this many line spacings from a new accidental after it and from a beam turned
    /// to its side...
    private static let restClearance = 0.2
    /// ...for which it steps at most this many spaces.
    private static let maximumRestSteps = 3
    /// Without a printed key signature, a new one starts this many line spacings after the clef.
    private static let keySignatureGapAfterClef = 1.2
    /// Sharps of a key signature are this many line spacings apart; flats one.
    private static let sharpDistance = 1.05

    /// Moves the notes and returns where their new accidentals lie, for the rests to clear.
    func moveNotes(in edit: inout PageEdit) -> [CGRect] {
        var accidentalBoxes: [CGRect] = []
        let chords = chordNoteheads()
        moveDots(chords: chords, in: &edit)
        var ledgerLines: Set<LedgerLine> = []
        for measure in measures {
            // A measure is in one key: the one in force at its first note.
            let transposition = transposition(at: measure.first?.event.x ?? lines.left)
            var accidentals = MeasureAccidentals(
                key: KeySignature(clamping: staff.fifths(at: measure.first?.event.x ?? lines.left)).transposed(by: transposition)
            )
            for note in measure {
                guard let position = note.event.staffPosition, case .notehead(let notehead) = note.event.symbol else {
                    continue
                }
                let newPosition = position + transposition.staffShift
                let offset = Double(transposition.staffShift) * spacing / 2
                let y = note.event.y + offset
                let dx = horizontalShift(of: note.event)
                let head = glyphs[note.event.glyphIndex]
                let size = symbolSize.scaled(by: cueScale(of: head))
                // Accidentals, dots and ledger lines take the colour of the notehead.
                edit.ink = head.glyph.color
                let related = (chords[note.event.glyphIndex] ?? []).map { PageEdit.Erased.glyph(glyphs[$0].pageGlyphIndex) }
                move(head, by: PathMove(dx: headShift(of: note.event), dy: offset), related: related, in: &edit) {
                    SMuFLGlyph.notehead(notehead)
                }
                if let index = note.event.accidentalGlyphIndex {
                    erase(glyphs[index], in: &edit)
                }
                if let alter = accidentals.accidental(for: note.pitch.transposed(by: transposition)) {
                    accidentalBoxes += drawAccidental(alter, before: note.event, at: y, shiftedBy: dx, size: size, in: &edit)
                }
                drawLedgerLines(
                    for: note.event,
                    at: newPosition,
                    shiftedBy: headShift(of: note.event),
                    notes: [.glyph(head.pageGlyphIndex)] + related,
                    drawn: &ledgerLines,
                    in: &edit
                )
            }
        }
        return accidentalBoxes
    }

    /// Moves the rests that belong with notes: a rest under the beam of a group that moves keeps
    /// its distance from the beam, and a rest moved off the middle line for one of several voices
    /// moves with that voice. Rests move by whole line spacings, so that they keep their places
    /// between the lines, rounded the way that leaves at least the room they had.
    ///
    /// A rest that a new accidental after it would touch moves left, as far as the room before it
    /// allows.
    func moveRests(in edit: inout PageEdit, clearOf accidentals: [CGRect]) {
        let middle = lines.y(ofStaffPosition: Self.middlePosition)
        let clearance = Self.restClearance * spacing
        func wholeSpaces(_ distance: Double, roundingUp: Bool) -> Double {
            (roundingUp ? (distance / spacing).rounded(.down) : (distance / spacing).rounded(.up)) * spacing
        }
        for event in staff.events where event.isRest && !event.isRhythmSlash {
            let glyph = glyphs[event.glyphIndex]
            let box = inkBox(of: glyph)
            let centerX = event.x + event.width / 2
            var dy = 0.0
            if let turned = event.beams.lazy.compactMap({ stemLayout.turnedBeams[$0.pathIndex] }).first {
                // The beams went to the other side of the notes: the rest stays where it stood,
                // stepping by whole spaces away from the beams where they come too close.
                var steps = 0
                while steps < Self.maximumRestSteps, let beams = turned.extent(from: Double(box.minX), to: Double(box.maxX)),
                      box.minY + dy < beams.bottom + clearance, box.maxY + dy > beams.top - clearance {
                    dy += turned.isUp ? spacing : -spacing
                    steps += 1
                }
            } else if let span = event.beams.lazy.compactMap({ stemLayout.beamSpans[$0.pathIndex] }).first {
                dy = wholeSpaces(span.dy, roundingUp: span.geometry.centerY(at: centerX) > box.midY)
            } else if isDisplacedForVoice(event) {
                dy = wholeSpaces(offset(at: event.x), roundingUp: event.y < middle)
            }
            // A rest of one voice steps by whole spaces away from the moved heads of another that
            // come into it, to the side it stands on.
            let heads = notes.map(\.event).map { head in
                inkBox(of: glyphs[head.glyphIndex]).offsetBy(dx: headShift(of: head) - map.displacement(at: centerX), dy: offset(at: head.x))
            }
            var steps = 0
            while steps < Self.maximumRestSteps,
                  let head = heads.first(where: { $0.intersects(box.offsetBy(dx: 0, dy: dy).insetBy(dx: 0, dy: -clearance)) }) {
                dy += box.midY + dy < head.midY ? -spacing : spacing
                steps += 1
            }
            var dx = map.displacement(at: centerX)
            let moved = box.offsetBy(dx: dx, dy: dy)
            let blocking = accidentals.filter { $0.minX > moved.midX && $0.intersects(moved.insetBy(dx: -clearance, dy: 0)) }
            if let accidental = blocking.min(by: { $0.minX < $1.minX }) {
                // The room before the rest: up to the previous event or the barline.
                let before = staff.events.filter { $0.x < event.x && $0.glyphIndex != event.glyphIndex }
                    .map { $0.x + $0.width + map.displacement(at: $0.x) }
                let barlines = staff.barlinePositions.filter { $0 < event.x }.map { $0 + map.displacement(at: $0) }
                let limit = (before + barlines).max() ?? moved.minX
                let needed = moved.maxX + clearance - accidental.minX
                dx -= max(0, min(needed, moved.minX - limit - clearance))
            }
            guard dy != 0 || dx != map.displacement(at: centerX) else {
                continue
            }
            edit.move(glyphAt: glyph.pageGlyphIndex, of: page.glyphs, by: PathMove(dx: dx, dy: dy))
        }
    }

    /// Moves a music glyph of the staff by its own outline, or, when the PDF gives none, erases it
    /// and draws `symbol` where it goes.
    ///
    /// - Parameter related: Original elements the glyph may touch, as `PageEdit` takes them.
    private func move(
        _ glyph: SourceGlyph,
        by move: PathMove,
        related: [PageEdit.Erased] = [],
        in edit: inout PageEdit,
        symbol: () -> SMuFLGlyph
    ) {
        if glyph.glyph.outline != nil {
            edit.move(glyphAt: glyph.pageGlyphIndex, of: page.glyphs, by: move, related: related)
            return
        }
        erase(glyph, in: &edit)
        let origin = move.apply(to: glyph.glyph.origin)
        let symbol = symbol()
        let size = symbolSize.scaled(by: cueScale(of: glyph))
        edit.draw(symbols.mark(symbol, at: origin, size: size, ink: edit.ink), replacing: [.glyph(glyph.pageGlyphIndex)] + related)
    }

    /// Draws a music glyph of the staff once more where `move` takes it, by its own outline or as
    /// `symbol` when the PDF gives none, leaving the original as it is.
    private func copy(_ glyph: SourceGlyph, by move: PathMove, in edit: inout PageEdit, symbol: () -> SMuFLGlyph) {
        if glyph.glyph.outline != nil {
            edit.copy(glyphAt: glyph.pageGlyphIndex, of: page.glyphs, by: move)
            return
        }
        let size = symbolSize.scaled(by: cueScale(of: glyph))
        edit.draw(symbols.mark(symbol(), at: move.apply(to: glyph.glyph.origin), size: size, ink: edit.ink), replacing: [.glyph(glyph.pageGlyphIndex)])
    }

    /// For the notehead of every note in a chord, the noteheads of the other notes, as indices into
    /// `glyphs`. Notes share a chord when they share a stem; stemless notes when their heads stand
    /// within a head's width of each other.
    private func chordNoteheads() -> [Int: [Int]] {
        let heads = notes.map(\.event).filter { $0.staffPosition != nil }
        var chords: [Int: [Int]] = [:]
        for head in heads {
            let others = heads.filter { other in
                guard other.glyphIndex != head.glyphIndex else {
                    return false
                }
                if let stem = head.stem, let otherStem = other.stem {
                    return stem.lineIndex == otherStem.lineIndex
                }
                return head.stem == nil && other.stem == nil && abs(other.x - head.x) <= 1.5 * head.width
                    && abs(other.y - head.y) <= 4 * spacing
            }
            if !others.isEmpty {
                chords[head.glyphIndex] = others.map(\.glyphIndex)
            }
        }
        return chords
    }

    /// Moves the augmentation dots of the dotted notes, chord by chord. A dot sits in a space: beside
    /// a notehead in a space, in that space; beside one on a line, in the space above, unless a dot of
    /// another chord in the same column takes it, then in the space below. Where the original lets the
    /// two heads of a second share a dot, the new dots are shared the same way; otherwise every note
    /// keeps a dot of its own. The original dots go to the new places from the top down; a place left
    /// over gets a copy of a dot, and a dot left over is erased.
    private func moveDots(chords: [Int: [Int]], in edit: inout PageEdit) {
        let dotted = notes.map(\.event).filter { $0.dots > 0 && $0.staffPosition != nil }
        let byGlyph = Dictionary(dotted.map { ($0.glyphIndex, $0) }) { first, _ in first }
        func position(ofDot index: Int) -> Int {
            Int(((inkBox(of: glyphs[index]).midY - lines.top) / (spacing / 2)).rounded())
        }
        // Each chord with its dots, top to bottom, and the column they stand in.
        var groups: [(chord: [StaffEvent], dots: [Int], column: Double)] = []
        var seen: Set<Int> = []
        for head in dotted where !seen.contains(head.glyphIndex) {
            let chord = ([head.glyphIndex] + (chords[head.glyphIndex] ?? [])).compactMap { byGlyph[$0] }
            seen.formUnion(chord.map(\.glyphIndex))
            let dots = chord.compactMap(\.dotGlyphIndex).sorted { position(ofDot: $0) < position(ofDot: $1) }
            if let first = dots.first {
                groups.append((chord, dots, glyphs[first].x))
            }
        }
        func newPositions(of chord: [StaffEvent]) -> [Int] {
            chord.compactMap { event in event.staffPosition.map { $0 + transposition(at: event.x).staffShift } }
        }
        // The dots of notes in spaces stay in their spaces; those of notes on lines keep clear of them,
        // in other chords of the column too, as in two voices.
        let spaceDots = groups.indices.map { index in
            Set(newPositions(of: groups[index].chord).filter { !$0.isMultiple(of: 2) })
        }
        var placed: [(x: Double, position: Int)] = []
        for (index, group) in groups.enumerated() {
            let (chord, dots, column) = group
            let others = groups.indices.filter { $0 != index && abs(groups[$0].column - column) < spacing }
            let taken = Set(placed.filter { abs($0.x - column) < spacing }.map(\.position))
                .union(others.flatMap { spaceDots[$0] })
            var positions = Array(spaceDots[index])
            for position in newPositions(of: chord).filter({ $0.isMultiple(of: 2) }).sorted() {
                let blocked = dots.count < chord.count ? taken : taken.union(positions)
                positions.append(blocked.contains(position - 1) ? position + 1 : position - 1)
            }
            // A dot another chord of the column already has is shared.
            let shared = Set(placed.filter { abs($0.x - column) < spacing }.map(\.position))
            positions = Set(positions).subtracting(shared).sorted()
            placed += positions.map { (column, $0) }
            edit.ink = glyphs[dots[0]].glyph.color
            let dx = horizontalShift(of: chord[0])
            for (index, newPosition) in positions.enumerated() {
                let dot = dots[min(index, dots.count - 1)]
                let dy = lines.y(ofStaffPosition: newPosition) - lines.y(ofStaffPosition: position(ofDot: dot))
                if index < dots.count {
                    move(glyphs[dot], by: PathMove(dx: dx, dy: dy), in: &edit) { .augmentationDot }
                } else {
                    copy(glyphs[dot], by: PathMove(dx: dx, dy: dy), in: &edit) { .augmentationDot }
                }
            }
            for dot in dots.dropFirst(positions.count) {
                erase(glyphs[dot], in: &edit)
            }
        }
    }

    /// The size of a glyph relative to the ordinary noteheads of the staff: below 1 for cue notes.
    private func cueScale(of glyph: SourceGlyph) -> Double {
        let noteheadSize = staff.source.noteheadFontSize
        guard case .notehead = glyph.symbol, noteheadSize > 0 else {
            return 1
        }
        return min(1, glyph.size / noteheadSize)
    }

    /// Moves the flags that hang from the stems of this staff's notes with their stems. A flag on
    /// a stem that changes direction is replaced by the flag for the other direction, hanging from
    /// the new tip; a flag that hangs from no such stem stays where it is.
    ///
    /// Flags are looked for among all glyphs of the page: the flag of a stem that reaches far out
    /// of the staff can be closer to the next staff and count among that staff's glyphs.
    func moveFlags(in edit: inout PageEdit) {
        let noteheadSize = staff.source.noteheadFontSize
        for (index, pageGlyph) in page.glyphs.enumerated() {
            let symbol = MusicFontTable.standard.layout(forFont: pageGlyph.fontName)?.entries[pageGlyph.text]?.symbol
            let glyph = SourceGlyph(glyph: pageGlyph, symbol: symbol, pageGlyphIndex: index)
            guard case .flag(let count, let stemUp) = symbol, let stem = stem(carrying: glyph),
                  let planned = stemLayout.stems[stem.lineIndex],
                  !edit.erased.contains(.glyph(index))
            else {
                continue
            }
            edit.ink = glyph.glyph.color
            let dx = map.displacement(at: stem.x)
            // Cue-sized flags stay smaller; nothing is drawn larger than the staff.
            let size = SymbolSize(document: glyph.size, bravura: glyphSize * min(1, glyph.size / noteheadSize))
            if !planned.isFlipped {
                // The flag hangs from the tip, which may have moved further than the notes.
                let line = staff.source.stems.indices.contains(stem.lineIndex) ? staff.source.stems[stem.lineIndex] : nil
                let originalTip = line.map { stem.isUp ? $0.top : $0.bottom } ?? planned.tip - offset(at: stem.x)
                move(glyph, by: PathMove(dx: dx, dy: planned.tip - originalTip), in: &edit) {
                    SMuFLGlyph.flag(count: count, stemUp: stemUp ?? stem.isUp) ?? .flag8thUp
                }
                continue
            }
            guard let flag = SMuFLGlyph.flag(count: count, stemUp: planned.isUp) else {
                continue
            }
            erase(glyph, in: &edit)
            let lineWidth = staff.source.stems.indices.contains(stem.lineIndex) ? staff.source.stems[stem.lineIndex].lineWidth : 0
            edit.draw(symbols.flagMark(flag, stemX: planned.x + dx, tip: planned.tip, stemWidth: lineWidth, size: size, ink: edit.ink), replacing: [.glyph(index)])
        }
    }

    /// Where the accidentals of a new key signature go.
    struct KeySignaturePlacement {
        /// The accidentals, naturals that cancel the old key first, in writing order.
        var accidentals: [SMuFLGlyph]
        /// Parallel to `accidentals`.
        var origins: [CGPoint]
        /// Where the old key signature, or the clef of a staff that printed none, ended.
        var oldEnd: Double
        /// Where the new one ends: the right edge of its last accidental, or where it starts when it
        /// has none.
        var end: Double
        /// The line spacing of the staff.
        var lineSpacing: Double
        /// Indices into `StaffSource.glyphs` of the old key signature's accidentals.
        var oldGlyphIndices: [Int]
    }

    /// The staff positions of the naturals with which a new key signature cancels an old one: those
    /// of the old key's accidentals that the new key drops, when the new key has accidentals of the
    /// same kind or none at all. Between sharps and flats the new signature says enough by itself.
    static func cancellingPositions(from old: KeySignature, to new: KeySignature, clef: Clef) -> [Int] {
        guard new.fifths == 0 || new.fifths.signum() == old.fifths.signum() else {
            return []
        }
        return Array(old.accidentalPositions(for: clef).dropFirst(abs(new.fifths)))
    }

    /// The new key that an original key of this staff is transposed to.
    func transposedKey(_ fifths: Int) -> KeySignature {
        let key = KeySignature(clamping: fifths)
        return key.transposed(by: Transposition(semitones: semitones, from: key))
    }

    /// The transposed key signature at the start of the staff, where the old one started or, on a
    /// staff that printed none, just after the clef; `nil` when the key stays the same or the start
    /// of the staff is unknown.
    ///
    /// - Parameter spacing: The distance between accidentals as a share of the usual one.
    func keySignaturePlacement(spacing scale: Double = 1) -> KeySignaturePlacement? {
        let source = staff.source
        guard newKey != KeySignature(clamping: staff.fifths) else {
            return nil
        }
        let start: Double
        let oldEnd: Double
        if let first = source.keySignatureGlyphIndices.first {
            start = glyphs[first].x
            oldEnd = source.keySignatureGlyphIndices.map { inkBox(of: glyphs[$0]).maxX }.max() ?? start
        } else if let clef = source.clefGlyphIndex {
            start = glyphs[clef].right + Self.keySignatureGapAfterClef * spacing
            oldEnd = inkBox(of: glyphs[clef]).maxX
        } else {
            // Without clef or key signature the start of the staff is unknown, so no key is drawn.
            return nil
        }
        return placement(
            of: newKey,
            cancelling: cancelledKey.map(transposedKey),
            at: start,
            oldEnd: oldEnd,
            replacing: source.keySignatureGlyphIndices,
            spacing: scale
        )
    }

    /// The transposed key changes, in the order of `Staff.keyChanges`, each where the old one
    /// started: a change inside the staff stays where it was, while one after the last barline moves
    /// with that barline.
    func keyChangePlacements() -> [KeySignaturePlacement] {
        staff.keyChanges.enumerated().compactMap { index, change in
            guard let first = change.glyphIndices.first else {
                return nil
            }
            let x = glyphs[first].x
            let start = x + (staff.announces(change) ? map.displacement(at: x) : 0)
            return placement(
                of: transposedKey(change.fifths),
                cancelling: transposedKey(staff.fifths(at: change.x)),
                at: start,
                oldEnd: change.glyphIndices.map { inkBox(of: glyphs[$0]).maxX }.max() ?? x,
                replacing: change.glyphIndices,
                spacing: keyChangeSpacings.indices.contains(index) ? keyChangeSpacings[index] : 1
            )
        }
    }

    /// A key signature from `start`: naturals that cancel `old` (`cancellingPositions`), then the
    /// sharps or flats of `key`.
    private func placement(
        of key: KeySignature,
        cancelling old: KeySignature?,
        at start: Double,
        oldEnd: Double,
        replacing oldGlyphs: [Int],
        spacing scale: Double
    ) -> KeySignaturePlacement {
        let naturals = old.map { Self.cancellingPositions(from: $0, to: key, clef: clef) } ?? []
        let accidental: SMuFLGlyph = key.fifths > 0 ? .accidentalSharp : .accidentalFlat
        let written = naturals.map { (SMuFLGlyph.accidentalNatural, $0) } + key.accidentalPositions(for: clef).map { (accidental, $0) }
        var origins: [CGPoint] = []
        var x = start
        for (symbol, position) in written {
            origins.append(CGPoint(x: x, y: lines.y(ofStaffPosition: position)))
            x += (symbol == .accidentalFlat ? 1 : Self.sharpDistance) * spacing * scale
        }
        let end = zip(written, origins).map { symbols.inkBox(of: $0.0, at: $1, size: symbolSize).maxX }.last ?? start
        return KeySignaturePlacement(
            accidentals: written.map(\.0),
            origins: origins,
            oldEnd: oldEnd,
            end: end,
            lineSpacing: spacing,
            oldGlyphIndices: oldGlyphs
        )
    }

    /// Erases the old key signatures, at the start of the staff and where the key changes, and draws
    /// the new ones. Nothing changes at the start when the key stays the same.
    func redrawKeySignatures(in edit: inout PageEdit) {
        let opening = keySignaturePlacement(spacing: keySpacing)
        for placement in [opening].compactMap(\.self) + keyChangePlacements() {
            for index in placement.oldGlyphIndices {
                erase(glyphs[index], in: &edit)
            }
            edit.ink = (placement.oldGlyphIndices.first ?? staff.source.clefGlyphIndex).map { glyphs[$0].glyph.color }
                ?? glyphs.first?.glyph.color
            for (accidental, origin) in zip(placement.accidentals, placement.origins) {
                edit.draw(symbols.mark(accidental, at: origin, size: symbolSize, ink: edit.ink))
            }
        }
    }

    /// The ink box of a music glyph: its outline's bounds, or its advance from a line spacing above
    /// the baseline to one below.
    func inkBox(of glyph: SourceGlyph) -> CGRect {
        glyph.glyph.outline?.bounds
            ?? CGRect(left: glyph.x, top: glyph.y - spacing, right: glyph.right, bottom: glyph.y + spacing)
    }

    /// The first stem of a note of this staff whose tip the flag glyph hangs from.
    private func stem(carrying flag: SourceGlyph) -> Stem? {
        noteStems.first { abs($0.x - flag.x) < 1.6 && abs($0.tip - flag.y) < 3 * spacing }
    }

    /// The accidental ends where the original one ended, or just before the notehead when the
    /// original note had none, moved right by `dx` with the note.
    /// - Returns: The ink boxes of the accidentals drawn.
    private func drawAccidental(
        _ alter: Int,
        before event: StaffEvent,
        at y: Double,
        shiftedBy dx: Double,
        size: SymbolSize,
        in edit: inout PageEdit
    ) -> [CGRect] {
        let accidentals = SMuFLGlyph.accidentals(alter: alter)
        let widths = accidentals.map { symbols.advance(of: $0, size: size) }
        let end = (event.accidentalGlyphIndex.map { glyphs[$0].right } ?? event.x - Self.accidentalGap * spacing) + dx
        var x = end - widths.reduce(0, +)
        var boxes: [CGRect] = []
        for (accidental, width) in zip(accidentals, widths) {
            let origin = CGPoint(x: x, y: y)
            edit.draw(
                symbols.mark(accidental, at: origin, size: size, ink: edit.ink),
                replacing: event.accidentalGlyphIndex.map { [.glyph(glyphs[$0].pageGlyphIndex)] } ?? []
            )
            boxes.append(symbols.inkBox(of: accidental, at: origin, size: size))
            x += width
        }
        return boxes
    }

    /// A ledger line drawn, so that the notes of a chord draw each line once.
    private struct LedgerLine: Hashable {
        var position: Int
        var left: Int
        var right: Int
    }

    /// Ledger lines from the staff out to a notehead at `position`, moved right by `dx` with the note;
    /// `notes` are the noteheads of its chord.
    private func drawLedgerLines(
        for event: StaffEvent,
        at position: Int,
        shiftedBy dx: Double,
        notes: [PageEdit.Erased],
        drawn: inout Set<LedgerLine>,
        in edit: inout PageEdit
    ) {
        let left = event.x + dx - Self.ledgerLineExtension * spacing
        let right = event.x + dx + event.width + Self.ledgerLineExtension * spacing
        let above = stride(from: Self.topLinePosition - 2, through: position, by: -2)
        let below = stride(from: Self.bottomLinePosition + 2, through: position, by: 2)
        for linePosition in Array(above) + Array(below) {
            // Lines are told apart to a hundredth of a point.
            let line = LedgerLine(position: linePosition, left: Int((left * 100).rounded()), right: Int((right * 100).rounded()))
            guard drawn.insert(line).inserted else {
                continue
            }
            let y = lines.y(ofStaffPosition: linePosition)
            edit.drawLedgerLine(from: CGPoint(x: left, y: y), to: CGPoint(x: right, y: y), width: lines.lineWidth, notes: notes)
        }
    }
}
