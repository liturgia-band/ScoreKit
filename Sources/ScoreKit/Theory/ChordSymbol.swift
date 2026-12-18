/// A chord symbol as it is printed above a staff: a root, a free-form suffix and an optional bass note.
///
/// Accidentals are written with the ASCII letters `b` and `#`: `Bb`, `F#m7`, `C7/G`.
public struct ChordSymbol: Sendable, Codable, Hashable, CustomStringConvertible {
    /// A note name without an octave.
    public struct Note: Sendable, Codable, Hashable, CustomStringConvertible {
        /// The letter.
        public var step: Step
        /// -1 for a flat, 1 for a sharp, 0 for a natural.
        public var alter: Int

        /// Creates a note name, natural unless `alter` says otherwise.
        public init(step: Step, alter: Int = 0) {
            self.step = step
            self.alter = alter
        }

        /// The name as printed in a chord symbol, such as `Bb` or `F#`.
        public var description: String {
            step.name + (alter < 0 ? String(repeating: "b", count: -alter) : String(repeating: "#", count: alter))
        }
    }

    /// The note the chord is built on.
    public var root: Note
    /// Everything between the root and the bass note, such as `m7`, `sus4`, `maj7` or `ma7`. Empty for a major triad.
    public var suffix: String
    /// The bass note after a slash, as in `C/G`.
    public var bass: Note?

    /// Creates a chord symbol from its parts.
    public init(root: Note, suffix: String = "", bass: Note? = nil) {
        self.root = root
        self.suffix = suffix
        self.bass = bass
    }

    /// Parses a chord symbol, or returns `nil` when the text is something else, such as a section label.
    /// A triangle (`Δ`) for a major seventh counts as part of the suffix.
    public init?(_ text: String) {
        let pattern = /([A-G])([b#]?)((?:maj|ma|min|dim|aug|sus|add|m|M|[0-9]|[b#][0-9]|\(|\)|\+|-|o|\u{394}|\u{2206})*)(?:\/([A-G])([b#]?))?/
        guard let match = text.wholeMatch(of: pattern), let root = Note(letter: match.1, accidental: match.2) else {
            return nil
        }
        self.root = root
        self.suffix = String(match.3)
        if let letter = match.4, let accidental = match.5 {
            self.bass = Note(letter: letter, accidental: accidental)
        } else {
            self.bass = nil
        }
    }

    /// The symbol as text, such as `F#m7/C#`, which `init?(_:)` parses back.
    public var description: String {
        root.description + suffix + (bass.map { "/" + $0.description } ?? "")
    }
}

extension ChordSymbol.Note {
    fileprivate init?(letter: Substring, accidental: Substring) {
        guard let step = Step.allCases.first(where: { $0.name == letter }) else {
            return nil
        }
        self.init(step: step, alter: accidental == "b" ? -1 : accidental == "#" ? 1 : 0)
    }
}
