import CoreGraphics

/// How a drawn chord symbol is arranged: sizes and rises relative to the size of its root letter,
/// gaps in points, and where a bass note goes.
///
/// `standard` holds proportions tuned by eye at the usual chord sizes of 9 to 12 points; a
/// document's own chord symbols can replace any of them with what they show.
struct ChordLayout: Sendable {
    /// Size of an accidental glyph after a note letter. SMuFL accidentals are small at text size.
    var accidentalScale: CGFloat = 1.2
    /// How far an accidental sits above the baseline, so that it lines up with the top of the letter.
    var accidentalRaise: CGFloat = 0.3
    /// Size of digits in the suffix (`7`, `9`, `13`).
    var digitScale: CGFloat = 0.78
    /// How far suffix digits sit above the baseline.
    var digitRaise: CGFloat = 0.14
    /// Size of the other parts of the suffix (`m`, `maj`, `sus`).
    var letterScale: CGFloat = 0.93
    /// How far those sit above the baseline.
    var letterRaise: CGFloat = 0
    /// Space between a note letter and its accidental, and after the root of a chord without a
    /// suffix, in points.
    var noteGap: CGFloat = 0.6
    /// Space between the root, accidental included, and the suffix, in points. Lead sheets differ
    /// here: some print `Fm7`, others `F m7`.
    var suffixGap: CGFloat = 0.6
    /// Where a bass note goes when the document prints it under the rest of the symbol; `nil` for
    /// after a slash.
    var stack: Stack?
    /// The size and rise of each character of the suffix, as the original symbol prints it; when
    /// set and as long as the suffix, these replace the sizes and rises of digits and other parts.
    var suffixCharacters: [(scale: CGFloat, raise: CGFloat)]?
    /// Accidentals drawn from outlines the document prints, the way its chord symbols print them,
    /// instead of from the music font with `accidentalScale` and `accidentalRaise`.
    var accidentalShapes: [SMuFLGlyph: AccidentalShape] = [:]

    /// An accidental as a document prints it after a note letter, all relative to the letter's size.
    struct AccidentalShape: Sendable {
        /// The outline at a size of one point, with its origin at zero.
        var outline: VectorPath
        /// The same for every shape of the same outline, such as its font and glyph.
        var key: String
        /// The glyph of the document's font program that draws the outline, likewise.
        var glyph: GlyphDrawing?
        /// The advance at a size of one point.
        var advance: CGFloat
        var scale: CGFloat
        /// How far its origin sits above the letter's baseline.
        var raise: CGFloat
        /// The space from the end of the letter or the accidental before to its origin.
        var gap: CGFloat
    }

    /// A bass note under a bar, all relative to the size of the root letter.
    struct Stack: Sendable, Equatable {
        /// How far the bar lies below the baseline of the upper row.
        var barDrop: CGFloat
        /// How far the bar reaches before the start and after the end of the upper row.
        var barLead: CGFloat
        var barTail: CGFloat
        /// Stroke width of the bar in points.
        var barWidth: CGFloat
        /// How far the baseline of the bass lies below that of the upper row.
        var bassDrop: CGFloat
        /// Size of the bass letter.
        var bassScale: CGFloat
        /// How far the middle of the bass lies right of the middle of the bar.
        var bassOffset: CGFloat
    }

    static let standard = ChordLayout()
}

/// Sets the parts of a chord symbol one after the other, through the closures it is given, so that the
/// same layout serves for drawing and for measuring.
private struct ChordSymbolSetter {
    /// Sets text with the start of its baseline at a point, at a size, and returns its advance.
    var text: (String, CGPoint, CGFloat) -> CGFloat
    /// Sets a SMuFL glyph with its origin at a point, at a size, and returns its advance.
    var glyph: (SMuFLGlyph, CGPoint, CGFloat) -> CGFloat
    /// Fills an accidental's outline with its origin at a point, at a size.
    var shape: (ChordLayout.AccidentalShape, CGPoint, CGFloat) -> Void
    /// Sets a horizontal line from one x to another at a y, with a width.
    var line: (CGFloat, CGFloat, CGFloat, CGFloat) -> Void
    /// The advance of text at a size and of a SMuFL glyph at a size, without setting them.
    var textAdvance: (String, CGFloat) -> CGFloat
    var glyphAdvance: (SMuFLGlyph, CGFloat) -> CGFloat
    let layout: ChordLayout

    /// Sets the chord and returns the box set: from `origin.x` to the end of the widest row, from
    /// the baseline of the upper row to that of the lowest.
    func set(_ chord: ChordSymbol, at origin: CGPoint, size: CGFloat) -> (width: CGFloat, lowestBaseline: CGFloat) {
        var x = setNote(chord.root, at: origin, size: size)
        x += chord.suffix.isEmpty ? layout.noteGap : layout.suffixGap
        if let characters = layout.suffixCharacters, characters.count == chord.suffix.count {
            for (character, arrangement) in zip(chord.suffix, characters) {
                x += text(String(character), CGPoint(x: x, y: origin.y - size * arrangement.raise), size * arrangement.scale)
            }
        } else {
            for part in Self.suffixParts(chord.suffix) {
                let isNumber = part.first?.isWholeNumber ?? false
                let partSize = size * (isNumber ? layout.digitScale : layout.letterScale)
                let baseline = origin.y - size * (isNumber ? layout.digitRaise : layout.letterRaise)
                x += text(part, CGPoint(x: x, y: baseline), partSize)
            }
        }
        guard let bass = chord.bass else {
            return (x - origin.x, origin.y)
        }
        guard let stack = layout.stack else {
            x += text("/", CGPoint(x: x, y: origin.y), size)
            x = setNote(bass, at: CGPoint(x: x, y: origin.y), size: size)
            return (x - origin.x, origin.y)
        }
        let barLeft = origin.x - stack.barLead * size
        let barRight = x + stack.barTail * size
        line(barLeft, barRight, origin.y + stack.barDrop * size, stack.barWidth)
        let bassSize = size * stack.bassScale
        let bassWidth = width(of: bass, size: bassSize)
        let bassX = (barLeft + barRight) / 2 + stack.bassOffset * size - bassWidth / 2
        let bassBaseline = origin.y + stack.bassDrop * size
        let bassEnd = setNote(bass, at: CGPoint(x: bassX, y: bassBaseline), size: bassSize)
        return (max(x, barRight, bassEnd) - origin.x, bassBaseline)
    }

    /// Sets a note letter and its accidental, and returns the x where they end.
    private func setNote(_ note: ChordSymbol.Note, at origin: CGPoint, size: CGFloat) -> CGFloat {
        var x = origin.x + text(note.step.name, origin, size)
        guard note.alter != 0 else {
            return x
        }
        let accidentals = SMuFLGlyph.accidentals(alter: note.alter)
        if let shapes = shapes(of: accidentals) {
            for accidental in shapes {
                x += accidental.gap * size
                let accidentalSize = size * accidental.scale
                shape(accidental, CGPoint(x: x, y: origin.y - size * accidental.raise), accidentalSize)
                x += accidental.advance * accidentalSize
            }
            return x
        }
        x += layout.noteGap
        let accidentalSize = size * layout.accidentalScale
        let raised = origin.y - size * layout.accidentalRaise
        for accidental in accidentals {
            x += glyph(accidental, CGPoint(x: x, y: raised), accidentalSize)
        }
        return x
    }

    /// The width `setNote` sets a note in.
    private func width(of note: ChordSymbol.Note, size: CGFloat) -> CGFloat {
        let letter = textAdvance(note.step.name, size)
        guard note.alter != 0 else {
            return letter
        }
        let accidentals = SMuFLGlyph.accidentals(alter: note.alter)
        if let shapes = shapes(of: accidentals) {
            return letter + shapes.reduce(0) { $0 + size * ($1.gap + $1.advance * $1.scale) }
        }
        return letter + layout.noteGap + accidentals.reduce(0) { $0 + glyphAdvance($1, size * layout.accidentalScale) }
    }

    /// The document's outlines of the accidentals, when it prints all of them.
    private func shapes(of accidentals: [SMuFLGlyph]) -> [ChordLayout.AccidentalShape]? {
        let shapes = accidentals.compactMap { layout.accidentalShapes[$0] }
        return shapes.count == accidentals.count ? shapes : nil
    }

    /// Splits a suffix into runs of digits and runs of everything else: `maj7` into `maj` and `7`.
    private static func suffixParts(_ suffix: String) -> [String] {
        var parts: [String] = []
        for character in suffix {
            if let last = parts.last?.last, last.isWholeNumber == character.isWholeNumber {
                parts[parts.count - 1].append(character)
            } else {
                parts.append(String(character))
            }
        }
        return parts
    }
}

extension ChordLayout {
    /// The width `PageCanvas.draw(_:at:fontName:size:layout:)` gives a chord symbol, and the
    /// baseline of its lowest row relative to that of the root.
    func extent(
        of chord: ChordSymbol,
        fontName: String,
        size: CGFloat,
        musicFont: MusicFont
    ) -> (width: CGFloat, lowestBaseline: CGFloat) {
        let advance = { (text: String, size: CGFloat) in PageCanvas.textAdvance(of: text, fontName: fontName, size: size) }
        let setter = ChordSymbolSetter(
            text: { text, _, size in advance(text, size) },
            glyph: { glyph, _, size in musicFont.advance(of: glyph, size: size) },
            shape: { _, _, _ in },
            line: { _, _, _, _ in },
            textAdvance: advance,
            glyphAdvance: { musicFont.advance(of: $0, size: $1) },
            layout: self
        )
        return setter.set(chord, at: .zero, size: size)
    }

    /// The area `PageCanvas.draw(_:at:fontName:size:layout:)` paints for a chord symbol, on a page
    /// whose y grows downwards.
    func ink(
        of chord: ChordSymbol,
        at origin: CGPoint,
        fontName: String,
        size: CGFloat,
        musicFont: MusicFont
    ) -> CGPath {
        let area = CGMutablePath()
        let advance = { (text: String, size: CGFloat) in PageCanvas.textAdvance(of: text, fontName: fontName, size: size) }
        let setter = ChordSymbolSetter(
            text: { text, origin, size in
                area.addPath(PageCanvas.textOutline(of: text, at: origin, fontName: fontName, size: size))
                return advance(text, size)
            },
            glyph: { glyph, origin, size in
                area.addPath(musicFont.outline(of: glyph, at: origin, size: size))
                return musicFont.advance(of: glyph, size: size)
            },
            shape: { accidental, origin, size in
                area.addPath(accidental.outline.cgPath(), transform: CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: size, y: size))
            },
            line: { left, right, y, width in
                area.addRect(CGRect(x: left, y: y - width / 2, width: right - left, height: width))
            },
            textAdvance: advance,
            glyphAdvance: { musicFont.advance(of: $0, size: $1) },
            layout: self
        )
        _ = setter.set(chord, at: origin, size: size)
        return area
    }
}

extension PageCanvas {
    /// Draws a chord symbol the way a lead sheet prints it: the note letter in the text font, its
    /// accidental as a raised SMuFL glyph, the suffix in the sizes and rises of `layout`, and a bass
    /// note after a slash or under a bar.
    ///
    /// - Parameters:
    ///   - origin: The start of the baseline.
    ///   - fontName: A system font for the letters, such as `Times New Roman` or `Arial`.
    ///   - size: The size of the root letter in points.
    /// - Returns: The width drawn, from `origin.x` to the end of the widest row.
    @discardableResult
    func draw(_ chord: ChordSymbol, at origin: CGPoint, fontName: String, size: CGFloat, layout: ChordLayout = .standard) -> CGFloat {
        let setter = ChordSymbolSetter(
            text: { text, origin, size in self.drawText(text, at: origin, fontName: fontName, size: size) },
            glyph: { glyph, origin, size in
                self.draw(glyph, at: origin, size: size)
                return self.advance(of: glyph, size: size)
            },
            shape: { accidental, origin, size in
                let scale = CGAffineTransform(scaleX: size, y: size)
                var outline = accidental.outline.applying(scale)
                outline.color = self.ink
                self.draw(SharedShape(outline: outline, origin: .zero, key: "\(accidental.key) \(size)", glyph: accidental.glyph?.applying(scale)), at: origin)
            },
            line: { left, right, y, width in
                self.strokeLine(from: CGPoint(x: left, y: y), to: CGPoint(x: right, y: y), width: width)
            },
            textAdvance: { PageCanvas.textAdvance(of: $0, fontName: fontName, size: $1) },
            glyphAdvance: { self.advance(of: $0, size: $1) },
            layout: layout
        )
        return setter.set(chord, at: origin, size: size).width
    }
}
