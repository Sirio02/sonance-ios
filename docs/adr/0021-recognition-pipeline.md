# 0021 — Recognition: file name + exact duration on MusicBrainz, iTunes as witness; no ShazamKit, no fingerprint yet

Status: Accepted (S0.6 / slice 2.1, 2026-12-05). Settles SPEC 9.2 steps 2-3 for Phases 2-4 and the S0.6 pass
criteria of ADR 0020. Evidence: `reports/spike-0.md` S0.6; probe `tools/api-probe/Invoke-RecognitionProbe.ps1`;
`App/Sources/Spike/ShazamLab.swift` on IPA 0.1.0 (10), iPhone 15, iOS 26.2.1. Service terms: `docs/API_NOTES.md`.

## Context
The library is mostly untagged (ADR 0019), so recognition is the main import path. The user's names look like
video rips: channel prefixes ("… OFFICIAL", "… Tv"), underscores, dropped apostrophes and accents, "(Visual)",
"(Testo)", "(2)", producer credits, feat lists, covers and remixes. Corpus: 100 real M4A files from the user,
97 unique, 0 with title/artist tags. Real names stayed on the PC; only counts are recorded. The ADR 0020
criterion asks for >= 100 real files: 100 files were run, but 3 are exact copies, so 97 distinct cases were
measured, 3 under the letter of the criterion. Rate and error count meet it.

Half A (PC, file name + exact `mvhd` duration):

| Pipeline (threshold 0.6, margin 0.1) | Accepted of 97 | Wrong song |
|---|---|---|
| MusicBrainz split-free (all tokens on both fields, duration ±5 s) | 55 | 0 |
| MusicBrainz fielded ("artist - title" split candidates) | 65 | 0 |
| MusicBrainz, both queries | 70 (72%) | 0 |
| iTunes Search alone | 31 | 0 |
| **MusicBrainz or iTunes, no conflict** | **74 (76%)** | **0** (1 version doubt) |

The version doubt is a "(… Mix)" recording whose length matches the file within 2 s, so the file is
probably that version. Rejections are mostly right: covers by other artists, YouTube remixes, a whole live
concert, versions 50-90 s longer or shorter than any catalog recording, two names with no title left.
One MusicBrainz query still failed after the last run (six before): search was shedding load all evening (503,
`X-RateLimit-Who: search-shed`, `Retry-After: 1`, even under 1 request/s).

Half B (device): ShazamKit returned `com.apple.ShazamKit` error 202 for 50 of 50 requests (43 files, cycled).
Reading the files and generating the signature worked every time (0 read failures). Catalog matching needs the
ShazamKit App Service on the App ID, which a Personal Team (free signing, Sideloadly, ADR 0006/0014) cannot
enable.

## Decision
1. **Pipeline for an untagged file:**
   - The name parser returns candidates: noise removed; versions (live, remix, mix, unplugged…) kept as
     attributes; feat names kept as artist evidence; producer credits dropped.
   - **MusicBrainz** recording search, two queries per file: split-free with a ±5 s duration window, and
     fielded on up to two "artist - title" splits.
   - **iTunes Search** as the second witness (one call per file).
   - One score for every returned recording: title coverage × primary-artist coverage (credited name, artist
     name and aliases) × explained share of the name × duration factor × release prior.
   - Name tokens are claimed disjointly by title and artist, so a recording titled after its own artist
     ("X - X") cannot match a name that says "X" once.
   - Duration is asymmetric: a file up to 45 s longer is still plausible (video intro or outro); a shorter file
     is not.
   - Release prior: official album/single/EP above compilation and live releases. A version word in the
     candidate title that the name lacks costs 30%.
   - **Auto-accept** only with score ≥ 0.6, a margin ≥ 0.1 over the best *different* song, and no conflict
     between the MusicBrainz and iTunes winners. Anything else goes to the **Inbox "Da rivedere"** with its top
     candidates. Better no result than a wrong one.
2. **Covers come from Cover Art Archive** (release group of the accepted MBID), never from iTunes: its terms
   allow promotional use only.
3. **No ShazamKit** while signing is free.
4. **No audio fingerprint for now** (user decision 2026-12-05). Names the pipeline cannot use go to the Inbox,
   with folder-level batch editing in Phase 4. AcoustID + Chromaprint (own Swift port; Chromaprint's own code is
   MIT) is reconsidered in Phase 4 from real-library counts of rejected names. From 2027-01-01 AcoustID also
   needs a per-user key. Keys are typed in Settings and never stored in the repo.
5. **Provider load shedding is normal:**
   - recognition runs as a background queue with one serialized client per provider;
   - backoff honours `Retry-After`, and "service busy" is kept apart from "not found";
   - a busy provider never fails an import: the item waits and retries later.
6. **The probe values are starting values.** The Swift port lives in `SonanceCore`, with Linux tests on a
   synthetic name corpus shaped like the user's names (Phase 4). SPEC 19 #5 (99% on ≥ 500 cases) stays a
   Phase 4 criterion.

## Consequences
- ADR 0012 (slice 2.4) gets the seams this needs: a recognition-provider protocol (MusicBrainz and iTunes now,
  AcoustID later), the Inbox state on library items, and a per-provider request queue.
- `docs/DATA_SOURCES.md` (slice 2.4) lists MusicBrainz (CC0 core data), Cover Art Archive and iTunes Search
  (matching only).
- Cost: about 3 MusicBrainz requests per file at 1 request/s, so about 5 minutes per 100 files when the service
  is healthy and much longer under load. Import shows recognition progress and never blocks playback.
- Not yet measured: context signals (folder name, sibling files, artists already in the library), because all
  test files were in one folder. Thresholds come from 97 files and need re-checking on the real library.
- The ShazamKit lab stays in the spike build until the de-spike of slice 2.2.
