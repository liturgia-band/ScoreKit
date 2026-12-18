import CoreGraphics

import CoreGraphics

/// Room for wider key signatures in a system: how the system is respaced, and how close the
/// accidentals stand when even that is not enough.
///
/// The staff that needs the most room decides for all staves of the system, so that joined staves
/// stay aligned. At the start of the system and after a key change inside it, what follows the key
/// signature directly (time signature, an opening repeat sign) moves by the full amount, and the
/// rest of the measure is compressed so that its barline stays. A key signature after the last
/// barline, which announces the key of the next line, gets its room the other way round: the
/// measures before it are compressed, so that the final barline and the key signature move left.
/// When that would compress the measure below `preferredCompression` (`minimumCompression` when
/// nothing else keeps the lyrics apart), or push lyric syllables closer together than `lyricGap`
/// allows, the next measure is compressed along with it, and so on
/// up to the next span or the end of the line. When even all of that cannot be compressed far
/// enough, the key signature gets as much room as `minimumCompression` allows and its accidentals
/// move closer together; the lyric limit alone never leads to that.
struct SystemRespacing {
    /// The respacing, `HorizontalMap.identity` when the new key signatures fit.
    private(set) var map = HorizontalMap.identity
    /// The distance between the accidentals of the key signatures at the start of the system as a
    /// share of the usual one.
    private(set) var keySpacing = 1.0
    /// The same for the key changes of each staff, by index in `Score.staves`, in the order of
    /// `Staff.keyChanges`.
    private(set) var keyChangeSpacings: [Int: [Double]] = [:]
    /// Indices in `Score.staves` of the staves whose key signature had to be squeezed.
    private(set) var squeezedStaves: [Int] = []
    /// Top and bottom of the part of the page the respacing applies to: the staves with their chord
    /// symbols and lyrics.
    private(set) var top = 0.0
    private(set) var bottom = 0.0

    /// A measure is compressed to no less than this share of its width...
    static let minimumCompression = 0.6
    /// ...and preferably to no less than this share, for which more measures are compressed along.
    private static let preferredCompression = 0.8
    /// The new key signature keeps at most this many line spacings from what follows it, or less
    /// when the original kept less.
    private static let preferredGap = 1.0
    /// The compressed part ends this far (points) before its barline, so that the barline stays as it is.
    private static let barlineClearance = 1.0
    /// What lies within this many line spacings above or below a staff counts as on it.
    private static let staffReach = 0.5
    /// The respaced part of the page reaches this many line spacings beyond the outer staves.
    private static let systemReach = 3.0
    /// The header (time signature, opening repeat sign) ends within this many line spacings of the key signature.
    private static let headerLength = 6.0
    /// A key signature that runs this many line spacings or less into what follows it only takes
    /// some of the gap; nothing is respaced.
    private static let tolerableOverlap = 0.3
    /// Lyric syllables keep at least this many line spacings between them, or what they had when
    /// that was less.
    private static let lyricGap = 0.5
    /// Key changes of joined staves within this distance (points) of each other stand at one barline.
    private static let barlineTolerance = 2.0

    /// What one key signature of one staff needs.
    private struct Need {
        var staffIndex: Int
        /// Index in `Staff.keyChanges`; `nil` for the key signature at the start of the staff.
        var changeIndex: Int?
        /// The barline a key change follows.
        var barline = 0.0
        var placement: StaffTransposition.KeySignaturePlacement
        /// Where the moving part may start: the right edge of the clef, or the start of a key change.
        var clefEnd: Double
        /// The left edge of the first thing after the old key signature; for a key signature after
        /// the last barline, the end of the staff.
        var next: Double
        /// The room the new key signature keeps from it.
        var gap: Double
        /// The right edge of the time signature or opening repeat sign; `next` when there is none.
        var headerEnd: Double
        /// The barlines the moving part may end at: those after it, or for a key signature after
        /// the last barline, those before it, nearest first.
        var barlines: [Double]

        var shift: Double {
            placement.end + gap - next
        }
    }

    /// - Parameters:
    ///   - staves: The staves of the system, top to bottom, with their indices in `Score.staves`,
    ///     transposed without respacing.
    ///   - staffLines: Indices in `page.paths` of the staff lines.
    init(staves: [(index: Int, transposition: StaffTransposition)], page: PageContent, staffLines: Set<Int>) {
        guard let first = staves.first?.transposition.staff, let last = staves.last?.transposition.staff else {
            return
        }
        top = first.lines.top - Self.systemReach * first.lines.spacing
        bottom = last.lines.bottom + Self.systemReach * last.lines.spacing
        for (_, transposition) in staves {
            let staff = transposition.staff
            let chordTops = staff.chords.flatMap(\.glyphs).compactMap { $0.outline.map { Double($0.bounds.minY) } }
            top = min(top, (chordTops.min() ?? top) - 1)
            bottom = max(bottom, (staff.lyrics.map(\.y).max() ?? bottom) + staff.lines.spacing)
        }
        let lyrics = Self.lyricRows(of: staves.map(\.transposition.staff))

        // The key changes of the system, grouped by the barline they follow.
        var changeNeeds: [[Need]] = []
        var announcing: [Need] = []
        for (index, transposition) in staves {
            let staff = transposition.staff
            let placements = transposition.keyChangePlacements()
            for (changeIndex, change) in staff.keyChanges.enumerated() where placements.indices.contains(changeIndex) {
                if staff.announces(change) {
                    announcing += Self.announcingNeed(of: transposition, at: index, change: changeIndex, placement: placements[changeIndex])
                        .map { [$0] } ?? []
                    continue
                }
                guard let need = Self.need(
                    of: transposition,
                    at: index,
                    change: changeIndex,
                    placement: placements[changeIndex],
                    page: page,
                    staffLines: staffLines
                ) else {
                    continue
                }
                if let group = changeNeeds.firstIndex(where: { $0.contains { abs($0.barline - need.barline) < Self.barlineTolerance } }) {
                    changeNeeds[group].append(need)
                } else {
                    changeNeeds.append([need])
                }
            }
        }
        changeNeeds.sort { ($0.first?.barline ?? 0) < ($1.first?.barline ?? 0) }

        var spans: [HorizontalMap.Span] = []
        let openingNeeds = staves.compactMap { index, transposition in
            transposition.keySignaturePlacement().flatMap {
                Self.need(of: transposition, at: index, change: nil, placement: $0, page: page, staffLines: staffLines)
            }
        }
        // Each span ends before the next key change.
        let limits = changeNeeds.compactMap { $0.map(\.barline).min() } + announcing.map(\.barline)
        var previousEnd = -Double.infinity
        for needs in [openingNeeds] + changeNeeds {
            let limit = limits.filter { $0 > (needs.first?.clefEnd ?? 0) }.min() ?? .infinity
            if let span = opening(for: needs, after: previousEnd, before: limit, lyrics: lyrics) {
                spans.append(span)
                previousEnd = span.end
            }
        }
        if let span = closing(for: announcing, after: previousEnd, lyrics: lyrics) {
            spans.append(span)
        }
        map = HorizontalMap(spans: spans)
    }

    /// Records that the key signatures of `needs` that need more than `shift` are squeezed into
    /// the room `room(need)` gives them.
    private mutating func squeeze(_ needs: [Need], beyond shift: Double, room: (Need) -> Double) {
        for need in needs where need.shift > shift {
            let origins = need.placement.origins
            guard let firstOrigin = origins.first, let lastOrigin = origins.last, lastOrigin.x > firstOrigin.x else {
                continue
            }
            let width = need.placement.end - lastOrigin.x
            let scale = min(1, max(0, (room(need) - width - firstOrigin.x) / (lastOrigin.x - firstOrigin.x)))
            if let change = need.changeIndex {
                var spacings = keyChangeSpacings[need.staffIndex] ?? []
                while spacings.count <= change {
                    spacings.append(1)
                }
                spacings[change] = min(spacings[change], scale)
                keyChangeSpacings[need.staffIndex] = spacings
            } else {
                keySpacing = min(keySpacing, scale)
            }
            if !squeezedStaves.contains(need.staffIndex) {
                squeezedStaves.append(need.staffIndex)
            }
        }
    }

    /// The span that makes room for key signatures at the start of the system or after a key
    /// change, ending at a barline between `previousEnd` and `limit`; `nil` when they fit.
    private mutating func opening(
        for needs: [Need],
        after previousEnd: Double,
        before limit: Double,
        lyrics: [[Syllable]]
    ) -> HorizontalMap.Span? {
        guard let widest = needs.max(by: { $0.shift < $1.shift }),
              widest.shift > Self.tolerableOverlap * widest.placement.lineSpacing
        else {
            return nil
        }
        // Everything after the clef moves, also what stands above or below the old key signature,
        // such as a volta bracket that opens the line.
        let start = max(min(needs.map(\.clefEnd).max() ?? widest.clefEnd, needs.map(\.next).min() ?? widest.next) - 0.01, previousEnd)
        let contentStart = max(start, needs.map(\.headerEnd).max() ?? start) + 0.01
        let ends = widest.barlines.filter { $0 > contentStart + Self.barlineClearance && $0 <= limit }
            .map { $0 - Self.barlineClearance }
        let minimumGap = Self.lyricGap * widest.placement.lineSpacing
        let candidates = ends.map { HorizontalMap.Span.opening(start: start, contentStart: contentStart, shift: widest.shift, end: $0) }
            .filter { Self.compression(of: $0) >= Self.minimumCompression }
        // The fewest measures that keep the lyrics apart, or all of them when none do; the lyrics
        // never squeeze the key signature.
        if let fitting = Self.fewest(of: candidates, lyrics: lyrics, minimumGap: minimumGap) {
            return fitting
        }
        let shift = ends.last.map { (1 - Self.minimumCompression) * ($0 - contentStart) } ?? 0
        squeeze(needs, beyond: shift) { $0.next + shift - $0.gap }
        guard let lastEnd = ends.last, shift > 0 else {
            return nil
        }
        return .opening(start: start, contentStart: contentStart, shift: shift, end: lastEnd)
    }

    /// Of spans that compress ever more measures, the first that compresses them no further than
    /// `preferredCompression` and keeps the lyrics apart, else the first that keeps the lyrics apart,
    /// else the one that compresses least.
    private static func fewest(of candidates: [HorizontalMap.Span], lyrics: [[Syllable]], minimumGap: Double) -> HorizontalMap.Span? {
        func keepsApart(_ span: HorizontalMap.Span) -> Bool {
            keepsLyricsApart(lyrics, map: HorizontalMap(spans: [span]), minimumGap: minimumGap)
        }
        return candidates.first { compression(of: $0) >= preferredCompression && keepsApart($0) }
            ?? candidates.first(where: keepsApart)
            ?? candidates.max { compression(of: $0) < compression(of: $1) }
    }

    /// The share of its width the compressed part of a span keeps.
    private static func compression(of span: HorizontalMap.Span) -> Double {
        let knots = span.knots
        guard knots.count == 3 else {
            return 1
        }
        // An opening span compresses its second part, a closing span its first.
        return knots[2].shift == 0
            ? HorizontalMap.compression(from: knots[1].x, to: knots[2].x, shift: knots[1].shift)
            : HorizontalMap.compression(from: knots[0].x, to: knots[1].x, shift: -knots[1].shift)
    }

    /// The span that makes room for key signatures after the last barline by compressing the
    /// measures before it, starting at a barline after `previousEnd`; `nil` when they fit.
    private mutating func closing(for needs: [Need], after previousEnd: Double, lyrics: [[Syllable]]) -> HorizontalMap.Span? {
        guard let widest = needs.max(by: { $0.shift < $1.shift }),
              widest.shift > Self.tolerableOverlap * widest.placement.lineSpacing
        else {
            return nil
        }
        // Everything from just before the final barline moves left, up to the end of the staff.
        let contentEnd = (needs.map(\.clefEnd).min() ?? widest.clefEnd) - Self.barlineClearance
        let end = (needs.map(\.next).max() ?? widest.next) + 1
        let starts = widest.barlines.filter { $0 + Self.barlineClearance > previousEnd && $0 + Self.barlineClearance < contentEnd }
            .map { $0 + Self.barlineClearance }
        let minimumGap = Self.lyricGap * widest.placement.lineSpacing
        let candidates = starts.map { HorizontalMap.Span.closing(start: $0, contentEnd: contentEnd, shift: widest.shift, end: end) }
            .filter { Self.compression(of: $0) >= Self.minimumCompression }
        if let fitting = Self.fewest(of: candidates, lyrics: lyrics, minimumGap: minimumGap) {
            return fitting
        }
        let shift = starts.last.map { (1 - Self.minimumCompression) * (contentEnd - $0) } ?? 0
        squeeze(needs, beyond: shift) { $0.next - $0.gap + shift }
        guard let farthest = starts.last, shift > 0 else {
            return nil
        }
        return .closing(start: farthest, contentEnd: contentEnd, shift: shift, end: end)
    }

    /// A lyric syllable as left and right edges, and whether it is the hyphen between two others.
    private struct Syllable {
        var left: Double
        var right: Double
        var isHyphen: Bool

        var middle: Double {
            (left + right) / 2
        }
    }

    /// The lyric syllables of the staves, line by line, in reading order.
    private static func lyricRows(of staves: [Staff]) -> [[Syllable]] {
        staves.flatMap { staff in
            Dictionary(grouping: staff.lyrics, by: \.y).values.map { syllables in
                syllables.sorted { $0.left < $1.left }.map { Syllable(left: $0.left, right: $0.right, isHyphen: $0.text == "-") }
            }
        }
    }

    /// Whether the map keeps neighbouring syllables at least `minimumGap` apart, or as far apart as
    /// they were when that was less, and leaves room for the hyphen between them with that much on
    /// either side. Syllables move by their middles and hyphens stay centred between them, as the
    /// `Transposer` moves text.
    private static func keepsLyricsApart(_ rows: [[Syllable]], map: HorizontalMap, minimumGap: Double) -> Bool {
        for row in rows {
            var previous: Syllable?
            var hyphen: Syllable?
            for syllable in row {
                if syllable.isHyphen {
                    hyphen = syllable
                    continue
                }
                defer {
                    previous = syllable
                    hyphen = nil
                }
                guard let previous else {
                    continue
                }
                let gap = syllable.left - previous.right
                let narrowing = map.displacement(at: previous.middle) - map.displacement(at: syllable.middle)
                guard gap > 0, narrowing > 0 else {
                    continue
                }
                let required = hyphen.map { hyphen in
                    hyphen.right - hyphen.left + min(hyphen.left - previous.right, syllable.left - hyphen.right, minimumGap)
                } ?? min(gap, minimumGap)
                if gap - narrowing < min(required, gap) {
                    return false
                }
            }
        }
        return true
    }

    /// The room a new key signature after the last barline of a staff needs: up to the end of the
    /// staff, keeping the margin the old one kept there.
    private static func announcingNeed(
        of transposition: StaffTransposition,
        at staffIndex: Int,
        change: Int,
        placement: StaffTransposition.KeySignaturePlacement
    ) -> Need? {
        let staff = transposition.staff
        let lines = staff.lines
        let barline = staff.keyChanges[change].x
        return Need(
            staffIndex: staffIndex,
            changeIndex: change,
            barline: barline,
            placement: placement,
            clefEnd: barline,
            next: lines.right,
            gap: min(max(lines.right - placement.oldEnd, 0), preferredGap * lines.spacing),
            headerEnd: lines.right,
            barlines: staff.barlinePositions.filter { $0 < barline - barlineClearance }.reversed()
        )
    }

    /// The room a staff's new key signature needs, at its start or, for `change`, where its key
    /// changes; `nil` when nothing follows it.
    private static func need(
        of transposition: StaffTransposition,
        at staffIndex: Int,
        change: Int?,
        placement: StaffTransposition.KeySignaturePlacement,
        page: PageContent,
        staffLines: Set<Int>
    ) -> Need? {
        let staff = transposition.staff
        let lines = staff.lines
        let source = staff.source
        let barline = change.map { staff.keyChanges[$0].x }
        // The band the new key signature needs clear: the staff and the accidentals where they reach
        // beyond it, with some room around, so that a tie hanging below the staff counts too.
        let keyInk = zip(placement.accidentals, placement.origins)
            .map { transposition.symbols.inkBox(of: $0, at: $1, size: transposition.symbolSize) }
        let reach = staffReach * lines.spacing
        let bandTop = min(lines.top, keyInk.map { Double($0.minY) }.min() ?? lines.top) - reach
        let bandBottom = max(lines.bottom, keyInk.map { Double($0.maxY) }.max() ?? lines.bottom) + reach
        let oldKey = Set(placement.oldGlyphIndices.map { source.glyphs[$0].pageGlyphIndex })

        // Everything on the staff right of the old key signature, as boxes.
        var boxes: [CGRect] = []
        for (index, glyph) in page.glyphs.enumerated() where !oldKey.contains(index) && glyph.text != " " {
            if let box = glyph.outline?.bounds {
                boxes.append(box)
            }
        }
        for (index, path) in page.paths.enumerated() where !staffLines.contains(index) {
            boxes.append(path.inkBounds)
        }
        // Notation moves up or down with the notes, so a box counts where it is and where it goes.
        boxes = boxes
            .map { $0.union($0.offsetBy(dx: 0, dy: transposition.offset(at: Double($0.midX)))) }
            .filter { $0.minX > placement.oldEnd - 0.05 && $0.minX < lines.right && $0.maxY > bandTop && $0.minY < bandBottom }
        guard let next = boxes.map(\.minX).min() else {
            return nil
        }
        // The header: time signature, common time sign, repeat dots and barlines that follow the key
        // signature closely, before the first note or rest.
        let firstEvent = staff.events.first { $0.x > placement.oldEnd }.map { event in
            let indices = [event.glyphIndex] + (event.accidentalGlyphIndex.map { [$0] } ?? [])
            return indices.map { transposition.inkBox(of: source.glyphs[$0]).minX }.min() ?? event.x
        } ?? lines.right
        let headerReach = min(firstEvent, next + headerLength * lines.spacing)
        let headerGlyphs = (source.timeSignatureGlyphIndices + source.commonTimeGlyphIndices + source.repeatDotGlyphIndices)
            .map { transposition.inkBox(of: source.glyphs[$0]) }
        let headerBarlines = source.barlines.map { CGRect(x: $0.x - $0.lineWidth / 2, y: $0.top, width: $0.lineWidth, height: $0.bottom - $0.top) }
        let headerEnd = (headerGlyphs + headerBarlines)
            .filter { $0.minX >= next - 0.05 && $0.maxX < headerReach }
            .map(\.maxX).max() ?? next
        let gap = min(max(next - placement.oldEnd, 0), preferredGap * lines.spacing)
        // At the start the moving part begins after the clef; at a key change, where the old key
        // signature began, after its barline.
        let clefEnd: Double
        if barline != nil {
            clefEnd = placement.oldGlyphIndices.map { transposition.inkBox(of: source.glyphs[$0]).minX }.min() ?? placement.oldEnd
        } else {
            clefEnd = source.clefGlyphIndex.map { transposition.inkBox(of: source.glyphs[$0]).maxX + 0.02 } ?? placement.oldEnd
        }
        return Need(
            staffIndex: staffIndex,
            changeIndex: change,
            barline: barline ?? lines.left,
            placement: placement,
            clefEnd: clefEnd,
            next: next,
            gap: gap,
            headerEnd: headerEnd,
            barlines: staff.barlinePositions.filter { $0 > next }
        )
    }
}
