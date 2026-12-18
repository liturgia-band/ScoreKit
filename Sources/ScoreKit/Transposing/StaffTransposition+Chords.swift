import CoreGraphics

/// A transposed chord symbol, ready to be drawn once its row has its final height.
struct ChordPlacement {
    var marks: [PageEdit.Mark]
    var ink: InkColor?
    /// Where the symbol's ink lies.
    var box: CGRect
    /// The glyphs of the old symbol in `PageContent.glyphs`.
    var oldGlyphIndices: [Int]

    /// The placement moved up by `distance` points.
    func raised(by distance: Double) -> ChordPlacement {
        guard distance != 0 else {
            return self
        }
        var raised = self
        raised.marks = marks.map { $0.moved(dy: -distance) }
        raised.box = box.offsetBy(dx: 0, dy: -distance)
        return raised
    }

    /// The placement moved right by `distance` points.
    func shifted(by distance: Double) -> ChordPlacement {
        var shifted = self
        shifted.marks = marks.map { $0.moved(dx: distance, dy: 0) }
        shifted.box = box.offsetBy(dx: distance, dy: 0)
        return shifted
    }
}

/// Chord symbols: erased glyph by glyph and set anew at the same place with transposed roots.
extension StaffTransposition {
    /// A chord symbol that starts within this many font sizes after a volta number follows it.
    private static let voltaReach = 3.0

    /// Erases the chord symbols glyph by glyph.
    func eraseChordSymbols(in edit: inout PageEdit) {
        for chord in staff.chords {
            for (glyph, index) in zip(chord.glyphs, chord.pageGlyphIndices) {
                edit.erase(glyphAt: index, of: page.glyphs, fallback: Self.fallbackBox(of: glyph))
            }
            if let bar = chord.stack?.bar?.pathIndex {
                edit.erase(pathAt: bar, of: page.paths)
            }
        }
    }

    /// The transposed chord symbols, each at the baseline and size of its old root letter and moved
    /// right as the map moves its middle, or as it moves a volta number just before it; then moved
    /// apart where a wider symbol would run into its neighbour (`separated`).
    func chordPlacements() -> [ChordPlacement] {
        let placed = staff.chords.compactMap { chord -> (ChordPlacement, CGRect)? in
            let boxes = chord.glyphs.compactMap { $0.outline?.bounds }
            guard let original = boxes.first.map({ boxes.reduce($0) { $0.union($1) } }),
                  let placement = chordPlacement(of: chord) else {
                return nil
            }
            return (placement, original)
        }
        return separated(placed)
    }

    /// A symbol keeps at least this share of its original height from the next one on its row, or
    /// what it kept in the original when that was less.
    private static let chordGap = 0.25

    /// The placements, left to right, with each pair of neighbours on a row kept as far apart as
    /// `chordGap` asks: the left one moves left as far as its own left neighbour allows, and the
    /// right one moves right by the rest. No symbol moves left of the start of the staff.
    private func separated(_ placed: [(placement: ChordPlacement, original: CGRect)]) -> [ChordPlacement] {
        var placed = placed.sorted { $0.placement.box.minX < $1.placement.box.minX }
        func gap(between left: Int, and right: Int) -> Double {
            let size = Double(placed[left].original.height)
            return min(Self.chordGap * size, Double(placed[right].original.minX - placed[left].original.maxX))
        }
        func onOneRow(_ left: Int, _ right: Int) -> Bool {
            let (a, b) = (placed[left].placement.box, placed[right].placement.box)
            return a.minY < b.maxY && b.minY < a.maxY
        }
        for right in placed.indices.dropFirst() {
            let left = right - 1
            guard onOneRow(left, right) else {
                continue
            }
            let overlap = Double(placed[left].placement.box.maxX - placed[right].placement.box.minX) + gap(between: left, and: right)
            guard overlap > 0 else {
                continue
            }
            let room = left > 0 && onOneRow(left - 1, left)
                ? Double(placed[left].placement.box.minX - placed[left - 1].placement.box.maxX) - gap(between: left - 1, and: left)
                : Double(placed[left].placement.box.minX) - lines.left
            let back = min(overlap, max(0, room))
            placed[left].placement = placed[left].placement.shifted(by: -back)
            placed[right].placement = placed[right].placement.shifted(by: overlap - back)
        }
        return placed.map(\.placement)
    }

    /// A transposed chord symbol at the baseline and size of its old root letter.
    private func chordPlacement(of chord: PlacedChord) -> ChordPlacement? {
        guard let first = chord.glyphs.first else {
            return nil
        }
        // The root letter: the largest text glyph, whose baseline and size the new symbol takes.
        let root = chord.glyphs.reduce(first) { largest, glyph in
            textSize(of: glyph) > textSize(of: largest) ? glyph : largest
        }
        let symbol = chord.symbol.transposed(by: transposition(at: chord.x))
        // A chord that follows a volta number moves at least as far as the number, so that the
        // gap between them does not narrow.
        let volta = staff.voltas.filter { volta in
            Double(first.origin.x) > volta.x && Double(first.origin.x) - volta.x < Self.voltaReach * Double(root.fontSize)
        }.max { $0.x < $1.x }
        let dx = max(map.displacement(at: chord.centerX), volta.map { map.displacement(at: $0.x) } ?? -.infinity)
        if let marks = symbols.chords.marks(setting: symbol, for: chord, dx: dx) {
            let boxes = marks.compactMap { PageEdit.inkBox(of: $0, musicFont: musicFont) }
            guard let box = boxes.first.map({ boxes.reduce($0) { $0.union($1) } }) else {
                return nil
            }
            return ChordPlacement(marks: marks, ink: root.color, box: box, oldGlyphIndices: chord.pageGlyphIndices)
        }
        let face = symbols.chords.systemFace
        let size = Double(root.fontSize)
        let layout = symbols.chords.layout(for: chord)
        let origin = CGPoint(x: Double(first.origin.x) + dx, y: Double(root.origin.y))
        let mark = PageEdit.Mark.chord(symbol, origin: origin, fontName: face, size: size, layout: layout)
        guard let box = PageEdit.ink(of: mark, musicFont: musicFont)?.boundingBoxOfPath, !box.isNull else {
            return nil
        }
        return ChordPlacement(
            marks: [mark],
            ink: root.color,
            box: box,
            oldGlyphIndices: chord.pageGlyphIndices
        )

    }

    /// A box for a chord glyph without an outline: its advance, from the height of a capital to
    /// the depth of a descender.
    private static func fallbackBox(of glyph: Glyph) -> CGRect {
        let (x, y, size) = (Double(glyph.origin.x), Double(glyph.origin.y), Double(glyph.fontSize))
        return CGRect(left: x - 0.3, top: y - 0.9 * size, right: x + Double(glyph.advance) + 0.3, bottom: y + 0.26 * size)
    }

    private func textSize(of glyph: Glyph) -> Double {
        isMusic(glyph) ? 0 : Double(glyph.fontSize)
    }

    private func isMusic(_ glyph: Glyph) -> Bool {
        MusicFontTable.standard.layout(forFont: glyph.fontName) != nil
    }
}
