# ADR 0068 — The sound in the player: four signs behind a door, no veil, icons in the record's colour

Status: Accepted (2027-01-01, slice 10.6f). Asked by the user after IPA #75, in three rounds on a sheet. Changes ADR 0067 #7; adds to ADR 0061 #6
and ADR 0062.

## Context
- With #75 on the phone the user found the veil of "Analogico" unwanted, and asked to see in the player whether equalizer, crossfade, even volume
  and "Analogico" are on, and to move them there, with the heart's kind of animation.
- Then: they are rarely moved, so they should not stay on show; the equalizer must not share its sign with "Suono".
- Then: the loudspeaker always in the record's colour, and the other icons of the player with it; the loudspeaker leaves its place to the four
  signs; they go back after some seconds or at a touch on an empty place; a simple animation both ways.

## Decision
1. **The veil is removed** (grain, warm edges, `FilmGrain`, `AnalogVeil`). "Analogico" is sound only.
2. **Four house glyphs:** equalizer = the three sliders (the sign "Suono" had); crossfade = two records that overlap; even volume = four bars and the
   line they reach; "Analogico" = a record and its arm. **"Suono" becomes a loudspeaker with two waves**, in Ascolti and in the player.
3. **A door at the right end of the player's top bar** ("Suono"). A tap and the door goes: the four signs come out of its place, one after the
   other, where "Brano 2 di 10" was. They go back in after 6 s without a touch, or at a touch anywhere else; that touch only closes them, it
   reaches neither the disc nor a button. Under VoiceOver they do not go back by themselves: each sign has the action "Chiudi".
4. **A tap on a sign switches it**, with the heart's motion and a soft impact. Equalizer: the stored curve on or off. "Analogico" and the equalizer
   still turn each other off, and both signs show it. Even volume: as the switch of Ascolti → Suono.
5. **Crossfade by a tap:** off, or back to the length used last (4 s the first time). The length is still chosen in Ascolti → Suono, whose slider
   is remembered too. The remembered length (`sound.crossfadeLast`) is not a setting and not in the backups.
6. The signs read the same stored values as the page, so the two always agree. They are inert while a measurement runs (the 60 s test, the
   self-test). The door answers as the title band does: not with a hand on the disc nor right after it lifted. The signs take the touch 0.3 s
   after the door's tap, so a second tap on the door does not switch the sign that stands in its place.
7. **Every icon of the player is in the accent of the record on the disc** (the AA-lifted accent of ADR 0061 #6), no longer white. Play and a mode
   that is on are a circle filled with that accent, their sign in ink; the output pill is filled while the music goes to an AirPlay device.
   Titles, times, the time line and the full-screen words stay white.

## Consequences
- The door does not say whether one of the four is on: the user chose one colour for it. The signs say it once out.
- Not done: a long press that opens Ascolti → Suono; the buttons over the full-screen words keep their white.
