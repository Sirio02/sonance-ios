import Foundation
import SonanceCore
import XCTest

final class NameParserTests: XCTestCase {
    private let parser: NameParser = NameParser()

    private func cleaned(_ name: String) -> String {
        return parser.parse(name).cleaned
    }

    private func pair(_ artist: String, _ title: String) -> NameSplit {
        return NameSplit(artist: artist, title: title)
    }

    // MARK: Plain names and separators

    func testPlainArtistTitle() {
        let parsed: ParsedName = parser.parse("Banda Uno - Midnight Lanterns")
        XCTAssertEqual(parsed.cleaned, "Banda Uno - Midnight Lanterns")
        XCTAssertEqual(parsed.tokens, ["banda", "uno", "midnight", "lanterns"])
        XCTAssertEqual(parsed.splitPairs, [pair("Banda Uno", "Midnight Lanterns")])
        XCTAssertEqual(parsed.provisional, pair("Banda Uno", "Midnight Lanterns"))
        XCTAssertFalse(parsed.isLive)
        XCTAssertEqual(parsed.versions, [])
    }

    func testNoSeparatorMeansNoArtist() {
        let parsed: ParsedName = parser.parse("Titolo Senza Artista")
        XCTAssertEqual(parsed.splitPairs, [])
        XCTAssertEqual(parsed.provisional, pair("", "Titolo Senza Artista"))
        XCTAssertEqual(parsed.tokens, ["titolo", "senza", "artista"])
    }

    func testThreePartsGiveTwoPairs() {
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo - Parte Due")
        XCTAssertEqual(
            parsed.splitPairs,
            [pair("Banda Uno", "Titolo Parte Due"), pair("Titolo", "Parte Due")]
        )
        XCTAssertEqual(parsed.provisional, pair("Banda Uno", "Titolo Parte Due"))
    }

    func testFourPartsStillGiveTwoPairs() {
        let parsed: ParsedName = parser.parse("A - B - C - D")
        XCTAssertEqual(parsed.splitPairs, [pair("A", "B C D"), pair("B", "C D")])
    }

    func testDashesInsideNamesAreNotSeparators() {
        XCTAssertEqual(parser.parse("AB-CD - Titolo").splitPairs, [pair("AB-CD", "Titolo")])
        XCTAssertEqual(parser.parse("Banda Uno - Re-Entry").splitPairs, [pair("Banda Uno", "Re-Entry")])
        XCTAssertEqual(parser.parse("AB-CD").splitPairs, [])
    }

    func testUnderscoresAreSpaces() {
        XCTAssertEqual(cleaned("Banda_Uno_-_Titolo_Lungo"), "Banda Uno - Titolo Lungo")
        XCTAssertEqual(cleaned("Banda__Uno"), "Banda Uno")
    }

    func testTypographicDashesBecomeSeparators() {
        XCTAssertEqual(parser.parse("Banda Uno \u{2013} Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        XCTAssertEqual(parser.parse("Banda Uno \u{2014} Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        XCTAssertEqual(parser.parse("Banda_Uno_\u{2013}_Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        // Without spaces around it, a dash belongs to the name.
        XCTAssertEqual(parser.parse("Jay\u{2013}Zeta - Titolo").splitPairs, [pair("Jay\u{2013}Zeta", "Titolo")])
    }

    func testDanglingSeparatorsAreTrimmed() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo -"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("- Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("-"), "")
        XCTAssertEqual(cleaned(" - - "), "")
    }

    // MARK: Track numbers

    func testLeadingTrackNumbers() {
        XCTAssertEqual(cleaned("01 - Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("01. Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("01 Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("7. Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("12) Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("007 - Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(parser.parse("01 - Titolo").provisional, pair("", "Titolo"))
    }

    func testNumbersThatAreNotTrackNumbersStay() {
        XCTAssertEqual(cleaned("12 Banda Uno - Titolo"), "12 Banda Uno - Titolo", "a bare number may be a title")
        XCTAssertEqual(cleaned("1999 - Banda Uno"), "1999 - Banda Uno", "four digits are a year")
        XCTAssertEqual(cleaned("3.5 Titolo"), "3.5 Titolo")
        XCTAssertEqual(cleaned("99 Titolo - Banda Uno"), "99 Titolo - Banda Uno")
        XCTAssertEqual(cleaned("01"), "01", "nothing is dropped when nothing would be left")
        XCTAssertEqual(cleaned("01 -"), "")
    }

    // MARK: Noise

    func testNoiseBracketsAreDropped() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Video)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [HD]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Lyrics)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Audio)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Visual)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Video) [HD]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Music Video)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Video Ufficiale)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Sanremo 2019)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (2011)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo []"), "Banda Uno - Titolo")
    }

    func testBitrateAndFormatNoise() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo [320kbps]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (320 kbps)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo 320kbps"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [Free Download]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [Explicit]"), "Banda Uno - Titolo")
    }

    func testUrlsAreNoise() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (www.fakesite.com)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("www.fakesite.com - Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("[fakesite.com] Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo http://fakesite.com/dl"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo - fakesite.com"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Vol.2 - Mr.Zeta"), "Banda Uno - Vol.2 - Mr.Zeta", "no top-level domain")
    }

    func testNoiseWordsInTheMiddleStayInTheTextButNotInTheTokens() {
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo Official Video Parte Due")
        XCTAssertEqual(parsed.cleaned, "Banda Uno - Titolo Official Video Parte Due")
        XCTAssertEqual(parsed.tokens, ["banda", "uno", "titolo", "parte", "due"])
    }

    func testMixedBracketsKeepTheVersionWord() {
        // "Official Remix" is not pure noise: the brackets go, the version word stays (rule 3).
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Remix)"), "Banda Uno - Titolo Remix")
        XCTAssertEqual(parser.parse("Banda Uno - Titolo (Official Remix)").versions, ["remix"])
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Parte Due)"), "Banda Uno - Titolo Parte Due")
    }

    // MARK: Versions

    func testVersionsAreKeptAsAttributes() {
        let live: ParsedName = parser.parse("Banda Uno - Titolo (Live)")
        XCTAssertEqual(live.cleaned, "Banda Uno - Titolo Live")
        XCTAssertEqual(live.versions, ["live"])
        XCTAssertTrue(live.isLive)

        let remastered: ParsedName = parser.parse("Banda Uno - Titolo (Remastered 2011)")
        XCTAssertEqual(remastered.cleaned, "Banda Uno - Titolo Remastered 2011")
        XCTAssertEqual(remastered.versions, ["remastered"])
        XCTAssertFalse(remastered.isLive)

        XCTAssertEqual(parser.parse("Banda Uno - Titolo (Remix)").versions, ["remix"])
        XCTAssertEqual(parser.parse("Banda Uno - Titolo (Acoustic)").versions, ["acoustic"])
        XCTAssertEqual(parser.parse("Banda Uno - Titolo [Unplugged]").versions, ["unplugged"])
        XCTAssertTrue(parser.parse("Banda Uno - Titolo [Unplugged]").isLive)
    }

    func testVersionsComeInOrderWithoutRepeats() {
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo (Live) (Acoustic) (Live)")
        XCTAssertEqual(parsed.versions, ["live", "acoustic"])
    }

    func testVersionAfterNoiseIsStillFound() {
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo (Live) (Official Video)")
        XCTAssertEqual(parsed.cleaned, "Banda Uno - Titolo Live")
        XCTAssertEqual(parsed.versions, ["live"])
    }

    // MARK: Featuring

    func testFeatBracketsAreUnwrapped() {
        let parsed: ParsedName = parser.parse("Banda Uno (feat. Neon Corsari) - Titolo")
        XCTAssertEqual(parsed.cleaned, "Banda Uno feat. Neon Corsari - Titolo")
        XCTAssertEqual(parsed.tokens, ["banda", "uno", "neon", "corsari", "titolo"])
        XCTAssertEqual(parsed.splitPairs, [pair("Banda Uno feat. Neon Corsari", "Titolo")])
    }

    func testFeatMarkersAllUnwrapToTheSameForm() {
        let expected: String = "Banda Uno - Titolo feat. Neon Corsari"
        XCTAssertEqual(cleaned("Banda Uno - Titolo (feat. Neon Corsari)"), expected)
        XCTAssertEqual(cleaned("Banda Uno - Titolo (ft. Neon Corsari)"), expected)
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Featuring Neon Corsari)"), expected)
        XCTAssertEqual(cleaned("Banda Uno - Titolo (con Neon Corsari)"), expected)
        XCTAssertEqual(cleaned("Banda Uno - Titolo [with Neon Corsari]"), expected)
        XCTAssertEqual(cleaned("Banda Uno - Titolo (feat Neon Corsari)"), expected)
        // "con" must be a whole word.
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Conmigo)"), "Banda Uno - Titolo Conmigo")
    }

    func testGuestAfterTheTitleMovesToTheArtistSide() {
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo (ft. Neon Corsari)")
        XCTAssertEqual(parsed.splitPairs, [pair("Banda Uno feat. Neon Corsari", "Titolo")])
        XCTAssertEqual(parsed.provisional, pair("Banda Uno feat. Neon Corsari", "Titolo"))
        // Unbracketed, and the version word ends the guest list.
        XCTAssertEqual(
            parser.parse("Banda Uno - Titolo feat. Neon Corsari Live").splitPairs,
            [pair("Banda Uno feat. Neon Corsari", "Titolo Live")]
        )
        XCTAssertEqual(
            parser.parse("Banda Uno - Titolo (feat. Neon Corsari) (Live)").splitPairs,
            [pair("Banda Uno feat. Neon Corsari", "Titolo Live")]
        )
    }

    func testTitleThatEndsWithTheMarkerIsLeftAlone() {
        XCTAssertEqual(parser.parse("Banda Uno - Titolo feat.").splitPairs, [pair("Banda Uno", "Titolo feat.")])
    }

    // MARK: Producer credits and counters

    func testProducerCreditsAreDropped() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (prod. Zeno Pepe)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [Prod by Zeno Pepe]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo prod. by Zeno Pepe"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo prod Zeno Pepe - Parte Due"), "Banda Uno - Titolo - Parte Due")
        XCTAssertEqual(
            cleaned("Banda Uno prod. Zeno Pepe feat. Neon Corsari - Titolo"),
            "Banda Uno feat. Neon Corsari - Titolo"
        )
        XCTAssertEqual(cleaned("Banda Uno - Producer Blues"), "Banda Uno - Producer Blues", "whole word only")
    }

    func testTrailingDuplicateCounter() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (1)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo  (12)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Live) (2)"), "Banda Uno - Titolo Live")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Parte 1)"), "Banda Uno - Titolo Parte 1")
    }

    // MARK: Unicode

    func testAccentsAndTypographicApostrophesFoldInTokens() {
        let parsed: ParsedName = parser.parse("Dani\u{00E8}le Verde - L\u{2019}ultimo Tram")
        XCTAssertEqual(parsed.tokens, ["daniele", "verde", "l", "ultimo", "tram"])
        XCTAssertEqual(parsed.splitPairs, [pair("Dani\u{00E8}le Verde", "L\u{2019}ultimo Tram")])
        let decomposed: ParsedName = parser.parse("Daniele\u{0300} Verde - Tram")
        XCTAssertEqual(decomposed.tokens, ["daniele", "verde", "tram"])
    }

    // MARK: Degenerate input

    func testEmptyAndNoiseOnlyNames() {
        let empty: ParsedName = parser.parse("")
        XCTAssertEqual(empty.cleaned, "")
        XCTAssertEqual(empty.tokens, [])
        XCTAssertEqual(empty.splitPairs, [])
        XCTAssertEqual(empty.provisional, pair("", ""))

        let noise: ParsedName = parser.parse("(Official Video)")
        XCTAssertEqual(noise.cleaned, "")
        XCTAssertEqual(noise.tokens, [])
        XCTAssertEqual(noise.provisional, pair("", "(Official Video)"), "shows the file name when nothing is left")

        XCTAssertEqual(parser.parse("   ").provisional, pair("", ""))
    }

    func testUnbalancedBracketsDoNotTrap() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Live"), "Banda Uno - Titolo (Live")
        XCTAssertEqual(cleaned("Banda Uno - Titolo Live)"), "Banda Uno - Titolo Live)")
        XCTAssertEqual(cleaned("((("), "(((")
        XCTAssertEqual(cleaned("[(])"), ")", "the group ends at the first closing bracket of either kind")
    }

    func testCustomConfigNoiseTokens() {
        var config: RecognitionConfig = RecognitionConfig()
        config.noiseTokens.insert("fantasma")
        let custom: NameParser = NameParser(config: config)
        XCTAssertEqual(custom.parse("Banda Uno - Titolo Fantasma").tokens, ["banda", "uno", "titolo"])
        XCTAssertEqual(custom.parse("Banda Uno - Titolo (Fantasma)").cleaned, "Banda Uno - Titolo")
    }

    // MARK: splitArtists

    func testSplitArtists() {
        XCTAssertEqual(NameParser.splitArtists("Banda Uno"), ["Banda Uno"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno feat. Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno FT Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno featuring Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno with Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno con Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno & Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno x Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno X Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno e Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno and Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno, Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno; Neon Corsari"), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(NameParser.splitArtists("A,B"), ["A", "B"])
    }

    func testSplitArtistsMultipleAndMixedMarkers() {
        XCTAssertEqual(NameParser.splitArtists("A, B & C"), ["A", "B", "C"])
        XCTAssertEqual(NameParser.splitArtists("A feat. B & C"), ["A", "B", "C"])
        XCTAssertEqual(NameParser.splitArtists("A x B x C"), ["A", "B", "C"])
        XCTAssertEqual(NameParser.splitArtists("A, B e C"), ["A", "B", "C"])
        XCTAssertEqual(NameParser.splitArtists("A feat. & B"), ["A", "B"])
        XCTAssertEqual(NameParser.splitArtists("Lumi di Sera feat. Tre Lune Storte"), ["Lumi di Sera", "Tre Lune Storte"])
    }

    func testSplitArtistsKeepsMarkersAtTheEdgesOfAName() {
        XCTAssertEqual(NameParser.splitArtists("Agente X"), ["Agente X"])
        XCTAssertEqual(NameParser.splitArtists("X Marte"), ["X Marte"])
        XCTAssertEqual(NameParser.splitArtists("E Corvi"), ["E Corvi"])
        XCTAssertEqual(NameParser.splitArtists("Mr Con"), ["Mr Con"])
        XCTAssertEqual(NameParser.splitArtists("Banda Uno,"), ["Banda Uno"])
    }

    func testSplitArtistsDegenerate() {
        XCTAssertEqual(NameParser.splitArtists(""), [])
        XCTAssertEqual(NameParser.splitArtists("   "), [])
        XCTAssertEqual(NameParser.splitArtists(" , ; "), [])
        XCTAssertEqual(NameParser.splitArtists("&"), ["&"])
    }

    // MARK: Rules from the real corpus (slice 4.5b, ADR 0031 amendment)

    func testGluedNoiseTokensAreNoise() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (TestoLyrics)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - TITOLO (LyricsTesto)"), "Banda Uno - TITOLO")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [OfficialVideo]"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (VideoclipUfficiale)"), "Banda Uno - Titolo")
        // One part that is not noise, or parts that are too short: the token is kept.
        XCTAssertEqual(cleaned("Banda Uno - Titolo (TestoLunare)"), "Banda Uno - Titolo TestoLunare")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (HdHq)"), "Banda Uno - Titolo HdHq")
    }

    func testNewNoiseTokens() {
        XCTAssertEqual(parser.parse("Banda Uno - Titolo Vevo").tokens, ["banda", "uno", "titolo"])
        XCTAssertEqual(cleaned("Banda Uno - Titolo (MV)"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [Vevo]"), "Banda Uno - Titolo")
        XCTAssertTrue(RecognitionConfig.defaultNoiseTokens.isSuperset(of: ["vevo", "mv", "performance"]))
    }

    func testTrailingNoiseWordsAreDropped() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo Official Video"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo Lyrics HD"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo TestoLyrics"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Titolo Senza Artista Official Video"), "Titolo Senza Artista")
        XCTAssertEqual(cleaned("Banda Uno - Titolo Live Performance"), "Banda Uno - Titolo Live")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Live Performance) Vevo X"), "Banda Uno - Titolo Live")
    }

    func testTruncatedTailAfterNoiseIsDropped() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo Videoclip Uffici"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo Official Vi"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo Official Video Ufficia"), "Banda Uno - Titolo")
        // A fragment without a noise word before it is a real word.
        XCTAssertEqual(cleaned("Banda Uno - Nulla da Me"), "Banda Uno - Nulla da Me")
        XCTAssertEqual(cleaned("Banda Uno - Luci di Sabato Test"), "Banda Uno - Luci di Sabato Test")
        XCTAssertEqual(cleaned("Banda Uno - Test"), "Banda Uno - Test")
    }

    func testTrailingNoiseNeverEatsTheWholeTitle() {
        XCTAssertEqual(cleaned("Banda Uno - Video"), "Banda Uno - Video")
        XCTAssertEqual(cleaned("Video"), "Video")
        XCTAssertEqual(cleaned("Official Video"), "Official Video")
        XCTAssertEqual(cleaned("Banda Uno - The Original"), "Banda Uno - The Original")
        XCTAssertEqual(parser.parse("Banda Uno - Titolo feat.").splitPairs, [pair("Banda Uno", "Titolo feat.")])
    }

    func testLeadingMVIsADownloadTag() {
        XCTAssertEqual(cleaned("MV Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("mv Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(parser.parse("MV Banda Uno - Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        XCTAssertEqual(cleaned("MV"), "MV")
        XCTAssertEqual(cleaned("MVP Banda Uno - Titolo"), "MVP Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - MV Titolo"), "Banda Uno - MV Titolo")
    }

    func testVersionBracketKeepsOnlyTheVersionWord() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Neon Corsari Remix)"), "Banda Uno - Titolo Remix")
        XCTAssertEqual(cleaned("Banda Uno - Titolo [Neon Corsari Remix]"), "Banda Uno - Titolo Remix")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Ombra Corta Cover)"), "Banda Uno - Titolo Cover")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Official Live Performance)"), "Banda Uno - Titolo Live")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Live at Piazza Finta)"), "Banda Uno - Titolo Live")
        let parsed: ParsedName = parser.parse("Banda Uno - Titolo (Neon Corsari Remix)")
        XCTAssertEqual(parsed.versions, ["remix"])
        XCTAssertEqual(parsed.splitPairs, [pair("Banda Uno", "Titolo Remix")])
        XCTAssertTrue(parser.parse("Banda Uno - Titolo (Official Live Performance)").isLive)
    }

    func testVersionBracketKeepsVersionQualifiersAndYears() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Extended Mix)"), "Banda Uno - Titolo Extended Mix")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Radio Edit)"), "Banda Uno - Titolo Radio Edit")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Acoustic Version)"), "Banda Uno - Titolo Acoustic Version")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Live 2009)"), "Banda Uno - Titolo Live 2009")
        XCTAssertEqual(cleaned("Banda Uno - Titolo (2015 Remaster)"), "Banda Uno - Titolo 2015 Remaster")
        // A featuring credit is not a version qualifier: the bracket is left to the featuring logic.
        XCTAssertEqual(
            cleaned("Banda Uno - Titolo (Live feat. Neon Corsari)"),
            "Banda Uno - Titolo Live feat. Neon Corsari"
        )
        // No version word: nothing changes.
        XCTAssertEqual(cleaned("Banda Uno - Titolo (Notte Lunga)"), "Banda Uno - Titolo Notte Lunga")
    }

    func testNumberBetweenSeparatorsIsDropped() {
        XCTAssertEqual(cleaned("Banda Uno - 02 - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(parser.parse("Banda Uno - 02 - Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        XCTAssertEqual(cleaned("Banda Uno - 7 - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - 123 - Titolo - Parte Due"), "Banda Uno - Titolo - Parte Due")
        // Four digits are a year, the first and the last part stay, mixed parts stay.
        XCTAssertEqual(cleaned("Banda Uno - 1999 - Titolo"), "Banda Uno - 1999 - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo - 02"), "Banda Uno - Titolo - 02")
        XCTAssertEqual(cleaned("Banda Uno - 02"), "Banda Uno - 02")
        XCTAssertEqual(cleaned("Banda Uno - 02a - Titolo"), "Banda Uno - 02a - Titolo")
    }

    func testWideSpaceRunBeforeADashIsALostAmpersand() {
        let parsed: ParsedName = parser.parse("Banda Uno   Neon Corsari - Titolo")
        XCTAssertEqual(parsed.cleaned, "Banda Uno & Neon Corsari - Titolo")
        XCTAssertEqual(parsed.splitPairs, [pair("Banda Uno & Neon Corsari", "Titolo")])
        XCTAssertEqual(NameParser.splitArtists(parsed.splitPairs[0].artist), ["Banda Uno", "Neon Corsari"])
        XCTAssertEqual(cleaned("A   B   C - Titolo"), "A & B & C - Titolo")
        XCTAssertEqual(cleaned("Banda Uno   Neon Corsari - Titolo (VIDEOCLIP UFFICIALE)"), "Banda Uno & Neon Corsari - Titolo")
        // Runs of one or two spaces, runs next to a dash, at the ends or after the last dash are plain spaces.
        XCTAssertEqual(cleaned("Banda Uno  Neon Corsari - Titolo"), "Banda Uno Neon Corsari - Titolo")
        XCTAssertEqual(cleaned("Banda Uno   -   Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("   Banda Uno - Titolo   "), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno - Titolo   Parte Due"), "Banda Uno - Titolo Parte Due")
    }

    func testWideSpaceRunsAfterTheFirstDashOrAfterATrackNumberAreNotAmpersands() {
        XCTAssertEqual(cleaned("Banda Uno - Titolo   Parte Due - Live"), "Banda Uno - Titolo Parte Due - Live")
        XCTAssertEqual(cleaned("01   Banda Uno - Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("01.   Banda Uno   Neon Corsari - Titolo"), "Banda Uno & Neon Corsari - Titolo")
        XCTAssertEqual(parser.parse("01   Banda Uno - Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
    }

    func testAliasKeysKeepVersionBracketsWhole() {
        let first: ParsedName = parser.parse("Banda Uno - Titolo (Neon Corsari Remix)")
        let second: ParsedName = parser.parse("Banda Uno - Titolo (Ombra Corta Remix)")
        XCTAssertEqual(first.cleaned, second.cleaned, "the display cleaning keeps only the version word")
        XCTAssertNotEqual(first.aliasKey, second.aliasKey, "a remembered choice must not leak to another remixer")
        XCTAssertEqual(first.aliasKey, SearchKey.make("Banda Uno - Titolo Neon Corsari Remix"))
    }

    func testLegacyAliasKeyIsTheCleaningBeforeSlice45b() {
        // Aliases saved before the six rules were keyed with the old cleaning; a lookup still finds them.
        let glued: ParsedName = parser.parse("Banda Uno- Titolo")
        XCTAssertEqual(glued.legacyAliasKey, SearchKey.make("Banda Uno- Titolo"))
        XCTAssertEqual(glued.aliasKey, SearchKey.make("Banda Uno - Titolo"))
        XCTAssertEqual(glued.aliasLookupKeys, [glued.aliasKey, glued.legacyAliasKey])

        let tail: ParsedName = parser.parse("Banda Uno - Titolo Vevo")
        XCTAssertEqual(tail.legacyAliasKey, SearchKey.make("Banda Uno - Titolo Vevo"))
        XCTAssertEqual(tail.aliasKey, SearchKey.make("Banda Uno - Titolo"))

        let remix: ParsedName = parser.parse("Banda Uno - Titolo (Official Remix)")
        XCTAssertEqual(remix.legacyAliasKey, SearchKey.make("Banda Uno - Titolo Official Remix"))

        let wide: ParsedName = parser.parse("Banda Uno   Neon Corsari - Titolo")
        XCTAssertEqual(wide.legacyAliasKey, SearchKey.make("Banda Uno Neon Corsari - Titolo"))
    }

    func testAliasLookupKeysDoNotRepeatOrIncludeEmptyKeys() {
        let plain: ParsedName = parser.parse("Banda Uno - Titolo")
        XCTAssertEqual(plain.aliasKey, plain.legacyAliasKey)
        XCTAssertEqual(plain.aliasLookupKeys, [plain.aliasKey])
        XCTAssertEqual(parser.parse("").aliasLookupKeys, [])
    }

    func testWideSpaceRunWithoutADashIsTheSeparator() {
        XCTAssertEqual(parser.parse("Banda Uno   Titolo Lungo").splitPairs, [pair("Banda Uno", "Titolo Lungo")])
        XCTAssertEqual(cleaned("Banda Uno   Titolo   Parte Due"), "Banda Uno - Titolo Parte Due")
        XCTAssertEqual(cleaned("Banda Uno   Titolo   Prod. Zeno Pepe"), "Banda Uno - Titolo")
        XCTAssertEqual(cleaned("Banda Uno\t\t\tTitolo"), "Banda Uno - Titolo")
    }

    func testNoSeparatorMeansNoGuessedPair() {
        XCTAssertEqual(parser.parse("Banda Uno Titolo Lungo").splitPairs, [])
        XCTAssertEqual(parser.parse("Banda Uno  Titolo Lungo").splitPairs, [])
        XCTAssertEqual(parser.parse("Titolo Senza Artista Official Video").splitPairs, [])
    }

    func testGluedDashIsASeparatorOnlyWhenAlone() {
        XCTAssertEqual(cleaned("Banda Uno- Titolo"), "Banda Uno - Titolo")
        XCTAssertEqual(parser.parse("Banda Uno- Titolo").splitPairs, [pair("Banda Uno", "Titolo")])
        XCTAssertEqual(cleaned("Banda Uno   Neon Corsari- Titolo"), "Banda Uno & Neon Corsari - Titolo")
        // Another separator, two glued dashes, no space after the dash or nothing after it: unchanged.
        XCTAssertEqual(cleaned("Banda Uno - Titolo- Parte Due"), "Banda Uno - Titolo- Parte Due")
        XCTAssertEqual(parser.parse("Banda Uno- Titolo- Parte Due").splitPairs, [])
        XCTAssertEqual(parser.parse("Jay-Zeta Titolo").splitPairs, [])
        XCTAssertEqual(parser.parse("Jay-Zeta - Titolo").splitPairs, [pair("Jay-Zeta", "Titolo")])
        XCTAssertEqual(cleaned("Banda Uno-"), "Banda Uno-")
    }

    func testRealPatternsEndToEnd() {
        XCTAssertEqual(
            parser.parse("Banda Uno - Titolo ft. Neon Corsari (TestoLyrics)").splitPairs,
            [pair("Banda Uno feat. Neon Corsari", "Titolo")]
        )
        XCTAssertEqual(
            parser.parse("Banda Uno- Titolo (Ombra Corta Remix)").splitPairs,
            [pair("Banda Uno", "Titolo Remix")]
        )
        XCTAssertEqual(
            parser.parse("Banda Uno   Neon Corsari - Titolo (Ombra Corta Cover)").splitPairs,
            [pair("Banda Uno & Neon Corsari", "Titolo Cover")]
        )
        XCTAssertEqual(
            parser.parse("MV Banda Uno - 02 - Titolo (Official Video) Vevo").splitPairs,
            [pair("Banda Uno", "Titolo")]
        )
    }

    // MARK: Fuzz

    func testRandomTextKeepsTheInvariants() {
        var generator: UInt64 = 0x2545_F491_4F6C_DD1D
        func next() -> UInt64 {
            generator = generator &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return generator >> 33
        }
        let pieces: [String] = [
            "Banda", "Uno", "a", "B", "(", ")", "[", "]", " ", "  ", "-", " - ", "_", "\u{2013}", " \u{2014} ", "feat.",
            "ft", "prod", "prod.", "by", "01", "01 - ", "(1)", "www.fakesite.com", "kbps", "320kbps", "Live", "(Live)",
            "\u{00E9}", "\u{0301}", "'", "\u{2019}", "\t", "&", ",", ";", "x", "http://", ".", "/", "2011", "\u{FEFF}",
            "\u{1F3B5}", "-", "- ", " -", "   ", "Vevo", "MV ", "TestoLyrics", "(Remix)", "02", " - 02 - ", "Official ",
            "(Official Live Performance)", "Uffici", "-  ",
        ]
        for _ in 0..<3000 {
            var name: String = ""
            let count: Int = Int(next() % 24)
            for _ in 0..<count { name += pieces[Int(next() % UInt64(pieces.count))] }
            let parsed: ParsedName = parser.parse(name)
            XCTAssertFalse(parsed.cleaned.hasPrefix(" "), "\(name.debugDescription)")
            XCTAssertFalse(parsed.cleaned.hasSuffix(" "), "\(name.debugDescription)")
            XCTAssertFalse(parsed.cleaned.contains("  "), "\(name.debugDescription)")
            for token: String in parsed.tokens {
                XCTAssertFalse(token.isEmpty)
                XCTAssertFalse(parser.config.noiseTokens.contains(token))
            }
            if let first: NameSplit = parsed.splitPairs.first {
                XCTAssertEqual(parsed.provisional, first)
                XCTAssertFalse(first.artist.isEmpty)
                XCTAssertFalse(first.title.isEmpty)
            }
            XCTAssertLessThanOrEqual(parsed.splitPairs.count, 2)
            for version: String in parsed.versions {
                XCTAssertTrue(parser.config.versionTokens.contains(version))
            }
            _ = NameParser.splitArtists(parsed.provisional.artist)
        }
    }

    func testRandomBytesNeverTrap() {
        var generator: UInt64 = 0xD1B5_4A32_D192_ED03
        func next() -> UInt64 {
            generator = generator &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return generator >> 33
        }
        for _ in 0..<1000 {
            var bytes: [UInt8] = []
            let length: Int = Int(next() % 80)
            for _ in 0..<length { bytes.append(UInt8(truncatingIfNeeded: next())) }
            let parsed: ParsedName = parser.parse(String(decoding: bytes, as: UTF8.self))
            XCTAssertFalse(parsed.cleaned.hasPrefix(" "))
            XCTAssertFalse(parsed.cleaned.hasSuffix(" "))
        }
    }

    func testHugeInputIsCapped() {
        let huge: String = String(repeating: "a - ", count: 100_000)
        let parsed: ParsedName = parser.parse(huge)
        XCTAssertLessThanOrEqual(parsed.cleaned.unicodeScalars.count, 512)
        let brackets: ParsedName = parser.parse(String(repeating: "(", count: 100_000))
        XCTAssertLessThanOrEqual(brackets.cleaned.unicodeScalars.count, 512)
        let marks: ParsedName = parser.parse("Banda" + String(repeating: "\u{0301}", count: 50_000) + " - Titolo")
        XCTAssertLessThanOrEqual(marks.cleaned.unicodeScalars.count, 512)
        _ = NameParser.splitArtists(String(repeating: "A x ", count: 50_000))
    }
}
