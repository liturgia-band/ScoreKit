/// How the notes and rests of one measure of a staff fall into chords and voices, and when each starts.
///
/// Notes that share a stem form a chord; so do stemless noteheads that overlap, such as the second
/// in a whole-note chord. A staff carries two voices when two chords or rests stand above each other
/// or touch side by side: then chords with stems up make voice 1 and chords with stems down voice 2,
/// and rests and stemless notes join the voice that has nothing else at that place. Each voice runs
/// from the start of the measure on its own. Two voices are only read where one voice does not add
/// up to the time signature, or where both do.
struct MeasureVoices {
    /// Where one event goes.
    struct Placement {
        var voice: Int
        var onset: Fraction
        var duration: Fraction
    }

    /// Keyed by index into the staff's events.
    private(set) var placements: [Int: Placement] = [:]
    /// Voice 1 first.
    private(set) var voiceLengths: [Fraction] = []

    /// Noteheads this close (points) without a stem of their own form one chord.
    private static let chordColumnTolerance = 1.5

    /// - Parameters:
    ///   - indices: Indices into `staff.events` of the measure's events, left to right.
    ///   - measureLength: The length the time signature asks for.
    ///   - beat: The length of a rhythm slash.
    init(events indices: [Int], of staff: Staff, measureLength: Fraction, beat: Fraction) {
        let columns = Self.columns(of: indices, in: staff.events) { event in
            event.duration ?? (event.isRhythmSlash ? beat : measureLength)
        }
        let single = [Int](repeating: 1, count: columns.count)
        let hasOverlap = columns.indices.contains { a in
            columns.indices.contains { b in a < b && columns[a].standsTogether(with: columns[b]) }
        }
        var voices = single
        if hasOverlap {
            let split = Self.splitVoices(columns, staff: staff.lines)
            let singleFits = Self.lengths(of: columns, voices: single) == [measureLength]
            let splitFits = Self.lengths(of: columns, voices: split).allSatisfy { $0 == measureLength }
            if splitFits || !singleFits {
                voices = split
            }
        }
        var times = [Fraction](repeating: .zero, count: voices.max() ?? 1)
        for (column, voice) in zip(columns, voices) {
            for member in column.members {
                placements[member.index] = Placement(voice: voice, onset: times[voice - 1], duration: member.duration)
            }
            times[voice - 1] = times[voice - 1] + column.duration
        }
        voiceLengths = times
    }

    /// The lengths of the voices that have events, voice 1 first.
    private static func lengths(of columns: [Column], voices: [Int]) -> [Fraction] {
        (1...(voices.max() ?? 1)).map { voice in
            zip(columns, voices).filter { $0.1 == voice }.reduce(Fraction.zero) { $0 + $1.0.duration }
        }
    }

    /// Chords, single notes and rests, left to right.
    private static func columns(of indices: [Int], in events: [StaffEvent], duration: (StaffEvent) -> Fraction) -> [Column] {
        var columns: [Column] = []
        for index in indices {
            let event = events[index]
            let member = Column.Member(index: index, event: event, duration: duration(event))
            let joined = event.isRest ? nil : columns.lastIndex { column in
                !column.isRest && column.accepts(event, tolerance: chordColumnTolerance)
            }
            if let joined {
                columns[joined].add(member)
            } else {
                columns.append(Column(member))
            }
        }
        return columns
    }

    /// Voice 1 or 2 for each column: by stem direction; else the other voice than the stemmed chord
    /// it sounds together with, or by whether it stands above or below the columns it sounds with;
    /// else the voice that is behind in time at that point.
    private static func splitVoices(_ columns: [Column], staff: StaffLines) -> [Int] {
        var voices: [Int?] = columns.map { column in
            column.stemUp.map { $0 ? 1 : 2 }
        }
        // A column that sounds together with a column of one voice belongs to the other one; among
        // columns of no known voice, the upper is voice 1.
        let stemVoices = voices
        for index in columns.indices where voices[index] == nil {
            let others = columns.indices.filter { $0 != index && columns[$0].standsTogether(with: columns[index]) }
            guard !others.isEmpty else {
                continue
            }
            let known = Set(others.compactMap { stemVoices[$0] })
            if known.count == 1, let voice = known.first {
                voices[index] = 3 - voice
            } else {
                voices[index] = others.allSatisfy { columns[index].middleY < columns[$0].middleY } ? 1 : 2
            }
        }
        let middleLine = staff.y(ofStaffPosition: 4)
        for index in columns.indices where voices[index] == nil {
            let behind = [1, 2].map { voice in
                columns.indices
                    .filter { $0 < index && voices[$0] == voice }
                    .reduce(Fraction.zero) { $0 + columns[$1].duration }
            }
            voices[index] = if behind[0] != behind[1] {
                behind[0] < behind[1] ? 1 : 2
            } else {
                columns[index].middleY <= middleLine ? 1 : 2
            }
        }
        return voices.map { $0 ?? 1 }
    }
}

/// Events that sound together on one staff in one voice: a chord, a single note or a rest.
private struct Column {
    struct Member {
        var index: Int
        var event: StaffEvent
        var duration: Fraction
    }

    /// Noteheads whose glyphs overlap by more than this (points) stand above each other.
    private static let overlapMargin = 0.5
    /// Notes and rests whose glyphs leave a gap narrower than this (points), or none, sound together:
    /// the chords of two voices a second apart stand side by side.
    private static let touchingGap = 0.5

    private(set) var members: [Member]
    private(set) var left: Double
    private(set) var right: Double
    private(set) var top: Double
    private(set) var bottom: Double

    init(_ member: Member) {
        members = [member]
        left = member.event.x
        right = member.event.x + member.event.width
        top = member.event.y
        bottom = member.event.y
    }

    var isRest: Bool {
        members.allSatisfy(\.event.isRest)
    }

    /// The direction of the stem the chord hangs from; `nil` for rests and stemless notes.
    var stemUp: Bool? {
        members.lazy.compactMap(\.event.stem).first?.isUp
    }

    /// The longest member, which is what the next chord of the voice waits for.
    var duration: Fraction {
        members.map(\.duration).max() ?? .zero
    }

    var middleY: Double {
        (top + bottom) / 2
    }

    /// Whether the two stand above each other or touch side by side, as only events that sound
    /// together do.
    func standsTogether(with other: Column) -> Bool {
        left < other.right + Self.touchingGap && other.left < right + Self.touchingGap
    }

    /// Whether a notehead belongs to this chord: it hangs from the same stem; or it is stemless and
    /// overlaps the stemless heads of the chord; or it stands within `tolerance` of a head, at most
    /// one of the two having a stem and neither being a whole note, which never shares a chord with
    /// a stemmed note.
    func accepts(_ event: StaffEvent, tolerance: Double) -> Bool {
        if let stem = event.stem, members.contains(where: { $0.event.stem?.lineIndex == stem.lineIndex }) {
            return true
        }
        if event.stem == nil, stemUp == nil,
           left < event.x + event.width - Self.overlapMargin, event.x < right - Self.overlapMargin {
            return true
        }
        return members.contains { member in
            abs(member.event.x - event.x) < tolerance && (member.event.stem == nil || event.stem == nil)
                && member.event.symbol != .notehead(.whole) && event.symbol != .notehead(.whole)
        }
    }

    mutating func add(_ member: Member) {
        members.append(member)
        left = min(left, member.event.x)
        right = max(right, member.event.x + member.event.width)
        top = min(top, member.event.y)
        bottom = max(bottom, member.event.y)
    }
}
