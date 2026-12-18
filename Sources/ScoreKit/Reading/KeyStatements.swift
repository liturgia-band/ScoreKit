/// Text on a page that states the key in the plain form `Key: F`, such as a header box prints.
///
/// The word `Key` (in any case), a colon, then a note letter from A to G, its accidental as text
/// (`b`, `#`, `♭`, `♯`) or as a music font glyph, and an `m` for a minor key; all on one baseline,
/// in one run of text, and nothing else in the same word after the name. Text that says more, such as
/// `Key of F` or `Key: F (capo 3)` after a word space, is a statement only as far as the name.
struct KeyStatement: Sendable, Equatable {
    var pageIndex: Int
    /// The key's note.
    var note: ChordSymbol.Note
    var isMinor: Bool
    /// Indices into `PageContent.glyphs` of `Key:` and the spaces after it.
    var labelGlyphIndices: [Int]
    /// Indices into `PageContent.glyphs` of the note letter and its accidentals.
    var noteGlyphIndices: [Int]
    /// Index into `PageContent.glyphs` of the `m` of a minor key.
    var minorGlyphIndex: Int?

    /// Glyphs of one statement lie within this many font sizes of the one before.
    private static let maximumGap = 0.6
    /// Text accidentals and their alterations.
    private static let textAccidentals: [String: Int] = ["b": -1, "\u{266D}": -1, "#": 1, "\u{266F}": 1]

    /// The statements on a page.
    static func find(on page: PageContent, pageIndex: Int, fonts: MusicFontTable) -> [KeyStatement] {
        let glyphs = page.glyphs
        func onLine(_ index: Int, after previous: Int) -> Bool {
            guard glyphs.indices.contains(index) else {
                return false
            }
            let (glyph, before) = (glyphs[index], glyphs[previous])
            let gap = Double(glyph.origin.x - before.origin.x - before.advance)
            return abs(glyph.origin.y - before.origin.y) < 0.3 && gap > -0.5 && gap < maximumGap * Double(glyph.fontSize)
        }
        var statements: [KeyStatement] = []
        for start in glyphs.indices where glyphs[start].text.lowercased() == "k" {
            var index = start
            var word = glyphs[start].text
            while word.count < 4, onLine(index + 1, after: index) {
                index += 1
                word += glyphs[index].text
            }
            guard word.lowercased() == "key:" else {
                continue
            }
            while onLine(index + 1, after: index), glyphs[index + 1].text == " " {
                index += 1
            }
            guard onLine(index + 1, after: index), let step = Step.allCases.first(where: { $0.name == glyphs[index + 1].text }) else {
                continue
            }
            let label = Array(start...index)
            index += 1
            var noteGlyphs = [index]
            var alter = 0
            while onLine(index + 1, after: index) {
                let next = glyphs[index + 1]
                let musical = fonts.layout(forFont: next.fontName)?.entries[next.text]?.symbol
                if case .accidental(let value) = musical {
                    alter += value
                } else if let value = textAccidentals[next.text] {
                    alter += value
                } else {
                    break
                }
                index += 1
                noteGlyphs.append(index)
            }
            var minorGlyph: Int?
            if onLine(index + 1, after: index), glyphs[index + 1].text == "m" {
                index += 1
                minorGlyph = index
            }
            // Anything else joined to the name makes it no plain statement.
            if onLine(index + 1, after: index), glyphs[index + 1].text != " " {
                continue
            }
            statements.append(KeyStatement(
                pageIndex: pageIndex,
                note: ChordSymbol.Note(step: step, alter: alter),
                isMinor: minorGlyph != nil,
                labelGlyphIndices: label,
                noteGlyphIndices: noteGlyphs,
                minorGlyphIndex: minorGlyph
            ))
        }
        return statements
    }
}
