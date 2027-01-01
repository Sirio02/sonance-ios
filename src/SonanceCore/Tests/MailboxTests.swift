import SonanceCore
import XCTest

/// The text rules of the mailbox (slice 10.6). Every value is invented.
final class MailboxTests: XCTestCase {
    // MARK: - IDs

    func testAnIDIsSixToTwelveSmallLettersAndDigits() {
        XCTAssertTrue(MailboxID.isValid("abc123"))
        XCTAssertTrue(MailboxID.isValid("abcdef012345"))
        for bad: String in ["", "abc12", "abcdef0123456", "ABC123", "abc_12", "abc 12", "àbc123", "abc12é"] {
            XCTAssertFalse(MailboxID.isValid(bad), bad)
        }
    }

    func testMadeIDsAreValidAndAvoidTheTakenOnes() {
        var made: Set<String> = []
        for _ in 0..<200 {
            let id: String = MailboxID.make(avoiding: made)
            XCTAssertTrue(MailboxID.isValid(id), id)
            XCTAssertFalse(made.contains(id))
            made.insert(id)
        }
    }

    func testOnlyACommandOfARequestHasAnID() {
        XCTAssertEqual(MailboxID.command(for: "abc123"), "rabc123")
        XCTAssertEqual(MailboxID.read(command: "rabc123"), "abc123")
        for bad: String in ["", "r", "start", "xabc123", "/rabc123", "rabc12", "rABC123"] {
            XCTAssertNil(MailboxID.read(command: bad), bad)
        }
    }

    // MARK: - Addresses

    func testAnAddressIsTrimmedAndKeptAsTyped() {
        XCTAssertEqual(MailboxAddress.clean("  https://example.org/a?b=C#d \n"), "https://example.org/a?b=C#d")
        XCTAssertEqual(MailboxAddress.clean("http://example.org"), "http://example.org")
        XCTAssertEqual(MailboxAddress.clean("HTTPS://Example.org/A"), "HTTPS://Example.org/A")
    }

    func testAnAddressWithoutASchemeGetsOne() {
        XCTAssertEqual(MailboxAddress.clean("example.org/a"), "https://example.org/a")
        XCTAssertEqual(MailboxAddress.clean("example.org/a?to=http://example.org"), "https://example.org/a?to=http://example.org")
        XCTAssertEqual(MailboxAddress.clean("example.org:8080/a"), "https://example.org:8080/a")
    }

    func testWhatIsNotAnAddressIsRefused() {
        let bad: [String] = [
            "", "   ", "https://", "https:///a", "https://example.org/a b", "https://example.org/\u{00A0}b", "due parole",
            "parola", "ftp://example.org/a", "file:///a.b", "mailto:nome@example.org", "https://.org", "example.",
            "https://example.org/\u{0}b", "https://?example.org",
        ]
        for text: String in bad { XCTAssertNil(MailboxAddress.clean(text), text) }
    }

    func testAShownAddressHasNoScheme() {
        XCTAssertEqual(MailboxAddress.shown("https://example.org/a?b=c"), "example.org/a?b=c")
        XCTAssertEqual(MailboxAddress.shown("HTTP://example.org"), "example.org")
        for same: String in ["example.org/a", "https://", ""] { XCTAssertEqual(MailboxAddress.shown(same), same) }
    }

    func testTheLengthCountsTheSchemeThatIsAdded() {
        let start: String = "https://example.org/"
        let longest: String = start + String(repeating: "a", count: 250 - start.count)
        XCTAssertEqual(MailboxAddress.clean(longest), longest)
        XCTAssertNil(MailboxAddress.clean(longest + "a"))
        XCTAssertEqual(MailboxAddress.clean(String(longest.dropFirst(8))), longest)
        XCTAssertNil(MailboxAddress.clean(String(longest.dropFirst(8)) + "a"))
    }

    // MARK: - Entries

    func testARequestIsWrittenAndReadBack() {
        let request: MailboxRequest = MailboxRequest(id: "abc123", address: "https://example.org/a")
        XCTAssertEqual(request.entry, MailboxEntry(command: "rabc123", text: "1 https://example.org/a"))
        XCTAssertEqual(MailboxRequest(entry: request.entry), request)
    }

    func testAnEntryThatIsNotARequestIsIgnored() {
        let bad: [(String, String)] = [
            ("start", "1 https://example.org/a"), ("rabc123", "2 https://example.org/a"), ("rabc123", "1"),
            ("rabc123", ""), ("rabc123", "https://example.org/a"), ("rabc123", "1 due parole"),
        ]
        for (command, text) in bad {
            XCTAssertNil(MailboxRequest(entry: MailboxEntry(command: command, text: text)), text)
        }
    }

    func testEveryResultIsReadBack() {
        let file: MailboxFile = MailboxFile(bytes: 4_200_000, fileID: "AbC-1_x", name: "Marea Alta - Porto (dal vivo).m4a")
        var answers: [MailboxAnswer] = [.queued, .working(step: 1), .working(step: 2), .working(step: 3), .done(file)]
        answers += MailboxFailure.allCases.map { (failure: MailboxFailure) -> MailboxAnswer in .failed(failure) }
        for answer: MailboxAnswer in answers {
            let result: MailboxResult = MailboxResult(id: "abc123", answer: answer)
            XCTAssertEqual(MailboxResult(entry: result.entry), result, answer.text)
        }
        XCTAssertEqual(MailboxAnswer(text: "d 4200000 AbC-1_x Marea Alta - Porto (dal vivo).m4a"), .done(file))
        XCTAssertEqual(MailboxAnswer(text: "e too_long"), .failed(.tooLong))
        XCTAssertNil(MailboxResult(entry: MailboxEntry(command: "help", text: "q")))
    }

    func testAnUnknownResultCountsAsFailed() {
        let bad: [String] = [
            "", " ", "x", "z 1", "Q", "e", "e boh", "e TOO_LONG", "d", "d 12", "d 12 abc", "d 12 abc ", "d x abc a.m4a",
            "d -1 abc a.m4a", "d 0 abc a.m4a", "d 99999999999999999999 abc a.m4a", "d 12  a.m4a",
        ]
        for text: String in bad { XCTAssertEqual(MailboxAnswer(text: text), .failed(.failed), text) }
    }

    func testAStepOutOfRangeIsStillWork() {
        XCTAssertEqual(MailboxAnswer(text: "w"), .working(step: 1))
        XCTAssertEqual(MailboxAnswer(text: "w 0"), .working(step: 1))
        XCTAssertEqual(MailboxAnswer(text: "w 9"), .working(step: 3))
    }

    func testRandomTextNeverStopsTheReading() {
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        for _ in 0..<2_000 {
            let count: Int = Int.random(in: 0...40, using: &generator)
            let bytes: [UInt8] = (0..<count).map { (_: Int) -> UInt8 in UInt8.random(in: 0...255, using: &generator) }
            let text: String = String(decoding: bytes, as: UTF8.self)
            for start: String in ["", "d ", "w ", "1 ", "d 5 "] {
                _ = MailboxAnswer(text: start + text)
                _ = MailboxRequest(entry: MailboxEntry(command: "rabc123", text: start + text))
            }
            _ = MailboxAddress.clean(text)
            let name: String = MailboxFileName.safe(text)
            XCTAssertFalse(name.isEmpty)
            XCTAssertFalse(name.hasPrefix("."))
            XCTAssertFalse(name.contains("/"))
            XCTAssertLessThanOrEqual(name.utf8.count, 190)
        }
    }

    // MARK: - Capacity

    private func requests(_ count: Int, address: String = "https://example.org/a") -> [MailboxRequest] {
        return (0..<count).map { (index: Int) -> MailboxRequest in
            MailboxRequest(id: "abcde\(index)", address: address)
        }
    }

    func testEightEntriesFitAndANinthDoesNot() {
        XCTAssertTrue(MailboxRules.fits([]))
        let longest: String = "https://example.org/" + String(repeating: "a", count: 230)
        XCTAssertTrue(MailboxRules.fits(requests(8, address: longest)))
        XCTAssertFalse(MailboxRules.fits(requests(9)))
    }

    func testCharactersAreCountedAsBytes() {
        // 230 characters of three bytes: about 720 bytes an entry.
        let heavy: String = "https://example.org/" + String(repeating: "\u{6E2F}", count: 230)
        XCTAssertTrue(MailboxRules.fits(requests(5, address: heavy)))
        XCTAssertFalse(MailboxRules.fits(requests(6, address: heavy)))
    }

    // MARK: - The view of a request

    func testARequestWithoutAnyResultForFifteenSecondsSaysTheComputerSeemsOff() {
        XCTAssertEqual(MailboxRules.state(answer: nil, secondsWaited: nil), .waiting)
        XCTAssertEqual(MailboxRules.state(answer: nil, secondsWaited: 14.9), .waiting)
        XCTAssertEqual(MailboxRules.state(answer: nil, secondsWaited: 15), .computerOff)
    }

    func testAnyResultMeansSeen() {
        let file: MailboxFile = MailboxFile(bytes: 1, fileID: "a", name: "a.m4a")
        XCTAssertEqual(MailboxRules.state(answer: .queued, secondsWaited: 100), .queued)
        XCTAssertEqual(MailboxRules.state(answer: .working(step: 2), secondsWaited: 100), .working(step: 2))
        XCTAssertEqual(MailboxRules.state(answer: .done(file), secondsWaited: nil), .ready(file))
        XCTAssertEqual(MailboxRules.state(answer: .failed(.live), secondsWaited: 100), .failed(.live))
    }

    func testTheRetriesGetSlowerUpToALimit() {
        XCTAssertEqual(MailboxRules.retryDelay(failures: 0, limit: 60), 2)
        XCTAssertEqual(MailboxRules.retryDelay(failures: 1, limit: 60), 2)
        XCTAssertEqual(MailboxRules.retryDelay(failures: 2, limit: 60), 4)
        XCTAssertEqual(MailboxRules.retryDelay(failures: 5, limit: 60), 32)
        XCTAssertEqual(MailboxRules.retryDelay(failures: Int.max, limit: 60), 60)
    }

    // MARK: - File names

    func testAGoodNameIsLeftAlone() {
        let name: String = "Marea Alta - Città d'acqua (feat. Orsa Minore).m4a"
        XCTAssertEqual(MailboxFileName.safe(name), name)
        XCTAssertTrue(MailboxFileName.isAudio(name))
    }

    func testANameCannotLeaveItsFolder() {
        XCTAssertEqual(MailboxFileName.safe("../../a.m4a"), "-..-a.m4a")
        XCTAssertEqual(MailboxFileName.safe("Uno/Due\\Tre:Quattro.mp3"), "Uno-Due-Tre-Quattro.mp3")
        XCTAssertEqual(MailboxFileName.safe("..nascosto.mp3"), "nascosto.mp3")
        XCTAssertEqual(MailboxFileName.safe("a\u{0}\nb.mp3"), "a  b.mp3")
        for empty: String in ["", ".", "..", "  ", "..."] { XCTAssertEqual(MailboxFileName.safe(empty), "Brano", empty) }
    }

    func testALongNameKeepsItsExtension() {
        let long: String = MailboxFileName.safe(String(repeating: "è", count: 400) + ".flac")
        XCTAssertTrue(long.hasSuffix("è.flac"))
        XCTAssertLessThanOrEqual(long.utf8.count, MailboxFileName.maximumBytes + 5)
        XCTAssertEqual(MailboxFileName.safe("Porto . .M4A"), "Porto.M4A")
        XCTAssertEqual(MailboxFileName.safe("Vol. 2"), "Vol. 2")
    }

    func testTheTitleOfAFileHasNoExtension() {
        XCTAssertEqual(MailboxFileName.title("Velluto Blu - Lanterne.m4a"), "Velluto Blu - Lanterne")
        XCTAssertEqual(MailboxFileName.title("Lanterne vol. 2.mp3"), "Lanterne vol. 2")
        for same: String in ["Lanterne", "Lanterne feat. Orsa", ".m4a", "Lanterne.", ""] {
            XCTAssertEqual(MailboxFileName.title(same), same)
        }
    }

    func testOnlyMusicIsAudio() {
        for bad: String in ["a.txt", "a.jpg", "a", ".m4a", "a.ogg"] { XCTAssertFalse(MailboxFileName.isAudio(bad), bad) }
    }

    // MARK: - Token and chat

    private static let token: String = "123456:TEST-token_for-the-tests"

    func testTheTokenAndTheChatAreCheckedOneByOne() {
        XCTAssertEqual(MailboxCredentials.cleanToken(" \(Self.token)\n"), Self.token)
        for bad: String in ["", "123456", "abc:TEST-token_for-the-tests", "123456:short", "123456:TEST-token/for-the-tests",
                            "123456:TEST-token_for-the-tests:x", ":TEST-token_for-the-tests", "123456:TEST token for the tests"] {
            XCTAssertNil(MailboxCredentials.cleanToken(bad), bad)
        }
        XCTAssertEqual(MailboxCredentials.cleanChat(" 42 "), 42)
        XCTAssertEqual(MailboxCredentials.cleanChat("-42"), -42)
        for bad: String in ["", "0", "nome", "4 2", "99999999999999999999"] { XCTAssertNil(MailboxCredentials.cleanChat(bad), bad) }
    }

    func testPrintingTheCredentialsShowsNothing() throws {
        let credentials: MailboxCredentials = try XCTUnwrap(MailboxCredentials(token: Self.token, chat: "987654321"))
        var dumped: String = ""
        dump(credentials, to: &dumped)
        for text: String in ["\(credentials)", String(reflecting: credentials), String(describing: Optional(credentials)), dumped] {
            XCTAssertFalse(text.contains("TEST"), "the token is shown")
            XCTAssertFalse(text.contains("987654321"), "the chat is shown")
        }
    }
}
