# 0031 — Recognition implementation: Core scorer, SonanceServices queue, schema v3, review Inbox

Status: Accepted (slice 4.3, 2026-12-08). Implements ADR 0021 with the extension points of ADR 0012.

## Context
- ADR 0021 fixed the method (file name + exact duration on MusicBrainz, iTunes as witness, one score, auto-accept
  at >= 0.6 with margin >= 0.1 and no conflict) from the PowerShell probe `tools/api-probe/Invoke-RecognitionProbe.ps1`
  (74/97 auto-accepted, 0 wrong songs). The probe is the reference: the Swift port keeps its functions and values.
- SPEC 9.2 asks for bands 0.85 / 0.5 and a `ParsedName`; ADR 0021 (newer) wins on the acceptance rule.
- The library is mostly untagged (user, 12-05): recognition is the main path to real titles, albums and covers.
- No local Swift toolchain (ADR 0015): everything pure must be Linux-testable in CI with synthetic data. CI never
  calls a real web service.

## Decision
1. **Pure logic in `SonanceCore/Recognition/`** (Linux tests):
   - `NameFold` (probe `ConvertTo-Folded`, tokens, Levenshtein, typo-tolerant token match, disjoint claim, coverage);
   - `NameParser` → `ParsedName`: cleaned name (noise brackets out, feat brackets unwrapped, producer credits out,
     `_` → space, trailing "(n)" out), name tokens, `isLive`, kept version words, "artist - title" split pairs
     (first and second " - "), leading track numbers dropped, a provisional artist/title for display;
   - `RecognitionScorer`: `CatalogEntry` (source, title, primary artist, artist variants incl. aliases, all
     credited artists, length, release prior, IDs) × `ParsedName` × file duration → `ScoredCandidate` with the
     probe's score `covT × covA × (0.5 + 0.5 × explained) × durationFactor × prior`; `select` (best + margin over
     a different song), `sameSong`, `decide(musicBrainz:, iTunes:)` → `RecognitionDecision`;
   - `RecognitionConfig` holds every constant (threshold 0.6, margin 0.1, verify band 0.85, duration window 5 s,
     duration factors, priors, noise and version token lists) so the real corpus can tune them later.
2. **Decision → `RecognitionState`:** accepted (ADR 0021 rule, MusicBrainz and iTunes not in conflict) with score
   >= 0.85 → `autoAccepted`; accepted below 0.85 → `toVerify` (used, flagged "da verificare"); not accepted →
   `inbox(lowConfidence | noMatch | conflict)`. MusicBrainz is preferred as the applied match (it has IDs); an
   iTunes-only acceptance applies title/artist only (no album, no cover: iTunes terms). Tagged tracks are not
   looked up in 4.3.
3. **Synthetic corpus** `tests/fixtures/filenames.tsv` (>= 500 invented names, columns: name, expected artists,
   expected title, expected version; adversarial cases: dashes in names, swapped order, feat variants, noise,
   Italian, Unicode). It tests the parser offline. Real-library accuracy (SPEC 19 #5) is measured in 4.5 on the
   device through Diagnostics (counts only).
4. **New package target `SonanceServices`** (pure Foundation, `FoundationNetworking` on Linux; depends on Core):
   - `HTTPTransport` protocol (`URLSessionTransport` in production, a fake in tests with synthetic JSON);
   - `ProviderQueue` actor: one scheduler, priority `visible` > `background`, per-host minimum spacing
     (musicbrainz.org 1.1 s, itunes.apple.com 3.1 s, coverartarchive.org 1.0 s), `Retry-After` and exponential
     backoff on 429/503 (cap 60 s), cancellable; offline = `busy`, never `notFound`;
   - providers returning `ProviderOutcome` (`.matches`, `.notFound`, `.busy(retryAfter:)`, `.failed`):
     `MusicBrainzProvider` (split-free query with the duration window, fielded queries per split pair),
     `ITunesProvider` (one free-text query; matching only, nothing cached for display), `CoverArtProvider`
     (front image 500 px of the release group, Cover Art Archive);
   - `RecognitionEngine`: `ParsedName` + duration → provider calls through the queue → scorer → decision.
   - `User-Agent: Sonance/<version> ( https://github.com/Sirio02/sonance-ios )` on every request
     (`docs/DATA_SOURCES.md`). Queries carry only name tokens and the duration window, never a path.
5. **Schema v3 (migration 3, `SonanceData`):**
   - `metadata_cache` (provider, request key = SHA-256 of the URL, status hit/miss, body, fetched_at, expires_at):
     hits 90 days, misses 7 days; iTunes responses are cached for matching only;
   - `recognition_candidate` (track_id, rank, source, title, artist, album, recording/release-group IDs,
     length, score): the top candidates of a track in the Inbox or "da verificare", for one-tap correction;
   - `name_alias` ("ricorda questa scelta"): name key of the cleaned file name → chosen artist + title (+ IDs);
     checked before any network call;
   - `track`: `source_folder` ("<batch id>/<folder of the import path>", kept for "modifica per cartella"; NULL for
     picked/opened files; local only, never logged), `rec_attempts`, `rec_next_at` (busy back-off). The existing
     `track.recording_mbid` holds the recording ID and `album.mbid` the release-group ID;
   - `album.cover_file` (`Library/Covers/<release-group-id>.jpg`, excluded from backup like `Audio/`).
6. **App `RecognitionCoordinator`** (`App/Sources/Recognition/`): one actor; runs after each import batch, at
   launch and at foreground on `pending` tracks (oldest first, background priority), pauses in the background like
   the importer, honours the switches; applies a decision in one store transaction (title, artists, album, IDs,
   state, candidates, FTS row); fetches the cover of an accepted MusicBrainz match when the album has none, then
   the pressing palette. Busy leaves the track `pending` with `rec_next_at`; an import never waits on it.
7. **Switches** (Settings → Metadati online): global switch and one per source (MusicBrainz, iTunes, Cover Art
   Archive), default on; off = recognition stops, tracks stay `pending`.
8. **Review UI "Da rivedere"**: tracks in `inbox` and `to_verify` with their candidates; one tap applies a
   candidate (`userConfirmed`); manual artist/title edit; "ricorda questa scelta" stores an alias; "applica alla
   cartella" sets the artist (and album) on the other pending/inbox tracks of the same `source_folder`.
9. **Diagnostics:** "Riconoscimento: N auto · N da verificare · N Inbox · N in attesa · busy N" (counts only).

## Consequences
- Slice 4.3 is split: 4.3a Core + corpus, 4.3b Services + schema v3, 4.3c coordinator + switches + review UI.
- The scorer constants are probe values; tuning waits for the real corpus (4.5).
- Album regrouping after recognition reuses `LibraryStore` album rules (artist + title keys); compilations from
  ADR 0030 are not re-split.
- `docs/DATA_SOURCES.md` gets the cache and switch details; `docs/API_NOTES.md` the URLSession/FoundationNetworking
  notes.

## Amendment 2026-12-12 (slice 4.5b): parser rules from the real corpus
The first run of the real corpus (91 names, IPA #36) failed 31 names at the parser. The recurring causes are noise
glued to the name by video downloads, so `NameParser` gets six pure rules, each with unit tests and invented rows in
`tests/fixtures/filenames.tsv` (the 95% floors stay):
1. **Glued noise:** a token made of 2-3 noise words stuck together ("testolyrics", "lyricstesto") is noise
   (`isNoise`); each part has at least 4 letters. New noise tokens: `vevo`, `mv`, `performance`.
2. **Noise tail:** a final run of noise words without brackets is dropped, plus a truncated last word that follows
   a noise word (up to 2 letters, or a prefix of at least 4 letters of a noise token: "Videoclip Uffici"). A leading
   "MV" followed by more text is dropped. `feat`, `ft`, `featuring` and `original` are never dropped from the tail,
   and nothing is dropped when it would empty the name or leave it ending with a separator.
3. **Version bracket:** a bracket holding a version word keeps only the version words, a year and the words that
   qualify a version (extended, radio, club, ...): "(X Remix)" gives "Remix", "(Official Live Performance)" gives
   "Live". A bracket with a featuring or producer credit is left to the existing logic. (Eighteen existing corpus rows
   named the remixer or the venue in the expected version: their version column is now the version word.)
4. **Track number in the middle:** a part of 1-3 digits between two " - " is dropped ("Artist - 02 - Title").
5. **Three or more spaces in a row** (a lost "&"): before a " - " they become " & " (artist separator); in a name
   without any " - " the first run becomes " - " and later runs one space. A run next to a dash or at an end is one
   space; after the last " - " it is one space (not an artist separator).
6. **Glued dash** ("Artist- Title"): the separator only when the name has no " - " and exactly one such dash;
   "Jay-Zeta" (no space after the dash) is untouched.

**Decision:** a name without any separator gets no guessed artist/title pairs (`splitPairs` stays empty): the
split-free MusicBrainz search already covers such names, and a guessed split would only send wrong fielded queries.
The remaining misses (names cut at 60 characters, artists absent from the name, "3107" for "31/07") need the
catalog, not rules; the figure that counts is the end result of recognition, not the parser rate on such names.

**Accepted risks:** rule 2 drops a trailing noise word from a real title ("Radio Video" becomes "Radio"); rule 3
reduces "(Original Mix)" to "Mix". Both were judged acceptable against the recovery of the recurring download noise.

**Alias keys:** "ricorda questa scelta" keys a name with `ParsedName.aliasKey`, the cleaning with every rule except
rule 3 (the whole version bracket stays, so two remixers are two names). Lookup tries `aliasKey`, then
`legacyAliasKey` (the cleaning before this slice, all six rules off), so aliases saved earlier still match; saving
uses `aliasKey`. Rule 5 now reads wide space runs after the track number is stripped, and only a run before the first
" - " that follows a word character is a lost "&".

**Manual retry:** "Riprova ora" ends only a pause that is our own back-off or offline; it never cuts a provider's
Retry-After short and does not reset the back-off steps (`Recognizer.Status.canRetryNow`, `RecognitionCoordinator.canRetryNow`).

The same slice adds a recognition activity (`RecognitionActivity`, counts only) published by `RecognitionCoordinator`
for the Home status card, and the applied/expected values of the wrong automatic accepts in the explicit share text of
the real-corpus report (never in the report lines or logs).
