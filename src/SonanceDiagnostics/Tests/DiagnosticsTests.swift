import Foundation
import XCTest
@testable import SonanceDiagnostics

final class LogRingTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("logring-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAppendAndTailKeepOrderAndCreateTheFolder() {
        let log = LogRing(fileURL: directory.appendingPathComponent("Logs/sonance.log"))
        for i in 1...5 { log.append("line \(i)") }
        let tail = log.tail(3)
        XCTAssertEqual(tail.count, 3)
        XCTAssertTrue(tail[0].hasSuffix(" line 3"))
        XCTAssertTrue(tail[2].hasSuffix(" line 5"))
        XCTAssertEqual(log.tail(0), [])
    }

    func testTailOfMissingFileIsEmpty() {
        let log = LogRing(fileURL: directory.appendingPathComponent("none.log"))
        XCTAssertEqual(log.tail(10), [])
        XCTAssertEqual(log.size(), 0)
    }

    func testNewlinesInAMessageStayOnOneLine() {
        let log = LogRing(fileURL: directory.appendingPathComponent("a.log"))
        log.append("first\nsecond\r\nthird")
        XCTAssertEqual(log.tail(10).count, 1)
        XCTAssertTrue(log.tail(1)[0].hasSuffix("first second  third"))
    }

    func testTrimKeepsTheNewestWholeLinesUnderTheLimit() {
        let log = LogRing(fileURL: directory.appendingPathComponent("b.log"), maxBytes: 2048)
        for i in 0..<400 { log.append("entry \(i) padding padding") }
        log.flush()
        XCTAssertLessThanOrEqual(log.size(), 2048)
        let tail = log.tail(1000)
        XCTAssertTrue(tail.last?.hasSuffix("entry 399 padding padding") ?? false)
        // Every kept line is whole: it starts with a timestamp.
        for line in tail { XCTAssertTrue(line.first?.isNumber ?? false, line) }
    }

    func testFormatUsesISO8601AndOneTrailingNewline() {
        let line = LogRing.format("hello", at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(line, "1970-01-01T00:00:00Z hello\n")
    }
}

final class SigningCountdownTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testLevelsAcrossThresholds() {
        func level(_ hoursLeft: Double) -> SigningCountdown.Level {
            SigningCountdown(expiration: now.addingTimeInterval(hoursLeft * 3600), now: now).level
        }
        XCTAssertEqual(level(24 * 6), .ok)
        XCTAssertEqual(level(72), .ok)
        XCTAssertEqual(level(71.9), .soon)
        XCTAssertEqual(level(24), .soon)
        XCTAssertEqual(level(23.9), .urgent)
        XCTAssertEqual(level(0.01), .urgent)
        XCTAssertEqual(level(0), .expired)
        XCTAssertEqual(level(-5), .expired)
        XCTAssertEqual(SigningCountdown(expiration: nil, now: now).level, .unknown)
    }

    func testTheNoticeIsForTheLastDayOnly() {
        func needsNotice(_ hoursLeft: Double) -> Bool {
            SigningCountdown(expiration: now.addingTimeInterval(hoursLeft * 3600), now: now).needsNotice
        }
        XCTAssertFalse(needsNotice(24 * 3))
        XCTAssertFalse(needsNotice(24))
        XCTAssertTrue(needsNotice(23.9))
        XCTAssertTrue(needsNotice(0.1))
        XCTAssertTrue(needsNotice(-1))
        XCTAssertFalse(SigningCountdown(expiration: nil, now: now).needsNotice)
    }

    func testDaysAndHoursAndNoNegativeRemaining() {
        let countdown = SigningCountdown(expiration: now.addingTimeInterval((2 * 24 + 5) * 3600 + 1800), now: now)
        XCTAssertEqual(countdown.daysAndHours?.days, 2)
        XCTAssertEqual(countdown.daysAndHours?.hours, 5)
        let expired = SigningCountdown(expiration: now.addingTimeInterval(-100), now: now)
        XCTAssertEqual(expired.remaining, 0)
        XCTAssertNil(SigningCountdown(expiration: nil, now: now).daysAndHours)
    }

    func testTheShortFormIsOneUnit() {
        func short(_ hoursLeft: Double) -> SigningCountdown.Short {
            SigningCountdown(expiration: now.addingTimeInterval(hoursLeft * 3600), now: now).short
        }
        XCTAssertEqual(short(24 * 5 + 23), .days(5))
        XCTAssertEqual(short(24), .days(1))
        XCTAssertEqual(short(23.9), .hours(23))
        XCTAssertEqual(short(0.5), .hours(0))
        XCTAssertEqual(short(-1), .expired)
        XCTAssertEqual(SigningCountdown(expiration: nil, now: now).short, .unknown)
    }

    func testReminderIsOneDayBeforeExpiryAndNeverInThePast() {
        let expiry = now.addingTimeInterval(3 * 24 * 3600)
        let countdown = SigningCountdown(expiration: expiry, now: now)
        XCTAssertEqual(countdown.reminderDate(now: now), expiry.addingTimeInterval(-24 * 3600))
        let late = SigningCountdown(expiration: now.addingTimeInterval(3600), now: now)
        XCTAssertNil(late.reminderDate(now: now))
    }
}

final class ExitMarkerTests: XCTestCase {
    private var url: URL!
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)/exit.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func testFirstLaunchThenCleanExitAfterBackground() {
        let marker = ExitMarker(fileURL: url)
        XCTAssertEqual(marker.launch(build: "10", phase: .foreground, now: t0).previous, .firstLaunch)
        marker.setPhase(.background, now: t0.addingTimeInterval(60))
        let second = marker.launch(build: "10", phase: .foreground, now: t0.addingTimeInterval(3600))
        XCTAssertEqual(second.previous, .clean)
        XCTAssertEqual(second.record.launches, 2)
        XCTAssertEqual(second.record.uncleanCount, 0)
    }

    func testRunEndingInForegroundIsUncleanAndCounted() {
        let marker = ExitMarker(fileURL: url)
        marker.launch(build: "10", phase: .foreground, now: t0)
        marker.setPhase(.background, now: t0.addingTimeInterval(10))
        marker.setPhase(.foreground, now: t0.addingTimeInterval(20))
        // Same build, and the install predates the run: a real unclean exit, not a reinstall.
        let next = marker.launch(
            build: "10", phase: .foreground, now: t0.addingTimeInterval(30), installedAt: t0.addingTimeInterval(-3600)
        )
        XCTAssertEqual(next.previous, .uncleanInForeground(since: t0.addingTimeInterval(20), build: "10"))
        XCTAssertEqual(next.record.uncleanCount, 1)
        XCTAssertEqual(next.record.lastUnclean, t0.addingTimeInterval(20))
        // The count survives later clean runs.
        marker.setPhase(.background, now: t0.addingTimeInterval(40))
        let third = marker.launch(build: "10", phase: .foreground, now: t0.addingTimeInterval(50))
        XCTAssertEqual(third.previous, .clean)
        XCTAssertEqual(third.record.uncleanCount, 1)
    }

    func testBackgroundLaunchThatEndsInBackgroundIsClean() {
        let marker = ExitMarker(fileURL: url)
        marker.launch(build: "10", phase: .background, now: t0)
        XCTAssertEqual(marker.launch(build: "10", phase: .foreground, now: t0.addingTimeInterval(5)).previous, .clean)
    }

    func testReinstallWhileOpenIsNotACrash() {
        let marker = ExitMarker(fileURL: url)
        marker.launch(build: "11", phase: .foreground, now: t0)
        // New build installed while the app was on screen.
        let newBuild = marker.launch(build: "12", phase: .foreground, now: t0.addingTimeInterval(60))
        XCTAssertEqual(newBuild.previous, .reinstalledWhileOpen(build: "11"))
        XCTAssertEqual(newBuild.record.uncleanCount, 0)
        // Same build re-signed (profile created after the run started) while open.
        let resigned = marker.launch(
            build: "12", phase: .foreground, now: t0.addingTimeInterval(200), installedAt: t0.addingTimeInterval(150)
        )
        XCTAssertEqual(resigned.previous, .reinstalledWhileOpen(build: "12"))
        XCTAssertEqual(resigned.record.uncleanCount, 0)
    }

    func testEndDuringBackgroundAudioIsCountedApart() {
        let marker = ExitMarker(fileURL: url)
        marker.launch(build: "12", phase: .foreground, now: t0)
        marker.setPhase(.backgroundAudio, now: t0.addingTimeInterval(10))
        let next = marker.launch(build: "12", phase: .foreground, now: t0.addingTimeInterval(20))
        XCTAssertEqual(next.previous, .endedDuringBackgroundAudio(since: t0.addingTimeInterval(10), build: "12"))
        XCTAssertEqual(next.record.audioEndCount, 1)
        XCTAssertEqual(next.record.uncleanCount, 0)
    }

    func testClosedFromTheSwitcherIsNotACrash() {
        let marker = ExitMarker(fileURL: url)
        marker.launch(build: "60", phase: .foreground, now: t0)
        marker.setPhase(.inactive, now: t0.addingTimeInterval(10))
        let next = marker.launch(build: "60", phase: .foreground, now: t0.addingTimeInterval(20))
        XCTAssertEqual(next.previous, .closedFromSwitcher(since: t0.addingTimeInterval(10), build: "60"))
        XCTAssertEqual(next.record.uncleanCount, 0)
        // Back in the app after the switcher: an end there is a crash again.
        marker.setPhase(.inactive, now: t0.addingTimeInterval(30))
        marker.setPhase(.foreground, now: t0.addingTimeInterval(31))
        let crash = marker.launch(build: "60", phase: .foreground, now: t0.addingTimeInterval(40))
        XCTAssertEqual(crash.previous, .uncleanInForeground(since: t0.addingTimeInterval(31), build: "60"))
        XCTAssertEqual(crash.record.uncleanCount, 1)
    }

    func testRecordWithoutAudioCountDecodes() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = #"{"build":"11","launches":3,"phase":"background","since":2000000,"uncleanCount":1}"#
        try Data(old.utf8).write(to: url)
        let next = ExitMarker(fileURL: url).launch(build: "11", phase: .foreground, now: t0)
        XCTAssertEqual(next.previous, .clean)
        XCTAssertEqual(next.record.launches, 4)
        XCTAssertEqual(next.record.uncleanCount, 1)
    }

    func testSetPhaseWithoutRecordAndCorruptFileAreHarmless() throws {
        let marker = ExitMarker(fileURL: url)
        marker.setPhase(.background, now: t0)
        XCTAssertNil(marker.read())
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(marker.launch(build: "10", phase: .foreground, now: t0).previous, .firstLaunch)
        XCTAssertEqual(marker.read()?.launches, 1)
    }
}

final class PersistenceProbeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 3_000_000)

    func testAbsentThenPresentKeepsCreationAndCountsLaunches() {
        let first = PersistenceProbe.touch(stored: nil, build: "10", now: t0)
        XCTAssertFalse(first.wasPresent)
        XCTAssertEqual(first.sentinel.launches, 1)
        XCTAssertEqual(first.sentinel.createdBuild, "10")
        let second = PersistenceProbe.touch(stored: first.encoded, build: "11", now: t0.addingTimeInterval(86_400))
        XCTAssertTrue(second.wasPresent)
        XCTAssertEqual(second.sentinel.created, t0)
        XCTAssertEqual(second.sentinel.createdBuild, "10")
        XCTAssertEqual(second.sentinel.lastBuild, "11")
        XCTAssertEqual(second.sentinel.launches, 2)
    }

    func testUnreadableDataCountsAsAbsent() {
        let outcome = PersistenceProbe.touch(stored: Data("garbage".utf8), build: "10", now: t0)
        XCTAssertFalse(outcome.wasPresent)
        XCTAssertEqual(outcome.sentinel.created, t0)
    }

    func testFileVariantRoundTrips() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)/s.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(PersistenceProbe.touch(fileURL: url, build: "10", now: t0)?.wasPresent, false)
        let again = PersistenceProbe.touch(fileURL: url, build: "10", now: t0.addingTimeInterval(1))
        XCTAssertEqual(again?.wasPresent, true)
        XCTAssertEqual(again?.sentinel.launches, 2)
    }
}
