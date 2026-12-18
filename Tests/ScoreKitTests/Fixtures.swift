import Foundation

/// Local test material that is not part of the repository.
///
/// The sheet music the readers were developed against is under copyright, so it lives in the
/// ignored folder `Fixtures/private` (or wherever `SCOREKIT_FIXTURES` points). Tests that need it
/// are disabled when the folder is absent.
enum Fixtures {
    static let directory: URL = {
        if let path = ProcessInfo.processInfo.environment["SCOREKIT_FIXTURES"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/private", isDirectory: true)
    }()

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("pdf").path)
    }

    /// The fixture PDF with the given name, without extension.
    static func pdf(_ name: String) -> URL {
        directory.appendingPathComponent("pdf/\(name).pdf")
    }

    /// The page contents of a fixture as the reference implementation read them.
    static func pages(_ name: String) -> URL {
        directory.appendingPathComponent("pages/\(name).json")
    }
}
