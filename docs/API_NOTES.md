# API notes

Verified facts about every external or Apple API before Sonance uses it (SPEC 3, point 5).
One section per API: endpoint or signature, availability, limits, gotchas, date checked, source.

## Metadata web APIs (spike S0.4, checked 2026-11-30 with `tools/api-probe/Invoke-ApiSmoke.ps1`)
Common: HTTPS + JSON; send `User-Agent: Sonance/<version> ( https://github.com/Sirio02/sonance-ios )` on every
call (URL as contact, never an email); one rate limiter per host; retry 429/503 with backoff and `Retry-After`.

### MusicBrainz
- `GET https://musicbrainz.org/ws/2/recording?query=recording:"<title>" AND artist:"<artist>"&fmt=json&limit=10`
- Limit: 1 request/s per client (documented); responses carry `X-RateLimit-Limit/Remaining/Reset`.
- `recordings[].score` (0-100) ranks matches; `recordings[].releases[].release-group.id` feeds the cover lookup.

### Cover Art Archive
- `GET https://coverartarchive.org/release-group/<mbid>` (or `/release/<mbid>`); 307 redirect to archive.org.
- 404 when the group has no art: try the next release group (the probe tries up to 5).
- Slow: 1.8-2.3 s per call observed. Background only, cache on disk.
- `images[].front == true` is the cover. `thumbnails` keys vary: `small`/`large` (250/500) always seen,
  `1200` not always present; fall back to `image` (original) or Deezer.

### Deezer
- `GET https://api.deezer.com/search?q=artist:"<artist>" track:"<title>"&limit=5`
- Limit: 50 requests / 5 s (documented); no rate-limit headers observed. Errors come as HTTP 200 with `error`.
- Fields used: `data[].duration` (s), `album.title`, `album.cover_xl`, `preview` (30 s MP3).
- ToS for continuous use: re-read before Phase 6 (NOT CONFIRMED here).

### LRCLIB
- `GET https://lrclib.net/api/get?artist_name=&track_name=&album_name=&duration=<s>`, exact match; tolerated
  a 1 s duration difference. Fallback `GET /api/search?artist_name=&track_name=`.
- `syncedLyrics` is LRC text (`[mm:ss.xx] line`); `plainLyrics` when unsynced. No limit published: stay polite.
