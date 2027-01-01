# ADR 0058 — «Il solco è il brano»

Status: Accepted (2026-12-26 as a trial, slice 9.4; 2026-12-27 for good, slice 9.5). The user saw three proposals, chose A, «come un vinile vero», tried it
on the phone with #65 and keeps it, **on for everybody**.

## Context
I-01 (Idea Lab): every record looks like its track. Every disc has the same random grooves today. The risk written down was memory, whose margin was thin
until 9.0 (at rest 115-129 MB since #64, limit 200).

## Decision
1. **Look:** bands light where the track is loud and dark where it is quiet, in the colour of the pressing; less invented dust; a thin circle on
   «now» that closes in on the label. Rejected: B, one thick line (its 24 turns are not the turns of the disc), C, the played part lit (dark at the start).
2. **Shape:** RMS every 100 ms, in decibels, relative to the loud parts of the same track, over 12 to 36 dB. It is wound as a spiral at 33 1/3 rpm, between
   40 and 140 turns: more would be thinner than a pixel. The turns are therefore the real ones for tracks of 72 to 252 seconds only.
3. **Memory:** written into the texture's own pixels, so the texture stays one of 4 MB. A shape takes about 2 KB for a track of four minutes; two are kept.
4. **«Now» is a layer,** two circles with a border over the disc: the texture is still drawn once. They move ten times a second, by less than a point.
5. **When:** the shape of the next track is read ahead. A track never seen is drawn plain, then again with its groove after some seconds (the
   reading starts 1.5 s after the track, at low priority); its plain disc is still prepared ahead. The shape is kept in `Caches/Groove`, also for a silent
   track («nothing to draw»): iOS may empty them, the file is read again then. No migration for something that can always be made again.
6. **Guests of Discover too** (9.5): their shape stays in memory, for the last 24, because a guest leaves no trace (ADR 0052). **Not** on the lock screen, the
   postcards and the record of the year. The self-test reads no files.
7. **Switch:** Impostazioni -> Giradischi -> «Il solco è il brano», on unless switched off; it goes with the backup. Switching it off deletes the
   shapes, deleting a track deletes its own.

## Consequences
- The circle repeats what the time bar says: decorative, nothing is said only by it.
- Measured with #65: highest memory of the self-test 166 MB without and 167 MB with it, no frame lost to it. The time to read a file is not in that log: to read in #66.
- Rejected for now: reading the shape together with the loudness. Two passes over a file, but each can be off without the other.
