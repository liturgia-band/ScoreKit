/// Room made between the staves of a page whose rows cannot clear the moved notation.
extension Transposer {
    /// How a page is painted: the plan of its edits, and the bands its original content moves in.
    struct PageLayout {
        var plan: PagePlan
        /// The score the plan was made for: this one, or the page read again as the bands move it.
        var score: Score
        var bands: PageBands
        /// How many points of room the rows wanted, with their least clearances, that the page
        /// could not give.
        var missingRoom: Double
    }

    /// How a page is laid out and painted over, or `nil` for a page the score has no staff on.
    ///
    /// A page whose chord rows, lyrics or directions cannot clear the moved notation is cut into
    /// bands between its staves that move apart by the room the rows want, taken from the free
    /// space the page has (`VerticalRoom`). The page is read again as it looks then and planned
    /// anew, a few times over, until the rows want no more room. Where the page has too little for
    /// the full clearances, the rows get the room for the least. Every other page keeps its layout.
    func layout(ofPage pageIndex: Int, musicFont: MusicFont) -> PageLayout? {
        guard let plan = plan(ofPage: pageIndex, musicFont: musicFont) else {
            return nil
        }
        var layout = PageLayout(plan: plan, score: score, bands: .identity, missingRoom: 0)
        guard Self.wantsRoom(plan) else {
            return layout
        }
        let page = pages[pageIndex]
        let room = VerticalRoom(
            page: page,
            staves: score.staves.indices.filter { score.staves[$0].pageIndex == pageIndex }.map { ($0, score.staves[$0]) }
        )
        var wanted: [Int: Double] = [:]
        var current = plan
        for _ in 0..<Self.maximumRoomRounds {
            func adding(_ more: [RowMoves.Gap: Double]) -> [Int: Double] {
                var total = wanted
                for (gap, amount) in more {
                    if let position = room.position(of: gap) {
                        total[position, default: 0] += amount
                    }
                }
                return total
            }
            // The room for the full clearances where the page has it, else for the least.
            var next = adding(current.rows.wantedRoom)
            var (bands, missing) = room.bands(opening: next)
            if missing > 0 {
                next = adding(current.rows.leastRoom)
                (bands, missing) = room.bands(opening: next)
            }
            guard next != wanted, !bands.isIdentity, bands != layout.bands else {
                break
            }
            wanted = next
            var movedPages = pages
            movedPages[pageIndex] = bands.moved(page)
            guard let score = try? ScoreReader().read(movedPages) else {
                break
            }
            let moved = Transposer(score: score, pages: movedPages, keys: keys)
            guard let movedPlan = moved.plan(ofPage: pageIndex, musicFont: musicFont) else {
                break
            }
            layout = PageLayout(plan: movedPlan, score: score, bands: bands, missingRoom: missing)
            current = movedPlan
            if movedPlan.rows.wantedRoom.isEmpty {
                break
            }
        }
        return layout
    }

    /// Rows are moved apart at most this many times on one page.
    private static let maximumRoomRounds = 4

    /// Whether a plan leaves chord rows, lyrics or directions that could not clear the notation.
    private static func wantsRoom(_ plan: PagePlan) -> Bool {
        !plan.rows.wantedRoom.isEmpty
            && plan.warnings.contains { [.chordsNotCleared, .lyricsNotCleared, .directionsNotCleared].contains($0.kind) }
    }
}
