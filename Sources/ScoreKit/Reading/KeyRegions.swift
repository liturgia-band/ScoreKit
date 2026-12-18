extension Score {
    /// The keys of the score in order, as the top part of each system shows them: the key of the
    /// first staff, then every staff that starts in another key and every key change within a line.
    /// A key signature at the end of a line announces the key its next staff starts in.
    var keyRegions: [KeyRegion] {
        var regions: [KeyRegion] = []
        func add(_ fifths: Int, staffIndex: Int, x: Double) {
            let key = KeySignature(clamping: fifths)
            if regions.last?.keySignature != key {
                regions.append(KeyRegion(keySignature: key, staffIndex: staffIndex, x: x))
            }
        }
        for (index, staff) in staves.enumerated() where staff.partIndex == 0 {
            add(staff.fifths, staffIndex: index, x: staff.lines.left)
            for change in staff.keyChanges where !staff.announces(change) {
                add(change.fifths, staffIndex: index, x: change.x)
            }
        }
        for index in regions.indices {
            let next = regions.indices.contains(index + 1) ? regions[index + 1] : nil
            regions[index].firstMeasureIndex = measures.indices.first { measureIndex in
                let measure = measures[measureIndex]
                return !isBefore(measure, regions[index]) && next.map { isBefore(measure, $0) } ?? true
            }
        }
        return regions
    }

    /// Whether a measure lies before the start of a region: in an earlier system, or left of the
    /// region's start in its system.
    private func isBefore(_ measure: Measure, _ region: KeyRegion) -> Bool {
        let system = systemStart(of: measure.staffIndex)
        let regionSystem = systemStart(of: region.staffIndex)
        // A measure starts at the barline the region starts at, give or take this many points.
        let tolerance = 1.0
        return system < regionSystem || system == regionSystem && measure.left < region.x - tolerance
    }

    /// The index of the top staff of the system a staff belongs to.
    private func systemStart(of staffIndex: Int) -> Int {
        staves[...staffIndex].lastIndex { $0.partIndex == 0 } ?? 0
    }
}
