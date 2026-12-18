import Foundation

/// Sheet music read from a vector PDF, ready to be transposed.
///
/// This is the way in for an app: create a document from the bytes of a PDF exported by notation
/// software, look at `score` (and `score.diagnostics`, to judge how well the sheet was read), and
/// ask for a transposed PDF. Transposing keeps the original pages and redraws only what changes,
/// so titles, lyrics, spacing and line breaks stay exactly as they were.
///
/// ```swift
/// let document = try ScoreDocument(pdf: data)
/// let transposed = try document.transposed(by: 2)   // up a whole tone
/// ```
///
/// A document is an immutable value and can be passed between tasks. Reading and transposing run
/// synchronously and take a noticeable moment for a long score, so call them off the main actor.
public struct ScoreDocument: Sendable {
    /// The notation as read from the pages.
    public let score: Score
    /// The original PDF.
    let pdf: Data
    /// The glyphs and paths of every page, which the transposer needs besides the score.
    let pages: [PageContent]

    /// Reads the sheet music in a PDF.
    ///
    /// - Throws: `ScoreDocumentError` when the data is no readable PDF or holds no notation the
    ///   reader understands.
    public init(pdf data: Data) throws(ScoreDocumentError) {
        let pages: [PageContent]
        do {
            pages = try PDFContentExtractor.pages(of: data)
        } catch {
            throw ScoreDocumentError(error)
        }
        do {
            score = try ScoreReader().read(pages)
        } catch {
            throw ScoreDocumentError(error)
        }
        pdf = data
        self.pages = pages
    }

    /// The key signature in force on the first staff.
    public var keySignature: KeySignature {
        KeySignature(clamping: score.staves.first?.fifths ?? 0)
    }

    /// The key signature the first staff gets when the score is transposed by `semitones`.
    public func keySignature(transposedBy semitones: Int) -> KeySignature {
        keySignature.transposed(by: transposition(by: semitones))
    }

    /// A new PDF with the score transposed by a number of semitones, up for positive values.
    ///
    /// The interval is spelled so that the new key has the fewest sharps or flats (see
    /// `Transposition.init(semitones:from:)`); where the key changes, each key is spelled on its own,
    /// so that the key signatures, notes and chord symbols of every part of the score agree with
    /// each other. Zero semitones returns the original PDF unchanged.
    ///
    /// Use `transpose(by:)` to learn whether everything could be fitted.
    ///
    /// - Throws: `ScoreDocumentError.cannotWriteOutput` when the PDF could not be written.
    public func transposed(by semitones: Int) throws(ScoreDocumentError) -> Data {
        try transpose(by: semitones).pdf
    }

    /// The score transposed by a number of semitones, as `transposed(by:)` does, with a warning for
    /// every staff where the new notation could not be fitted without drawing over something.
    ///
    /// Where a new key signature needs more room, the start of its line is respaced; where moved
    /// notes reach into the chord symbols or the lyrics, those move away. A warning means that this
    /// was not enough on that staff.
    ///
    /// - Throws: `ScoreDocumentError.cannotWriteOutput` when the PDF could not be written.
    public func transpose(by semitones: Int) throws(ScoreDocumentError) -> TranspositionResult {
        guard semitones != 0 else {
            return TranspositionResult(pdf: pdf, warnings: [])
        }
        let transposer = Transposer(score: score, pages: pages, semitones: semitones)
        do {
            return try transposer.render(pdf)
        } catch {
            throw .cannotWriteOutput
        }
    }

    private func transposition(by semitones: Int) -> Transposition {
        Transposition(semitones: semitones, from: keySignature)
    }
}
