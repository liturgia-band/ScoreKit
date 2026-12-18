/// Why a PDF cannot be read or transposed as sheet music.
///
/// Each case is a property of the document, not a failure of the library, and can be shown to
/// whoever chose the file.
public enum ScoreDocumentError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The data is not a PDF, or the document is too damaged to open.
    case unreadablePDF
    /// The document is protected by a password.
    case locked
    /// The pages hold no staves drawn as vector lines: a scanned page, a photo, or plain text.
    case noNotation
    /// The pages hold staves, but the notes are set in a music font whose layout the reader does not
    /// know yet, or drawn without a music font at all.
    ///
    /// `fontNames` lists the music fonts whose glyphs went unrecognised, when the reader could tell
    /// them apart from text fonts; it is empty when no music font was found.
    case unsupportedMusicFont(fontNames: [String])
    /// The transposed PDF could not be written.
    case cannotWriteOutput

    /// A sentence describing the problem.
    public var description: String {
        switch self {
        case .unreadablePDF:
            "The file is not a readable PDF."
        case .locked:
            "The PDF is protected by a password."
        case .noNotation:
            "The PDF holds no sheet music drawn as vector graphics; scanned pages cannot be read."
        case .unsupportedMusicFont(let fontNames) where fontNames.isEmpty:
            "The sheet music in the PDF uses a music font that cannot be read yet."
        case .unsupportedMusicFont(let fontNames):
            "The sheet music in the PDF uses a music font that cannot be read yet (\(fontNames.joined(separator: ", ")))."
        case .cannotWriteOutput:
            "The transposed PDF could not be written."
        }
    }
}

extension ScoreDocumentError {
    init(_ error: PDFContentError) {
        switch error {
        case .unreadable: self = .unreadablePDF
        case .locked: self = .locked
        }
    }

    init(_ error: ScoreReadingError) {
        switch error {
        case .noStaves:
            self = .noNotation
        case .noMusicFont:
            self = .unsupportedMusicFont(fontNames: [])
        case .noNotesRecognized(_, let unknownGlyphs):
            var names: [String] = []
            for glyph in unknownGlyphs where !names.contains(glyph.fontName) {
                names.append(glyph.fontName)
            }
            self = .unsupportedMusicFont(fontNames: names)
        }
    }
}
