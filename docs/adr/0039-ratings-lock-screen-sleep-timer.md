# ADR 0039 — Ratings, lock screen, sleep timer, five quick actions

Status: Accepted (2026-12-19, slice 5.3a; plan approved by the user on 12-19). Amends ADR 0036 #2 and 0038 #6.

## Context
- SPEC 7.3, 7.5, 7.6, 8 and 10 ask for «Mi piace» / «Non mi piace», a shuffle that plays disliked tracks less, cover
  and commands on the lock screen, a sleep timer with a fade, and like + sleep among the mini-vinyl's quick actions.
- SPEC 5.3 is split (user, 12-19): 5.3a is this ADR; EQ and crossfade (render path) are slice 5.3b.
- Before 5.3a the lock screen showed a placeholder image, and its time was wrong after a scratch: nothing sent Now
  Playing again.

## Decision
1. **Ratings are a column** (migration 6): `track.rating` in (-1, 0, 1), default 0, and `track.rated_at`, with a
   partial index on rated rows. Not part of `TrackRecord` / `TrackRow`: the app reads the rated IDs once
   (`LibraryStore.ratings()`) into `TrackRatings` (observable sets), so a like redraws hearts and never reloads a list.
   The change shows at once, writes go in order, a failed one puts the stored rating back. Like and dislike exclude each
   other; choosing the active one clears it. Backups carry them (database snapshot).
2. **Shuffle weight:** a disliked track weighs 0.25 in a weighted random order (key `u^(1/weight)`, descending), then
   the artist spread of ADR 0036. It tends to come late, it is never left out. Without disliked tracks in the queue
   the order is the plain Fisher–Yates of before. A shuffle starts on a disliked track only when there is no other.
   A rating changed while shuffled acts at the next shuffle.
3. **Lock-screen image:** the cover (600 px) or, without a readable one, the track's disc drawn by code in the chosen
   pressing; made off the main actor (`NowPlayingArtwork`), kept for the current track, late images dropped.
4. **Lock-screen time:** sent again when the hand leaves the disc and the platter is back at the motor's speed.
5. **Lock-screen buttons** are a setting, «Brani» (default) or «±10 secondi»: iOS has room for one pair, so the other
   pair of commands is disabled. `likeCommand` is registered and follows the current track.
6. **Sleep timer:** pure `SleepTimer` (SonanceCore) and `SleepTimerModel` (clock that runs during device sleep). 5-60
   minutes: a 10 s fade (squared ramp) on the main mixer's `outputVolume`, outside the kernel and the EQ, then
   `PlaybackEngine.pauseAtOnce()` (gate fade, no motor brake; no restart when a call ends later) and volume 1 again. A
   player command or a hand on the disc during the fade switches the timer off and restores the volume; before the
   fade the timer goes on. «Fine del brano»: the engine window holds only the current track (`setUpcoming` with none),
   so nothing of the next one is heard (a scratch back into the previous track keeps the track the timer was set for);
   the queue then waits, paused, on the next entry. Repeat one is overridden for that end only. The timer is not kept
   between launches.
7. **Five quick actions:** Precedente, Mi piace, Coda, Timer di spegnimento, Successivo. The arc takes the smallest
   circle that fits five 48 pt buttons 58 pt apart (79-158 pt; 110-126 in the corners), at most half a turn. «Non mi
   piace» is only in the track and player menus.

## Consequences
- The render path does not change; at volume 1 the output stays bit-exact (manual-rendering test).
- The «Preferiti» list waits for the automatic playlists (Phase 7).
- Device test 12-19 (iOS 26.2.1): the lock screen shows a star, taken to be `likeCommand` (the icon is the system's); a
  headphone double press still changes track with «±10 secondi», which the user wants. NOT CONFIRMED: that tapping the
  star rates the track, and the triple press.
