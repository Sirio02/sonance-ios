# ADR 0066 — feat. and prod., the version on screen, a lookup that can be run again

Status: Accepted (2026-12-31, slice 10.6d). Asked by the user after IPA #72. Changes ADR 0031 #8 and ADR 0047 #2, #5.

## Context
- "Modifica dati" confirms the track, and a confirmed track is never looked up again; "Da rivedere" shows stored proposals only.
- `track.version` (Live, Remix, Cover) is written and used by lyrics and tracklists, but shown only in the form.
- Every artist after the first is stored `featured`, a duet partner too, and shown after a comma. There is no producer.

## Decision
1. **Three roles:** `primary` ("Artista"), `featured` ("feat."), `producer` ("prod."). The first credit is always `primary`.
2. **Migration 19** builds `track_artist` again with the third role. The `featured` rows of today become `primary`: that role said "not the
   first", nothing more, and the comma stays on screen until the user says otherwise. `name_alias` remembers the roles (`roles`),
   `recognition_candidate` the guests of the catalogue (`guests`); both NULL on old rows = everybody `primary`.
3. **New matches:** the names of a catalogue are `primary`; `featured` are the guests of the title's bracket (`GuestBracket`) and those after a
   "feat." join phrase in the MusicBrainz credit.
4. **On screen:** "A, B feat. C, D" in every list and in the player. **The producer only in the player**, on a line of its own under the artist
   ("prod. X"); the two lines are one target, and a tap asks which page to open. An artist page lists what they produced as well.
5. **A producer is not a performer:** left out of the listening statistics, of the names lyrics and catalogues are asked with, and of the
   artist's sort key. The search finds them. The same person may be both the artist and the producer of a track, once each.
6. **The version** follows the title after " · ", in the secondary colour: lists, album, search, queue, player, lock screen, statistics. Not when
   the title already says it ("Song (Remix)"). Never on the record's label (ADR 0061: title and artist only), where the guests are left out too: there is no room.
7. **"Cerca di nuovo"** in "Modifica dati" and in "Da rivedere": asks MusicBrainz (and iTunes, if on) with the words in the form at that moment,
   at the `visible` priority, not from the file name. The proposals carry cover, album and year. In "Modifica dati" a tap fills the form and nothing is written before
   "Salva"; then its recording comes along, and what is missing: the year, the release group and the cover of the album. Not if title, artist
   or album were changed after the tap. A cover downloaded for another release group stays until the right one has arrived, then gives way.
   A title and an artist are needed to ask.
   In "Da rivedere" the proposals take the place of the old ones and work like them.
8. A track edited by hand stays `userConfirmed`: the lookup runs only when asked for.

## Consequences
- An older app cannot read a backup made from now on (as after every migration).
- Tracks already in the library show a comma for a guest until edited, or until a proposal of a new lookup is taken.
- An album that keeps its title keeps its release group and its cover, right or wrong; a year already there stays.
- Not done: a lookup for many tracks at once, more than one role per name except artist and producer.
