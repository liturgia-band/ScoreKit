import CoreGraphics
import Foundation

/// A transposed PDF, what the transposer could not resolve in it, and where things now stand on
/// its pages.
public struct TranspositionResult: Sendable {
    /// The transposed PDF.
    public var pdf: Data
    /// Places where the new notation could not be fitted without drawing over something, in page
    /// order. Empty when the transposition went cleanly.
    public var warnings: [TranspositionWarning]
    /// Every chord symbol as it stands in the transposed PDF, in the order of the original: staves
    /// in `Score.staves` order, within a staff in `Staff.chords` order.
    public var chords: [TransposedChord]
    /// One entry per staff of `Score.staves`, same order.
    public var staves: [TransposedStaff]
    /// The keys of the result, in order.
    public var keyRegions: [KeyRegion]

    /// Creates a result from a PDF, its warnings and what moved on its pages.
    public init(
        pdf: Data,
        warnings: [TranspositionWarning],
        chords: [TransposedChord] = [],
        staves: [TransposedStaff] = [],
        keyRegions: [KeyRegion] = []
    ) {
        self.pdf = pdf
        self.warnings = warnings
        self.chords = chords
        self.staves = staves
        self.keyRegions = keyRegions
    }
}

/// A chord symbol as it stands in a transposed PDF.
public struct TransposedChord: Sendable, Equatable {
    /// Index of its staff in `Score.staves`.
    public var staffIndex: Int
    /// Index in `Staff.chords`, which `MeasureChord.staffChordIndex` also holds.
    public var staffChordIndex: Int
    /// Zero-based index of the page.
    public var pageIndex: Int
    /// The transposed symbol.
    public var symbol: ChordSymbol
    /// The symbol as printed, with accidentals written `b` and `#`, as `PlacedChord.text`.
    public var text: String
    /// The ink box of what is drawn on the transposed page, in the space of `PlacedChord.bounds`.
    public var bounds: CGRect

    /// Creates a transposed chord symbol.
    public init(staffIndex: Int, staffChordIndex: Int, pageIndex: Int, symbol: ChordSymbol, text: String, bounds: CGRect) {
        self.staffIndex = staffIndex
        self.staffChordIndex = staffChordIndex
        self.pageIndex = pageIndex
        self.symbol = symbol
        self.text = text
        self.bounds = bounds
    }
}

/// Where a staff stands in a transposed PDF.
public struct TransposedStaff: Sendable, Equatable {
    /// Index of the staff in `Score.staves`.
    public var staffIndex: Int
    /// Zero-based index of the page.
    public var pageIndex: Int
    /// How many points the staff moved down the page; 0 unless the page needed room between its
    /// staves.
    public var verticalOffset: Double
    /// The new x of each of `Staff.barlinePositions`, same count and order.
    public var barlinePositions: [Double]
    /// How the start of the staff's system, or the measures around a key change, were respaced.
    var map: HorizontalMap

    /// Creates the place of a staff whose content keeps its x.
    public init(staffIndex: Int, pageIndex: Int, verticalOffset: Double = 0, barlinePositions: [Double]) {
        self.init(staffIndex: staffIndex, pageIndex: pageIndex, verticalOffset: verticalOffset, barlinePositions: barlinePositions, map: .identity)
    }

    init(staffIndex: Int, pageIndex: Int, verticalOffset: Double, barlinePositions: [Double], map: HorizontalMap) {
        self.staffIndex = staffIndex
        self.pageIndex = pageIndex
        self.verticalOffset = verticalOffset
        self.barlinePositions = barlinePositions
        self.map = map
    }

    /// Where an x of the original staff stands now.
    public func x(ofOriginal x: Double) -> Double {
        map.x(x)
    }
}

/// A stretch of a score in one key.
public struct KeyRegion: Sendable, Equatable {
    /// The key signature in force.
    public var keySignature: KeySignature
    /// Index in `Score.staves` of the staff of the top part on which the region starts.
    public var staffIndex: Int
    /// x where the region starts on that staff: its left edge, or the barline of a key change
    /// within the line.
    public var x: Double
    /// Index in `Score.measures` of the first measure of the region, when it has one.
    public var firstMeasureIndex: Int?

    /// Creates a key region.
    public init(keySignature: KeySignature, staffIndex: Int, x: Double, firstMeasureIndex: Int? = nil) {
        self.keySignature = keySignature
        self.staffIndex = staffIndex
        self.x = x
        self.firstMeasureIndex = firstMeasureIndex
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
