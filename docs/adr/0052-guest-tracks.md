# ADR 0052 — Guest tracks: a record of Discover plays on the disc and leaves no trace

Status: Accepted (2026-12-25; the two points marked "user" decided by the user, the rest with the slice 8.2 plan). Details ADR 0051 #3.

## Context
A track of the Internet Archive must be here whole before the engine can play it (scratch and EQ need the file), and the site takes 5-25 s.
The player took "no file" for "gone" and skipped the track.

## Decision
1. **A guest is a `TrackRow` with a negative ID** (`GuestTrack.isGuest`), given per launch by `GuestIDs`. Queue, disc, mini-vinyl, lock screen
   and engine treat it as any track. The render path does not change.
2. **No trace**, one check and one test each: listens and skips, likes, playlists, lyrics, wear of the disc, even volume, stored queue,
   backup. The player's menu offers the speed and "Vai al disco" only.
3. **The stored queue:** a queue with a guest is never written. The user's own is saved just before a record takes its place, so
   the next launch finds it.
4. **Waiting:** the disc takes the guest and stays still, silent, with a ring that shows the download. Pause and play only change what
   happens when the file arrives. The hand is off the disc meanwhile, and the wait does not count as "play to sound". Only a file the site
   does not have (4xx, too big, not music) is skipped.
5. **With other music playing (user):** that goes on until the track is ready, then the disc changes. A second tap gives the request up;
   so do a pause and another choice. With nothing playing the record goes on the platter at once.
6. **Brought ahead (user):** the first track, while its page is open, on Wi-Fi only; on cellular, a hotspot or Low Data Mode it is
   downloaded at the tap. In the queue: the next track only, on any network.
7. **One download at a time** (`GuestDemand`): the awaited track first, then the next one of the queue, then the open page's. Three tries
   for a track somebody waits for, one for the page's. A 429 or 503 rests as long as the site says (60 s if it does not).
8. **Late** after 20 s without a byte, or refused: "Riprova" and "Pesca un altro disco".
9. **Temporary folder:** `Caches/DiscoverTracks`, hashed names, 300 MB, the least recently used leaves first, never a file the engine
   holds or is about to. Impostazioni → Spazio shows its size and empties it.

## Consequences
- After a relaunch a record starts from its page again; its files may still be here.
- Between two guests, with the screen locked and the next file not here, iOS may suspend the app: a background task asks for time. To be
  seen on the device (IPA #63).
- "Riproduci dopo" and "Aggiungi in coda" are not offered for guests.
