/// Recognises a pickup: a first measure that is shorter than the time signature, and the short
/// measure that makes up for it at the end of the piece or before a repeat back to the start.
enum PickupMeasures {
    static func mark(in measures: inout [Measure]) {
        for part in Set(measures.map(\.partIndex)) {
            let indices = measures.indices.filter { measures[$0].partIndex == part }
            guard let first = indices.first, let pickup = evenLength(of: measures[first]),
                  .zero < pickup, pickup < measures[first].expectedLength else {
                continue
            }
            measures[first].isPickup = true
            for index in indices.dropFirst() where index == indices.last || measures[index].repeats.contains(.backward) {
                if let length = evenLength(of: measures[index]), length + pickup == measures[index].expectedLength {
                    measures[index].completesPickup = true
                }
            }
        }
    }

    /// The length all voices of the measure share, or `nil` when they differ.
    private static func evenLength(of measure: Measure) -> Fraction? {
        let lengths = Set(measure.voiceLengths)
        return lengths.count == 1 ? lengths.first : nil
    }
}
