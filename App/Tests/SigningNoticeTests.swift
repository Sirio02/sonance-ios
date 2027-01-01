import SonanceDiagnostics
import SwiftUI
import XCTest
@testable import Sonance

/// Slice 9.3: Home's signing warning, closed and shown again.
@MainActor
final class SigningNoticeTests: XCTestCase {
    func testAClosedWarningComesBackOnceExpired() {
        let expiration: Date = Date(timeIntervalSince1970: 1_800_000_000)
        func countdown(hoursLeft: Double) -> SigningCountdown {
            SigningCountdown(expiration: expiration, now: expiration.addingTimeInterval(-hoursLeft * 3_600))
        }
        let model: SigningNoticeModel = SigningNoticeModel()
        model.refresh(countdown(hoursLeft: 30))
        XCTAssertNil(model.notice)
        model.refresh(countdown(hoursLeft: 20))
        XCTAssertEqual(model.notice, SigningNoticeModel.Notice(expiration: expiration, expired: false))
        model.close()
        model.refresh(countdown(hoursLeft: 10))
        XCTAssertNil(model.notice)
        model.refresh(countdown(hoursLeft: -1))
        XCTAssertEqual(model.notice, SigningNoticeModel.Notice(expiration: expiration, expired: true))
    }

    /// The tile "Informazioni" of Ascolti (slice 10.4): few words, coloured when the end is near.
    func testTheTileSaysTheSignatureInFewWords() {
        let now: Date = Date(timeIntervalSince1970: 1_800_000_000)
        func countdown(hoursLeft: Double) -> SigningCountdown {
            SigningCountdown(expiration: now.addingTimeInterval(hoursLeft * 3_600), now: now)
        }
        XCTAssertEqual(SigningText.short(countdown(hoursLeft: 130)), "Firma: 5 giorni")
        XCTAssertEqual(SigningText.short(countdown(hoursLeft: 30)), "Firma: 1 giorno")
        XCTAssertEqual(SigningText.short(countdown(hoursLeft: 5.5)), "Firma: 5 ore")
        XCTAssertEqual(SigningText.short(countdown(hoursLeft: 0.5)), "Firma: meno di un'ora")
        XCTAssertEqual(SigningText.short(countdown(hoursLeft: -1)), "Firma scaduta")
        XCTAssertEqual(SigningText.color(countdown(hoursLeft: 130).level, normal: Color.primary), Color.primary)
        XCTAssertEqual(SigningText.color(countdown(hoursLeft: 30).level, normal: Color.primary), Color.orange)
        XCTAssertEqual(SigningText.color(countdown(hoursLeft: 5).level, normal: Color.primary), Color.red)
    }
}
