import CoreGraphics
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

    /// The size of each page as a viewer shows it, in points, as `PageContent.size`.
    public var pageSizes: [CGSize] {
        pages.map(\.size)
    }

    /// The key signature in force on the first staff.
    public var keySignature: KeySignature {
        KeySignature(clamping: score.staves.first?.fifths ?? 0)
    }

    /// The keys of the score in order: that of the first staff, then every change of key.
    public var keyRegions: [KeyRegion] {
        score.keyRegions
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
        try transpose(KeyTransposition(semitones: semitones))
    }

    /// The score transposed so that the first key becomes exactly `key`, as `transpose(by:)` does
    /// otherwise.
    ///
    /// The signature passed decides the spelling: six sharps or six flats, C-sharp or D-flat major.
    /// Later keys move by the same number of semitones, each spelled with the fewest sharps or flats
    /// and, between two spellings with as many, with sharps when `key` has sharps and flats when it
    /// has flats. The first key itself returns the original PDF unchanged.
    ///
    /// - Throws: `ScoreDocumentError.cannotWriteOutput` when the PDF could not be written.
    public func transpose(to key: KeySignature, direction: TranspositionDirection = .nearest) throws(ScoreDocumentError) -> TranspositionResult {
        try transpose(KeyTransposition(from: keySignature, to: key, direction: direction))
    }

    /// The semitones `transpose(to:direction:)` moves the score by to reach `key`; positive is up.
    public func semitones(to key: KeySignature, direction: TranspositionDirection = .nearest) -> Int {
        KeyTransposition.semitones(from: keySignature, to: key, direction: direction)
    }

    private func transpose(_ keys: KeyTransposition) throws(ScoreDocumentError) -> TranspositionResult {
        guard !keys.isIdentity else {
            return original
        }
        let transposer = Transposer(score: score, pages: pages, keys: keys)
        do {
            return try transposer.render(pdf)
        } catch {
            throw .cannotWriteOutput
        }
    }

    /// The original PDF, with its chord symbols, staves and keys where they stand.
    private var original: TranspositionResult {
        TranspositionResult(
            pdf: pdf,
            warnings: [],
            chords: score.staves.enumerated().flatMap { staffIndex, staff in
                staff.chords.enumerated().map { chordIndex, chord in
                    TransposedChord(
                        staffIndex: staffIndex,
                        staffChordIndex: chordIndex,
                        pageIndex: staff.pageIndex,
                        symbol: chord.symbol,
                        text: chord.text,
                        bounds: chord.bounds
                    )
                }
            },
            staves: score.staves.enumerated().map { index, staff in
                TransposedStaff(staffIndex: index, pageIndex: staff.pageIndex, barlinePositions: staff.barlinePositions)
            },
            keyRegions: score.keyRegions
        )
    }

    private func transposition(by semitones: Int) -> Transposition {
        Transposition(semitones: semitones, from: keySignature)
    }
}
