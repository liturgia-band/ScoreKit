import CoreGraphics

/// The edits that transpose one staff in place.
///
/// Each key on the staff is transposed on its own (`transposition(at:)`), so that every new key
/// has the fewest sharps or flats. Only what moves or changes is erased: noteheads, stems, flags, beams, ties and augmentation dots
/// move up or down together by the same distance, drawn again from their own outlines; stems that
/// change direction (`StemLayout`) take their beams, flags and ties along. Note accidentals, ledger
/// lines, the key signatures and chord symbols are drawn anew, in the document's own design where it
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
    /// How far the score is transposed, in semitones; each key on the staff is transposed by
    /// `transposition(at:)`.
    let semitones: Int
    /// The original key whose transposition the key signature at the start of the staff cancels
    /// with naturals: the key of the previous staff of the part, when the key changes at the start
    /// of this staff without a key signature at the end of that staff announcing it.
    let cancelledKey: Int?
    /// The key signature printed at the start of the transposed staff.
    let newKey: KeySignature
    /// The clef in force on the staff, printed on it or on an earlier staff of the part.
    let clef: Clef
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

    /// How the start of the system the staff belongs to is respaced.
    let map: HorizontalMap
    /// The distance between key signature accidentals as a share of the usual one: below 1 when the
    /// new key signature had to be squeezed into the room the respacing could make.
    let keySpacing: Double
    /// The same for each key change of the staff, in the order of `Staff.keyChanges`; missing ones are 1.
    let keyChangeSpacings: [Double]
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
        semitones: Int,
        cancelledKey: Int? = nil,
        clef: Clef? = nil,
        symbols: NotationGlyphs,
        map: HorizontalMap = .identity,
        keySpacing: Double = 1,
        keyChangeSpacings: [Double] = [],
        keepingStems: Set<Int> = []
    ) {
        let staff = score.staves[index]
        self.staff = staff
        self.semitones = semitones
        self.cancelledKey = cancelledKey
        self.clef = staff.clef ?? clef ?? .treble
        newKey = KeySignature(clamping: staff.fifths).transposed(by: Transposition(semitones: semitones, from: KeySignature(clamping: staff.fifths)))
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
        glyphSize = Double(MusicFont.staffSpacesPerEm) * staff.lines.spacing
        self.map = map
        self.keySpacing = keySpacing
        self.keyChangeSpacings = keyChangeSpacings
        stemLayout = StemLayout(
            staff: staff,
            notes: notes.map(\.event),
            staffShift: { Transposition(semitones: semitones, from: KeySignature(clamping: staff.fifths(at: $0))).staffShift },
            keeping: keepingStems
        ) { left, right in
            !multiVoiceSpans.contains { $0.lowerBound < right && left < $0.upperBound }
        }
    }

    /// Adds the edits for the notes of the staff to the page's edit: everything but the key
    /// signatures (`redrawKeySignatures(in:)`) and the new chord symbols, whose row may still have to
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

    /// The transposition of the key in force at `x`, spelled so that its new key has the fewest
    /// sharps or flats.
    func transposition(at x: Double) -> Transposition {
        Transposition(semitones: semitones, from: KeySignature(clamping: staff.fifths(at: x)))
    }

    /// How far noteheads at `x` move down, in points; negative is up.
    func offset(at x: Double) -> Double {
        Double(transposition(at: x).staffShift) * spacing / 2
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

extension Staff {
    /// The key in force at `x`: that of the last key change before it, or the one at the start.
    func fifths(at x: Double) -> Int {
        keyChanges.last { $0.x < x }?.fifths ?? fifths
    }

    /// The key in force in the last measure, before a key signature after the last barline.
    var closingKey: Int {
        fifths(at: barlinePositions.last ?? lines.right)
    }

    /// Whether a key change follows the last barline, where it announces the key of the next staff.
    func announces(_ change: KeyChange) -> Bool {
        change.x >= (barlinePositions.last ?? lines.right) - 1
    }
}
