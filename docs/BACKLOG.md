# Backlog (what 1.0.0 leaves open)

Pruned at the closing (slice 10.7): what shipped or no longer applies is gone (git history has it). Source in brackets.
Nothing here is promised: read it before planning anything after 1.0.0.

## Known limits of 1.0.0 (accepted, ADR 0069)
- **Battery while paused in front:** the mini-vinyl's display link runs at 60 Hz and the decoder's 20 ms timer runs on a paused engine,
  from the launch on (ADR 0042). Left as it is by the user's choice (01-01). Suspend both when nothing moves, if the battery says so.
- **A failed engine restart after an output change:** the music stays off until a pause and a play. [10.7 review]
- **A restart of the system's audio services** (`mediaServicesWereReset`): the app must be opened again. [10.7 review]
- **A file that no longer opens stops the queue** at that track: no skip to the next one. [10.7 review]
- **The track list is read again at every change** of the library: invisible with a small library (38 tracks on the phone); during the
  first load only the first page (200 rows) shows until every page is in. The limits for 10,000 tracks are proven by synthetic tests only.
- **Interruptions:** a second "began" before any "ended" (nested) replaces what the first one remembered, so the music stays paused;
  one that arrives while the output is looked at again keeps it (10.7 review). What the route says at those instants
  for a headset that changes profile, and whether the 2 s of `BackgroundGrace` hold with the phone locked, are not proven on a device.
- **Memory peak** (184 MB of 200 in #77, on an app already warm; 157 after a fresh launch; 178 in #76): three PCM windows (60 MB,
  ADR 0055) plus what a burst of track changes draws. Disc renders no longer overlap since 10.7, but a texture is about 4 MB: the peak
  did not move. Read "render N" and the peak after ten quick skips.
- A track change during a render ahead for another track waits for it (58-380 ms in the log of #76). [10.7]
- **Seen once on #77, cause not found:** one close of the player took 529 ms in a self-test (the others 300-328; 1 in 253 closes of the
  logs kept, and not again in two more self-tests). No frame was lost (0 of 412, longest 20.3 ms) and the first moving frame came on
  time: the completion of `withAnimation` in `ShellModel.closePlayer` came about 217 ms late. Unproven guess: another animation in the
  same transaction (the lyrics' lines, the time line). If it comes back, start there.
- **Touch to audio sits on its limit** (accepted, 01-01): 32.1 ms (#67), 31.9 (#76), 32.1, 31.9 and 31.9 (#77) against 32; 15.6 ms of
  it are the hardware's output. The self-test keeps its limit, so it says "non superato" by 0.1 ms now and then.
- With the player collapsed, a frame of 100-180 ms now and then ("riposo, frame lungo" in the log, often in the frame where a new disc
  fades in; 79 lines in the log of 12-31..01-01, 49 in that of #63). Never looked into.
- Recognition: a track deferred 8 times by a busy provider goes to review without candidates; since 10.7 a server fault (500, 502, 504)
  counts as busy too. Passing the candidates along with the deferral would keep them. [10.7]
- A checkpoint that fails keeps the import's originals, but a record of Scopri or an "Apri con" copy is removed all the same at the end
  of its batch, and `deleteTracks` deletes its files all the same: the loss needs a failed checkpoint AND the battery dying within seconds.
- Import: after a kill between a checkpoint and the deletion of the originals, the next launch counts up to 32 files as duplicates
  (and deletes them). A file received by link is checked for size when it is already in memory: the write is prevented, not the peak.
- After a library that did not open and a "Riprova" that worked, the saved queue may not come back if the player had given up waiting
  (10 s): it is there at the next launch. [10.7]
- "Unplugged": an Unplugged album whose title does not say so, and whose tracks are only partly marked, can still lose a slot in its
  tracklist. [10.7]
- After a restore, orphan audio files can only be deleted (Ascolti → Archivio → Spazio), not taken back: their names are hashes. [7.5]
- "Modifica dati" (ADR 0047) edits one track: no whole album or artist at once, no year or track number. [6.6]
- Lyrics: no editor (writing or timing a text by tapping along), no landscape karaoke. [6.4, ADR 0046]
- Engine window (ADR 0036): a crossing within ~20 ms of a window change; repeat-one drops a scratch back into the previous track.
- Review of 8.3, left as it is: **N1** a folder whose `record.json` is being written at launch
  (milliseconds); **N2** a download given up when the file was already whole is not marked ready; **N3** with the source off a record
  says "In coda"; **N5** `PlayerModel.fileURL(of:)` asks the shared shelf (only tests have another).

## Kept in the code on purpose
- Touch prediction and the "immediate" tap mode (inside the scratch's code), slip, pitch and `setRPM` in the kernel and the feeder (the
  render path): unused by the app, not worth a change to the code that makes the sound (ADR 0069).
- Dead columns and old preference keys (speed, the dislikes): unread, on the phone and in the database. No migration for them.
- `NameParserEvaluation` and `RecognitionPrecision` stay in `SonanceCore`: the tests of two packages run them (SPEC 19 #5), no page does.
- `Documents/Logs` and `Documents/Diagnostics` stay where File shows them: it is how a log reaches the PC.

## Pages, left to the eye (judge on the phone before touching)
- The search field keeps the system's look in Libreria and Scopri: a tint from outside could leave a patch inside its capsule. [10.5]
- The cover that opens into its album page (zoom transition): its drag to dismiss competes with the scrolling of the list. [10.5]
- A faint smudge of the first cover above Home's bar while scrolling; scrolled content cut by a hard line under the bar; the brand label
  slightly egg-shaped with the disc upright; specks where the strokes of "Più ascoltati" overlap at the large size; the guest's fetch
  ring and the lyrics' round buttons are geometric beside the hand circles; the shuffle glyph clogs at its arrowheads at 22 pt. [10.5 QA]
- Home: the air between "Brani" and the first letter went down by about 15 pt, not all of it (the list's own row height). [10.7]
- The album and playlist detail headers still join their facts with "·" (the four places of Ascolti and the lists use `DotPair`). [10.7]
- The full-screen lyrics buttons in the record's colour on a light cover: contrast estimated, not measured. [10.7]
- `Haptics.openPlayer()` fires before the first frame with an unprepared generator: preparing it at touch-down looks safe, not tried. [10.7]
- The disabled lyrics pill of a guest almost disappears; the quick action's heart does not animate; disabled rows of Spazio are dimmed.
- "Da rivedere": "Usa questa" repeated per candidate (tap the row instead?); "Da verificare · 72%" repeats the first candidate's
  percent; "Cerca online" has no hint that it gates the other candidates. [4.3 QA]
- Empty Libreria has no "go to Home" button. The album page shows its title twice (bar and heading). [4.4 QA]
- Player: "−0:00" with nothing loaded could read "--:--". The running timer shows no time left outside its sheet; the sleep sheet has a
  wide gap under its title; the queue sheet's "Modifica" and "Fine" look alike. [5.0, 5.3a QA]
- Equalizer: the preamp note describes the automatic mode also when Manuale is chosen; negative dB with a hyphen, not a minus. [5.3b QA]
- Large text: the title is cut while selecting; the search field lies over the text of an empty state (it scrolls); "Ricorda-melo"
  breaks at the largest size; a quick-action button can touch the screen edge. [9.1, 9.5, 5.3a QA]
- A library that does not open: the disabled "Riproduci in shuffle" is still the first thing on Home, and "Riprova" is nearer to the
  sentence than to anything else. "Da rivedere" and the proposals of "Cerca di nuovo": the hairline between proposals starts at the words of
  "Usa questa"; wider spaces around the dot of "72% · stessa durata". The report page is plain text on ink, not on a card. [10.7 QA]
- No shot shows: Statistics (the year's record gone from "Anno"), the labels of the fields of "Da rivedere", the lyrics pane's "Riprova",
  the day labels of the chart at the accessibility size, the full-screen lyrics buttons on a light cover, the self-test page. [10.7 QA]
- No shot shows the Internet Archive entry of "Fonti e licenze" nor the origin of a track at the largest text size. [8.3 QA]

## CI and tests, seen
- macOS runners can be scarce (jobs "not acquired", up to 25 min each, 12-31): `gh run rerun <id> --failed`. "Exceeded 50m" is another thing.
- The Simulator's audio service sometimes does not answer and the app is aborted by AudioToolbox (`_ReportRPCTimeout` in
  `AURemoteIO::Initialize` or `Cleanup`; runs 50536093669, 51071469078, 51189119423, 51760832319, 51825324185): not our code, rerun.
  A crash report with the same frames on the iPhone would be another matter.
- Simulator flakes: a lost tap on Home's shuffle, launch and screenshot timeouts; `testLikeAndSleepTimer` "the player did not reduce"
  (the accessibility frame of "Riduci" was the whole top bar; the bar is a container of its own since 6.2); a tap in the guided
  self-test that did nothing once (run 51020570750; the test taps again and leaves `selftest-tocco-perso`).
- `PlaybackEngineStarvationTests.testASeekWhileTheFirstStartWaitsStillPlays` failed once with 2,927 starved frames (macOS job, run
  51756184631): a slow runner is likely, not proven. If it comes back, look into it.
- `testManualPlaylist`, `testDiscoverKeepStates` and `testDiscoverKeep` failed once each on a slow Simulator (runs 53008467603, 53086363161,
  52956056433); their waits are longer since 10.7. If `testDiscoverKeep` comes back ("Ascolta" queued nothing), look for a real defect.
- A list in a tab out of sight keeps a row it has just lost in the accessibility tree (the removal's animation does not end there):
  a deleted track on Home, the error row in Libreria after "Riprova" (run 53139448982). Nothing of it is on screen when the tab is shown
  (shots 235 and 377 of run 53147192055), and VoiceOver does not read a hidden tab. The UI tests ask what can be touched (`isOnScreen`).
- A tap on the mini-vinyl right after "Riproduci" did not open the player once (`testPlayerSoundSigns`, run 53139448982; it passed in the
  runs before and after). `openPlayer` taps once more and leaves `nota-mini-vinile`: if that note shows up often, look at `ShellModel.openPlayer`.
- The accessibility audit lists low contrast on text hidden under another layer ("coperto"): read only the lines without it.
- A system banner of the Simulator can cover the top of a screenshot.
- NOT CONFIRMED: that the repository secret `PRIVATE_TERMS` of the personal-data gate is set (the gate also runs without it).

## Later, if the product goes on
- To discuss after the closing, nothing decided: CarPlay, the Fire TV Stick.
- Audius as a second source of Scopri, for the session only (its terms). [ADR 0051]
- Playlists with combinable rules ("smart"). [ADR 0048]
