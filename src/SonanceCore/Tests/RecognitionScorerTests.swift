import SonanceCore
import XCTest

final class RecognitionScorerTests: XCTestCase {
    private let parser: NameParser = NameParser()
    private let scorer: RecognitionScorer = RecognitionScorer()

    // MARK: Helpers (all names are invented)

    private func entry(
        _ title: String,
        _ artist: String,
        length: Int? = 200_000,
        prior: Double = 1.0,
        source: CatalogSource = .musicBrainzSplitFree,
        variants: [String]? = nil,
        all: [String]? = nil
    ) -> CatalogEntry {
        return CatalogEntry(
            source: source,
            title: title,
            primaryArtist: artist,
            artistVariants: variants ?? [artist],
            allArtists: all ?? [artist],
            lengthMs: length,
            prior: prior
        )
    }

    private func scoreOf(_ file: String, _ catalog: CatalogEntry, fileMs: Int = 200_000) -> ScoredCandidate {
        return scorer.score(catalog, name: parser.parse(file), fileDurationMs: fileMs)
    }

    /// A candidate with a chosen score, for the selection and decision tests.
    private func scored(
        _ title: String,
        _ artist: String,
        _ score: Double,
        source: CatalogSource = .musicBrainzSplitFree
    ) -> ScoredCandidate {
        return ScoredCandidate(
            entry: entry(title, artist, source: source),
            score: score,
            titleCoverage: 1,
            artistCoverage: 1,
            explained: 1,
            durationFactor: 1,
            prior: 1,
            songKey: NameFold.fold(NameFold.mainTitle(title)) + "|" + NameFold.fold(artist)
        )
    }

    // MARK: Score

    func testExactMatchScoresOne() {
        let candidate: ScoredCandidate = scoreOf("Banda Uno - Midnight Lanterns", entry("Midnight Lanterns", "Banda Uno"))
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
        XCTAssertEqual(candidate.titleCoverage, 1.0)
        XCTAssertEqual(candidate.artistCoverage, 1.0)
        XCTAssertEqual(candidate.explained, 1.0)
        XCTAssertEqual(candidate.durationFactor, 1.0)
        XCTAssertEqual(candidate.prior, 1.0)
        XCTAssertEqual(candidate.songKey, "midnight lanterns|banda uno")
        let selection: CandidateSelection = scorer.select([candidate])
        XCTAssertEqual(selection.margin, 1.0, accuracy: 1e-9, "no rival: the margin is the score")
        XCTAssertTrue(scorer.isAccepted(selection))
    }

    func testFieldOrderInTheNameDoesNotMatter() {
        let candidate: ScoredCandidate = scoreOf("Midnight Lanterns - Banda Uno", entry("Midnight Lanterns", "Banda Uno"))
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
    }

    func testNameNoiseDoesNotHurt() {
        let candidate: ScoredCandidate = scoreOf(
            "01 - Banda Uno - Midnight Lanterns (Official Video) [HD]",
            entry("Midnight Lanterns", "Banda Uno")
        )
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
    }

    func testTitleAndArtistClaimTokensDisjointly() {
        // One token "banda uno" cannot be both the title and the artist.
        let candidate: ScoredCandidate = scoreOf("Banda Uno", entry("Banda Uno", "Banda Uno"))
        XCTAssertEqual(candidate.score, 0.0)
        XCTAssertEqual(candidate.titleCoverage + candidate.artistCoverage, 1.0, accuracy: 1e-9)
    }

    func testWrongArtistScoresZero() {
        let candidate: ScoredCandidate = scoreOf("Banda Uno - Midnight Lanterns", entry("Midnight Lanterns", "Neon Corsari"))
        XCTAssertEqual(candidate.score, 0.0)
        XCTAssertEqual(candidate.titleCoverage, 1.0)
        XCTAssertEqual(candidate.artistCoverage, 0.0)
    }

    func testUnexplainedNameTokensLowerTheScore() {
        let candidate: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns - Extra Words Here",
            entry("Midnight Lanterns", "Banda Uno")
        )
        // 4 of 7 tokens explained: 0.5 + 0.5 * 4 / 7 = 0.7857...
        XCTAssertEqual(candidate.explained, 4.0 / 7.0, accuracy: 1e-9)
        XCTAssertEqual(candidate.score, 0.786, accuracy: 1e-9)
    }

    func testOtherCreditedArtistsExplainTheirTokens() {
        let catalog: CatalogEntry = entry(
            "Midnight Lanterns",
            "Banda Uno",
            all: ["Banda Uno", "Neon Corsari"]
        )
        let candidate: ScoredCandidate = scoreOf("Banda Uno feat. Neon Corsari - Midnight Lanterns", catalog)
        XCTAssertEqual(candidate.explained, 1.0, accuracy: 1e-9)
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
    }

    func testBracketedTitlePartExplainsTheNameTokens() {
        let candidate: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns Radio Edit",
            entry("Midnight Lanterns (Radio Edit)", "Banda Uno")
        )
        XCTAssertEqual(candidate.explained, 1.0, accuracy: 1e-9)
        XCTAssertEqual(candidate.prior, 1.0, "the name carries the version word: no penalty")
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
    }

    func testVersionWordMissingFromTheNamePenalizesThePrior() {
        let candidate: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns",
            entry("Midnight Lanterns (Remix)", "Banda Uno")
        )
        XCTAssertEqual(candidate.prior, 0.7, accuracy: 1e-9)
        XCTAssertEqual(candidate.score, 0.7, accuracy: 1e-9)
        let withVersion: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns (Remix)",
            entry("Midnight Lanterns (Remix)", "Banda Uno")
        )
        XCTAssertEqual(withVersion.prior, 1.0)
        XCTAssertEqual(withVersion.score, 1.0, accuracy: 1e-9)
    }

    func testPriorMultipliesTheScore() {
        let candidate: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns",
            entry("Midnight Lanterns", "Banda Uno", prior: 0.8)
        )
        XCTAssertEqual(candidate.score, 0.8, accuracy: 1e-9)
    }

    func testArtistAliasesAreTried() {
        let catalog: CatalogEntry = entry(
            "Paper Moons",
            "Calamaro Collective",
            variants: ["Calamaro Collective", "Dj Calamaro"]
        )
        XCTAssertEqual(scoreOf("Dj Calamaro - Paper Moons", catalog).score, 1.0, accuracy: 1e-9)
        let withoutAlias: CatalogEntry = entry("Paper Moons", "Calamaro Collective")
        XCTAssertLessThan(scoreOf("Dj Calamaro - Paper Moons", withoutAlias).score, 0.6)
    }

    func testTypoInTheNameIsTolerated() {
        let candidate: ScoredCandidate = scoreOf("Banda Uno - Midnight Lanternz", entry("Midnight Lanterns", "Banda Uno"))
        XCTAssertEqual(candidate.titleCoverage, 1.0)
        XCTAssertEqual(candidate.score, 1.0, accuracy: 1e-9)
    }

    func testEntryWithoutVariantsFallsBackToThePrimaryArtist() {
        let catalog: CatalogEntry = entry("Midnight Lanterns", "Banda Uno", variants: [])
        XCTAssertEqual(scoreOf("Banda Uno - Midnight Lanterns", catalog).score, 1.0, accuracy: 1e-9)
    }

    func testEmptyNameScoresZeroWithoutTrapping() {
        let candidate: ScoredCandidate = scoreOf("", entry("Midnight Lanterns", "Banda Uno"))
        XCTAssertEqual(candidate.score, 0.0)
        XCTAssertEqual(candidate.explained, 0.0)
    }

    func testScoreIsRoundedToThreeDecimals() {
        let candidate: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns - Extra Words Here",
            entry("Midnight Lanterns", "Banda Uno")
        )
        XCTAssertEqual(candidate.score * 1000, (candidate.score * 1000).rounded(), accuracy: 1e-6)
    }

    // MARK: Duration factors

    func testDurationFactorTable() {
        let file: Int = 200_000
        func factor(_ candidateMs: Int?) -> Double {
            return RecognitionScorer.durationFactor(candidateMs: candidateMs, fileMs: file)
        }
        XCTAssertEqual(factor(200_000), 1.0)
        XCTAssertEqual(factor(198_000), 1.0, "file 2 s longer")
        XCTAssertEqual(factor(202_000), 1.0, "file 2 s shorter")
        XCTAssertEqual(factor(197_000), 0.9, "3 s longer")
        XCTAssertEqual(factor(195_000), 0.9, "5 s longer")
        XCTAssertEqual(factor(205_000), 0.9, "5 s shorter")
        XCTAssertEqual(factor(190_000), 0.85, "10 s longer")
        XCTAssertEqual(factor(185_000), 0.85, "15 s longer")
        XCTAssertEqual(factor(170_000), 0.7, "30 s longer")
        XCTAssertEqual(factor(155_000), 0.7, "45 s longer")
        XCTAssertEqual(factor(100_000), 0.2, "100 s longer")
        XCTAssertEqual(factor(208_000), 0.7, "8 s shorter")
        XCTAssertEqual(factor(210_000), 0.7, "10 s shorter")
        XCTAssertEqual(factor(211_000), 0.1, "11 s shorter")
        XCTAssertEqual(factor(300_000), 0.1, "100 s shorter")
        XCTAssertEqual(factor(nil), 0.6, "candidate length unknown")
        XCTAssertEqual(factor(0), 0.6)
        XCTAssertEqual(factor(-5), 0.6)
        XCTAssertEqual(RecognitionScorer.durationFactor(candidateMs: 200_000, fileMs: 0), 0.6, "file length unknown")
    }

    func testDurationFactorEntersTheScore() {
        let longer: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns",
            entry("Midnight Lanterns", "Banda Uno", length: 190_000)
        )
        XCTAssertEqual(longer.durationFactor, 0.85)
        XCTAssertEqual(longer.score, 0.85, accuracy: 1e-9)
        let unknown: ScoredCandidate = scoreOf(
            "Banda Uno - Midnight Lanterns",
            entry("Midnight Lanterns", "Banda Uno", length: nil)
        )
        XCTAssertEqual(unknown.score, 0.6, accuracy: 1e-9)
    }

    // MARK: Select

    func testSelectMarginIsOverTheBestDifferentSong() {
        let best: ScoredCandidate = scored("Midnight Lanterns", "Banda Uno", 0.95)
        let sameSongOtherRelease: ScoredCandidate = scored("Midnight Lanterns", "Banda Uno", 0.90)
        let other: ScoredCandidate = scored("Glass Orchard", "Banda Uno", 0.40)
        let selection: CandidateSelection = scorer.select([other, sameSongOtherRelease, best])
        XCTAssertEqual(selection.best, best)
        XCTAssertEqual(selection.ranked, [best, sameSongOtherRelease, other])
        XCTAssertEqual(selection.margin, 0.55, accuracy: 1e-9, "the same song's other release is not a rival")
        XCTAssertTrue(scorer.isAccepted(selection))
    }

    func testCloseRivalBlocksAcceptance() {
        let best: ScoredCandidate = scored("Midnight Lanterns", "Banda Uno", 0.95)
        let rival: ScoredCandidate = scored("Glass Orchard", "Banda Uno", 0.90)
        let selection: CandidateSelection = scorer.select([best, rival])
        XCTAssertEqual(selection.margin, 0.05, accuracy: 1e-9)
        XCTAssertFalse(scorer.isAccepted(selection))
    }

    func testMarginBoundaryIsInclusive() {
        let selection: CandidateSelection = scorer.select([
            scored("Midnight Lanterns", "Banda Uno", 0.7),
            scored("Glass Orchard", "Banda Uno", 0.6),
        ])
        XCTAssertEqual(selection.margin, 0.1, accuracy: 1e-9)
        XCTAssertTrue(scorer.isAccepted(selection))
    }

    func testThresholdBoundary() {
        XCTAssertTrue(scorer.isAccepted(scorer.select([scored("Midnight Lanterns", "Banda Uno", 0.6)])))
        XCTAssertFalse(scorer.isAccepted(scorer.select([scored("Midnight Lanterns", "Banda Uno", 0.59)])))
    }

    func testOnlySameSongCandidatesLeaveTheScoreAsMargin() {
        let selection: CandidateSelection = scorer.select([
            scored("Midnight Lanterns", "Banda Uno", 0.9),
            scored("Midnight Lanterns (Live)", "Banda Uno", 0.5),
        ])
        XCTAssertEqual(selection.margin, 0.9, accuracy: 1e-9)
    }

    func testTiesKeepInputOrderAndGiveNoMargin() {
        let first: ScoredCandidate = scored("Midnight Lanterns", "Banda Uno", 0.8)
        let second: ScoredCandidate = scored("Glass Orchard", "Banda Uno", 0.8)
        let selection: CandidateSelection = scorer.select([first, second])
        XCTAssertEqual(selection.best, first)
        XCTAssertEqual(selection.ranked, [first, second])
        XCTAssertEqual(selection.margin, 0.0, accuracy: 1e-9)
        XCTAssertFalse(scorer.isAccepted(selection))
    }

    func testEmptySelection() {
        let selection: CandidateSelection = scorer.select([])
        XCTAssertNil(selection.best)
        XCTAssertEqual(selection, CandidateSelection.empty)
        XCTAssertFalse(scorer.isAccepted(selection))
    }

    func testIsAcceptedFollowsTheConfig() {
        var config: RecognitionConfig = RecognitionConfig()
        config.threshold = 0.9
        let strict: RecognitionScorer = RecognitionScorer(config: config)
        let selection: CandidateSelection = strict.select([scored("Midnight Lanterns", "Banda Uno", 0.8)])
        XCTAssertFalse(strict.isAccepted(selection))
        XCTAssertTrue(scorer.isAccepted(selection))
    }

    // MARK: sameSong

    func testSameSong() {
        let base: ScoredCandidate = scored("Midnight Lanterns", "Banda Uno", 1)
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lanterns", "Banda Uno", 0.5)))
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lanterns (Remastered 2011)", "Banda Uno", 0.5)))
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lantern", "Banda Uno", 0.5)), "typo-tolerant titles")
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lanterns", "Banda Uno & Neon Corsari", 0.5)))
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lanterns", "Banda Uno feat. Neon Corsari", 0.5)))
        XCTAssertTrue(scorer.sameSong(base, scored("Midnight Lanterns", "Banda Uno, Neon Corsari", 0.5)))
        XCTAssertFalse(scorer.sameSong(base, scored("Glass Orchard", "Banda Uno", 0.5)))
        XCTAssertFalse(scorer.sameSong(base, scored("Midnight Lanterns", "Banda Due", 0.5)))
        XCTAssertFalse(scorer.sameSong(base, scored("Midnight Lanterns Reprise Part Two", "Banda Uno", 0.5)))
    }

    // MARK: Decide

    private func decide(_ mb: [ScoredCandidate], _ it: [ScoredCandidate]?) -> RecognitionDecision {
        var witness: CandidateSelection? = nil
        if let list: [ScoredCandidate] = it { witness = scorer.select(list) }
        return scorer.decide(musicBrainz: scorer.select(mb), iTunes: witness)
    }

    func testClearMatchIsAccepted() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 1.0), scored("Glass Orchard", "Banda Uno", 0.3)],
            nil
        )
        guard case let .accepted(best, alternatives) = decision else {
            XCTFail("expected accepted, got \(decision)")
            return
        }
        XCTAssertEqual(best.entry.title, "Midnight Lanterns")
        XCTAssertEqual(alternatives.map { $0.entry.title }, ["Glass Orchard"])
    }

    func testVerifyBand() {
        guard case .toVerify = decide([scored("Midnight Lanterns", "Banda Uno", 0.84)], nil) else {
            XCTFail("0.84 is accepted but below the verify band")
            return
        }
        guard case .accepted = decide([scored("Midnight Lanterns", "Banda Uno", 0.85)], nil) else {
            XCTFail("0.85 is the verify band itself")
            return
        }
        guard case let .toVerify(best, _) = decide([scored("Midnight Lanterns", "Banda Uno", 0.6)], nil) else {
            XCTFail("0.6 is accepted, to verify")
            return
        }
        XCTAssertEqual(best.score, 0.6, accuracy: 1e-9)
    }

    func testITunesAloneIsEnoughAndIsMarkedAsSuch() {
        let decision: RecognitionDecision = decide(
            [],
            [scored("Midnight Lanterns", "Banda Uno", 0.95, source: .iTunes)]
        )
        guard case let .accepted(best, _) = decision else {
            XCTFail("expected accepted, got \(decision)")
            return
        }
        XCTAssertEqual(best.entry.source, .iTunes)
    }

    func testMusicBrainzIsPreferredWhenBothAgree() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.9)],
            [scored("Midnight Lanterns", "Banda Uno", 0.95, source: .iTunes)]
        )
        guard case let .accepted(best, _) = decision else {
            XCTFail("expected accepted, got \(decision)")
            return
        }
        XCTAssertEqual(best.entry.source, .musicBrainzSplitFree)
    }

    func testMusicBrainzAloneWinsOverAnUnacceptedWitness() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.9)],
            [scored("Glass Orchard", "Banda Uno", 0.3, source: .iTunes)]
        )
        guard case let .accepted(best, _) = decision else {
            XCTFail("expected accepted, got \(decision)")
            return
        }
        XCTAssertEqual(best.entry.title, "Midnight Lanterns")
    }

    func testBothAcceptedOnDifferentSongsIsAConflict() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 1.0)],
            [scored("Glass Orchard", "Banda Uno", 0.9, source: .iTunes)]
        )
        guard case let .review(reason, candidates) = decision else {
            XCTFail("expected review, got \(decision)")
            return
        }
        XCTAssertEqual(reason, .conflict)
        XCTAssertEqual(candidates.map { $0.entry.title }, ["Midnight Lanterns", "Glass Orchard"])
    }

    func testConflictKeepsAtMostTheConfiguredNumberOfCandidates() {
        var mb: [ScoredCandidate] = [scored("Midnight Lanterns", "Banda Uno", 1.0)]
        var it: [ScoredCandidate] = [scored("Glass Orchard", "Banda Uno", 0.9, source: .iTunes)]
        for index: Int in 0..<8 {
            mb.append(scored("Song Mb \(index)", "Banda Uno", 0.1))
            it.append(scored("Song It \(index)", "Banda Uno", 0.1, source: .iTunes))
        }
        guard case let .review(.conflict, candidates) = decide(mb, it) else {
            XCTFail("expected a conflict")
            return
        }
        XCTAssertEqual(candidates.count, RecognitionConfig().keptCandidates)
        XCTAssertEqual(candidates.first?.entry.title, "Midnight Lanterns")
    }

    func testNoCandidatesAtAllIsNoMatch() {
        guard case let .review(reason, candidates) = decide([], nil) else {
            XCTFail("expected review")
            return
        }
        XCTAssertEqual(reason, .noMatch)
        XCTAssertEqual(candidates, [])
        guard case let .review(reasonWithWitness, _) = decide([], []) else {
            XCTFail("expected review")
            return
        }
        XCTAssertEqual(reasonWithWitness, .noMatch)
    }

    func testWeakCandidatesAreLowConfidenceAndMergedByScore() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.3)],
            [scored("Glass Orchard", "Banda Uno", 0.4, source: .iTunes)]
        )
        guard case let .review(reason, candidates) = decision else {
            XCTFail("expected review, got \(decision)")
            return
        }
        XCTAssertEqual(reason, .lowConfidence)
        XCTAssertEqual(candidates.map { $0.entry.title }, ["Glass Orchard", "Midnight Lanterns"])
    }

    func testStrongScoreWithTooSmallAMarginIsLowConfidence() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.9), scored("Glass Orchard", "Banda Uno", 0.88)],
            nil
        )
        guard case let .review(reason, candidates) = decision else {
            XCTFail("expected review, got \(decision)")
            return
        }
        XCTAssertEqual(reason, .lowConfidence)
        XCTAssertEqual(candidates.count, 2)
    }

    func testMergedCandidatesDropAnITunesDuplicateOfAMusicBrainzSong() {
        let decision: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.3)],
            [
                scored("Midnight Lanterns", "Banda Uno", 0.35, source: .iTunes),
                scored("Glass Orchard", "Banda Uno", 0.2, source: .iTunes),
            ]
        )
        guard case let .review(.lowConfidence, candidates) = decision else {
            XCTFail("expected lowConfidence, got \(decision)")
            return
        }
        // The iTunes copy of the song scores higher, so it comes first and the MusicBrainz copy is kept as well:
        // only an iTunes candidate that follows a MusicBrainz one for the same song is dropped.
        XCTAssertEqual(candidates.count, 3)
        let lowerITunes: RecognitionDecision = decide(
            [scored("Midnight Lanterns", "Banda Uno", 0.4)],
            [
                scored("Midnight Lanterns", "Banda Uno", 0.35, source: .iTunes),
                scored("Glass Orchard", "Banda Uno", 0.2, source: .iTunes),
            ]
        )
        guard case let .review(.lowConfidence, deduplicated) = lowerITunes else {
            XCTFail("expected lowConfidence, got \(lowerITunes)")
            return
        }
        XCTAssertEqual(deduplicated.map { $0.entry.title }, ["Midnight Lanterns", "Glass Orchard"])
        XCTAssertEqual(deduplicated.first?.entry.source, .musicBrainzSplitFree)
    }

    func testAlternativesAreCappedAtKeptMinusOne() {
        var list: [ScoredCandidate] = [scored("Midnight Lanterns", "Banda Uno", 1.0)]
        for index: Int in 0..<7 {
            list.append(scored("Song \(index)", "Banda Uno", 0.1))
        }
        guard case let .accepted(_, alternatives) = decide(list, nil) else {
            XCTFail("expected accepted")
            return
        }
        XCTAssertEqual(alternatives.count, 4)

        var config: RecognitionConfig = RecognitionConfig()
        config.keptCandidates = 2
        let small: RecognitionScorer = RecognitionScorer(config: config)
        let decision: RecognitionDecision = small.decide(musicBrainz: small.select(list), iTunes: nil)
        guard case let .accepted(_, shortList) = decision else {
            XCTFail("expected accepted")
            return
        }
        XCTAssertEqual(shortList.count, 1)
    }

    func testRetryLaterIsNeverProducedHere() {
        let decisions: [RecognitionDecision] = [
            decide([], nil),
            decide([scored("Midnight Lanterns", "Banda Uno", 0.9)], nil),
            decide([scored("Midnight Lanterns", "Banda Uno", 0.2)], [scored("Glass Orchard", "Banda Uno", 0.2)]),
        ]
        for decision: RecognitionDecision in decisions {
            if case .retryLater = decision { XCTFail("decide must not return retryLater") }
        }
    }

    // MARK: End to end on synthetic catalog data

    func testParseScoreDecideOnASyntheticCatalog() {
        let name: ParsedName = parser.parse("01 - Banda Uno - Midnight Lanterns (Official Video)")
        let catalog: [CatalogEntry] = [
            entry("Midnight Lanterns", "Banda Uno", length: 200_500),
            entry("Midnight Lanterns (Remix)", "Banda Uno", length: 260_000),
            entry("Midnight Lanterns", "Neon Corsari", length: 201_000),
        ]
        var candidates: [ScoredCandidate] = []
        for item: CatalogEntry in catalog {
            candidates.append(scorer.score(item, name: name, fileDurationMs: 201_000))
        }
        XCTAssertEqual(candidates[0].score, 1.0, accuracy: 1e-9)
        XCTAssertEqual(candidates[1].score, 0.07, accuracy: 1e-9, "remix: prior 0.7 x duration 0.1")
        XCTAssertEqual(candidates[2].score, 0.0, accuracy: 1e-9, "wrong artist")
        let decision: RecognitionDecision = scorer.decide(musicBrainz: scorer.select(candidates), iTunes: nil)
        guard case let .accepted(best, alternatives) = decision else {
            XCTFail("expected accepted, got \(decision)")
            return
        }
        XCTAssertEqual(best.entry.primaryArtist, "Banda Uno")
        XCTAssertEqual(alternatives.count, 2)
    }
}
