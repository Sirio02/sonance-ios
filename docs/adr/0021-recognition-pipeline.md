# 0021 — Recognition: file name + exact duration on MusicBrainz, iTunes as witness; no ShazamKit, no fingerprint yet

Status: Accepted (S0.6 / slice 2.1, 2026-12-05). Settles SPEC 9.2 steps 2-3 and the S0.6 criteria of ADR 0020.
Evidence: `reports/spike-0.md` S0.6; `tools/api-probe/Invoke-RecognitionProbe.ps1`; `ShazamLab` on build 10.

## Context
- The library is mostly untagged (ADR 0019). The names look like video rips: channel prefixes, underscores,
  lost apostrophes, "(Visual)", producer credits, covers and remixes.
- Corpus: 100 real M4A, 0 tagged. 3 are exact copies, so 97 distinct cases, 3 under the letter of the >= 100
  criterion.
- Half A, auto-accepted of 97, 0 wrong songs:
  - MusicBrainz split-free (duration ±5 s): 55; MusicBrainz fielded: 65; both: 70; iTunes alone: 31;
  - **MusicBrainz or iTunes without conflict: 74 (76%)**, plus 1 version doubt whose length matches.
- MusicBrainz search shed load all evening: 503 `search-shed`, `Retry-After: 1`, even under 1 request/s.
- Half B: ShazamKit error 202 on 50/50 requests (free signing cannot enable the App Service). Signature
  generation from the files worked.

## Decision
1. **Pipeline:**
   - name parser candidates: noise out, versions kept as attributes;
   - MusicBrainz split-free + fielded queries, iTunes as the second witness;
   - one score: title coverage × primary-artist coverage (aliases) × explained share × asymmetric duration
     (file up to +45 s) × release/version prior. Title and artist claim name tokens disjointly.
   - **Auto-accept** at score >= 0.6, margin >= 0.1 over a different song, and no MusicBrainz/iTunes conflict.
     Anything else goes to the **Inbox "Da rivedere"**.
2. **Covers** come from Cover Art Archive (the accepted MBID), never from iTunes (promotional-use terms).
3. **No ShazamKit** while signing is free.
4. **No audio fingerprint for now** (user, 2026-12-05). AcoustID + an own Swift Chromaprint port are
   reconsidered in Phase 4 from real-library counts. Per-user keys from 2027-01-01, typed in Settings, never in
   the repo.
5. **Provider load shedding is normal:** a background queue per provider, backoff on `Retry-After`;
   "busy" ≠ "not found"; an import never fails on it.
6. **The probe values are starting values** for the Swift port (`SonanceCore`, synthetic name corpus, Phase 4).
   SPEC 19 #5 (99% on >= 500) stays a Phase 4 criterion.

## Consequences
- ADR 0012 (2.4) needs a recognition-provider protocol, an Inbox state and per-provider queues.
- `docs/DATA_SOURCES.md` (2.4) lists MusicBrainz, Cover Art Archive and iTunes (matching only).
- About 5 min per 100 files when MusicBrainz is healthy. Context signals (folder, siblings) not yet measured.
