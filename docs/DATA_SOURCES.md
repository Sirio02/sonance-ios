# Data sources

Every online service Sonance may call (SPEC 9.3, 11). A source not listed here gets no request: add it, with its
terms checked, before its first call (ADR 0012). API details and verification dates: `docs/API_NOTES.md`.

## Rules for every source
- **Zero cost:** no paid API and no paid tier. Keys are free and of two kinds:
  - **app key** (e.g. AcoustID): a CI secret injected at build time, never in the repo or logs;
  - **user key** (e.g. AcoustID from 2027): typed into the page that uses it ("Aggiungi da link", "Cerca su YouTube") and kept in the Keychain. It goes only
    to its own source.
- **Minimal queries:**
  - send only artist, title, album, duration, an ID, or the search text the user typed (Discover);
  - never file paths or raw file names, and no device or user identifier except a source's own user key;
  - `User-Agent: Sonance/<version> ( https://github.com/Sirio02/sonance-ios )`, a URL and never an email.
- **One `ProviderQueue`** (ADR 0012): a single priority scheduler.
  - Per-host minimum spacing, `Retry-After`, exponential backoff on 429/503.
  - 500, 502 and 504 answer busy at once, without a retry, and the host rests 5 s (or its `Retry-After`): a broken server
    says nothing about the song. A 403 rests the host in the same way and stays a failed query (slice 10.7).
  - Visible items before background work, across hosts.
  - Cancellable, and the app keeps working offline.
  - Spacing (ADR 0031): musicbrainz.org 1.1 s, itunes.apple.com 3.1 s, coverartarchive.org 1.0 s. A 429/503 is
    retried up to 6 times, 1, 2, 4, 8, 8 s apart, its own waits within 30 s per request (ADR 0034 #7); a
    `Retry-After` up to 60 s is waited out, a longer one answers busy at once and the host is
    not asked again before that time, whoever asks (at most 6 h); all the waits of one request stay within
    60 s.
    Cover Art Archive answers with a redirect to the image on archive.org, followed by the transport inside the same
    coverartarchive.org slot (no separate spacing).
- **Identifier searches (ADR 0034):** tagged tracks without album or cover are looked up once each on MusicBrainz
  by recording ID (`rid:"<uuid>"`) or ISRC (`isrc:<code>`) from their tags, else by the fielded artist/title search;
  same queue, spacing and cache as recognition; never iTunes (its terms forbid album and artwork use).
  Queries carry only the validated ID or code, or folded tag tokens.
- **Busy is not "not found":** an import never fails because a provider sheds load; a busy track stays
  `pending` with a retry time (`track.rec_next_at`).
- **Cache:** on disk per provider, with a TTL and negative caching. Starting values: hits 90 days, misses 7 days,
  A recognition the user accepted is a library fact and never expires.
  Stored in the library database (`metadata_cache`, keyed by provider + SHA-256 of the URL). iTunes responses are
  cached for matching only and never shown.
- **No switches** since slice 10.1 (ADR 0060): every source of the table marked verified is on, and a track a source cannot
  answer for waits as `pending`. A source whose terms change is taken out in the next build, until this file is
  updated.
- **Credits:** Ascolti → Informazioni → "Fonti e licenze" lists every source in use, with the attribution its terms ask for.
- **Content:** covers, images and lyrics are for personal use. They stay in the local cache and are never
  redistributed, never in the repo, reports or screenshots.

## Sources
| Source | Use | Phase | Auth | Limits | Terms, attribution | Fallback | Status |
|---|---|---|---|---|---|---|---|
| MusicBrainz | recognition (recording search, lookup), album tracklists | 4, 6 | none, User-Agent | ~1 req/s per IP; 503 `search-shed` with `Retry-After` | core data CC0; supplementary data (tags, ratings) CC BY-NC-SA 3.0: not shown unless credited; credit "MusicBrainz" | iTunes witness, then the Inbox | verified (S0.4, S0.6) |
| Cover Art Archive | album covers by MusicBrainz release-group ID | 4-6 | none | no published limit; 503 when overused; ~2 s per call | image licence NOT CONFIRMED → personal-use cache only | embedded art, then a generated cover | verified (S0.4) |
| iTunes Search | **matching witness only** (title, artist, duration) | 4 | none | ~20 calls/min | promotional content: **no artwork, no previews, no caching for display** | MusicBrainz alone | verified (S0.6) |
| Deezer | — | — | — | — | terms of 2026-10-27: approved developers only, widget only, no local copy | Wikimedia, then generated | **not usable** (ADR 0045) |
| Wikimedia / Wikidata | artist images (P18 of the MusicBrainz artist) | 6 | none, User-Agent | no number published: 1 request/s per host, one artist at a time | per-image licence (often CC BY-SA) → author, licence and link shown with the image | monogram | verified 12-21 (ADR 0045) |
| LRCLIB | synced and plain lyrics | 6 | none, User-Agent | none published, stay polite | lyrics are copyrighted → personal use, local cache | no lyrics (an instrumental is not an error) | verified (S0.4) |
| AcoustID (+ Chromaprint port) | audio fingerprint for nameless files | 4 decision | app key + **per-user key from 2027-01-01** | 3 req/s | non-commercial; data licence NOT CONFIRMED; Chromaprint LGPL obligations NOT CONFIRMED | Inbox | deferred (ADR 0021) |
| ShazamKit | catalog matching | — | App Service | — | error 202 on free signing | — | **not usable** (ADR 0021) |
| YouTube Data API v3 | search only: titles, channels, lengths, pictures; a result opens in YouTube or gives its link | 10.6c | **user key**, Keychain only, in a header | 100 searches a day (Pacific time) counted by the app, 10,000 units for the rest; one search a tap, never repeated by itself | results unchanged, YouTube's logo as a link, its terms and Google's privacy linked and accepted; nothing plays in the app and nothing is fetched but the results; kept until the day ends | the search says why it has none | terms read 12-31; on the device since IPA #74 (01-01, ADR 0065) |
| Internet Archive (netlabels) | Discover: search, records, MP3 files, covers | 8 | none, User-Agent | none published, 429 with `Retry-After`: 1 request/s; pictures apart, 3 at a time, a minute of rest after 429/503; tracks one at a time, same rest or what `Retry-After` says | only items with a Creative Commons licence: author, licence and link always shown, kept with the track (`track_origin`, slice 8.3) | no Discover (own switch) | verified 12-24, terms read (ADR 0051); uploader and reviews never read or stored |
| Audius | — | backlog | none | 10 req/s | cache for the session only | — | not used (ADR 0051) |
| Jamendo | — | — | client_id | — | no offline use, no changes to the content | — | **not usable** (ADR 0051) |
| Telegram Bot API (the user's personal bot) | the mailbox: requests, results, the audio files the bot delivers | 10.6 | **user key**: bot token and chat ID, Keychain only | per-bot limits, 429 with `retry_after`; one reading every 2 s, only with a request open and the app in front; a file ≤ 20,000,000 bytes | documented calls only; the user's own bot and chat, nobody else's data | the file is usually in the user's Telegram chat | on the device since IPA #71 (12-31, ADR 0063); it does not go through `ProviderQueue` (one user waits for one answer) |
