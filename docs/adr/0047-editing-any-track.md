# ADR 0047 — Title, artists and album of any track can be edited

Status: Accepted (2026-12-22, slice 6.6). Asked by the user after IPA #58; it was in no plan.

## Context
Only the tracks in "Da rivedere" could be corrected by hand (ADR 0031 #8). A track recognized wrong with a high score, or
with wrong tags in its file, stayed wrong.

## Decision
1. **Where:** "Modifica dati" in the long press of every track row and in the player's menu; also a VoiceOver action.
2. **What:** title, version, artists (one field each: names hold commas and "&"), album. The audio file is never touched.
3. **For whom:** this track only. Exception: another spelling of a name the track already had (case, accents; same
   `SearchKey`) is the same artist or album in the library, so it changes for every track. A name that is new to the track
   takes the spelling the library already has.
4. **Album:** when the track was alone on its album, the cover and the year follow the new title. When only the artist changes
   and no other track there is by the old one, the whole album passes to the new artist. Otherwise the track moves without the
   cover, and an album the library already had keeps its own look. A compilation keeps its album artist. An empty field takes the
   track off its album.
5. **Afterwards** the track is `userConfirmed` (`typed`): recognition and enrichment leave it alone. A lookup that was
   running writes nothing, and a field the user did not touch keeps what arrived meanwhile. The choice is remembered for
   untagged files of the same name (tagged ones never read it, ADR 0031). When title, version or main artist changed, the
   MusicBrainz recording and the lyrics are forgotten; open lyrics are looked for again at once.
6. An album or artist page whose last track went away closes by itself.

## Consequences
- An automatic result that the user edits counts as typed in the diagnostics (ADR 0035 #5b), also for a small spelling change.
- Not done: editing a whole album or artist at once, year, track number, covers (`docs/BACKLOG.md`).
