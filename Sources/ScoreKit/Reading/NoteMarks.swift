extension StaffNotes {
    /// A mark centred over a note or rest within this many line spacings belongs to it.
    private static let markAlignmentInSpacings = 0.75
    /// An articulation stands at most this many line spacings above or below its note...
    private static let articulationReachInSpacings = 4.0
    /// ...a diamond, which may stand clear of the stems of cue notes beside its note, this many...
    private static let diamondReachInSpacings = 6.0
    /// ...a fermata, which keeps above or below the staff, this many...
    private static let fermataReachInSpacings = 9.0
    /// ...and a breath mark at most this many to the right of it.
    private static let breathMarkReachInSpacings = 4.0

    /// Gives each mark to the note or rest it belongs to: articulations, diamonds and fermatas to the event
    /// they are centred over, the nearest one vertically; a breath mark to the nearest event on its
    /// left. A dot centred over a notehead is a staccato dot.
    ///
    /// - Parameter staccatoCandidates: Indices into the main glyphs of dots that are neither
    ///   augmentation dots nor repeat dots.
    mutating func attachMarks(staccatoCandidates: Set<Int>) {
        for (glyphIndex, glyph) in main.enumerated() {
            let mark: NoteMark
            switch glyph.symbol {
            case .mark(let printed):
                mark = printed
            case .dot where staccatoCandidates.contains(glyphIndex):
                mark = .staccato
            default:
                continue
            }
            if let target = owner(of: glyph, mark: mark) {
                events[target].marks.append(AttachedMark(mark: mark, glyphIndex: glyphIndex))
            }
        }
    }

    private func owner(of glyph: PlacedGlyph, mark: NoteMark) -> Int? {
        let spacing = staff.spacing
        if mark == .breathMark {
            let before = events.indices.filter { index in
                let gap = glyph.x - (events[index].x + events[index].width)
                return 0 <= gap && gap < Self.breathMarkReachInSpacings * spacing
            }
            return before.min { closeness(events[$0], to: glyph) < closeness(events[$1], to: glyph) }
        }
        let reach = switch mark {
        case .fermata: Self.fermataReachInSpacings * spacing
        case .diamond: Self.diamondReachInSpacings * spacing
        default: Self.articulationReachInSpacings * spacing
        }
        let centre = glyph.x + glyph.width / 2
        let candidates = events.indices.filter { index in
            let event = events[index]
            return (mark == .fermata || !event.isRest)
                && abs(event.x + event.width / 2 - centre) < Self.markAlignmentInSpacings * spacing
                && abs(event.y - glyph.y) < reach
                // A staccato dot keeps clear of the notehead; one on the head's own line or space is
                // an augmentation dot whose note was not found.
                && (mark != .staccato || abs(event.y - glyph.y) > 0.75 * spacing)
        }
        return candidates.min { abs(events[$0].y - glyph.y) < abs(events[$1].y - glyph.y) }
    }

    /// How far a breath mark is from an event: the gap first, then the height.
    private func closeness(_ event: StaffEvent, to glyph: PlacedGlyph) -> (Double, Double) {
        (glyph.x - event.x - event.width, abs(event.y - glyph.y))
    }
}
