# ADR 0064 — Trimming a track: two instants in the database

Status: Accepted (2026-12-31, slice 10.6b; asked for by the user on 2026-12-30, the sheet and its four answers approved on 2026-12-31).
Follows ADR 0059. Device: not checked yet; what only the phone can judge is in `docs/archive/checklist-10.6b.md`.

## Context
Many files begin or end with silence, applause or talk. The user wants to cut a track at its start and at its end; nothing in the middle. The
audio file is the user's only copy, named after its content hash (ADR 0022), and the render path is the most delicate code of the app.

## Decision
1. **A note, not an edit.** A cut is two instants of the file kept with the track (migration 18: `track.trim_start_ms`, `track.trim_end_ms`,
   NULL = the file's own edge). The file is never written: the cut can be changed or taken away at any time, and nothing is encoded again.
2. **The engine sees a shorter track.** `PlaybackEngine.Track` has a first frame and a length; the first frame is added in one place, where the
   decoder reads the file (`PCMFeeder.read`). Platter, scratch, gapless crossing, crossfade, repeat one and lock screen count from the cut and
   know nothing of it. **No code of the render path changes.**
3. **Clean edges.** A cut edge fades over 20 ms (`TrackTrim.fadeSeconds`), in the same place, so that the frames borrowed by the neighbouring
   track are the faded ones. An edge that is not cut is untouched: a track without a cut gives the same samples as before.
4. **Two lengths, two clocks.** `TrackRecord.durationMs` stays the file's length: recognition, the album's tracklist and the search for lyrics
   compare it with the world's catalogues. `playedMs` is what plays; it is the length every list, the playlists' totals, the player and the
   count of a listening use. Lyrics stay in the file's time: the reader adds the start of the cut to the position heard.
5. **The rules** (`TrackTrim`, `SilenceFinder`, pure): at least 10 s remain; steps of a tenth of a second; silence is under -60 dB for at least
   1 s at an end, offered by a button, never taken away by itself; a value that makes no sense gives the whole track.
6. **The page "Taglia"** opens from the long press on a track of the library, under "Modifica dati", and from nowhere else. Tracks of Discover
   that are not in the library cannot be cut: a guest leaves no trace (ADR 0052). No list marks a cut track: only its length changes.
7. **Trying a cut** pauses the music and plays 5 s of the file with a player of its own; the music comes back when the page closes. Saving a
   cut of a track the engine holds loads it again at the same place, or at its start when that place was cut away.

## Consequences
- The plays already counted do not change; from now on a listening is judged on the shorter length.
- A backup carries the cuts, since it carries the database. A backup of an older version is brought to migration 18; an older version refuses a
  newer backup, as always.
- The same file imported again is the same track (its hash): the cut stays.

- A trial takes the sound from another app and does not give it back, as a play of Sonance does; even one stopped before it is heard. Giving the
  session back from the page could cross a play of the engine that comes meanwhile and leave it silent: a worse trade.

## Not done
A cut in the middle, a cut file to share, a fade chosen by the user, cuts of guests.
