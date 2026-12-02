// swift-tools-version: 6.0
// Pure, platform-independent packages of Sonance. Built and tested with `swift build && swift test`
// from this directory on Linux, Windows and macOS (Swift 6.3, ADR 0002 / 0005). No dependencies.
import PackageDescription

let package = Package(
    name: "SonanceKit",
    // `Synchronization` (atomics) needs iOS 18 / macOS 15. The app targets iOS 26 (ADR 0003).
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SonanceCore", targets: ["SonanceCore"]),
        .library(name: "SonanceDSP", targets: ["SonanceDSP"]),
    ],
    targets: [
        .target(name: "SonanceCore", path: "SonanceCore/Sources"),
        .target(name: "SonanceDSP", dependencies: ["SonanceCore"], path: "SonanceDSP/Sources"),
        .testTarget(name: "SonanceCoreTests", dependencies: ["SonanceCore"], path: "SonanceCore/Tests"),
        .testTarget(
            name: "SonanceDSPTests",
            dependencies: ["SonanceDSP", "SonanceCore"],
            path: "SonanceDSP/Tests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
