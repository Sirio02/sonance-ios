import Foundation
import SonanceCore
import XCTest

final class NameFoldTests: XCTestCase {
    // MARK: fold / tokens

    func testFoldLowercasesAndDropsAccents() {
        XCTAssertEqual(NameFold.fold("Perch\u{00E9} No"), "perche no")
        XCTAssertEqual(NameFold.fold("Perche\u{0301} No"), "perche no", "decomposed input folds the same")
        XCTAssertEqual(NameFold.fold("CITT\u{00C0}"), "citta")
        XCTAssertEqual(NameFold.fold("Se\u{00F1}or \u{00C5}ngstr\u{00F6}m"), "senor angstrom")
    }

    func testFoldTurnsPunctuationIntoSpaces() {
        XCTAssertEqual(NameFold.fold("Don't Stop!"), "don t stop")
        XCTAssertEqual(NameFold.fold("AB-CD"), "ab cd")
        XCTAssertEqual(NameFold.fold("L\u{2019}amore"), "l amore", "typographic apostrophe is punctuation too")
        XCTAssertEqual(NameFold.fold("  a  --  b  "), "a b")
        XCTAssertEqual(NameFold.fold("one\ttwo\nthree"), "one two three")
    }

    func testFoldKeepsDigitsAndHandlesEmpty() {
        XCTAssertEqual(NameFold.fold("Track 01"), "track 01")
        XCTAssertEqual(NameFold.fold(""), "")
        XCTAssertEqual(NameFold.fold("!!! ---"), "")
    }

    func testTokens() {
        XCTAssertEqual(NameFold.tokens("Banda Uno - Titolo"), ["banda", "uno", "titolo"])
        XCTAssertEqual(NameFold.tokens(""), [])
        XCTAssertEqual(NameFold.tokens("   "), [])
        XCTAssertEqual(NameFold.tokens("Caf\u{00E9}_Noir"), ["cafe", "noir"])
    }

    func testFoldIsIdempotentOnSamples() {
        let samples: [String] = [
            "Perch\u{00E9}? S\u{00EC}!", "L\u{2019}ultimo   Tram", "AB-CD feat. Jay-Zeta", "Z\u{00FC}rich 2011", "  ", "x",
        ]
        for sample: String in samples {
            let once: String = NameFold.fold(sample)
            XCTAssertEqual(NameFold.fold(once), once)
        }
    }

    // MARK: levenshtein / tokensMatch

    func testLevenshtein() {
        XCTAssertEqual(NameFold.levenshtein("kitten", "sitting"), 3)
        XCTAssertEqual(NameFold.levenshtein("flaw", "lawn"), 2)
        XCTAssertEqual(NameFold.levenshtein("", "abc"), 3)
        XCTAssertEqual(NameFold.levenshtein("abc", ""), 3)
        XCTAssertEqual(NameFold.levenshtein("same", "same"), 0)
        XCTAssertEqual(NameFold.levenshtein("", ""), 0)
    }

    func testTokensMatchIsTypoTolerantOnLongTokensOnly() {
        XCTAssertTrue(NameFold.tokensMatch("lanterns", "lanterns"))
        XCTAssertTrue(NameFold.tokensMatch("lanterns", "lanternz"), "one substitution on 5+ scalars")
        XCTAssertTrue(NameFold.tokensMatch("lanterns", "lantern"), "one deletion")
        XCTAssertFalse(NameFold.tokensMatch("lanterns", "lanthers"), "two edits")
        XCTAssertFalse(NameFold.tokensMatch("uno", "una"), "short tokens must be equal")
        XCTAssertFalse(NameFold.tokensMatch("cat", "cut"))
        XCTAssertFalse(NameFold.tokensMatch("abcd", "abce"), "4 scalars is still short")
        XCTAssertTrue(NameFold.tokensMatch("abcde", "abcdf"))
    }

    func testTokensMatchOnHugeTokensOnlyAcceptsEquality() {
        let big: String = String(repeating: "a", count: 5000)
        let almost: String = String(repeating: "a", count: 4999) + "b"
        XCTAssertTrue(NameFold.tokensMatch(big, big))
        XCTAssertFalse(NameFold.tokensMatch(big, almost))
    }

    // MARK: claim / coverage

    func testClaimMarksTheTokensItTakes() {
        var used: [Bool] = [false, false, false, false]
        let share: Double = NameFold.claim(
            need: ["midnight", "lanterns"],
            have: ["banda", "uno", "midnight", "lanterns"],
            used: &used
        )
        XCTAssertEqual(share, 1.0)
        XCTAssertEqual(used, [false, false, true, true])
    }

    func testClaimsAreDisjoint() {
        var used: [Bool] = [false]
        XCTAssertEqual(NameFold.claim(need: ["x"], have: ["x"], used: &used), 1.0)
        XCTAssertEqual(NameFold.claim(need: ["x"], have: ["x"], used: &used), 0.0, "the single token is taken")
        XCTAssertEqual(used, [true])
    }

    func testClaimPartialShare() {
        var used: [Bool] = [false, false]
        let share: Double = NameFold.claim(need: ["alpha", "beta", "gamma"], have: ["alpha", "gamma"], used: &used)
        XCTAssertEqual(share, 2.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(used, [true, true])
    }

    func testClaimJoinedRunOfAdjacentTokens() {
        var used: [Bool] = [false, false, false]
        let share: Double = NameFold.claim(need: ["dark", "side"], have: ["the", "darkside", "moon"], used: &used)
        XCTAssertEqual(share, 1.0)
        XCTAssertEqual(used, [false, true, false])
    }

    func testClaimJoinedRunNeverMatchesASubstring() {
        var used: [Bool] = [false]
        let share: Double = NameFold.claim(need: ["dark", "side"], have: ["darksides"], used: &used)
        XCTAssertEqual(share, 0.0)
        XCTAssertEqual(used, [false])
    }

    func testClaimTypoTolerant() {
        var used: [Bool] = [false]
        XCTAssertEqual(NameFold.claim(need: ["lanterns"], have: ["lanterne"], used: &used), 1.0)
    }

    func testClaimGrowsAShortUsedArray() {
        var used: [Bool] = []
        XCTAssertEqual(NameFold.claim(need: ["a"], have: ["a", "b"], used: &used), 1.0)
        XCTAssertEqual(used, [true, false])
    }

    func testClaimWithEmptyNeedIsZero() {
        var used: [Bool] = [false]
        XCTAssertEqual(NameFold.claim(need: [], have: ["a"], used: &used), 0.0)
        XCTAssertEqual(used, [false])
    }

    func testCoverageDoesNotKeepTheClaim() {
        XCTAssertEqual(NameFold.coverage(need: ["banda", "uno"], have: ["uno"]), 0.5, accuracy: 1e-12)
        XCTAssertEqual(NameFold.coverage(need: ["uno"], have: ["banda", "uno"]), 1.0)
        XCTAssertEqual(NameFold.coverage(need: [], have: ["banda"]), 0.0)
        XCTAssertEqual(NameFold.coverage(need: ["banda"], have: []), 0.0)
    }

    // MARK: mainTitle

    func testMainTitleDropsBracketGroups() {
        XCTAssertEqual(NameFold.mainTitle("Title (Live) [HD]"), "Title")
        XCTAssertEqual(NameFold.mainTitle("A (x) B"), "A   B", "interior spaces are not collapsed")
        XCTAssertEqual(NameFold.mainTitle("  Plain Title  "), "Plain Title")
        XCTAssertEqual(NameFold.mainTitle("Unclosed (title"), "Unclosed (title")
        XCTAssertEqual(NameFold.mainTitle("(Only Brackets)"), "")
        XCTAssertEqual(NameFold.mainTitle(""), "")
    }

    // MARK: Robustness

    func testHostileInputNeverTraps() {
        var generator: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            generator = generator &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return generator >> 33
        }
        for _ in 0..<300 {
            var bytes: [UInt8] = []
            let length: Int = Int(next() % 60)
            for _ in 0..<length { bytes.append(UInt8(truncatingIfNeeded: next())) }
            let text: String = String(decoding: bytes, as: UTF8.self)
            let tokens: [String] = NameFold.tokens(text)
            for token: String in tokens {
                XCTAssertFalse(token.isEmpty)
                XCTAssertFalse(token.contains(" "))
            }
            _ = NameFold.mainTitle(text)
            _ = NameFold.coverage(need: tokens, have: tokens.reversed())
            var used: [Bool] = []
            _ = NameFold.claim(need: tokens, have: Array(tokens.dropFirst()), used: &used)
        }
        let long: String = String(repeating: "(a ", count: 20_000)
        _ = NameFold.fold(long)
        _ = NameFold.mainTitle(long)
    }
}
