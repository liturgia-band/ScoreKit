import CoreGraphics

/// Text that states the key, transposed with the music.
extension Transposer {
    /// Sets the transposed key name of a statement such as `Key: F` where the old one stood, in
    /// the document's own outlines of its face, or in the system face of the chord symbols where the
    /// document lacks a letter or accidental; an `m` after it moves along. The rest of the text stays
    /// as it is, and so does a box drawn around it, unless the new name is wider: then the box grows
    /// to the left by the difference and the statement moves left with it, so that it keeps its
    /// margins inside the box.
    func restate(_ statement: KeyStatement, on page: PageContent, chords: DocumentChords, musicFont: MusicFont, in edit: inout PageEdit) {
        guard let first = statement.noteGlyphIndices.first, let last = statement.noteGlyphIndices.last else {
            return
        }
        let glyphs = page.glyphs
        let letter = glyphs[first]
        // The statement names the key of its page: that of the first staff on it.
        let key = score.staves.first { $0.pageIndex == statement.pageIndex }?.fifths ?? score.staves.first?.fifths ?? 0
        let note = statement.note.transposed(by: Self.transposition(fromKey: key, by: semitones))
        let oldEnd = Double(glyphs[last].outline?.bounds.maxX ?? glyphs[last].origin.x + glyphs[last].advance)
        let x = Double(letter.origin.x)
        let growth = Self.inkEnd(of: note, like: letter, at: x, chords: chords, musicFont: musicFont) - oldEnd
        let frame = growth > 0 ? Self.frame(around: statement, on: page) : nil
        let shift = frame == nil ? 0 : -growth

        for index in statement.noteGlyphIndices {
            edit.erase(glyphAt: index, of: glyphs, fallback: Self.estimatedBox(of: glyphs[index]))
        }
        let replaced = statement.noteGlyphIndices.map(PageEdit.Erased.glyph)
        edit.ink = letter.color
        if let set = chords.marks(setting: note, like: letter, at: x + shift) {
            for mark in set.marks {
                edit.draw(mark, replacing: replaced)
            }
        } else {
            let origin = CGPoint(x: x + shift, y: Double(letter.origin.y))
            let mark = PageEdit.Mark.chord(
                ChordSymbol(root: note), origin: origin, fontName: chords.systemFace, size: Double(letter.fontSize), layout: chords.noteLayout
            )
            edit.draw(mark, replacing: replaced)
        }
        let oldAdvanceEnd = Double(glyphs[last].origin.x + glyphs[last].advance)
        let newAdvanceEnd = Self.end(of: note, like: letter, at: x + shift, chords: chords, musicFont: musicFont)
        if let minor = statement.minorGlyphIndex, newAdvanceEnd != oldAdvanceEnd {
            edit.move(glyphAt: minor, of: glyphs, by: PathMove(dx: newAdvanceEnd - oldAdvanceEnd, dy: 0))
        }
        guard let frame else {
            return
        }
        for index in statement.labelGlyphIndices where glyphs[index].outline != nil {
            edit.move(glyphAt: index, of: glyphs, by: PathMove(dx: shift, dy: 0))
        }
        let bounds = page.paths[frame].bounds
        let stretch = PathMove(horizontal: .between(left: Double(bounds.minX), leftShift: shift, right: Double(bounds.maxX), rightShift: 0))
        edit.move(pathAt: frame, of: page.paths, by: stretch)
    }

    /// Where the name of `note` ends when it is set like `letter` from `x`.
    private static func end(of note: ChordSymbol.Note, like letter: Glyph, at x: Double, chords: DocumentChords, musicFont: MusicFont) -> Double {
        if let set = chords.marks(setting: note, like: letter, at: x) {
            return set.end
        }
        let size = Double(letter.fontSize)
        return x + Double(chords.noteLayout.extent(of: ChordSymbol(root: note), fontName: chords.systemFace, size: size, musicFont: musicFont).width)
    }

    /// Where the ink of the name of `note` ends when it is set like `letter` from `x`; its advance
    /// where the document lacks its outlines.
    private static func inkEnd(of note: ChordSymbol.Note, like letter: Glyph, at x: Double, chords: DocumentChords, musicFont: MusicFont) -> Double {
        guard let set = chords.marks(setting: note, like: letter, at: x),
              let right = set.marks.compactMap({ PageEdit.inkBox(of: $0, musicFont: musicFont)?.maxX }).max() else {
            return end(of: note, like: letter, at: x, chords: chords, musicFont: musicFont)
        }
        return Double(right)
    }

    /// The path of a box drawn around the statement and nothing else: an unfilled path whose bounds hold
    /// the whole statement with less than a font size to spare on either side.
    private static func frame(around statement: KeyStatement, on page: PageContent) -> Int? {
        let indices = statement.labelGlyphIndices + statement.noteGlyphIndices + (statement.minorGlyphIndex.map { [$0] } ?? [])
        let boxes = indices.map { page.glyphs[$0].outline?.bounds ?? estimatedBox(of: page.glyphs[$0]) }
        guard let size = indices.first.map({ page.glyphs[$0].fontSize }),
              let text = boxes.dropFirst().reduce(boxes.first, { $0?.union($1) }) else {
            return nil
        }
        return page.paths.indices.first { index in
            let path = page.paths[index]
            let bounds = path.bounds
            return path.paint == .stroke && bounds.contains(text)
                && bounds.width - text.width < 2 * size && bounds.height - text.height < 2 * size
        }
    }

    /// A box for a glyph without an outline: its advance, from a font size above the baseline to a
    /// quarter below.
    private static func estimatedBox(of glyph: Glyph) -> CGRect {
        CGRect(x: glyph.origin.x, y: glyph.origin.y - glyph.fontSize, width: glyph.advance, height: 1.25 * glyph.fontSize)
    }
}
