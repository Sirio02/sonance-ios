# ADR 0070 — A companion on the television (Fire TV), and what CarPlay cannot give

Status: Accepted (2027-01-01, plan of Phase 11). Opens one exception to "iPhone only" (ADR 0001, 0059). The screen of the television
was decided on drawings before any code (section "Screen"); the numbers of section "Limits" are set after the trial.

## Context
- 1.0.0 is closed (ADR 0069). Two wishes were left: Sonance in the car and Sonance on the television.
- **The car.** An app appears in CarPlay only with a CarPlay entitlement, which Apple adds to a developer account on request: "If an app
  doesn't have a supported CarPlay entitlement, the system doesn't show the app in CarPlay". The free, seven-day signature carries no
  entitlement at all (ADR 0054). An audio app in CarPlay is built from the system's templates; nothing in them draws a record that turns.
  What the car shows without any of this is the system's "Now Playing" with the title, the cover and the commands the app already publishes
  (ADR 0039). iOS 26 brings widgets and Live Activities to CarPlay without a CarPlay app, but both need the extension taken out by ADR 0054,
  and both are small and still.
- **The television.** Both sticks of the house run Fire OS (a 4K of the first generation, Android 7.1, API 25, and a 4K of the second,
  Android 11, API 30) and take an app built at home through `adb` over the network, with no account and no cost. They have no AirPlay
  receiver. A stick with Vega OS would take store apps only: not supported.
- In the app the finished sound leaves one node (`AudioGraph`: kernel, equalizer, "Analogico", limiter, gate), the record is a texture that
  is already drawn (`DiscArtwork`), and the words have their timeline (`LyricsTimeline`, `HeardPosition`).

## Decision
1. **CarPlay: no code.** The library and the record on the car's screen are out of reach at zero cost and stay out. The car keeps the
   system's "Now Playing"; a fault seen there is fixed as any other defect.
2. **A companion app for the Fire TV**, the one exception to "iPhone only". The iPhone stays the player, whole: library, queue, scratch,
   sound settings. The television is a loudspeaker with a screen.
3. **The iPhone plays, the television repeats.** The phone sends the finished sound over the local network; the television plays it as it
   comes. Scratch, equalizer, crossfade, "Analogico", trims and even volume are the phone's own and sound the same. The price is a delay
   between the finger and the loudspeaker, measured before anything else is built. The other way (the television decodes the file itself)
   would mean a second player and none of the above: rejected.
4. **The sound is taken off the render path**: a tap after the main mixer, on a thread that is not the audio thread, so the rules of
   `docs/design/render-path.md` and the codegen check are untouched. While the television plays, the phone is silent.
5. **In time by frame.** Every piece of state the television shows (position, angle and speed of the record, the line of the words) names
   the frame of the stream at which it is true; the television applies it when that frame sounds. Record and words follow what is heard,
   whatever the delay.
6. **The record is sent, not redrawn.** The phone sends the image of the record as it drew it and the record's colours; the television
   turns it. The house press, the label and the groove stay in one place.
7. **Finding each other on the home network**: the television announces a service, the phone finds it and connects. Two Info.plist keys
   (local network, the service's name), no entitlement. Nothing leaves the home network; there is no server and no account.
8. **One repository.** The television's app lives in `tv/`: Kotlin, Android views, no library, `minSdk` 25. The message types are pure and
   are tested twice, in Swift (`SonanceCore`, Linux) and in Kotlin, against the same vectors. The APK is built in CI by one more Linux job,
   debug-signed; nothing is installed on the PC, and a script installs it through `adb` (the stick's address is a parameter, never a file
   of the repository).
9. **Order of the work**: the screen on paper; then a trial that measures (delay, half an hour without a gap with the phone locked, the
   permission with a free signature, 60 frames a second on the older stick) and decides whether to go on; then the link in the product, the
   screen, the remote's keys (play, next, previous). A library on the television is not decided.

## Screen
Chosen on drawings in two rounds (2027-01-02), before any code; the measures are in `docs/DESIGN.md`, "Television".
1. The record on the left and the words on the right, in equal parts: the television is for listening in the background and for singing
   along alike. Title and artist, the time line, the next track, and the signs of the sound that are on. No whole cover.
2. **The words as on the phone**: many lines that move, the sung one lit. A few very large lines were drawn and not chosen.
3. **The ground takes the record's colour**, as the full-screen words of the phone do. A light record therefore gives a light screen with
   dark words: accepted.
4. **Without words, the groove of the track** beside the record, with title, artist and album above it. It is the time line there.
5. **Nunito** for the words: the phone's face is Apple's and cannot ship in an Android app. Fraunces and Sacramento as on the phone.
6. Pause, a new track, words without times, a lost link, the remote's keys and long titles each have their drawing. After five minutes of
   pause, and thirty seconds after the link is lost, the television goes back to the waiting screen with the brand record.
7. **On the phone** one new glyph, a screen with its foot, in the top bar of the player beside "Riduci", shown only while a television
   answers. The row of the six modes and the door of the sound stay as they are.
8. **While the television plays, the phone looks for the words of every track by itself**, not only with the lyrics open (this widens
   ADR 0046 #1 for that case; the rules of what is asked and kept do not change).

## Limits
To be set by the trial: the delay to the television's loudspeaker, gaps in thirty minutes (none), the record's frame rate, the error of the
lit line against the sound heard (150 ms on the phone, ADR 0046). On the phone nothing may get worse: starved frames, first play, memory.

## Consequences
- The repository is no longer iOS only; its README says so when `tv/` has an app in it.
- The hand on the record is heard late on the television: a scratch there is for the ear of the room, not for the hand.
- With the television on, the phone's own loudspeaker and its output latency no longer tell when a sound is heard: the words on the phone
  follow the television's delay too.
- Not done: AirPlay or any other standard receiver, a stick with Vega OS, sound on the phone and on the television together, more than one
  television at a time.
