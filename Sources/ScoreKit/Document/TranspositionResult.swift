import Foundation

/// A transposed PDF and what the transposer could not resolve in it.
public struct TranspositionResult: Sendable {
    /// The transposed PDF.
    public var pdf: Data
    /// Places where the new notation could not be fitted without drawing over something, in page
    /// order. Empty when the transposition went cleanly.
    public var warnings: [TranspositionWarning]

    /// Creates a result from a PDF and its warnings.
    public init(pdf: Data, warnings: [TranspositionWarning]) {
        self.pdf = pdf
        self.warnings = warnings
    }
}

/// Something on one staff that the transposed notation could not be fitted around.
public struct TranspositionWarning: Sendable, Hashable {
    /// What could not be fitted.
    public enum Kind: Sendable, Hashable {
        /// The new key signature needed more room than respacing the start of the line could make;
        /// its accidentals stand closer together than usual.
        case keySignatureDoesNotFit
        /// Moved notes reach into the chord symbols above the staff, and the row could not be raised
        /// far enough without running into what is above it.
        case chordsNotCleared
        /// Moved notes reach into the lyrics below the staff, and the lyrics could not be lowered far
        /// enough without running into what is below them.
        case lyricsNotCleared
        /// Moved notes reach into text, dynamics or lines that stand on their own above or below
        /// a staff, and these could not move far enough without running into what lies beyond them.
        case directionsNotCleared
        /// A tie or beam joins notes on both sides of a key change, and the two keys are transposed
        /// by different step counts, so the notes it joins no longer stand where it can join them.
        case keyChangeSplitsJoinedNotes
    }

    /// What could not be fitted.
    public var kind: Kind
    /// Zero-based index of the page.
    public var pageIndex: Int
    /// Index of the staff in `Score.staves`.
    public var staffIndex: Int

    /// Creates a warning.
    public init(kind: Kind, pageIndex: Int, staffIndex: Int) {
        self.kind = kind
        self.pageIndex = pageIndex
        self.staffIndex = staffIndex
    }
}
