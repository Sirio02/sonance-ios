# ADR 0045 — Artist images from Wikimedia, album tracklists from MusicBrainz

Status: Accepted (2026-12-21, slice 6.0; the Phase 6 plan approved on 12-20 foresaw this fallback). Closes the Deezer
check of ADR 0020.

## Context
- SPEC 9.3 proposes Deezer for artist images "after a check of its terms". Terms read on 2026-12-21
  (`developers.deezer.com/termsofuse`, last updated 27 October 2026): the API is reserved to developers approved by
  Deezer, access goes only through its widget, no local copy of any content is allowed. It answers without a key, but
  that is not a permission.
- MusicBrainz links an artist to Wikidata; Wikidata holds one image (P18), always a free file on Wikimedia Commons.
- An album page needs the full tracklist (SPEC 19 #7). A release group has many editions (71 for a famous one).

## Decision
1. **Deezer is not used**, for images or for covers. The cover fallback goes from Cover Art Archive to the generated one.
2. **Artist images (slice 6.2):** MusicBrainz artist -> Wikidata item -> P18 -> Commons `imageinfo` with
   `iiurlwidth` (the URL of the thumbnail comes from the answer, never built by hand) -> file kept on the device with
   author, licence and page link, shown in the artist page. No image: the monogram stays.
   - Who the artist is comes only from recognized tracks and albums (`artist?recording=<id>`), and the catalog's name
     or alias must equal the library's. Never a search by name: no photo rather than a namesake's.
   - Asked when the artist page opens; again after 90 days (30 after a miss), with new evidence, or when the file is
     gone. The files are a cache (`Library/Artists`), in no backup. Own switch, which needs MusicBrainz too.
   - A changed or corrected track asks again only who the artist is (one request); another artist, or nobody, takes the
     photo away. A match "da verificare" is no evidence.
   - An open album or artist page asks again by itself while there is no answer (5, 15, 30, 60 s, or when the network
     comes back), and the album page says when MusicBrainz has no tracklist.
3. **Album tracklist (slice 6.1):** one request, the official releases of the release group with their recordings.
   The app keeps **one edition**: the one that holds most of the tracks the user owns, then the shortest, then
   the closest to the numbers in the tags, then the one with fewer discs, then the oldest. Video media are left out. No edition holding an owned track: no tracklist (the album may be another one).
4. An album without a release group is looked up by title and album artist: up to three groups with both names equal
   after folding are compared, the one with most owned tracks wins, and at least one must match by title or recording.
   That group stays with the tracklist and never becomes the album's own (`album.mbid` decides cover and year).
5. **When:** at the opening of the album page (visible priority), never for the whole library. Kept in the database
   (tables, not the cache: the page works offline and the backup carries it). Read again after 90 days, 7 days after a
   miss, or when a track that is not in it was imported, recognized or corrected after the question.
6. **Missing tracks** are shown in place, disabled, with the reason on a tap; they never enter a queue.
7. **The user's own photo** (asked 12-22: some artists have no free photo anywhere, so searching by hand would not help):
   the artist page's menu takes a picture from the phone (system picker, no permission), framed as a circle and saved
   as JPEG without metadata; or no photo; or the automatic one again. The choice wins over the automatic answer, is
   kept apart from it (`artist_photo_choice`, migration 11), and while there is one nothing is asked. The file is in
   `Library/Covers`, so Sonance's backup carries it with no change of format. It never leaves the phone otherwise. When a
   correction only changes the spelling of the name ("Beatles", "The Beatles"), the choice follows it, never to a name one letter apart; another artist
   never inherits it.

## Consequences
- Fewer artists will have an image than with Deezer: how many is measured in 6.2.
- Switches: the tracklist follows the MusicBrainz switch.
- A user's edition with bonus tracks from another edition shows them under "Altri brani".
