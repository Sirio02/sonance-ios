# ADR 0051 — Discover is free music from the Internet Archive; no YouTube

Status: Accepted (2026-12-24, by the user, with the Phase 8 plan). Replaces SPEC 11 and SPEC 19 #10.
Point 1 changed on 2026-12-31 by ADR 0065: a search on YouTube that opens a video there or copies its link. Discover itself stays as it is.

## Context
Official rules read on 2026-12-24 (`docs/API_NOTES.md`, "Discover").
- **YouTube:** only the official player, visible, in the foreground, with nothing in front of it; no separated audio, no
  download, no background. So no record, scratch, EQ or lock screen. It also asks for one Google project per app, the
  YouTube logo, a privacy policy to accept, 30-day data and the "Made for Kids" status of every video.
- **Audius:** its API terms allow only a cache for the session; many tracks are "All rights reserved".
- **Jamendo:** its API terms forbid apps designed for offline use, and changes to the content.
- **Great 78 Project:** the items carry no licence.
- **Internet Archive, netlabels:** 61,667 releases with a Creative Commons licence, direct MP3 files, no key.

## Decision
1. **One source:** Internet Archive, audio of `collection:netlabels` with a Creative Commons `licenseurl`. An item without one is
   never shown. No YouTube, not even a link.
2. The section is about **niche records** other players do not have: "Pesca un disco" (one at random), shelves by genre, search.
   Our own selection: no podcasts, no huge collections, no item without MP3, titles or author; the draw must not always favour
   the most downloaded.
3. **Listening before keeping:** the track is downloaded whole to a temporary folder and plays on the disc, with everything the
   engine can do. It is a **guest** (negative track ID): no listens, likes, playlists, lyrics, patina, even volume, backup or queue
   restore. One common check, one test for each of these.
4. **"Aggiungi alla libreria"** sends the files through the normal import (`ImportSource` of kind `discover`). Origin, author and
   licence are stored (migration 16), kept in the backup and always shown.
5. Requests: the user's search text, a genre or an item ID, nothing else. A switch in the settings turns the source off. On a
   cellular network an album download asks first and says its size.

## Consequences
- **Uncertainty accepted by the user:** the site's terms grant access "for scholarship and research purposes only". Read in a browser on
  12-24 (slice 8.0): the text of 2014 is still the current one, and it adds that material with a declared Creative Commons licence may be
  used "according to the terms and conditions of the applicable license". It does not forbid this use: the work went on.
- No-derivatives licences: scratching and EQ are private and never published. 4.0 allows unshared adaptations; 3.0 NOT CONFIRMED.
- The first sound waits for the whole track. Measured (slice 8.0): 5-25 s, median 14, once 65: too long after a tap. So slice 8.2 starts
  downloading the first track when the record's page opens, shows the progress on the disc, and offers another record when a
  download has not begun within 20 s. Target: from the tap on "Ascolta", with the page open for 15 s, sound within 1 s on half of the records.
- Where the author uploaded only WAV or FLAC, the MP3 made by the site is used.
- Audius stays in the backlog.
