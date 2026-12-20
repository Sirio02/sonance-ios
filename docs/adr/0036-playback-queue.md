# ADR 0036 — Playback queue and the engine window

Status: Accepted (2026-12-14, slice 5.0; plan approved by the user). Replaces the slice 4.4 play bridge (ADR 0032 #6).
**Amended by ADR 0040 (slice 5.3b):** with the crossfade on, an automatic change reaches the app in the middle of the fade
(the new track is already F/2 seconds in), and «Precedente» counts its 3 s from that moment.
**Amended by ADR 0042 (slice 5.4b):** the engine is built right after the launch; a load opens the current file first, the
next two a moment later.

## Context
- SPEC 8 asks for a pure, testable `PlaybackQueue`: fair shuffle without repeats (artist anti-clump option,
  disliked tracks weigh less), repeat, "riproduci dopo" / "aggiungi in coda", queue and position kept between
  launches. SPEC 7.3 lists the player's queue controls (previous with the 3 s rule, shuffle, repeat off/all/one,
  reorder by drag).
- `PlaybackEngine.load` opens every file with `AVAudioFile` on the main actor, so it cannot take a 10,000-track
  queue; the 4.4 bridge handed it 12 files and stopped there. The engine already plays gaplessly across the tracks
  of its list, but it reported no track change and could only replace its list with a (de-clicked) jump.
- Tracks are identified by their library ID; their file is `Audio/<content hash>.<ext>` (ADR 0030).

## Decision
1. **Pure model** `PlaybackQueue` in SonanceCore (`Sources/Playback/`), tested on Linux: entries (`entryID`,
   `trackID`, `artistKey`) in play order, the current index, `RepeatMode` (off / all / one), and the order before
   the shuffle. The buttons wrap with repeat all or one; a track's natural end stays on the entry with repeat one.
   "Riproduci dopo" goes right after the current entry (also in the unshuffled order); shuffle off returns to that
   order on the same entry, with entries added meanwhile in their places.
2. **Shuffle:** Fisher–Yates on every entry but the current one (which comes first), then an artist spread: at each
   place the first remaining entry whose artist differs from the one before, except that the artist with more
   entries left than all the others together is placed at once. A clump-free order is always found when one exists;
   tracks without an artist never clash. Disliked tracks weigh 0.25 since slice 5.3a
   (ADR 0039 #2).
3. **Engine window:** the engine gets the current entry and the next two (`PlayerModel.windowSize` = 3); repeat
   all wraps the window, repeat one (or repeat all of one entry) loops the single track in the engine. When the
   platter crosses into the next track by itself the engine calls `onTrackChange` on the main actor; the player
   moves the queue and extends the window with `PlaybackEngine.setUpcoming(after:urls:loopCurrent:)`, which keeps
   the current track (timeline, position, PCM, reader) and replaces only what follows: no jump, the next crossing
   stays gapless. `onQueueEnd` means "the engine has nothing more the player knows of": past the end of its last
   track with no repeat, or in a track that `setUpcoming` replaced before the decoder took the change (a lost
   race). The window can end before the queue does (missing files, an unreadable library, a failed extension):
   the player then goes on from its current queue entry with a load, keeping play or pause; at the queue's real
   end it returns to the first entry, paused. Events judged while a user target (load, skip, seek) is pending are
   re-checked once it settles. The window is left alone when the engine's following tracks already are the
   queue's next playable entries (also one more of them, after a scratch back into the previous track).
   Amended 2026-12-14 (slice 5.0b, device report of IPA #43: 11,547 starved frames): every load, skip and seek
   waits for decoded PCM at its target before the platter jumps (the old track keeps playing meanwhile), and a
   start waits for the loaded window; `setUpcoming` keeps a following track with the same file. Starved frames
   are logged with the engine event before them (`platter-dsp.md` §12). A user move inside the window is `skip(to:)`; outside it, a new `load` (de-clicked jump). The
   player tracks the engine track it put the platter in, rather than reading the engine state, which lags until the
   render thread runs. The render path does not change.
4. **Rows and files:** the queue holds IDs; rows (title, artist, file) come from the tapped list, else from
   `LibraryStore.tracks(ids:)`. "Riproduci in shuffle" queues the whole library from `LibraryStore.shuffleEntries()`
   (ID + artist key, random order). An entry whose file is gone is skipped (at most once around the queue) and
   logged by count only. A row the store could not read (not open yet, a read error) is unknown, not gone: the
   queue does not move over it.
5. **Persistence:** `QueueSnapshot` (versioned JSON, IDs only, no titles) in `Library/queue.json`, written within a
   second of a change and at every background entry. At launch the queue comes back paused at its position; the
   engine is created only at the first play. Entries whose track is gone are dropped when the store opens. A staged
   restore discards the file (the restored database may reuse IDs); the queue is not in a backup.
6. **Player:** `PlayerModel` (App/Sources/Player) replaces the spikes `SpikePlayer` and `LibraryPlayback`; the probes
   still useful for Diagnostics (Live Activity, soak, EQ switch, widget/keychain writes, heartbeat) live in
   `Spike/PlaybackProbes.swift`. The demo library (`library.demo`) plays the synthetic tone for every track, so UI
   tests have a working queue.

## Consequences
- Tapping a track queues the whole visible list (10,000 IDs are cheap); shuffle spreads artists across the library.
- Previous within 3 s of the start goes back an entry; later it restarts the track.
- Known limits: scratching back across a crossing reaches only what the engine keeps of the previous track; the
  window extension races a very short track (under ~1 s): the engine refuses a stale extension and the next
  crossing extends again. Lock-screen artwork, "mi piace" and ±10 s commands: ADR 0039.
