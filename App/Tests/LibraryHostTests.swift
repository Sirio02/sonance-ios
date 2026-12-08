import Foundation
import XCTest
@testable import Sonance

/// The library database opens at launch in `Application Support/Library/` (ADR 0022) and migrates (ADR 0029).
/// Uses only the host's summary and the file system: SonanceData objects never cross into the test bundle.
@MainActor
final class LibraryHostTests: XCTestCase {
    func testLibraryOpensAtLaunchInApplicationSupport() async throws {
        let host: LibraryHost = LibraryHost.shared
        host.start()  // already called at launch; a second call is a no-op
        let deadline: Date = Date.now.addingTimeInterval(10)
        while host.store == nil && !host.summary.hasPrefix("ERRORE") && Date.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(host.store, host.summary)
        XCTAssertTrue(host.summary.hasPrefix("schema v"), host.summary)
        let support: URL = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        let database: URL = support.appending(path: "Library/sonance.sqlite")
        XCTAssertTrue(FileManager.default.fileExists(atPath: database.path(percentEncoded: false)))
    }
}
