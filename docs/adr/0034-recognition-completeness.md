# ADR 0034 — Recognition completeness: covers for confirmed matches, wake-up, identifiers from tags, enrichment

Status: Accepted (2026-12-12, slice 4.5c; scope chosen by the user 12-12). Extends ADR 0031; ADR 0021 rules unchanged.

## Context
- The Phase 4 report will propose the end-to-end recognition result as the measure (ADR 0031 amendment), so the gaps
  that leave a recognized track without its album or cover now matter:
  1. a MusicBrainz match confirmed by the user in "Da rivedere", or applied from an alias, gets no cover (only
     automatic accepts fetch one);
  2. a track deferred by a busy provider waits for the next launch or foreground even when its retry time passes
     while the app is open;
  3. files tagged by a tagger such as MusicBrainz Picard carry the recording and release-group IDs and the ISRC, which
     Sonance does not read (`TagSet` has no such fields);
  4. a `tagged` track (title and artist from tags) is never looked up, so one without an album or a cover stays so.
- AVFoundation does not expose the MusicBrainz freeform items reliably; Sonance's own tag readers (Core) do.
- Picard's field names (from its source, `picard/formats/id3.py`, `mp4.py`, `vorbis.py`): recording ID in ID3 `UFID`
  with owner `http://musicbrainz.org`, MP4 `----:com.apple.iTunes:MusicBrainz Track Id`, Vorbis `MUSICBRAINZ_TRACKID`;
  release-group ID in ID3 `TXXX:MusicBrainz Release Group Id`, MP4 `...:MusicBrainz Release Group Id`, Vorbis
  `MUSICBRAINZ_RELEASEGROUPID`; ISRC in ID3 `TSRC`, MP4 `...:ISRC`, Vorbis `ISRC`. ("MusicBrainz Release Track Id" /
  `MUSICBRAINZ_RELEASETRACKID` is the release track, not the recording: ignored.)

## Decisions
1. **Cover for sure matches.** A MusicBrainz candidate confirmed by the user, and an alias that carries a release-group
   ID, fetch the Cover Art Archive front cover exactly like an automatic accept (album without cover and palette;
   Cover Art switch). The user's confirmation runs at visible priority. A typed edit has no ID: no cover.
2. **Wake-up.** When a recognition run ends with tracks that only wait for their own retry time (`rec_next_at`), the
   recognizer schedules one wake-up at the earliest of them (`LibraryStore.nextRecognitionDue`), in the foreground,
   not while paused, with the lookups on. The Home card shows the new activity `waiting(until:)`: "Riprende da solo
   alle HH:MM".
3. **Identifiers in tags.** `TagSet` gains `recordingMBID`, `releaseGroupMBID` and `isrc`, read by the ID3v2, MP4 and
   FLAC readers with the names above (case-insensitive). Values are validated in Core (`MusicIdentifiers`): an MBID is
   a UUID (8-4-4-4-12 hex), stored lower-case; an ISRC is 2 letters, 3 letters or digits, 7 digits once spaces and
   hyphens are removed, stored upper-case. Anything else is dropped. The import always runs the own reader after
   AVFoundation (one more tag read per tagged file) so the identifiers are not lost.
4. **Schema v5.** `track.isrc TEXT`, `track.enriched_at INTEGER` (NULL = never tried). The import stores the recording
   ID (existing `track.recording_mbid`), the ISRC, and the release-group ID in `album.mbid` when the album has none.
5. **Enrichment of tagged tracks.** A `tagged` track with `enriched_at` NULL whose album is missing, or has no cover
   file and no palette, is looked up once, after the pending tracks, in the same run, queue and switches (MusicBrainz
   required; iTunes never: its terms forbid album and artwork use):
   - album with a known release group: cover only, no search;
   - recording ID: MusicBrainz search `rid:<id>` (trusted);
   - else ISRC: `isrc:<ISRC>`; else the fielded search `recording:(title) AND artist:(artist)`; both scored with the
     name "artist - title" and the tag duration, and only an ADR 0021 automatic accept (score >= 0.85, margin, no
     conflict) is used;
   - the release: the tag album present → the recording's release whose folded title equals it (none → no album
     data, no cover); no tag album → the release of the best prior (ADR 0031).
   It fills only what is missing: the album (title and album artist) when the track has none, `album.mbid`, the
   recording ID, the year; then the cover as in #1. Tag title, artists and album are never changed; the state stays
   `tagged`; `enriched_at` is set whatever the result, so a track is looked up once. Busy (the search, or the cover:
   Cover Art Archive busy, offline or the fetch cancelled) → the track is open again (`deferEnrichment`: `enriched_at`
   NULL, `rec_next_at` back-off as for pending tracks); a busy MusicBrainz pauses the whole run like recognition, a
   busy cover only ends the enrichment of this run (another host: recognition goes on, the wake-up brings the track
   back). After `Recognizer.maxAttempts` the track is marked enriched. Enrichment starts only when the pending loop
   emptied its queue; new pending tracks, or a pending track whose retry time passed, interrupt it between pages. With the Cover Art
   switch off, tracks that only miss a cover are left out of the queue until it is on again.
6. **Diagnostics:** the recognition line adds "arricchiti N" (this launch). Counts only.

## Consequences
- New `CatalogSource.musicBrainzIdentifier` ("mb_id") for identifier searches; `CatalogEntry.releases` lists every
  release of a MusicBrainz recording (title, release group, album artist, year) so the tag album can be matched.
- `EnrichmentEngine` (Services) and `EnrichmentRules` (pure) with Linux tests on synthetic JSON; fixture writers learn
  the identifier fields (only written when set, so the existing fixtures are unchanged).
- `docs/DATA_SOURCES.md`: the identifier queries; still ~1 request per second, cached like the other searches.
- Not done: a recording ID in tags of an otherwise untagged file is not used by name recognition (rare); multiple
  ISRCs keep the first valid one.
