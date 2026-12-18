/// The glyphs of a page that belong to one staff, sorted into text and music.
struct StaffGlyphs: Sendable {
    /// Every glyph in the vertical band of the staff, in page order.
    var band: [PlacedGlyph]
    /// Text font glyphs in the band, spaces left out.
    var text: [PlacedGlyph]
    /// Music font glyphs on and near the staff, without chord symbol accidentals.
    var music: [PlacedGlyph]
    /// Music glyphs at full size: the clef, signatures, noteheads, rests and so on.
    var main: [PlacedGlyph]
    var musicFontSize: Double
    var noteheadFontSize: Double

    private let staff: StaffLines

    /// Music glyphs further than this many line spacings above or below the staff belong to no staff.
    private static let musicReachInSpacings = 5.0
    /// Music glyphs smaller than this share of the music font size are ornaments or chord symbol accidentals.
    private static let mainSizeRatio = 0.55
    /// Font size assumed for a staff with no music glyphs at all.
    private static let defaultMusicFontSize = 20.0

    init(page: PageItems, staff: StaffLines, band range: ClosedRange<Double>) {
        self.staff = staff
        band = page.glyphs.filter { range.contains($0.y) }
        text = band.filter { !$0.isMusic && $0.text != " " }
        let reach = Self.musicReachInSpacings * staff.spacing
        let candidates = band.filter {
            $0.isMusic && staff.top - reach <= $0.y && $0.y <= staff.bottom + reach
        }
        let textGlyphs = text
        music = candidates.filter { !Self.isChordAccidental($0, staff: staff, text: textGlyphs) }
        let staffSize = music.filter { $0.musicEntry?.setsStaffSize == true }.map(\.size).max()
        musicFontSize = staffSize ?? music.map(\.size).max() ?? Self.defaultMusicFontSize
        let fontSize = musicFontSize
        noteheadFontSize = music.filter { $0.musicEntry?.setsNoteheadSize == true }.map(\.size).max() ?? fontSize
        main = music.filter { $0.size > Self.mainSizeRatio * fontSize }
    }

    /// Whether a music font accidental high above the staff is part of a chord symbol: it follows a
    /// text glyph closely on about the same baseline.
    func isChordAccidental(_ glyph: PlacedGlyph) -> Bool {
        Self.isChordAccidental(glyph, staff: staff, text: text)
    }

    private static func isChordAccidental(_ glyph: PlacedGlyph, staff: StaffLines, text: [PlacedGlyph]) -> Bool {
        guard glyph.isAccidental, glyph.y < staff.top - 1.5 * staff.spacing else {
            return false
        }
        return text.contains { follows(glyph, $0) }
    }

    /// Whether `glyph` directly follows `letter` on its line, as the accidental of a chord root does.
    static func follows(_ glyph: PlacedGlyph, _ letter: PlacedGlyph) -> Bool {
        // Up to half a point of overlap, at most 3.5 points of gap; the baselines may differ because
        // accidentals are often raised.
        let gap = glyph.x - letter.right
        return -0.5 <= gap && gap < 3.5 && abs(letter.y - glyph.y) < 8.5
    }
}
