import CoreGraphics
import Foundation

/// Why a PDF could not be overlaid.
enum PDFOverlayError: Error, Equatable {
    case unreadableDocument
    case lockedDocument
    case unreadablePage(index: Int)
    case cannotCreateOutput
}

/// Draws on top of the pages of an existing PDF and writes the result as a new PDF.
///
/// Each output page is the visible part of the original page (its crop box, turned upright as the
/// page's `/Rotate` asks), drawn as vector content, with the drawing for that page on top. The output
/// page's media box is exactly that visible area, so the canvas coordinates match `PageContent`:
/// origin at the top-left corner of what a viewer shows, y growing downwards.
///
/// Annotations, links and form fields of the original are not carried over; `CGContext.drawPDFPage`
/// draws only the page contents.
enum PDFOverlay {
    /// What is painted on one page: the original page, in bands that may move up or down, and a
    /// drawing on top of it.
    struct Page {
        var bands: PageBands
        /// Paints on the page. It runs synchronously and must not keep the canvas.
        var draw: (PageCanvas) -> Void
    }

    /// Returns a copy of `pdf` with every page drawn as `page` says: its original content in bands
    /// that move as `PageBands` describes, with a drawing on top.
    ///
    /// - Parameter page: Called once per page, in order, with the page's zero-based index and the
    ///   music font drawings use; `nil` leaves the page as it is.
    static func render(_ pdf: Data, page planned: (Int, MusicFont) throws -> Page?) throws -> Data {
        guard let provider = CGDataProvider(data: pdf as CFData), let document = CGPDFDocument(provider) else {
            throw PDFOverlayError.unreadableDocument
        }
        // As `PDFContentExtractor` does, open a document whose only password is the empty one.
        guard document.isUnlocked || document.unlockWithPassword("") else {
            throw PDFOverlayError.lockedDocument
        }
        let musicFont = try MusicFont()
        let documentFonts = DocumentFonts()
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else {
            throw PDFOverlayError.cannotCreateOutput
        }

        for index in 0..<document.numberOfPages {
            // CGPDFDocument numbers pages from one.
            guard let page = document.page(at: index + 1) else {
                throw PDFOverlayError.unreadablePage(index: index)
            }
            let size = visibleSize(of: page)
            var mediaBox = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &mediaBox)

            let plan = try planned(index, musicFont)
            if let bands = plan?.bands, !bands.isIdentity {
                // The page is drawn once into a layer, which the output embeds once however often
                // it is shown, rather than once per band.
                guard let layer = CGLayer(context, size: size, auxiliaryInfo: nil), let layerContext = layer.context else {
                    throw PDFOverlayError.cannotCreateOutput
                }
                concatenateUpright(page, in: layerContext, size: size)
                layerContext.drawPDFPage(page)
                for band in bands.bands(width: size.width, height: size.height) {
                    context.saveGState()
                    draw(layer, in: context, size: size, clip: band.area, transform: CGAffineTransform(translationX: 0, y: band.offset))
                    context.restoreGState()
                }
                for seam in bands.seams {
                    // The strip along the cut, stretched over the room the cut opens.
                    let (source, target) = (seam.source, seam.target)
                    let transform = CGAffineTransform(translationX: 0, y: target.lowerBound)
                        .scaledBy(x: 1, y: (target.upperBound - target.lowerBound) / (source.upperBound - source.lowerBound))
                        .translatedBy(x: 0, y: -source.lowerBound)
                    let visible = CGRect(x: seam.left, y: target.lowerBound, width: seam.right - seam.left, height: target.upperBound - target.lowerBound)
                    context.saveGState()
                    draw(layer, in: context, size: size, clip: CGPath(rect: visible, transform: nil), transform: transform)
                    context.restoreGState()
                }
            } else {
                context.saveGState()
                concatenateUpright(page, in: context, size: size)
                context.drawPDFPage(page)
                context.restoreGState()
            }

            if let plan {
                context.saveGState()
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                plan.draw(PageCanvas(context: context, size: size, musicFont: musicFont, documentFonts: documentFonts))
                context.restoreGState()
            }

            context.endPage()
        }
        context.closePDF()
        return output as Data
    }

    /// Draws the visible part of the original page, as vector content held by `layer`, through
    /// `transform` in the page space of `PageContent` (y down), showing only what falls in `clip` there.
    private static func draw(_ layer: CGLayer, in context: CGContext, size: CGSize, clip: CGPath, transform: CGAffineTransform) {
        // From page space (y down) to the context's space (y up).
        let flip = CGAffineTransform(translationX: 0, y: size.height).scaledBy(x: 1, y: -1)
        context.concatenate(flip)
        context.addPath(clip)
        context.clip()
        context.concatenate(transform)
        context.concatenate(flip.inverted())
        context.draw(layer, at: .zero)
    }

    /// Moves the crop box to the origin, applies the page's own rotation and clips to the crop box;
    /// at an identical target size the transform does not scale.
    private static func concatenateUpright(_ page: CGPDFPage, in context: CGContext, size: CGSize) {
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.clip(to: page.getBoxRect(.cropBox))
    }

    /// The size of the page as a viewer shows it: the crop box, with width and height swapped for a
    /// page turned a quarter or three quarters.
    private static func visibleSize(of page: CGPDFPage) -> CGSize {
        // Core Graphics already falls back to the media box and clips the crop box to it.
        let box = page.getBoxRect(.cropBox).standardized
        let quarterTurns = (page.rotationAngle / 90 % 4 + 4) % 4
        return quarterTurns.isMultiple(of: 2) ? box.size : CGSize(width: box.height, height: box.width)
    }
}
