// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScoreKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "ScoreKit", targets: ["ScoreKit"]),
    ],
    targets: [
        .target(
            name: "ScoreKit",
            resources: [.copy("Resources/Bravura.otf"), .copy("Resources/Bravura-OFL.txt")]
        ),
        .testTarget(name: "ScoreKitTests", dependencies: ["ScoreKit"]),
    ],
    swiftLanguageModes: [.v6]
)
