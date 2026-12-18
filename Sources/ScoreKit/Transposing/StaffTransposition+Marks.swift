import CoreGraphics

/// Articulations, diamonds, fermatas and breath marks that the reader attached to a note.
extension StaffTransposition {
    /// Moves the marks of every note with it.
    ///
    /// Articulations and diamonds stand on the notehead side of the note. They keep their distance from the outer
    /// notehead on their side; when the stem turns round, they go to the other side of the chord at
    /// that distance, and one that stood in a space of the staff keeps out of the lines there.
    /// A fermata keeps its height over the staff unless the note comes too close, and a breath
    /// mark keeps its height; both move right with the note.
    func moveMarks(in edit: inout PageEdit) {
        for note in notes {
            let event = note.event
            guard !event.marks.isEmpty else {
                continue
            }
            let heads = chordHeadYs(of: event)
            guard let originalTop = heads.map(\.original).min(), let originalBottom = heads.map(\.original).max(),
                  let newTop = heads.map(\.new).min(), let newBottom = heads.map(\.new).max()
            else {
                continue
            }
            let planned = plannedStem(of: event)
            let dx = headShift(of: event)
            for attached in event.marks where glyphs.indices.contains(attached.glyphIndex) {
                let glyph = glyphs[attached.glyphIndex]
                let box = inkBox(of: glyph)
                let middle = Double(box.midY)
                var dy: Double
                switch attached.mark {
                case .breathMark:
                    dy = 0
                case .fermata:
                    // Clear of the moved note: its heads and the tip of its stem.
                    let reach = (planned.map { [$0.top, $0.bottom] } ?? []) + [newTop - spacing / 2, newBottom + spacing / 2]
                    let clearance = Self.markClearance * spacing
                    if middle < originalTop, let highest = reach.min() {
                        dy = min(0, highest - clearance - Double(box.maxY))
                    } else if let lowest = reach.max() {
                        dy = max(0, lowest + clearance - Double(box.minY))
                    } else {
                        dy = 0
                    }
                case .staccato, .tenuto, .accent, .marcato, .diamond:
                    let below = middle > originalBottom
                    let gap = below ? middle - originalBottom : originalTop - middle
                    let turns = planned?.isFlipped ?? false
                    let nowBelow = turns ? !below : below
                    var target = nowBelow ? newBottom + gap : newTop - gap
                    // A mark that sat in a space keeps to the spaces inside the staff.
                    if attached.mark == .staccato || attached.mark == .tenuto,
                       isInSpace(middle), target > lines.top, target < lines.bottom, !isInSpace(target) {
                        target += nowBelow ? spacing / 2 : -spacing / 2
                    }
                    dy = target - middle
                }
                guard dx != 0 || dy != 0 else {
                    continue
                }
                edit.move(glyphAt: glyph.pageGlyphIndex, of: page.glyphs, by: PathMove(dx: dx, dy: dy))
            }
        }
    }

    /// A mark keeps this many line spacings from the note it was pushed away from.
    private static let markClearance = 0.5

    /// The noteheads of the chord a note belongs to, before and after transposing.
    private func chordHeadYs(of event: StaffEvent) -> [(original: Double, new: Double)] {
        let chord = notes.map(\.event).filter { other in
            other.staffPosition != nil && (other.glyphIndex == event.glyphIndex
                || (event.stem != nil && other.stem?.lineIndex == event.stem?.lineIndex))
        }
        return chord.map { ($0.y, $0.y + offset(at: $0.x)) }
    }

    /// Whether y lies in a space of the staff rather than on a line.
    private func isInSpace(_ y: Double) -> Bool {
        let steps = (y - lines.top) / (spacing / 2)
        return Int(steps.rounded()) % 2 != 0
    }
}
