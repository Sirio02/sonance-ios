# ADR 0046 — Lyrics from LRCLIB, karaoke with a small disc

Status: Accepted (2026-12-22, slices 6.3-6.4; layout, search moment and list mark chosen by the user on 12-22). Closes
I-17.

## Context
- SPEC 7.4 / SPEC 19 #8: synced lyrics within ±150 ms with the output latency taken into account, an offset per track, a
  tap on a line seeks within 100 ms, an instrumental track is not an error.
- LRCLIB needs no key; lyrics are copyrighted: personal use, kept on the device.
- I-17 wanted the scratch to move the text. The user: no scratch while the karaoke is on, it would be useless and it
  makes everything simpler. Yes to a "full immersion" with the text on the whole screen.

## Decision
1. **When:** a text is looked for only when the lyrics are open, and then also for the next track of the queue. A miss is
   asked again after 14 days, or when the track's title, artist or album changed; untimed words after 30 days, for their
   times. A better text is never replaced by a worse answer. A track not recognized yet is not asked: its title is the
   name of the file.
2. **Which:** `/api/get` by title, first artist, album and length (up to an hour); without timed words from it, one
   `/api/search`. A result must have the same title and artist (folded) and a length within 3 s; ours among other artists
   is fine only when the length matches. Timed, then untimed, then "instrumental". A live, acoustic or remixed track takes
   only the words of the original, never its times; the same for a record of the same title and artist at another length
   (12-22), at most 15% apart and only when all such records agree on the words (an artist can have several "Intro"). When nothing is found, one more search: a version said in the title without it, for the words; otherwise the
   title with the second artist, or alone, because the first artist may be there under another name. In that search a
   shorter or longer form of the name ("Banda" for "Banda Uno") or another artist of the track is enough, always with a
   length within 3 s. Accepted risk: a namesake song of a similar name and equal length; "Rimuovi testo" takes it away.
3. **Where:** `track_lyrics` (migration 10): in the database, so in the backup; it goes away with the track. Each text
   notes the song it was found for (migration 12): after a correction to another song it is neither shown nor kept. "Rimuovi
   testo" is remembered (kind 4), so a wrong text does not come back by itself.
4. **Player:** the lyrics button makes the disc small, on top; it turns, a tap is play/pause, it takes no hand
   (`ScratchTouchView` suspended). Full screen: only the words, on the cover's colour, controls on a tap.
5. **Time:** the line follows the position as **heard**: the published platter state carried on with its rate, minus
   `outputLatency` (`HeardPosition`, pure). It is checked 30 times a second while the text shows and the music plays.
   The whole line lights up (12-22, the user on IPA #57): LRC times lines only, and the first version's fill, an estimate
   from the length of the words, did not follow the voice in fast songs.
6. **Mark:** a small quotation bubble on the tracks whose words are on the device (lists, album, queue), never on an
   instrumental. An observed set of IDs, like the likes: no list reloads.
7. **Measure:** a self-test step, "Karaoke": worst line error (limit 150 ms) and tap to the music there (limit 100 ms).

## Consequences
- The scratch and the lyrics never fight for a finger; `Il disco segue` and the latency markers are untouched.
- With Bluetooth the text is as right as the latency iOS reports; the offset per track corrects the rest.
- Not done: editing or timing a text by hand, landscape (the app is portrait only). `docs/BACKLOG.md`.
