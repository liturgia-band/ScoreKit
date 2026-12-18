/// The SMuFL glyphs the engraver draws, by their code point in the Standard Music Font Layout.
enum SMuFLGlyph: UInt32, CaseIterable {
    case noteheadWhole = 0xE0A2
    case noteheadHalf = 0xE0A3
    case noteheadBlack = 0xE0A4

    case augmentationDot = 0xE1E7

    case flag8thUp = 0xE240
    case flag8thDown = 0xE241
    case flag16thUp = 0xE242
    case flag16thDown = 0xE243

    case accidentalFlat = 0xE260
    case accidentalNatural = 0xE261
    case accidentalSharp = 0xE262
    case accidentalDoubleSharp = 0xE263
    case accidentalDoubleFlat = 0xE264
    case accidentalTripleSharp = 0xE265
    case accidentalTripleFlat = 0xE266

    /// The accidentals that together print an alteration in semitones, left to right: one glyph up
    /// to a triple sharp or flat, with triple ones in front beyond that.
    ///
    /// Triple accidentals are included because transposing a double sharp by an augmented interval
    /// can produce one.
    static func accidentals(alter: Int) -> [SMuFLGlyph] {
        var remaining = alter
        var glyphs: [SMuFLGlyph] = []
        while remaining > 3 {
            glyphs.append(.accidentalTripleSharp)
            remaining -= 3
        }
        while remaining < -3 {
            glyphs.append(.accidentalTripleFlat)
            remaining += 3
        }
        let last: SMuFLGlyph = switch remaining {
        case -3: .accidentalTripleFlat
        case -2: .accidentalDoubleFlat
        case -1: .accidentalFlat
        case 1: .accidentalSharp
        case 2: .accidentalDoubleSharp
        case 3: .accidentalTripleSharp
        default: .accidentalNatural
        }
        return glyphs + [last]
    }

    /// The flag for an eighth (`count` 1) or sixteenth note (`count` 2) on a stem up or down.
    static func flag(count: Int, stemUp: Bool) -> SMuFLGlyph? {
        switch (count, stemUp) {
        case (1, true): .flag8thUp
        case (1, false): .flag8thDown
        case (2, true): .flag16thUp
        case (2, false): .flag16thDown
        default: nil
        }
    }

    /// The notehead glyph for a notehead shape.
    static func notehead(_ notehead: Notehead) -> SMuFLGlyph {
        switch notehead {
        case .black: .noteheadBlack
        case .half: .noteheadHalf
        case .whole: .noteheadWhole
        }
    }

    /// The code point as a single UTF-16 unit; every SMuFL code point lies in the Basic Multilingual Plane.
    var utf16: UInt16 {
        UInt16(rawValue)
    }
}
