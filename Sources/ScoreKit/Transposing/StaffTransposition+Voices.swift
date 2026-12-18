/// Voices, as the reader assigned them to the events of each measure.
extension StaffTransposition {
    /// Where the staff holds more than one voice: the measures, as spans between their barlines,
    /// in which an event of a second voice stands.
    static func multiVoiceSpans(staffAt index: Int, of score: Score) -> [ClosedRange<Double>] {
        score.measures
            .filter { $0.staffIndex == index && $0.events.contains { $0.voice > 1 } }
            .map { $0.left...$0.right }
    }

    /// Whether a rest is set off the middle line to make room for another voice: it stands in a
    /// measure that holds two voices, at least `displacedRestDistance` line spacings from the
    /// middle. Such a rest moves with the notes of its voice.
    func isDisplacedForVoice(_ rest: StaffEvent) -> Bool {
        abs(rest.y - lines.y(ofStaffPosition: 4)) >= Self.displacedRestDistance * spacing
            && multiVoiceSpans.contains { $0.contains(rest.x) }
    }

    /// A rest this many line spacings or more away from the middle line is set off for a voice.
    static let displacedRestDistance = 1.0
}
