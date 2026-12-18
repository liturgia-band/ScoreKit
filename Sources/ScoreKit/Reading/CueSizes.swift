/// Measures cue notes against the ordinary notes of the whole score.
///
/// A staff that holds only cue notes, such as an introduction printed small, has no ordinary notes
/// of its own to compare with. Staves set in the same music font size share their ordinary notehead
/// size, so the largest one among them is the size every one of them is measured against.
enum CueSizes {
    static func apply(to readings: inout [StaffReading]) {
        var ordinarySizes: [Double: Double] = [:]
        for reading in readings {
            let key = reading.staff.source.musicFontSize.roundedToHundredths
            ordinarySizes[key] = max(ordinarySizes[key] ?? 0, reading.staff.source.noteheadFontSize)
        }
        for index in readings.indices {
            let source = readings[index].staff.source
            guard let ordinary = ordinarySizes[source.musicFontSize.roundedToHundredths], ordinary > source.noteheadFontSize else {
                continue
            }
            readings[index].staff.source.noteheadFontSize = ordinary
            for eventIndex in readings[index].staff.events.indices {
                let event = readings[index].staff.events[eventIndex]
                let size = Double(source.glyphs[event.glyphIndex].glyph.fontSize)
                readings[index].staff.events[eventIndex].isCue = size < StaffNotes.cueSizeRatio * ordinary
            }
        }
    }
}
