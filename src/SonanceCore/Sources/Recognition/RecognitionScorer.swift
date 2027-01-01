// Scoring and decision of the recognition pipeline (ADR 0021, ADR 0031 #1-#2). A port of `New-Candidate`,
// `Get-DurFactor`, `Select-Best`, `Test-SameSong` and `Test-Accepted` of
// `tools/api-probe/Invoke-RecognitionProbe.ps1`, plus the MusicBrainz / iTunes decision of ADR 0031 #2.
// Pure Swift; no Foundation.

/// Scores catalog entries against a parsed file name and decides what to do with the best ones.
public struct RecognitionScorer: Sendable {
    public let config: RecognitionConfig

    public init(config: RecognitionConfig = RecognitionConfig()) {
        self.config = config
    }

    /// Probe `New-Candidate`: a version word in the entry title that the name does not carry (another version of the
    /// song) multiplies the prior by this.
    private static let versionPenalty: Double = 0.7

    /// Probe `Get-DurFactor`, asymmetric on purpose: video rips are often longer than the studio track (intro, outro,
    /// skit); a file shorter than the candidate is more likely a different edit. `d` = file - candidate, seconds.
    ///   |d| <= 2: 1.0 · |d| <= 5: 0.9 · longer file: <= 15 s 0.85, <= 45 s 0.7, beyond 0.2
    ///   shorter file: <= 10 s 0.7, beyond 0.1 · unknown length on either side: 0.6
    public static func durationFactor(candidateMs: Int?, fileMs: Int) -> Double {
        guard let candidate: Int = candidateMs, candidate > 0, fileMs > 0 else { return 0.6 }
        let d: Double = (Double(fileMs) - Double(candidate)) / 1000.0
        let a: Double = abs(d)
        if a <= 2 { return 1.0 }
        if a <= 5 { return 0.9 }
        if d > 0 {
            if d <= 15 { return 0.85 }
            if d <= 45 { return 0.7 }
            return 0.2
        }
        if a <= 10 { return 0.7 }
        return 0.1
    }

    /// Rounds to 3 decimals like the probe's `[math]::Round(x, 3)` (banker's rounding on exact halves).
    private static func round3(_ value: Double) -> Double {
        return (value * 1000.0).rounded(.toNearestOrEven) / 1000.0
    }

    // MARK: Score

    /// Probe `New-Candidate`: `covT × covA × (0.5 + 0.5 × explained) × durationFactor × prior`, rounded to 3 decimals.
    /// Title and primary artist claim name tokens disjointly; both orders and every artist spelling are tried and the
    /// best product kept. `fileDurationMs <= 0` (unknown) gives the unknown-length factor.
    public func score(_ entry: CatalogEntry, name: ParsedName, fileDurationMs: Int) -> ScoredCandidate {
        let fileTokens: [String] = name.tokens
        let mainTitleTokens: [String] = NameFold.tokens(NameFold.mainTitle(entry.title))
        let allTitleTokens: [String] = NameFold.tokens(entry.title)
        var creditedTokens: [String] = []
        for artist: String in entry.allArtists {
            creditedTokens.append(contentsOf: NameFold.tokens(artist))
        }
        var variants: [String] = entry.artistVariants
        if variants.isEmpty && !entry.primaryArtist.isEmpty { variants = [entry.primaryArtist] }

        var covT: Double = 0.0
        var covA: Double = 0.0
        var used: [Bool] = Array(repeating: false, count: fileTokens.count)
        for variant: String in variants {
            let variantTokens: [String] = NameFold.tokens(variant)
            if variantTokens.isEmpty { continue }
            for titleFirst: Bool in [true, false] {
                var claimed: [Bool] = Array(repeating: false, count: fileTokens.count)
                var ct: Double = 0.0
                var ca: Double = 0.0
                if titleFirst {
                    ct = NameFold.claim(need: mainTitleTokens, have: fileTokens, used: &claimed)
                    ca = NameFold.claim(need: variantTokens, have: fileTokens, used: &claimed)
                } else {
                    ca = NameFold.claim(need: variantTokens, have: fileTokens, used: &claimed)
                    ct = NameFold.claim(need: mainTitleTokens, have: fileTokens, used: &claimed)
                }
                let product: Double = ct * ca
                let bestProduct: Double = covT * covA
                if product > bestProduct || (bestProduct == 0 && ct + ca > covT + covA) {
                    covT = ct
                    covA = ca
                    used = claimed
                }
            }
        }

        // Explained share of the name: claimed tokens, version words, and tokens of the other credited artists or of
        // the bracketed part of the title.
        var explainedCount: Int = 0
        let known: [String] = allTitleTokens + creditedTokens
        for k: Int in 0..<fileTokens.count {
            let token: String = fileTokens[k]
            if used[k] || config.versionTokens.contains(token) {
                explainedCount += 1
                continue
            }
            for other: String in known where NameFold.tokensMatch(token, other) {
                explainedCount += 1
                break
            }
        }
        var explained: Double = 0.0
        if !fileTokens.isEmpty { explained = Double(explainedCount) / Double(fileTokens.count) }

        let durationFactor: Double = Self.durationFactor(candidateMs: entry.lengthMs, fileMs: fileDurationMs)
        var prior: Double = entry.prior
        for token: String in allTitleTokens {
            if config.versionTokens.contains(token) && !fileTokens.contains(token) {
                prior *= Self.versionPenalty
                break
            }
        }
        let raw: Double = covT * covA * (0.5 + 0.5 * explained) * durationFactor * prior
        let key: String = NameFold.fold(NameFold.mainTitle(entry.title)) + "|" + NameFold.fold(entry.primaryArtist)
        return ScoredCandidate(
            entry: entry,
            score: Self.round3(raw),
            titleCoverage: covT,
            artistCoverage: covA,
            explained: explained,
            durationFactor: durationFactor,
            prior: prior,
            songKey: key
        )
    }

    // MARK: Selection

    /// Probe `Select-Best`: candidates best first (stable on ties), the best one, and its margin over the best
    /// candidate of a different song (the best score itself when there is no rival), rounded to 3 decimals.
    public func select(_ candidates: [ScoredCandidate]) -> CandidateSelection {
        if candidates.isEmpty { return CandidateSelection.empty }
        let ranked: [ScoredCandidate] = Self.rank(candidates)
        let best: ScoredCandidate = ranked[0]
        var margin: Double = best.score
        for other: ScoredCandidate in ranked.dropFirst() where !sameSong(other, best) {
            margin = best.score - other.score
            break
        }
        return CandidateSelection(best: best, margin: Self.round3(margin), ranked: ranked)
    }

    /// Score descending; equal scores keep their input order.
    private static func rank(_ candidates: [ScoredCandidate]) -> [ScoredCandidate] {
        var indexed: [(index: Int, candidate: ScoredCandidate)] = []
        for (index, candidate) in candidates.enumerated() {
            indexed.append((index: index, candidate: candidate))
        }
        indexed.sort { (lhs, rhs) -> Bool in
            if lhs.candidate.score != rhs.candidate.score { return lhs.candidate.score > rhs.candidate.score }
            return lhs.index < rhs.index
        }
        var ranked: [ScoredCandidate] = []
        for item in indexed { ranked.append(item.candidate) }
        return ranked
    }

    /// Token coverage from which two titles (both ways) or two first artists (either way) count as the same.
    static let sameSongCoverage: Double = 0.8

    /// Probe `Test-SameSong`: same song key, or main titles cover each other (>= 0.8 both ways) and the first
    /// credited artists cover one another (>= 0.8 either way).
    public func sameSong(_ a: ScoredCandidate, _ b: ScoredCandidate) -> Bool {
        if a.songKey == b.songKey { return true }
        let titleA: [String] = NameFold.tokens(NameFold.mainTitle(a.entry.title))
        let titleB: [String] = NameFold.tokens(NameFold.mainTitle(b.entry.title))
        let artistA: [String] = NameFold.tokens(Self.firstArtist(a.entry.primaryArtist))
        let artistB: [String] = NameFold.tokens(Self.firstArtist(b.entry.primaryArtist))
        if NameFold.coverage(need: titleA, have: titleB) < Self.sameSongCoverage { return false }
        if NameFold.coverage(need: titleB, have: titleA) < Self.sameSongCoverage { return false }
        return NameFold.coverage(need: artistA, have: artistB) >= Self.sameSongCoverage
            || NameFold.coverage(need: artistB, have: artistA) >= Self.sameSongCoverage
    }

    /// The text before the first "&", ",", or whole word "feat" / "ft" / "x" (probe: `-split` on those, first piece).
    private static func firstArtist(_ artist: String) -> String {
        let scalars: [Unicode.Scalar] = Array(artist.unicodeScalars)
        var i: Int = 0
        while i < scalars.count {
            let scalar: Unicode.Scalar = scalars[i]
            if scalar.value == 0x26 || scalar.value == 0x2C { return NameText.make(scalars[0..<i]) }
            let startsWord: Bool = i == 0 || !NameText.isWordScalar(scalars[i - 1])
            if startsWord && NameText.isWordScalar(scalar) {
                let end: Int = NameText.wordEnd(scalars, from: i)
                let word: String = NameText.make(scalars[i..<end]).lowercased()
                if word == "feat" || word == "ft" || word == "x" { return NameText.make(scalars[0..<i]) }
                i = end
                continue
            }
            i += 1
        }
        return artist
    }

    /// Probe `Test-Accepted`: best score >= threshold and margin >= margin.
    public func isAccepted(_ selection: CandidateSelection) -> Bool {
        guard let best: ScoredCandidate = selection.best else { return false }
        return best.score >= config.threshold && selection.margin >= config.margin
    }

    // MARK: Decision (ADR 0031 #2)

    /// Combines the two witnesses. Both accepted on different songs: conflict. Otherwise MusicBrainz is preferred as
    /// the applied match (it has IDs), then iTunes. Applied with a score at or above `verifyBand`: accepted; below:
    /// toVerify. Nothing accepted: review (noMatch when neither catalog returned a candidate, else lowConfidence).
    /// `.retryLater` is produced by the engine, never here.
    public func decide(musicBrainz: CandidateSelection, iTunes: CandidateSelection?) -> RecognitionDecision {
        let kept: Int = max(1, config.keptCandidates)
        let mbAccepted: Bool = isAccepted(musicBrainz)
        var itAccepted: Bool = false
        if let witness: CandidateSelection = iTunes { itAccepted = isAccepted(witness) }

        if mbAccepted && itAccepted, let mbBest: ScoredCandidate = musicBrainz.best,
            let witness: CandidateSelection = iTunes, let itBest: ScoredCandidate = witness.best,
            !sameSong(mbBest, itBest)
        {
            let pool: [ScoredCandidate] = Array(musicBrainz.ranked.prefix(kept)) + Array(witness.ranked.prefix(kept))
            return .review(.conflict, candidates: merged(pool, limit: kept))
        }

        var applied: CandidateSelection? = nil
        if mbAccepted {
            applied = musicBrainz
        } else if itAccepted, let witness: CandidateSelection = iTunes {
            applied = witness
        }
        if let chosen: CandidateSelection = applied, let best: ScoredCandidate = chosen.best {
            let alternatives: [ScoredCandidate] = Array(chosen.ranked.dropFirst().prefix(kept - 1))
            if best.score >= config.verifyBand {
                return .accepted(best, alternatives: alternatives)
            }
            return .toVerify(best, alternatives: alternatives)
        }

        let itBest: ScoredCandidate? = iTunes?.best
        let reason: InboxReason = (musicBrainz.best == nil && itBest == nil) ? .noMatch : .lowConfidence
        var pool: [ScoredCandidate] = Array(musicBrainz.ranked.prefix(kept))
        if let witness: CandidateSelection = iTunes { pool.append(contentsOf: witness.ranked.prefix(kept)) }
        return .review(reason, candidates: merged(pool, limit: kept))
    }

    /// Best first (stable), an iTunes candidate dropped when a MusicBrainz one for the same song is already kept
    /// (MusicBrainz carries the IDs), at most `limit`.
    private func merged(_ pool: [ScoredCandidate], limit: Int) -> [ScoredCandidate] {
        let ordered: [ScoredCandidate] = Self.rank(pool)
        var result: [ScoredCandidate] = []
        for candidate: ScoredCandidate in ordered {
            if result.count >= limit { break }
            if candidate.entry.source == .iTunes {
                var duplicate: Bool = false
                for existing: ScoredCandidate in result where existing.entry.source.isMusicBrainz {
                    if sameSong(existing, candidate) {
                        duplicate = true
                        break
                    }
                }
                if duplicate { continue }
            }
            result.append(candidate)
        }
        return result
    }
}
