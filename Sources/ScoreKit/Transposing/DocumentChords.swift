import CoreGraphics
import CoreText

/// Sets transposed chord symbols from the document's own outlines, the way the document prints them.
///
/// A new symbol keeps the suffix, slash and their places from the original, moved as far as the new
/// root is wider or narrower; the new note letters and accidentals are set from outlines of the
/// same faces found anywhere in the document, at the sizes, raises and gaps the document's chord
/// symbols use. When one transposed symbol of the document needs a character the document never
/// prints in that face, or a symbol cannot be taken apart into its parts, no symbol is set this way:
/// `usesDocumentOutlines` is false and every chord symbol is set in `systemFace`, so that a
/// document never shows two designs of its chord symbols.
struct DocumentChords: Sendable {
    /// How an accidental after a note letter sits, relative to the letter's font size.
    struct Arrangement: Sendable {
        /// The face the accidental is printed in.
        var fontName: String
        var sizeRatio: Double
        /// How far its origin sits above the letter's baseline.
        var raise: Double
        /// The space from the end of the letter to the accidental's origin.
        var gap: Double
    }

    private struct LetterKey: Hashable {
        var fontName: String
        var text: String
    }

    private struct AccidentalKey: Hashable {
        var fontName: String
        var symbol: SMuFLGlyph
    }

    /// The glyphs of an original chord symbol by part, as indices into `PlacedChord.glyphs`.
    struct Parts {
        struct NoteParts {
            var letter: Int
            var accidentals: [Int]
            /// The last glyph of the note.
            var end: Int { accidentals.last ?? letter }
        }

        var root: NoteParts
        /// The suffix and the slash, which keep their shapes.
        var kept: [Int]
        var bass: NoteParts?
    }

    let usesDocumentOutlines: Bool
    /// The installed face the chord symbols are set in when the document's outlines are not used:
    /// of the installed faces with serifs where the document's chord face has them, otherwise of the
    /// sans-serif ones, in the slant of the document's face, the one whose letters come closest to
    /// the document's in width and weight.
    let systemFace: String
    /// The arrangement of chord symbols set in `systemFace`, as far as the document's chord symbols
    /// show it.
    private let layout: ChordLayout
    private var letters: [LetterKey: DocumentGlyphs.Model] = [:]
    private var accidentals: [AccidentalKey: DocumentGlyphs.Model] = [:]
    /// The arrangement of each accidental as the document's chord symbols print it.
    private var arrangements: [SMuFLGlyph: Arrangement] = [:]

    /// - Parameters:
    ///   - pages: Every page of the document, whose glyphs give the outlines of letters and accidentals.
    ///   - chords: Every chord symbol of the document.
    ///   - transposed: Parallel to `chords`: each symbol as it is set anew.
    init(pages: [PageContent], chords: [PlacedChord], transposed: [ChordSymbol]) {
        for glyph in pages.flatMap(\.glyphs) {
            guard let model = DocumentGlyphs.Model(glyph) else {
                continue
            }
            if let symbol = Self.accidental(glyph) {
                let key = AccidentalKey(fontName: glyph.fontName, symbol: symbol)
                if accidentals[key] == nil {
                    accidentals[key] = model
                }
            } else if !Self.isMusic(glyph) {
                let key = LetterKey(fontName: glyph.fontName, text: glyph.text)
                if letters[key] == nil {
                    letters[key] = model
                }
            }
        }
        var allParts: [Parts] = []
        for chord in chords {
            guard let parts = Self.parts(of: chord) else {
                break
            }
            allParts.append(parts)
            for note in [parts.root] + (parts.bass.map { [$0] } ?? []) {
                let letter = chord.glyphs[note.letter]
                for index in note.accidentals {
                    let glyph = chord.glyphs[index]
                    guard let symbol = Self.accidental(glyph), arrangements[symbol] == nil else {
                        continue
                    }
                    let size = Double(letter.fontSize)
                    let previous = chord.glyphs[index - 1]
                    arrangements[symbol] = Arrangement(
                        fontName: glyph.fontName,
                        sizeRatio: Double(glyph.fontSize) / size,
                        raise: Double(letter.origin.y - glyph.origin.y) / size,
                        gap: Double(glyph.origin.x - previous.origin.x - previous.advance) / size
                    )
                }
            }
        }
        let parsedAll = allParts.count == chords.count
        let letters = letters
        let accidentals = accidentals
        let arrangements = arrangements
        var layout = Self.layout(of: Array(zip(chords, allParts)))
        for symbol in Set([-3, -2, -1, 1, 2, 3].flatMap(SMuFLGlyph.accidentals(alter:))) {
            guard let arrangement = Self.arrangement(of: symbol, in: arrangements),
                  let model = accidentals[AccidentalKey(fontName: arrangement.fontName, symbol: symbol)] else {
                continue
            }
            layout.accidentalShapes[symbol] = ChordLayout.AccidentalShape(
                outline: model.outline,
                key: "\(arrangement.fontName) \(symbol)",
                glyph: model.glyph,
                advance: model.advance,
                scale: arrangement.sizeRatio,
                raise: arrangement.raise,
                gap: arrangement.gap
            )
        }
        self.layout = layout
        usesDocumentOutlines = parsedAll && zip(zip(chords, transposed), allParts).allSatisfy { chordAndSymbol, parts in
            let (chord, symbol) = chordAndSymbol
            let notes = [(symbol.root, parts.root)] + zip([symbol.bass].compactMap { $0 }, [parts.bass].compactMap { $0 })
            return notes.allSatisfy { note, original in
                let face = chord.glyphs[original.letter].fontName
                guard letters[LetterKey(fontName: face, text: note.step.name)] != nil else {
                    return false
                }
                return Self.accidentals(of: note).allSatisfy { accidental in
                    Self.arrangement(of: accidental, in: arrangements).map {
                        accidentals[AccidentalKey(fontName: $0.fontName, symbol: accidental)] != nil
                    } ?? false
                }
            }
        }
        self.letters = letters
        self.accidentals = accidentals
        self.arrangements = arrangements
        systemFace = Self.systemFace(for: chords)
    }

    /// Installed faces with serifs, upright regular and bold, then italic regular and bold.
    private static let serifFaces = [
        ["TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "TimesNewRomanPS-ItalicMT", "TimesNewRomanPS-BoldItalicMT"],
        ["Georgia", "Georgia-Bold", "Georgia-Italic", "Georgia-BoldItalic"],
    ]
    /// Fragments of the PostScript names of serif faces.
    private static let serifFaceFragments = ["Times", "Utopia", "Georgia", "Garamond", "Palatino", "Minion", "Baskerville", "Caslon", "Century", "Serif"]
    /// Sans-serif faces installed on both iOS and macOS, in the same order; the very first is the
    /// fallback.
    private static let sansSerifFaces = [
        ["HelveticaNeue", "HelveticaNeue-Bold", "HelveticaNeue-Italic", "HelveticaNeue-BoldItalic"],
        ["ArialMT", "Arial-BoldMT", "Arial-ItalicMT", "Arial-BoldItalicMT"],
        ["AvenirNext-Regular", "AvenirNext-Bold", "AvenirNext-Italic", "AvenirNext-BoldItalic"],
        ["GillSans", "GillSans-Bold", "GillSans-Italic", "GillSans-BoldItalic"],
        ["TrebuchetMS", "TrebuchetMS-Bold", "TrebuchetMS-Italic", "Trebuchet-BoldItalic"],
        ["Verdana", "Verdana-Bold", "Verdana-Italic", "Verdana-BoldItalic"],
    ]
    /// Fragments of the PostScript names of slanted faces.
    private static let slantFragments = ["Italic", "Oblique"]

    /// The installed face closest to the document's chord letters: of the faces with or without
    /// serifs, as the document's, and with or without slant, the one whose letters differ least in
    /// advance and in inked area, both as the mean squared logarithm of their ratio.
    private static func systemFace(for chords: [PlacedChord]) -> String {
        let letters = chords.flatMap(\.glyphs).filter { !isMusic($0) && $0.fontSize > 0 && $0.advance > 0 && $0.text.count == 1 }
        let isSerif = letters.contains { glyph in
            !glyph.fontName.contains("Sans") && serifFaceFragments.contains { glyph.fontName.contains($0) }
        }
        let isSlanted = letters.contains { glyph in slantFragments.contains { glyph.fontName.contains($0) } }
        let families = isSerif ? serifFaces : sansSerifFaces
        let candidates = families.flatMap { isSlanted ? $0[2...] : $0[..<2] }
        func distance(of name: String) -> Double? {
            let font = CTFontCreateWithName(name as CFString, 1, nil)
            guard CTFontCopyPostScriptName(font) as String == name, !letters.isEmpty else {
                return nil
            }
            var total = 0.0
            for glyph in letters {
                let characters = Array(glyph.text.utf16)
                var glyphs = [CGGlyph](repeating: 0, count: characters.count)
                guard CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count), let first = glyphs.first else {
                    return nil
                }
                var advance = CGSize.zero
                CTFontGetAdvancesForGlyphs(font, .horizontal, [first], &advance, 1)
                let size = Double(glyph.fontSize)
                let widthRatio = Double(advance.width) / (Double(glyph.advance) / size)
                guard widthRatio > 0 else {
                    return nil
                }
                total += log(widthRatio) * log(widthRatio)
                if let outline = glyph.outline, let path = CTFontCreatePathForGlyph(font, first, nil) {
                    let original = outline.cgPath().inkArea / (size * size)
                    let candidate = path.inkArea
                    if original > 0, candidate > 0 {
                        let areaRatio = candidate / original
                        total += log(areaRatio) * log(areaRatio)
                    }
                }
            }
            return total / Double(letters.count)
        }
        let scored = candidates.compactMap { name in distance(of: name).map { (name, $0) } }
        return scored.min { $0.1 < $1.1 }?.0 ?? families[0][isSlanted ? 2 : 0]
    }

    /// The marks that set a transposed chord symbol where the original's root letter starts plus
    /// `dx`, each with the original's colour, or `nil` when the document's outlines are not used.
    func marks(setting symbol: ChordSymbol, for chord: PlacedChord, dx: Double) -> [PageEdit.Mark]? {
        guard usesDocumentOutlines, let parts = Self.parts(of: chord) else {
            return nil
        }
        let glyphs = chord.glyphs
        var marks: [PageEdit.Mark] = []
        func set(_ note: ChordSymbol.Note, like original: Parts.NoteParts, startingAt x: Double) -> Double? {
            setNote(note, like: glyphs[original.letter], at: x, into: &marks)
        }
        func end(of note: Parts.NoteParts) -> Double {
            let glyph = glyphs[note.end]
            return Double(glyph.origin.x + glyph.advance)
        }

        guard let rootEnd = set(symbol.root, like: parts.root, startingAt: Double(glyphs[parts.root.letter].origin.x) + dx) else {
            return nil
        }
        // The suffix and slash move as far as the new root ends from where the old one did.
        let shift = rootEnd - end(of: parts.root)
        for index in parts.kept {
            let glyph = glyphs[index]
            guard let shape = SharedShape(glyph: glyph) else {
                return nil
            }
            marks.append(.shape(shape, at: CGPoint(x: glyph.origin.x + shift, y: glyph.origin.y)))
        }
        guard let bass = symbol.bass, let original = parts.bass else {
            return marks
        }
        guard let stack = chord.stack else {
            guard set(bass, like: original, startingAt: Double(glyphs[original.letter].origin.x) + shift) != nil else {
                return nil
            }
            return marks
        }
        // A bass under the rest keeps its place relative to the middle of the bar, or of the upper
        // row without one; the bar reaches as far beyond the new upper row as it did beyond the old.
        let upper = glyphs[..<stack.bassStart]
        let oldStart = Double(glyphs[parts.root.letter].origin.x)
        let oldEnd = upper.map { Double($0.origin.x + $0.advance) }.max() ?? oldStart
        let newEnd = max(rootEnd, parts.kept.map { Double(glyphs[$0].origin.x + glyphs[$0].advance) + shift }.max() ?? rootEnd)
        let (oldLeft, oldRight) = stack.bar.map { ($0.left, $0.right) } ?? (oldStart, oldEnd)
        let (newLeft, newRight) = (oldLeft + dx, oldRight + newEnd - oldEnd)
        if let bar = stack.bar {
            marks.append(.line(
                from: CGPoint(x: newLeft, y: bar.y),
                to: CGPoint(x: newRight, y: bar.y),
                width: bar.lineWidth > 0 ? bar.lineWidth : PageEdit.defaultLineWidth
            ))
        }
        let oldBassStart = Double(glyphs[original.letter].origin.x)
        let offset = (oldBassStart + end(of: original)) / 2 - (oldLeft + oldRight) / 2
        let count = marks.count
        guard let measuredEnd = set(bass, like: original, startingAt: 0) else {
            return nil
        }
        marks.removeSubrange(count...)
        guard set(bass, like: original, startingAt: (newLeft + newRight) / 2 + offset - measuredEnd / 2) != nil else {
            return nil
        }
        return marks
    }

    /// The marks that set a note name, letter and accidentals, from the document's outlines of the
    /// face of `letter`, at its size and baseline from `x` on, and the x where they end; `nil`
    /// when the document never prints one of them in that face.
    func marks(setting note: ChordSymbol.Note, like letter: Glyph, at x: Double) -> (marks: [PageEdit.Mark], end: Double)? {
        var marks: [PageEdit.Mark] = []
        return setNote(note, like: letter, at: x, into: &marks).map { (marks, $0) }
    }

    /// Adds the marks that set a note name like `marks(setting:like:at:)` and returns its end.
    private func setNote(_ note: ChordSymbol.Note, like letter: Glyph, at x: Double, into marks: inout [PageEdit.Mark]) -> Double? {
        let size = Double(letter.fontSize)
        guard let model = letters[LetterKey(fontName: letter.fontName, text: note.step.name)] else {
            return nil
        }
        marks.append(Self.mark(
            model,
            key: "\(letter.fontName) \(note.step.name)",
            at: CGPoint(x: x, y: Double(letter.origin.y)),
            size: size,
            color: letter.color
        ))
        var end = x + model.advance * size
        for accidental in Self.accidentals(of: note) {
            guard let arrangement = Self.arrangement(of: accidental, in: arrangements),
                  let model = accidentals[AccidentalKey(fontName: arrangement.fontName, symbol: accidental)]
            else {
                return nil
            }
            let origin = CGPoint(x: end + arrangement.gap * size, y: Double(letter.origin.y) - arrangement.raise * size)
            let accidentalSize = arrangement.sizeRatio * size
            marks.append(Self.mark(model, key: "\(arrangement.fontName) \(accidental)", at: origin, size: accidentalSize, color: letter.color))
            end = origin.x + model.advance * accidentalSize
        }
        return end
    }

    /// How a lone note name is set in `systemFace`: its accidentals as the document's chord symbols
    /// print them.
    var noteLayout: ChordLayout {
        var layout = layout
        layout.stack = nil
        layout.suffixCharacters = nil
        return layout
    }

    /// How the transposed form of a chord symbol is set in `systemFace`: the document's arrangement,
    /// with the chord's own space before its suffix, and its bass under it when the chord prints it so.
    func layout(for chord: PlacedChord) -> ChordLayout {
        var layout = layout
        layout.suffixGap = Self.suffixGap(of: chord)
        if chord.stack == nil {
            layout.stack = nil
        }
        // The suffix does not change: each character keeps its size and rise.
        if let parts = Self.parts(of: chord), let root = chord.glyphs[safe: parts.root.letter], root.fontSize > 0 {
            let suffix = parts.kept.filter { chord.glyphs[$0].text != "/" }.map { chord.glyphs[$0] }
            if suffix.map(\.text).joined() == chord.symbol.suffix, suffix.allSatisfy({ $0.text.count == 1 }) {
                layout.suffixCharacters = suffix.map { glyph in
                    (glyph.fontSize / root.fontSize, (root.origin.y - glyph.origin.y) / root.fontSize)
                }
            }
        }
        return layout
    }

    /// The space the original leaves between the root, accidental included, and the suffix: some
    /// lead sheets print `Fm7`, others `F m7`. A negative gap, where the font kerns the suffix under
    /// the root, becomes none, since the new symbol is set in another font.
    private static func suffixGap(of chord: PlacedChord) -> CGFloat {
        let rootGlyphCount = chord.symbol.root.alter == 0 ? 1 : 2
        guard !chord.symbol.suffix.isEmpty, chord.glyphs.count > rootGlyphCount else {
            return ChordLayout.standard.noteGap
        }
        let rootEnd = chord.glyphs[rootGlyphCount - 1]
        return max(0, chord.glyphs[rootGlyphCount].origin.x - rootEnd.origin.x - rootEnd.advance)
    }

    /// The arrangement the document's chord symbols show: the median size and rise of the digits and
    /// of the other glyphs of suffixes, relative to the root letter, and where stacked chords put
    /// the bar and the bass. What they do not show stays as in `ChordLayout.standard`.
    private static func layout(of chords: [(chord: PlacedChord, parts: Parts)]) -> ChordLayout {
        var layout = ChordLayout.standard
        var digits: [(scale: Double, raise: Double)] = []
        var others: [(scale: Double, raise: Double)] = []
        var stacks: [ChordLayout.Stack] = []
        for (chord, parts) in chords {
            let root = chord.glyphs[parts.root.letter]
            let size = Double(root.fontSize)
            guard size > 0 else {
                continue
            }
            for index in parts.kept where chord.glyphs[index].text != "/" {
                let glyph = chord.glyphs[index]
                let sample = (Double(glyph.fontSize) / size, Double(root.origin.y - glyph.origin.y) / size)
                if glyph.text.allSatisfy(\.isWholeNumber) {
                    digits.append(sample)
                } else {
                    others.append(sample)
                }
            }
            guard let stack = chord.stack, let bass = parts.bass else {
                continue
            }
            let upper = chord.glyphs[..<stack.bassStart]
            let start = Double(root.origin.x)
            let end = upper.map { Double($0.origin.x + $0.advance) }.max() ?? start
            let bassGlyph = chord.glyphs[bass.letter]
            let bassEnd = Double(chord.glyphs[bass.end].origin.x + chord.glyphs[bass.end].advance)
            let bar = stack.bar
            let (left, right) = bar.map { ($0.left, $0.right) } ?? (start, end)
            stacks.append(ChordLayout.Stack(
                barDrop: ((bar?.y ?? Double(root.origin.y)) - Double(root.origin.y)) / size,
                barLead: (start - left) / size,
                barTail: (right - end) / size,
                barWidth: bar.map { $0.lineWidth > 0 ? $0.lineWidth : PageEdit.defaultLineWidth } ?? 0,
                bassDrop: Double(bassGlyph.origin.y - root.origin.y) / size,
                bassScale: Double(bassGlyph.fontSize) / size,
                bassOffset: ((Double(bassGlyph.origin.x) + bassEnd) / 2 - (left + right) / 2) / size
            ))
        }
        func median(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.sorted()[values.count / 2]
        }
        if let scale = median(digits.map { $0.scale }), let raise = median(digits.map { $0.raise }) {
            (layout.digitScale, layout.digitRaise) = (scale, raise)
        }
        if let scale = median(others.map { $0.scale }), let raise = median(others.map { $0.raise }) {
            (layout.letterScale, layout.letterRaise) = (scale, raise)
        }
        if let barDrop = median(stacks.map { Double($0.barDrop) }), let barLead = median(stacks.map { Double($0.barLead) }),
           let barTail = median(stacks.map { Double($0.barTail) }), let barWidth = median(stacks.map { Double($0.barWidth) }),
           let bassDrop = median(stacks.map { Double($0.bassDrop) }), let bassScale = median(stacks.map { Double($0.bassScale) }),
           let bassOffset = median(stacks.map { Double($0.bassOffset) }) {
            layout.stack = ChordLayout.Stack(
                barDrop: barDrop, barLead: barLead, barTail: barTail, barWidth: barWidth,
                bassDrop: bassDrop, bassScale: bassScale, bassOffset: bassOffset
            )
        }
        return layout
    }

    /// The glyphs of a chord symbol by part, or `nil` when they do not read as the symbol: a note
    /// letter, its accidentals in a music font, the suffix, and a slash before a bass note.
    static func parts(of chord: PlacedChord) -> Parts? {
        let glyphs = chord.glyphs
        func note(_ note: ChordSymbol.Note, at start: Int) -> Parts.NoteParts? {
            guard glyphs.indices.contains(start), !isMusic(glyphs[start]), glyphs[start].text == note.step.name else {
                return nil
            }
            var accidentals: [Int] = []
            var index = start + 1
            while glyphs.indices.contains(index), accidental(glyphs[index]) != nil {
                accidentals.append(index)
                index += 1
            }
            guard accidentals.map({ accidental(glyphs[$0]) }) == Self.accidentals(of: note) else {
                return nil
            }
            return Parts.NoteParts(letter: start, accidentals: accidentals)
        }
        guard let root = note(chord.symbol.root, at: 0) else {
            return nil
        }
        let rest = Array(glyphs.indices.dropFirst(root.end + 1))
        if let bass = chord.symbol.bass, let stack = chord.stack {
            let upper = rest.filter { $0 < stack.bassStart }
            guard let bassParts = note(bass, at: stack.bassStart), bassParts.end == glyphs.count - 1,
                  upper.allSatisfy({ !isMusic(glyphs[$0]) })
            else {
                return nil
            }
            return Parts(root: root, kept: upper, bass: bassParts)
        }
        guard let bass = chord.symbol.bass else {
            return rest.allSatisfy({ !isMusic(glyphs[$0]) }) ? Parts(root: root, kept: rest) : nil
        }
        guard let slash = rest.last(where: { glyphs[$0].text == "/" }),
              let bassParts = note(bass, at: slash + 1), bassParts.end == glyphs.count - 1,
              rest.filter({ $0 <= slash }).allSatisfy({ !isMusic(glyphs[$0]) })
        else {
            return nil
        }
        return Parts(root: root, kept: rest.filter { $0 <= slash }, bass: bassParts)
    }

    /// The arrangement of an accidental, or of another one where the document's chord symbols print
    /// only that, in the same face.
    private static func arrangement(of symbol: SMuFLGlyph, in arrangements: [SMuFLGlyph: Arrangement]) -> Arrangement? {
        arrangements[symbol] ?? arrangements.sorted { $0.key.rawValue < $1.key.rawValue }.first?.value
    }

    /// The accidentals printed after a note letter in a chord symbol: none for a natural note.
    private static func accidentals(of note: ChordSymbol.Note) -> [SMuFLGlyph] {
        note.alter == 0 ? [] : SMuFLGlyph.accidentals(alter: note.alter)
    }

    private static func mark(_ model: DocumentGlyphs.Model, key: String, at origin: CGPoint, size: Double, color: InkColor?) -> PageEdit.Mark {
        .shape(model.shape(size: size, color: color, key: key), at: origin)
    }

    private static func isMusic(_ glyph: Glyph) -> Bool {
        MusicFontTable.standard.layout(forFont: glyph.fontName) != nil
    }

    /// The accidental a music font glyph prints.
    private static func accidental(_ glyph: Glyph) -> SMuFLGlyph? {
        guard let symbol = MusicFontTable.standard.layout(forFont: glyph.fontName)?.entries[glyph.text]?.symbol,
              case .accidental = symbol
        else {
            return nil
        }
        return SMuFLGlyph(symbol)
    }
}

extension Array {
    /// The element at an index, or `nil` outside the array.
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension CGPath {
    /// The area a path fills with the nonzero rule, for outlines whose holes turn the other way:
    /// the sum of the signed areas of its subpaths, curves taken by their end points and control
    /// points, which is close enough to compare the weight of glyphs.
    fileprivate var inkArea: Double {
        var total = 0.0
        var start = CGPoint.zero
        var current = CGPoint.zero
        func add(_ point: CGPoint) {
            total += Double(current.x * point.y - point.x * current.y)
            current = point
        }
        applyWithBlock { element in
            let element = element.pointee
            switch element.type {
            case .moveToPoint:
                add(start)
                start = element.points[0]
                current = start
            case .addLineToPoint:
                add(element.points[0])
            case .addQuadCurveToPoint:
                add(element.points[0])
                add(element.points[1])
            case .addCurveToPoint:
                add(element.points[0])
                add(element.points[1])
                add(element.points[2])
            case .closeSubpath:
                add(start)
            @unknown default:
                break
            }
        }
        add(start)
        return abs(total) / 2
    }
}
