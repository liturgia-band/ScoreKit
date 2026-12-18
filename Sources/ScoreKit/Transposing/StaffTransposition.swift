import CoreGraphics

/// The edits that transpose one staff in place.
///
/// Only what moves or changes is erased: noteheads, stems, flags, beams, ties and augmentation dots
/// move up or down together by the same distance, drawn again from their own outlines; stems that
/// change direction (`StemLayout`) take their beams, flags and ties along. Note accidentals, ledger
/// lines, the key signature and chord symbols are drawn anew, in the document's own design where it
/// has one (`NotationGlyphs`). When the system makes room for a wider key signature, all of these
/// also move right as `map` says. Rests under a beam move with it, or step clear of a beam turned
/// to their side; rests set off the middle line for a voice move with the notes, by whole spaces;
/// a rest a new accidental would run into moves left. Everything else on the staff, such as the
/// clef, time signature, barlines and repeat signs, stays as the original painted it, or is moved
/// by its own outline by the `Transposer` when it lies in the respaced measure.
struct StaffTransposition {
    /// A note of the staff with the pitch the reader spelled for it.
    struct PlacedNote {
        var event: StaffEvent
        var pitch: Pitch
    }

    let staff: Staff
    let transposition: Transposition
    /// The key signature printed on the transposed staff.
    let newKey: KeySignature
    /// The notes of each measure of the staff, in reading order.
    let measures: [[PlacedNote]]
    /// All notes of the staff, in reading order.
    let notes: [PlacedNote]
    /// The stems that carry notes of this staff, in the order of their notes.
    let noteStems: [Stem]
    /// The measures of the staff that hold two voices, between their barlines.
    let multiVoiceSpans: [ClosedRange<Double>]
    /// The page the staff is on.
    let page: PageContent
    /// Draws new music symbols.
    let symbols: NotationGlyphs
    var musicFont: MusicFont { symbols.bravura }
    /// Where stems, beams and flags go, and which stems change direction.
    let stemLayout: StemLayout

    /// How far noteheads move down, in points; negative is up.
    let offset: Double
    /// How the start of the system the staff belongs to is respaced.
    let map: HorizontalMap
    /// The distance between key signature accidentals as a share of the usual one: below 1 when the
    /// new key signature had to be squeezed into the room the respacing could make.
    let keySpacing: Double
    /// The font size at which SMuFL glyphs fit the staff.
    let glyphSize: Double
    /// The size of new symbols at full staff size.
    var symbolSize: SymbolSize {
        SymbolSize(document: staff.source.musicFontSize, bravura: glyphSize)
    }

    var lines: StaffLines { staff.lines }
    var spacing: Double { staff.lines.spacing }
    /// The music glyphs of the staff, as the reader kept them.
    var glyphs: [SourceGlyph] { staff.source.glyphs }

    init(
        staffAt index: Int,
        of score: Score,
        page: PageContent,
        transposition: Transposition,
        symbols: NotationGlyphs,
        map: HorizontalMap = .identity,
        keySpacing: Double = 1,
        keepingStems: Set<Int> = []
    ) {
        let staff = score.staves[index]
        self.staff = staff
        self.transposition = transposition
        newKey = KeySignature(clamping: staff.fifths).transposed(by: transposition)
        measures = score.measures.filter { $0.staffIndex == index }.map { measure in
            measure.events.compactMap { event in
                event.note.map { PlacedNote(event: staff.events[event.staffEventIndex], pitch: $0.pitch) }
            }
        }
        notes = measures.flatMap { $0 }
        noteStems = notes.compactMap(\.event.stem)
        let multiVoiceSpans = Self.multiVoiceSpans(staffAt: index, of: score)
        self.multiVoiceSpans = multiVoiceSpans
        self.page = page
        self.symbols = symbols
        let offset = Double(transposition.staffShift) * staff.lines.spacing / 2
        self.offset = offset
        glyphSize = Double(MusicFont.staffSpacesPerEm) * staff.lines.spacing
        self.map = map
        self.keySpacing = keySpacing
        stemLayout = StemLayout(
            staff: staff,
            notes: notes.map(\.event),
            staffShift: transposition.staffShift,
            offset: offset,
            keeping: keepingStems
        ) { left, right in
            !multiVoiceSpans.contains { $0.lowerBound < right && left < $0.upperBound }
        }
    }

    /// Adds the edits for the notes of the staff to the page's edit: everything but the key
    /// signature (`redrawKeySignature(in:)`) and the new chord symbols, whose row may still have to
    /// move (`chordPlacements()`). The old chord symbols are erased here.
    func apply(to edit: inout PageEdit) {
        moveStems(in: &edit)
        eraseLedgerLines(in: &edit)
        moveBeamsAndTies(in: &edit)
        moveFlags(in: &edit)
        let accidentals = moveNotes(in: &edit)
        moveRests(in: &edit, clearOf: accidentals)
        moveMarks(in: &edit)
        eraseChordSymbols(in: &edit)
    }

    /// How far a note and everything attached to it (stem, accidental, dot, ledger lines, flag)
    /// move right: as the map moves its stem, or its middle when it has none.
    func horizontalShift(of event: StaffEvent) -> Double {
        map.displacement(at: event.stem?.x ?? event.x + event.width / 2)
    }

    /// How far a notehead moves right: with its note, and to the other side of a flipped stem
    /// where a second needs it there.
    func headShift(of event: StaffEvent) -> Double {
        horizontalShift(of: event) + (stemLayout.headShifts[event.glyphIndex] ?? 0)
    }

    /// The stem, by index in `StaffSource.stems`, whose turned group an element of the page belongs
    /// to: a stem or beam of the group, a flag on one of its stems, or a notehead on one of them.
    func turnedGroup(of element: PageEdit.Erased) -> Int? {
        switch element {
        case .path(let index):
            if let group = stemLayout.flippedBeamGroups[index] {
                return group
            }
            guard let (start, end) = page.paths[index].singleStrokedLine else {
                return nil
            }
            let top = min(start.y, end.y)
            return staff.source.stems.indices.first { line in
                abs(staff.source.stems[line].x - start.x) < 0.05 && abs(staff.source.stems[line].top - top) < 0.05
            }.flatMap { stemLayout.flippedStemGroups[$0] }
        case .glyph(let index):
            if let note = notes.first(where: { glyphs[$0.event.glyphIndex].pageGlyphIndex == index }), let stem = note.event.stem {
                return stemLayout.flippedStemGroups[stem.lineIndex]
            }
            let glyph = page.glyphs[index]
            guard case .flag = MusicFontTable.standard.layout(forFont: glyph.fontName)?.entries[glyph.text]?.symbol else {
                return nil
            }
            return noteStems.first { abs($0.x - glyph.origin.x) < 1.6 && abs($0.tip - glyph.origin.y) < 3 * spacing }
                .flatMap { stemLayout.flippedStemGroups[$0.lineIndex] }
        }
    }

    /// The stem of a note as it is drawn after transposing.
    func plannedStem(of event: StaffEvent) -> StemLayout.PlannedStem? {
        event.stem.flatMap { stemLayout.stems[$0.lineIndex] }
    }

    /// Erases a music glyph of the staff by its outline, or by a box that fits its kind when the
    /// PDF gives no outline.
    func erase(_ glyph: SourceGlyph, in edit: inout PageEdit) {
        edit.erase(glyphAt: glyph.pageGlyphIndex, of: page.glyphs, fallback: fallbackBox(of: glyph))
    }

    private func fallbackBox(of glyph: SourceGlyph) -> CGRect {
        let (left, right, y, space) = (glyph.x, glyph.right, glyph.y, spacing)
        switch glyph.symbol {
        case .accidental:
            return CGRect(left: left - 0.4, top: y - 2.0 * space, right: right + 0.4, bottom: y + 1.5 * space)
        case .flag(_, let stemUp):
            // A flag hangs from the tip of the stem, below it for a stem up and above it for a stem down.
            let (above, below) = stemUp == false ? (3.6, 1.4) : (1.4, 3.6)
            return CGRect(left: left - 0.4, top: y - above * space, right: right + 1.5, bottom: y + below * space)
        case .dot:
            return CGRect(left: left - 0.3, top: y - 0.45 * space, right: right + 0.3, bottom: y + 0.45 * space)
        default:
            return CGRect(left: left - 0.4, top: y - 0.75 * space, right: right + 0.4, bottom: y + 0.75 * space)
        }
    }
}

extension SourceGlyph {
    var x: Double { Double(glyph.origin.x) }
    var y: Double { Double(glyph.origin.y) }
    var width: Double { Double(glyph.advance) }
    var right: Double { x + width }
    var size: Double { Double(glyph.fontSize) }
}
