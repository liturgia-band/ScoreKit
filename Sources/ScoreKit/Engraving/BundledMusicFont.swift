import Foundation

/// The music font ScoreKit ships, for hosts that draw music symbols of their own.
///
/// ScoreKit bundles Bravura under the SIL Open Font License 1.1. A host that needs the same font
/// can read it from here instead of bundling a second copy. Create the font from its data rather
/// than registering it with the system, as ScoreKit does, and show the licence wherever the host
/// lists its notices.
public enum BundledMusicFont {
    /// `Bravura.otf` in the package bundle, or `nil` when the resource is missing.
    public static var bravuraURL: URL? {
        Bundle.module.url(forResource: "Bravura", withExtension: "otf")
    }

    /// The text of the SIL Open Font License that covers Bravura, or `nil` when the resource is missing.
    public static var bravuraLicenseURL: URL? {
        Bundle.module.url(forResource: "Bravura-OFL", withExtension: "txt")
    }
}
