# Recognition notes (input for SPEC 9.2, Phase 2/4)

Status: notes, not a decision; the decision is ADR 0021 (S0.6, 2026-12-05), which keeps steps 1-3, 5, 6
and drops step 4 for now (ShazamKit fails on free signing; no fingerprint until Phase 4). Written 2026-12-05 after S0.5 (ADR 0019): the user's library is mostly untagged,
so recognition is the main import path, not a fallback.

## Lessons from the user's earlier PWA attempt (read-only look, no code copied)
Its pipeline: name without extension → split on the first " - " → artist-string splitting (feat/&/x/,…) →
free-text search on iTunes Search, then Deezer → score = 2·title + 2·artist + album similarity, best wins.
Why it misfires:
- **Duration is never used**, although the services return it. It is the strongest cheap signal we have, and we
  know the exact duration from the decoder.
- Free-text queries keep noise ("(Official Video)", "feat. …") and mix artist and title in one term.
- Loose similarity: word containment scores high ("Love" ~ "Love Story"), short titles match too easily, the
  artist threshold is 0.5, and ties keep the first hit. The cover path takes the first hit with artwork.
- The filename split is naive: dashes without spaces, " - " inside titles, versions and "feat" at split time.
- Popularity, release type and year are not used, so covers, live versions and reissues can win.
Worth keeping:
- "Better no result than a wrong one" gates.
- Typo tolerance only when artist or duration confirms.
- Per-provider serialization plus cooldown on 403/429/503; separate "not found" from "network error".
- Negative cache with a retry date.
- Validating artist splits against artists already in the library.

## Our approach (proposal)
1. **Filename parser** (pure, `SonanceCore`, SPEC 9.2 rules): returns **several candidates** with confidence:
   - separator variants and title/artist swap;
   - leading track numbers;
   - noise removed but versions (Live, Remix, Remastered…) kept as an attribute;
   - NFC, case-fold and diacritic folding for matching only.
2. **Context signals before any network call:**
   - the folder name (often the album or the artist);
   - the sibling files: a shared artist prefix, a track-number sequence;
   - the artist dictionary already in the library.
3. **Online verification, fielded, never free text:**
   - MusicBrainz recording search: `recording:"…" AND artist:"…" AND dur:[d-3000 TO d+3000]`, 1 req/s,
     identifying User-Agent.
   - iTunes Search as the second witness (it returns `trackTimeMillis`).
   - Score per candidate pair (title similarity, token-set or Jaro-Winkler with no single-word containment bonus)
     × (artist similarity) × duration closeness, plus a release-type prior: an official album beats a
     compilation or live release unless the version attribute says otherwise.
   - Accept only when the top two candidates differ by a margin; otherwise the item goes to the "Da rivedere" Inbox.
4. **Audio recognition for useless names** (two candidates, both NON CONFERMATO):
   - **ShazamKit** (Shazam catalog, on-device signature, no key): does the App Service work with free
     signing / Sideloadly (ADR 0014)? Can a whole library be matched within rate limits?
   - **AcoustID + Chromaprint:** free key for non-commercial use, ~3 req/s. It needs a Chromaprint-compatible
     fingerprint computed on the device (LGPL C library or our own port) and a duration; the MBID it returns
     gives cover and tracklist.
5. **Memory:** user corrections become persistent aliases ("ricorda questa scelta"). Matches and misses are
   cached with TTL. A re-import never asks twice.
6. **Measure precision at the auto-accept threshold**, not only accuracy: the synthetic corpus plus the user's
   local real names (SPEC 9.2), and report the number of cases.

Suggested next step: a short spike before Phase 2 to check ShazamKit with free signing and AcoustID quality on a
few user files (results reported as metrics only).
