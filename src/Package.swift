// swift-tools-version: 6.0
// Sonance packages (ADR 0016). `SonanceCore`, `SonanceDSP` and `SonanceFixtures` (synthetic tagged files, tests only) are pure and platform-independent:
// built and tested with `swift build && swift test` from this directory on Linux, Windows and macOS
// (Swift 6.3, ADR 0002 / 0005). `SonanceAudio` (AVFoundation) is Apple-only and is tested on macOS
// CI with the engine's manual rendering mode (it also hosts the real-file tag readers of S0.5; the synthetic
// fixtures are used by its tests only, never by the library). `SonanceData` (ADR 0029) is pure too: a thin wrapper over
// the system SQLite through the `CSQLite` module map (libsqlite3 ships with the Apple SDKs; on Linux CI it needs the
// `libsqlite3-dev` apt package). `SonanceServices` (ADR 0031) is pure Foundation (+ FoundationNetworking on Linux): the
// web providers behind one `ProviderQueue`, tested with a fake transport and synthetic JSON (CI never calls a real
// service). No third-party dependencies.
import PackageDescription

var products: [Product] = [
    .library(name: "SonanceCore", targets: ["SonanceCore"]),
    .library(name: "SonanceDSP", targets: ["SonanceDSP"]),
    .library(name: "SonanceFixtures", targets: ["SonanceFixtures"]),
    .library(name: "SonanceDiagnostics", targets: ["SonanceDiagnostics"]),
    .library(name: "SonanceData", targets: ["SonanceData"]),
    .library(name: "SonanceServices", targets: ["SonanceServices"]),
]

var targets: [Target] = [
    .target(name: "SonanceCore", path: "SonanceCore/Sources"),
    .target(name: "SonanceDSP", dependencies: ["SonanceCore"], path: "SonanceDSP/Sources"),
    .target(name: "SonanceFixtures", dependencies: ["SonanceCore"], path: "SonanceFixtures/Sources"),
    // SPEC 16.1 diagnostics: file log, signing countdown, exit marker, persistence probe (pure Foundation).
    .target(name: "SonanceDiagnostics", path: "SonanceDiagnostics/Sources"),
    // System SQLite (headers + libsqlite3 from the SDK / distro) exposed through a C module map. No `pkgConfig`:
    // a Homebrew sqlite3.pc on a macOS runner must never leak macOS paths into the iOS build (default paths suffice).
    .systemLibrary(name: "CSQLite", path: "CSQLite"),
    // Database layer (ADR 0029): connection, statements, migrator, and the library schema + store (slice 4.1), which
    // uses the pure library types of SonanceCore (recognition state, search key, FTS query, palette codec).
    .target(name: "SonanceData", dependencies: ["CSQLite", "SonanceCore"], path: "SonanceData/Sources"),
    // Web metadata (ADR 0031 #4): HTTP transport, the provider queue, MusicBrainz / iTunes / Cover Art Archive, and
    // the recognition engine over the pure scorer of SonanceCore.
    .target(name: "SonanceServices", dependencies: ["SonanceCore"], path: "SonanceServices/Sources"),
    .testTarget(name: "SonanceCoreTests", dependencies: ["SonanceCore"], path: "SonanceCore/Tests"),
    .testTarget(
        name: "SonanceFixturesTests",
        dependencies: ["SonanceFixtures", "SonanceCore"],
        path: "SonanceFixtures/Tests"
    ),
    .testTarget(name: "SonanceDiagnosticsTests", dependencies: ["SonanceDiagnostics"], path: "SonanceDiagnostics/Tests"),
    .testTarget(
        name: "SonanceDataTests",
        dependencies: ["SonanceData", "SonanceCore"],
        path: "SonanceData/Tests"
    ),
    .testTarget(
        name: "SonanceServicesTests",
        dependencies: ["SonanceServices", "SonanceCore"],
        path: "SonanceServices/Tests"
    ),
    .testTarget(
        name: "SonanceDSPTests",
        dependencies: ["SonanceDSP", "SonanceCore"],
        path: "SonanceDSP/Tests"
    ),
]

#if !os(Linux) && !os(Windows)
// AVAudioEngine integration: decoder / PCM feeder, gapless queue, session (Apple platforms only).
products.append(.library(name: "SonanceAudio", targets: ["SonanceAudio"]))
targets.append(
    .target(
        name: "SonanceAudio",
        dependencies: ["SonanceDSP", "SonanceCore"],
        path: "SonanceAudio/Sources"
    )
)
targets.append(
    .testTarget(
        name: "SonanceAudioTests",
        dependencies: ["SonanceAudio", "SonanceDSP", "SonanceCore", "SonanceFixtures"],
        path: "SonanceAudio/Tests"
    )
)
#endif

let package = Package(
    name: "SonanceKit",
    // `Synchronization` (atomics) needs iOS 18 / macOS 15. The app targets iOS 26 (ADR 0003).
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v6]
)
