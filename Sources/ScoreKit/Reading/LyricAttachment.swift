/// Attaches the lyric syllables below a staff to its notes, centre to centre, left to right.
enum LyricAttachment {
    /// A syllable further than this (points) from every remaining note is left out.
    private static let maximumDistance = 14.0
    /// The centre of a notehead is taken as its origin plus this (points).
    private static let noteCentreOffset = 3.0

    /// - Parameter measures: The measures of the staff the syllables were read from.
    static func attach(_ syllables: [LyricSyllable], to measures: inout ArraySlice<Measure>) {
        let notes = measures.indices.flatMap { measureIndex in
            measures[measureIndex].events.indices
                .filter { !measures[measureIndex].events[$0].isRest }
                .map { (measure: measureIndex, event: $0) }
        }
        let hyphens = syllables.filter { $0.text == "-" }.map(\.left).sorted()
        let words = syllables.filter { $0.text != "-" }.stableSorted(on: \.left)
        // Each syllable goes to the nearest note after the one the previous syllable went to.
        var firstFree = 0
        for (index, word) in words.enumerated() {
            guard firstFree < notes.count else {
                break
            }
            let centre = (word.left + word.right) / 2
            let candidates = notes.indices.dropFirst(firstFree).compactMap { noteIndex -> (isCue: Bool, distance: Double, noteIndex: Int)? in
                let note = notes[noteIndex]
                let event = measures[note.measure].events[note.event]
                let distance = abs(event.x + noteCentreOffset - centre)
                return distance <= maximumDistance ? (event.note?.isCue ?? false, distance, noteIndex) : nil
            }
            // Words are sung on the ordinary notes; a cue note only takes one when no ordinary note is in reach.
            guard let nearest = candidates.min(by: { ($0.isCue ? 1 : 0, $0.distance) < ($1.isCue ? 1 : 0, $1.distance) }) else {
                continue
            }
            let nextStart = index + 1 < words.count ? words[index + 1].left : .infinity
            let previousEnd = index > 0 ? words[index - 1].right : -.infinity
            let hyphenAfter = hyphens.contains { word.right - 1 < $0 && $0 < nextStart }
            let hyphenBefore = hyphens.contains { previousEnd - 1 < $0 && $0 < word.left + 1 }
            let syllabic: Syllabic = switch (hyphenBefore, hyphenAfter) {
            case (false, false): .single
            case (false, true): .begin
            case (true, true): .middle
            case (true, false): .end
            }
            let note = notes[nearest.noteIndex]
            measures[note.measure].events[note.event].note?.lyric = Lyric(text: word.text, syllabic: syllabic)
            firstFree = nearest.noteIndex + 1
        }
    }
}
