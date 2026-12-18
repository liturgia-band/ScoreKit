import CoreGraphics
import Foundation
@testable import ScoreKit

/// What the transposer plans for each page of a document, in a form a person can read and a test
/// can compare: the marks it draws by kind, the stems it turns, the measures it respaces, the rows
/// it moves and the warnings it gives. Positions are in points, rounded to hundredths.
struct PlanSummary: Codable, Equatable {
    struct Page: Codable, Equatable {
        /// Where each kind of mark is drawn: `x,y` of the origin for symbols and text, the ends
        /// for lines, the ink box for paths and chord symbols set in a system face.
        var marks: [String: [String]]
        /// Every stem that changes direction: staff, x, top and bottom, and its new direction.
        var flippedStems: [String]
        /// Every respaced system: its extent, and the span of the page the map moves.
        var respacedSystems: [String]
        /// Every chord row raised and every lyric line lowered, with the distance.
        var movedRows: [String]
        var warnings: [String]
    }

    var pages: [Page]

    init(plans: [PagePlan], warnings: [TranspositionWarning], musicFont: MusicFont) {
        pages = plans.enumerated().map { pageIndex, plan in
            var marks: [String: [String]] = [:]
            for drawn in plan.erasure.edit.marks {
                let (kind, position) = Self.describe(drawn, musicFont: musicFont)
                marks[kind, default: []].append(position)
            }
            for kind in marks.keys {
                marks[kind]?.sort()
            }
            let flipped = plan.transpositions.flatMap { index, transposition in
                transposition.stemLayout.stems.values.filter(\.isFlipped).map { stem in
                    "staff \(index): x \(Self.format(stem.x)), \(Self.format(stem.top))-\(Self.format(stem.bottom)), \(stem.isUp ? "up" : "down")"
                }
            }
            let respaced = plan.respacings.flatMap { respacing in
                respacing.map.spans.map { span in
                    "y \(Self.format(respacing.top))-\(Self.format(respacing.bottom)): " + Self.describe(span)
                }
            }
            let rows = plan.rows.raises.map { "staff \($0.key): chords up \(Self.format($0.value))" }
                + plan.rows.drops.map { "staff \($0.key): lyrics down \(Self.format($0.value))" }
            return Page(
                marks: marks,
                flippedStems: flipped.sorted(),
                respacedSystems: respaced.sorted(),
                movedRows: rows.sorted(),
                warnings: warnings.filter { $0.pageIndex == pageIndex }.map { "staff \($0.staffIndex): \($0.kind)" }.sorted()
            )
        }
    }

    private static let symbolNames = Set(SMuFLGlyph.allCases.map { "\($0)" })

    private static func describe(_ drawn: PageEdit.DrawnMark, musicFont: MusicFont) -> (kind: String, position: String) {
        func point(_ point: CGPoint) -> String {
            "\(format(point.x)),\(format(point.y))"
        }
        func box(_ mark: PageEdit.Mark) -> String {
            guard let box = PageEdit.inkBox(of: mark, musicFont: musicFont) else {
                return "none"
            }
            return "\(point(CGPoint(x: box.minX, y: box.minY)))-\(point(CGPoint(x: box.maxX, y: box.maxY)))"
        }
        switch drawn.mark {
        case let .glyph(symbol, origin, _):
            return ("Bravura \(symbol)", point(origin))
        case let .line(start, end, _):
            return (drawn.isLedgerLine ? "ledger line" : "line", "\(point(start))-\(point(end))")
        case .path:
            return ("path", box(drawn.mark))
        case let .chord(_, _, fontName, _, _):
            return ("chord in \(fontName)", box(drawn.mark))
        case let .shape(shape, origin):
            let name = shape.key.split(separator: " ").first.map(String.init) ?? ""
            return (symbolNames.contains(name) ? "document \(name)" : "outline in \(name)", point(origin))
        }
    }

    /// A span that opens a line as `x start-end, content from contentStart shifted shift`, any other
    /// as its knots.
    private static func describe(_ span: HorizontalMap.Span) -> String {
        let knots = span.knots
        if knots.count == 3, knots[0].shift == knots[1].shift, knots[2].shift == 0 {
            return "x \(format(knots[0].x))-\(format(knots[2].x)), content from \(format(knots[1].x)) shifted \(format(knots[0].shift))"
        }
        return "knots " + knots.map { "\(format($0.x)) by \(format($0.shift))" }.joined(separator: ", ")
    }

    private static func format(_ value: CGFloat) -> String {
        format(Double(value))
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", (value * 100).rounded() / 100 + 0)
    }
}
