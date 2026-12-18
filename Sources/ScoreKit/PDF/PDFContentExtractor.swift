import CoreGraphics
import Foundation

/// Why a PDF could not be read.
public enum PDFContentError: Error, Equatable, Sendable {
    /// The data is not a PDF, or the document is too damaged to open.
    case unreadable
    /// The document is encrypted and cannot be opened without a password.
    case locked
}

/// Reads the glyphs and vector paths of every page of a PDF.
///
/// Meant for PDFs exported by notation software, where notes are glyphs of a music font and staff
/// lines, stems and beams are vector paths. The result is close to what MuPDF reports for the
/// same document (`get_text("rawdict")` and `get_drawings()` in PyMuPDF), except that glyphs come
/// in content stream order and no spaces are made up between words (the reader infers word spaces
/// from the gaps between glyphs drawn one after the other).
///
/// Uses CoreGraphics only. Every call keeps its own state, so documents can be read concurrently.
public enum PDFContentExtractor {
    /// The content of every page of `document`, in page order.
    ///
    /// An encrypted document is unlocked with the empty password if it is not unlocked yet.
    public static func pages(of document: CGPDFDocument) throws(PDFContentError) -> [PageContent] {
        if !document.isUnlocked, !document.unlockWithPassword("") {
            throw .locked
        }
        guard document.numberOfPages > 0 else { return [] }
        return (1...document.numberOfPages).map { number in
            document.page(at: number).map(content(of:)) ?? PageContent(size: .zero, glyphs: [], paths: [])
        }
    }

    /// The content of every page of the PDF in `data`, in page order.
    public static func pages(of data: Data) throws(PDFContentError) -> [PageContent] {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else {
            throw .unreadable
        }
        return try pages(of: document)
    }

    private static func content(of page: CGPDFPage) -> PageContent {
        let geometry = PageGeometry(page: page)
        let interpreter = ContentStreamInterpreter(
            pageTransform: geometry.transform,
            pageBounds: CGRect(origin: .zero, size: geometry.size)
        )
        let contentStream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(contentStream) }
        interpreter.run(contentStream)
        return PageContent(size: geometry.size, glyphs: interpreter.glyphs, paths: interpreter.paths)
    }
}

/// The visible area of a page and the transform from PDF user space to the space of
/// `PageContent`: origin at the top-left corner of the crop box as displayed, y down, with the
/// page's `/Rotate` (clockwise) applied.
struct PageGeometry {
    let size: CGSize
    let transform: CGAffineTransform

    init(page: CGPDFPage) {
        // CoreGraphics already clips the crop box to the media box.
        let box = page.getBoxRect(.cropBox).standardized
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        switch rotation {
        case 90:
            size = CGSize(width: box.height, height: box.width)
            transform = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: -box.minY, ty: -box.minX)
        case 180:
            size = box.size
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: box.maxX, ty: -box.minY)
        case 270:
            size = CGSize(width: box.height, height: box.width)
            transform = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: box.maxY, ty: box.maxX)
        default:
            size = box.size
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX, ty: box.maxY)
        }
    }
}
