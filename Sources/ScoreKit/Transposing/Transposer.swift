import CoreGraphics
import Foundation

/// Transposes a score in place: each page of the original PDF is kept, and only what changes is
/// erased and drawn anew. Every key of the score is transposed by the same number of semitones,
/// each spelled as `keys` says. Where the new notation needs more room, the start of a system is
/// respaced, chord rows rise and lyrics move down; what moves is erased and drawn again from its
/// own outline. Where that is not enough, staves move apart into the free space of the page.
struct Transposer {
    let score: Score
    /// The pages the score was read from; the transposer finds beams, ties, ledger lines and the
    /// outlines of glyphs among them.
    let pages: [PageContent]
    /// How far the score is transposed, and how each key is spelled.
    let keys: KeyTransposition
    /// The document's own designs of the symbols the transposer draws.
    let documentGlyphs: DocumentGlyphs
    /// How the document's chord symbols are set anew.
    let documentChords: DocumentChords

    init(score: Score, pages: [PageContent], keys: KeyTransposition) {
        self.score = score
        self.pages = pages
        self.keys = keys
        documentGlyphs = DocumentGlyphs(pages: pages, staves: score.staves)
        documentChords = DocumentChords(
            pages: pages,
            chords: score.staves.flatMap(\.chords),
            transposed: score.staves.flatMap { staff in
                staff.chords.map { $0.symbol.transposed(by: keys.transposition(fromKey: staff.fifths(at: $0.x))) }
            }
        )
    }

    /// Every key by `semitones`, each spelled for the fewest sharps or flats.
    init(score: Score, pages: [PageContent], semitones: Int) {
        self.init(score: score, pages: pages, keys: KeyTransposition(semitones: semitones))
    }

    /// The PDF the score was read from, transposed, with the warnings of every page and where its
    /// chord symbols, staves and keys now stand.
    func render(_ pdf: Data) throws -> TranspositionResult {
        var warnings: [TranspositionWarning] = []
        var staves: [Int: TransposedStaff] = [:]
        var chords: [Int: [TransposedChord]] = [:]
        let data = try PDFOverlay.render(pdf) { pageIndex, musicFont in
            guard let layout = layout(ofPage: pageIndex, musicFont: musicFont) else {
                return nil
            }
            warnings += layout.plan.warnings
            for (index, staff, drawn) in placed(on: layout, pageIndex: pageIndex) {
                staves[index] = staff
                chords[index] = transposedChords(of: index, drawn: drawn, staff: staff)
            }
            return PDFOverlay.Page(bands: layout.bands) { canvas in
                layout.plan.paint(on: canvas)
            }
        }
        let transposedStaves = score.staves.indices.map { index in
            staves[index] ?? TransposedStaff(
                staffIndex: index,
                pageIndex: score.staves[index].pageIndex,
                barlinePositions: score.staves[index].barlinePositions
            )
        }
        return TranspositionResult(
            pdf: data,
            warnings: warnings,
            chords: score.staves.indices.flatMap { chords[$0] ?? transposedChords(of: $0, drawn: [], staff: transposedStaves[$0]) },
            staves: transposedStaves,
            keyRegions: score.keyRegions.map { region in
                var region = region
                region.keySignature = keys.newKey(fromKey: region.keySignature.fifths)
                if region.x > score.staves[region.staffIndex].lines.left {
                    region.x = transposedStaves[region.staffIndex].x(ofOriginal: region.x)
                }
                return region
            }
        )
    }

    /// The staves of a laid out page, by index in `Score.staves`: where each stands, and its chord
    /// symbols as they are drawn. A page that made room between its staves was planned from the
    /// page as it looks then, read anew; its staves are those of this score in the same order.
    private func placed(on layout: PageLayout, pageIndex: Int) -> [(index: Int, staff: TransposedStaff, drawn: [ChordPlacement])] {
        let originals = score.staves.indices.filter { score.staves[$0].pageIndex == pageIndex }
        let planned = layout.score.staves.indices.filter { layout.score.staves[$0].pageIndex == pageIndex }
        return zip(originals, planned).map { index, plannedIndex in
            let lines = score.staves[index].lines
            let middle = CGPoint(x: (lines.left + lines.right) / 2, y: (lines.top + lines.bottom) / 2)
            let map = layout.plan.transpositions.first { $0.index == plannedIndex }?.transposition.map ?? .identity
            let staff = TransposedStaff(
                staffIndex: index,
                pageIndex: pageIndex,
                verticalOffset: Double(layout.bands.moved(middle).y - middle.y),
                barlinePositions: score.staves[index].barlinePositions.map(map.x),
                map: map
            )
            return (index, staff, layout.plan.chords[plannedIndex] ?? [])
        }
    }

    /// The transposed chord symbols of a staff, each with the box of what was drawn for it. A
    /// symbol that could not be set anew keeps the box of the old one, moved with its staff.
    private func transposedChords(of index: Int, drawn: [ChordPlacement], staff placed: TransposedStaff) -> [TransposedChord] {
        let staff = score.staves[index]
        return staff.chords.enumerated().map { chordIndex, chord in
            let symbol = chord.symbol.transposed(by: keys.transposition(fromKey: staff.fifths(at: chord.x)))
            let box = drawn.first { $0.oldGlyphIndices.first == chord.pageGlyphIndices.first }?.box
                ?? chord.bounds.offsetBy(dx: placed.x(ofOriginal: chord.centerX) - chord.centerX, dy: placed.verticalOffset)
            return TransposedChord(
                staffIndex: index,
                staffChordIndex: chordIndex,
                pageIndex: staff.pageIndex,
                symbol: symbol,
                text: symbol.description,
                bounds: box
            )
        }
    }

    /// How a page is painted over, or `nil` for a page the score has no staff on.
    ///
    /// Stems turned by the rule that would run into other ink keep their direction: the page is
    /// planned again without turning them, until no turned stem runs into anything.
    func plan(ofPage pageIndex: Int, musicFont: MusicFont) -> PagePlan? {
        var keeping: [Int: Set<Int>] = [:]
        for _ in 0..<Self.maximumReplans {
            guard let plan = plan(ofPage: pageIndex, musicFont: musicFont, keeping: keeping) else {
                return nil
            }
            var grew = false
            for overlap in plan.erasure.check.overlaps {
                for (index, staffTransposition) in plan.transpositions {
                    for group in overlap.elements.compactMap(staffTransposition.turnedGroup(of:))
                    where keeping[index, default: []].insert(group).inserted {
                        grew = true
                    }
                }
            }
            if !grew {
                return plan
            }
        }
        return plan(ofPage: pageIndex, musicFont: musicFont, keeping: keeping)
    }

    /// A page is planned at most this many times before the last plan stands.
    private static let maximumReplans = 4

    /// How a page is painted over when the stems in `keeping`, by staff, keep their direction.
    private func plan(ofPage pageIndex: Int, musicFont: MusicFont, keeping: [Int: Set<Int>]) -> PagePlan? {
        guard pages.indices.contains(pageIndex) else {
            return nil
        }
        let page = pages[pageIndex]
        let symbols = NotationGlyphs(document: documentGlyphs, chords: documentChords, bravura: musicFont)
        let staffIndices = score.staves.indices.filter { score.staves[$0].pageIndex == pageIndex }
        guard !staffIndices.isEmpty else {
            return nil
        }
        let staves = staffIndices.map { score.staves[$0] }
        // Staff lines never move; barlines move with a respaced measure.
        let staffLines = staves.reduce(into: Set<Int>()) { $0.formUnion($1.source.staffLinePathIndices) }
        let lines = staves.reduce(into: staffLines) { $0.formUnion($1.source.barlinePathIndices) }
        var warnings: [TranspositionWarning] = []
        var respacings: [SystemRespacing] = []

        // The start of each system is respaced where its new key signatures need room.
        var transpositions: [(index: Int, transposition: StaffTransposition)] = []
        for system in systems(of: staffIndices) {
            let unspaced = system.map { ($0, transposition(ofStaffAt: $0, page: page, symbols: symbols, keeping: keeping[$0] ?? [])) }
            let respacing = SystemRespacing(staves: unspaced, page: page, staffLines: staffLines)
            if !respacing.map.isIdentity {
                respacings.append(respacing)
            }
            warnings += system.filter(splitsJoinedNotes).map {
                TranspositionWarning(kind: .keyChangeSplitsJoinedNotes, pageIndex: pageIndex, staffIndex: $0)
            }
            warnings += respacing.squeezedStaves.map {
                TranspositionWarning(kind: .keySignatureDoesNotFit, pageIndex: pageIndex, staffIndex: $0)
            }
            transpositions += system.map {
                ($0, transposition(
                    ofStaffAt: $0,
                    page: page,
                    symbols: symbols,
                    map: respacing.map,
                    keySpacing: respacing.keySpacing,
                    keyChangeSpacings: respacing.keyChangeSpacings[$0] ?? [],
                    keeping: keeping[$0] ?? []
                ))
            }
        }

        var edit = PageEdit()
        var notation: [Int: [CGRect]] = [:]
        var movedNotation: [Int: [CGRect]] = [:]
        var originalNotation: [Int: [CGRect]] = [:]
        var chords: [Int: [ChordPlacement]] = [:]
        for (index, staffTransposition) in transpositions {
            let first = edit.marks.count
            staffTransposition.redrawKeySignatures(in: &edit)
            staffTransposition.apply(to: &edit)
            for drawn in edit.marks[first...] {
                let boxes = PageEdit.inkBoxes(of: drawn.mark, musicFont: musicFont)
                notation[index, default: []] += boxes
                if !Self.standsInPlace(drawn, on: page, musicFont: musicFont) {
                    movedNotation[index, default: []] += boxes
                }
                originalNotation[index, default: []] += drawn.replaces.compactMap { element in
                    switch element {
                    case .glyph(let glyph): page.glyphs[glyph].outline?.bounds
                    case .path(let path): page.paths[path].inkBounds
                    }
                }
            }
            chords[index] = staffTransposition.chordPlacements()
        }

        // Chord rows and lyrics move clear of the moved notation, where the respacing puts them.
        let horizontal = horizontalMoves(of: page, erased: edit.erased, respacings: respacings, staffLines: staffLines)
        let rows = RowMoves(
            staves: staffIndices.map { ($0, score.staves[$0]) },
            page: page,
            erased: edit.erased,
            horizontalMoves: horizontal,
            notation: notation,
            movedNotation: movedNotation,
            originalNotation: originalNotation,
            chords: chords,
            staffLines: staffLines
        )
        warnings += rows.warnings.map { TranspositionWarning(kind: $0.kind, pageIndex: pageIndex, staffIndex: $0.staffIndex) }
        var drawnChords: [Int: [ChordPlacement]] = [:]
        for index in staffIndices {
            for placement in chords[index] ?? [] {
                let raised = placement.raised(by: rows.raises[index] ?? 0)
                edit.ink = raised.ink
                for mark in raised.marks {
                    edit.draw(mark, replacing: raised.oldGlyphIndices.map(PageEdit.Erased.glyph))
                }
                drawnChords[index, default: []].append(raised)
            }
        }

        for statement in score.keyStatements where statement.pageIndex == pageIndex {
            restate(statement, on: page, chords: documentChords, musicFont: musicFont, in: &edit)
        }
        moveStaticElements(of: page, in: &edit, horizontal: horizontal, rows: rows, staffLines: staffLines)
        return PagePlan(
            erasure: ErasurePlan(
                edit: edit,
                page: page,
                lines: lines,
                musicFont: musicFont
            ),
            warnings: warnings,
            respacings: respacings,
            transpositions: transpositions,
            rows: rows,
            chords: drawnChords
        )
    }

    /// How the respacing moves what the transposition does not redraw, keyed by element: glyphs by
    /// a constant distance, lines as the map moves their points. Elements that stay have no entry.
    private func horizontalMoves(
        of page: PageContent,
        erased: Set<PageEdit.Erased>,
        respacings: [SystemRespacing],
        staffLines: Set<Int>
    ) -> [PageEdit.Erased: PathMove.Horizontal] {
        guard !respacings.isEmpty else {
            return [:]
        }
        func respacing(at y: Double) -> HorizontalMap? {
            respacings.first { $0.top <= y && y <= $0.bottom }?.map
        }
        let words = Self.words(of: page.glyphs)
        let paths = page.paths.indices.filter { !erased.contains(.path($0)) && !staffLines.contains($0) }
        var maps: [Int: HorizontalMap] = [:]
        var extenderWords: [Int: Word] = [:]
        for index in paths {
            let bounds = page.paths[index].inkBounds
            guard let map = respacing(at: Double(bounds.midY)) else {
                continue
            }
            // An extender line starts where its word ends and moves with it at that end.
            if bounds.height < Self.extenderHeight,
               let word = words.first(where: { $0.box.maxX <= bounds.minX + 1 && $0.box.maxX > bounds.minX - Self.extenderGap
                   && $0.box.minY < bounds.maxY && $0.box.maxY > bounds.minY - Self.extenderGap }) {
                extenderWords[index] = word
                if map.displacement(at: Double(word.box.midX)) != 0 || map.displacement(at: Double(bounds.maxX)) != 0 {
                    maps[index] = map
                }
            } else if map.covers(Double(bounds.minX)) || map.covers(Double(bounds.maxX)) {
                maps[index] = map
            }
        }
        // A line that starts left of the respaced span stays, and so does every line joined to it,
        // such as the sides of a frame around a section label.
        var staying = paths.filter { index in
            let bounds = page.paths[index].inkBounds
            return extenderWords[index] == nil && maps[index].map { map in
                map.spans.contains { Double(bounds.minX) < $0.start && Double(bounds.maxX) >= $0.start }
            } ?? false
        }
        var stayingBoxes = staying.flatMap { page.paths[$0].segmentInkBoxes }
        while let joined = maps.keys.first(where: { index in
            extenderWords[index] == nil && !staying.contains(index) && page.paths[index].segmentInkBoxes.contains { part in
                stayingBoxes.contains { $0.intersects(part.insetBy(dx: -RowMoves.touchDistance, dy: -RowMoves.touchDistance)) }
            }
        }) {
            staying.append(joined)
            stayingBoxes += page.paths[joined].segmentInkBoxes
        }
        for index in staying {
            maps[index] = nil
        }

        // Text moves word by word, so that respacing does not pull words apart. Text that starts
        // left of the respaced span stays, with the words that follow it closely on its line, and
        // so does text inside a frame that stays, such as a section label.
        var frames: [CGRect] = []
        for box in paths.filter({ maps[$0] == nil }).map({ page.paths[$0].inkBounds }) {
            let reach = box.insetBy(dx: -RowMoves.touchDistance, dy: -RowMoves.touchDistance)
            let joined = frames.filter { $0.intersects(reach) }
            frames.removeAll { $0.intersects(reach) }
            frames.append(joined.reduce(box) { $0.union($1) })
        }
        var wordShifts: [Int: Double] = [:]
        var stayingWords: [Word] = []
        for word in words.sorted(by: { $0.box.minX < $1.box.minX }) {
            // A word moves as a whole, by where its middle lies, or not at all. Above or below the
            // respaced part, it moves with a moved path it lies within, as the number of a volta
            // does with its bracket.
            let carrier = maps.first { index, _ in
                extenderWords[index] == nil && page.paths[index].inkBounds.contains(word.box)
            }
            guard let map = respacing(at: Double(word.box.midY)) ?? carrier?.value else {
                for index in word.glyphs {
                    wordShifts[index] = 0
                }
                continue
            }
            let baseline = word.glyphs.first.map { page.glyphs[$0].origin.y } ?? word.box.maxY
            let size = word.glyphs.first.map { page.glyphs[$0].fontSize } ?? 0
            let followsStaying = stayingWords.contains { other in
                let otherBaseline = other.glyphs.first.map { page.glyphs[$0].origin.y } ?? other.box.maxY
                return abs(otherBaseline - baseline) < 0.5 && word.box.minX - other.box.maxX < Self.phraseGap * size
                    && word.box.minX > other.box.minX
            }
            let shift: Double
            let framed = frames.contains { $0.contains(word.box) && $0.height < Self.frameHeight * size }
            if Double(word.box.minX) < (map.spanStart(at: Double(word.box.midX)) ?? -.infinity) || followsStaying || framed {
                stayingWords.append(word)
                shift = 0
            } else {
                shift = Self.shift(of: word, among: words, glyphs: page.glyphs, map: map)
            }
            for index in word.glyphs {
                wordShifts[index] = shift
            }
        }
        var moves: [PageEdit.Erased: PathMove.Horizontal] = [:]
        for (index, glyph) in page.glyphs.enumerated() where !erased.contains(.glyph(index)) {
            guard let box = glyph.outline?.bounds else {
                continue
            }
            let dx = wordShifts[index] ?? respacing(at: Double(box.midY))?.displacement(at: Double(box.midX)) ?? 0
            if dx != 0 {
                moves[.glyph(index)] = .constant(dx)
            }
        }
        for (index, map) in maps {
            if let word = extenderWords[index] {
                let bounds = page.paths[index].inkBounds
                moves[.path(index)] = .between(
                    left: Double(bounds.minX),
                    leftShift: map.displacement(at: Double(word.box.midX)),
                    right: Double(bounds.maxX),
                    rightShift: map.displacement(at: Double(bounds.maxX))
                )
            } else {
                moves[.path(index)] = .map(map)
            }
        }
        return moves
    }

    /// Whether a mark is drawn where the elements it replaces stood, at their size, as a stem of a
    /// note that keeps its place.
    private static func standsInPlace(_ drawn: PageEdit.DrawnMark, on page: PageContent, musicFont: MusicFont) -> Bool {
        let originals = drawn.replaces.compactMap { element -> CGRect? in
            switch element {
            case .glyph(let index): page.glyphs[index].outline?.bounds
            case .path(let index): page.paths[index].inkBounds
            }
        }
        guard let box = PageEdit.inkBox(of: drawn.mark, musicFont: musicFont),
              let original = originals.dropFirst().reduce(originals.first, { $0?.union($1) }) else {
            return false
        }
        // Half a point, as the caps of a stroked line may add to its original box.
        let tolerance = 0.5
        return abs(box.minX - original.minX) < tolerance && abs(box.maxX - original.maxX) < tolerance
            && abs(box.minY - original.minY) < tolerance && abs(box.maxY - original.maxY) < tolerance
    }

    /// Moves what the transposition does not redraw but the layout moves: elements in a respaced
    /// part of a system, and the members of raised chord rows and lowered lyrics.
    private func moveStaticElements(
        of page: PageContent,
        in edit: inout PageEdit,
        horizontal: [PageEdit.Erased: PathMove.Horizontal],
        rows: RowMoves,
        staffLines: Set<Int>
    ) {
        for index in page.glyphs.indices where !edit.erased.contains(.glyph(index)) {
            let dx = horizontal[.glyph(index)]?.shift(at: 0) ?? 0
            let dy = rows.verticalMoves[.glyph(index)] ?? 0
            if dx != 0 || dy != 0 {
                edit.move(glyphAt: index, of: page.glyphs, by: PathMove(dx: dx, dy: dy))
            }
        }
        for index in page.paths.indices where !edit.erased.contains(.path(index)) && !staffLines.contains(index) {
            let dy = rows.verticalMoves[.path(index)] ?? 0
            let move = horizontal[.path(index)]
            if let bracket = rows.shortenedBrackets[index] {
                edit.erase(pathAt: index, of: page.paths)
                edit.ink = bracket.color
                edit.draw(.path(bracket, move: PathMove(horizontal: move ?? .constant(0), dy: dy)), replacing: [.path(index)])
                continue
            }
            guard move != nil || dy != 0 else {
                continue
            }
            edit.move(pathAt: index, of: page.paths, by: PathMove(horizontal: move ?? .constant(0), dy: dy))
        }
    }

    /// Glyphs set one after the other on one baseline, without a space between them.
    private struct Word {
        var glyphs: [Int]
        /// The ink box of the word.
        var box: CGRect
    }

    /// How far a word moves right: as far as the map moves its middle. A hyphen between two words
    /// keeps its place between them instead, so that it cannot run into either.
    private static func shift(of word: Word, among words: [Word], glyphs: [Glyph], map: HorizontalMap) -> Double {
        let box = word.box
        let own = map.displacement(at: Double(box.midX))
        guard word.glyphs.count == 1, let index = word.glyphs.first, glyphs[index].text == "-" else {
            return own
        }
        let baseline = glyphs[index].origin.y
        let onBaseline = words.filter { other in
            other.glyphs.first.map { abs(glyphs[$0].origin.y - baseline) < 0.5 } ?? false
        }
        let left = onBaseline.filter { $0.box.maxX <= box.minX + 0.5 && $0.box.maxX > box.minX - hyphenReach }.max { $0.box.maxX < $1.box.maxX }
        let right = onBaseline.filter { $0.box.minX >= box.maxX - 0.5 && $0.box.minX < box.maxX + hyphenReach }.min { $0.box.minX < $1.box.minX }
        guard let left, let right else {
            return own
        }
        // Where the hyphen stands in the gap between its neighbours, as a share of that gap.
        let gap = Double(right.box.minX - left.box.maxX)
        let share = gap > 0 ? Double(box.midX - left.box.maxX) / gap : 0.5
        let newLeft = Double(left.box.maxX) + map.displacement(at: Double(left.box.midX))
        let newRight = Double(right.box.minX) + map.displacement(at: Double(right.box.midX))
        return newLeft + share * (newRight - newLeft) - Double(box.midX)
    }

    /// A word that follows text that stays, at most this many times its font size after it on the
    /// same line, stays too.
    private static let phraseGap = 0.6
    /// A frame around text is at most this many times the text's font size high.
    private static let frameHeight = 3.0

    /// A hyphen belongs to the words within this distance (points) on either side of it.
    private static let hyphenReach = 30.0

    /// Lines thinner than this (points) may be lyric extenders...
    private static let extenderHeight = 1.5
    /// ...that start within this distance (points) after the end of a word, and at most this far
    /// below its box.
    private static let extenderGap = 4.0

    /// The words of the text glyphs of a page. Music font glyphs belong to none.
    private static func words(of glyphs: [Glyph]) -> [Word] {
        var words: [Word] = []
        var word: [Int] = []
        func close() {
            let boxes = word.compactMap { glyphs[$0].outline?.bounds }
            if let first = boxes.first {
                words.append(Word(glyphs: word, box: boxes.reduce(first) { $0.union($1) }))
            }
            word.removeAll()
        }
        // Glyphs are taken line by line, left to right, whatever order the page draws them in.
        let order = glyphs.indices.sorted { first, second in
            let (a, b) = (glyphs[first].origin, glyphs[second].origin)
            return abs(a.y - b.y) >= 0.5 ? a.y < b.y : a.x < b.x
        }
        for index in order {
            let glyph = glyphs[index]
            let isText = MusicFontTable.standard.layout(forFont: glyph.fontName) == nil && glyph.text != " "
            if let last = word.last.map({ glyphs[$0] }) {
                // Kerning may pull a glyph back over the one before; it still follows it.
                let gap = glyph.origin.x - last.origin.x - last.advance
                let follows = abs(glyph.origin.y - last.origin.y) < 0.5 && gap > -last.advance && gap < 0.25 * last.fontSize
                if !isText || !follows {
                    close()
                }
            }
            if isText {
                word.append(index)
            }
        }
        close()
        return words
    }

    /// The staves of the page grouped into systems: a staff with part index 0 starts a new one.
    private func systems(of staffIndices: [Int]) -> [[Int]] {
        var systems: [[Int]] = []
        for index in staffIndices {
            if score.staves[index].partIndex == 0 || systems.isEmpty {
                systems.append([index])
            } else {
                systems[systems.count - 1].append(index)
            }
        }
        return systems
    }

    private func transposition(
        ofStaffAt index: Int,
        page: PageContent,
        symbols: NotationGlyphs,
        map: HorizontalMap = .identity,
        keySpacing: Double = 1,
        keyChangeSpacings: [Double] = [],
        keeping: Set<Int>
    ) -> StaffTransposition {
        let previous = previousStaff(ofPartAt: index)
        let staff = score.staves[index]
        // A key that changes at the start of the staff without a key signature at the end of the
        // previous one announcing it is cancelled at the start.
        let announced = previous.map { staff in staff.keyChanges.contains { staff.announces($0) } } ?? false
        let cancelledKey = previous.map(\.closingKey).flatMap { $0 != staff.fifths && !announced ? $0 : nil }
        return StaffTransposition(
            staffAt: index,
            of: score,
            page: page,
            keys: keys,
            cancelledKey: cancelledKey,
            clef: score.staves[...index].last { $0.partIndex == staff.partIndex && $0.clef != nil }?.clef,
            symbols: symbols,
            map: map,
            keySpacing: keySpacing,
            keyChangeSpacings: keyChangeSpacings,
            keepingStems: keeping
        )
    }

    /// The staff before the one at `index` with the same part index, which the key carries over from.
    private func previousStaff(ofPartAt index: Int) -> Staff? {
        let part = score.staves[index].partIndex
        return score.staves[..<index].last { $0.partIndex == part }
    }

    /// Whether a tie or beam on the staff, or a tie that arrives from the previous staff of its part,
    /// joins notes in two keys whose transpositions move notes by different step counts: the notes
    /// then no longer stand where the tie or beam can join them.
    private func splitsJoinedNotes(staffAt index: Int) -> Bool {
        let staff = score.staves[index]
        func shift(_ fifths: Int) -> Int {
            keys.transposition(fromKey: fifths).staffShift
        }
        if staff.events.contains(where: \.tie.continuesFromPreviousStaff), let previous = previousStaff(ofPartAt: index),
           shift(previous.closingKey) != shift(staff.fifths) {
            return true
        }
        for change in staff.keyChanges where !staff.announces(change) && shift(staff.fifths(at: change.x)) != shift(change.fifths) {
            let notes = staff.events.filter { $0.staffPosition != nil }
            let beamed = notes.flatMap(\.beams).contains { $0.leftX < change.x && change.x < $0.rightX }
            let tied = notes.last { $0.x < change.x }?.tie.startsTie == true && notes.first { $0.x > change.x }?.tie.endsTie == true
            if beamed || tied {
                return true
            }
        }
        return false
    }
}

/// How one page is painted over, and what could not be fitted on it.
struct PagePlan {
    var erasure: ErasurePlan
    var warnings: [TranspositionWarning]
    /// The systems whose start is respaced.
    var respacings: [SystemRespacing]
    /// The staves of the page, by index in `Score.staves`, as they are transposed.
    var transpositions: [(index: Int, transposition: StaffTransposition)]
    /// The chord rows and lyrics moved clear of the notation.
    var rows: RowMoves
    /// The chord symbols as they are drawn, by index of their staff in `Score.staves`.
    var chords: [Int: [ChordPlacement]]

    func paint(on canvas: PageCanvas) {
        erasure.paint(on: canvas)
    }
}
