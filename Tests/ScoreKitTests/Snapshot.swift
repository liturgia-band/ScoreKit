import Foundation
import Testing

/// Approved results kept beside the private fixtures, in `Fixtures/private/snapshots`.
///
/// A snapshot is what the package produced for a fixture at a moment someone looked at the result
/// and found it right. Tests compare against it, so that a change in behaviour shows up as a
/// difference instead of passing unnoticed. To approve new behaviour, run the tests once with the
/// environment variable `SCOREKIT_RECORD_SNAPSHOTS=1` and review what changed.
enum Snapshot {
    static var isRecording: Bool {
        ProcessInfo.processInfo.environment["SCOREKIT_RECORD_SNAPSHOTS"] == "1"
    }

    /// Compares `value` with the approved snapshot of that name, or stores it when recording.
    static func check<Value: Codable & Equatable>(
        _ value: Value,
        named name: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let url = Fixtures.directory.appendingPathComponent("snapshots/\(name).json")
        if isRecording {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url)
            return
        }
        let approved = try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        #expect(value == approved, "Differs from the approved snapshot \(name)", sourceLocation: sourceLocation)
    }
}
