# ADR 0062 — A player without a menu, fewer functions, covers of the automatic playlists

Status: Accepted (2026-12-30, slice 10.5; the user's remarks on IPA #68 and answers of the same day). Follows ADR 0059-0061. Supersedes the
speed of ADR 0050, "Non mi piace" of ADR 0039, the postcards of ADR 0049 and the covers of the automatic playlists of ADR 0048 #7. Device: not
checked yet; the points only the phone can judge are in `docs/archive/checklist-10.5.md`.

## Decision
1. **The player has no "…" menu.** What it held, and where it is now:

| Entry of the menu | Now |
|---|---|
| Coda, Timer di spegnimento | their own buttons, as before |
| Equalizzatore | Ascolti → Suono only; the player's sheet is deleted |
| Velocità | deleted as a function: the player runs at 1× (a constant) |
| Vai all'artista | a tap on the artist's name; several artists: a system choice "Vai all'artista" |
| Vai all'album, Vai al disco | a tap on the title (the album; for a guest of Scopri the record's page); plain text when there is none |
| Info del brano | deleted; the note about the delay of AirPlay and Bluetooth went with it |
| Riproduci dopo, Modifica dati, Elimina dalla libreria | the long press on a row of the lists, as before |
| Aggiungi a playlist | a glyph left of the title; the heart stays at the right; a guest has neither |
| Condividi il file, Cartolina del disco | deleted as functions |
| Mi piace | the heart; "Non mi piace" is deleted as a function |

2. **Deleted for good:** playback speed · "Non mi piace" (in the player, in the rows' menu, in shuffles and in the automatic playlists; a value
   stored by an older build or restored from a backup counts as no opinion; the schema and the database's enum are untouched, so nothing fails on
   them) · sharing a track's file · every postcard, the year record's too, with the Photos usage description that only "Salva immagine" needed ·
   the −10 s and +10 s buttons: the transport is previous, play, next; the disc and the groove of the track move inside a track. VoiceOver keeps
   ±10 s as the adjustable action of the disc and of the progress, its only way to seek without a drag.
3. **A swipe that starts on the title changes track:** it has priority over the two buttons under the finger.
4. **The heart** fills with `emphasis` and one hand-drawn ring in the accent leaves it and fades in 0.6 s; taking it away is a fade; Reduce Motion:
   a cross-fade, no ring; a change of track does not animate it.
5. **Brand label** (no track on the disc): the motto straight under the mark, in Sacramento. A joined script does not survive an arc.
6. **The player's page is the theme's ink**, as every other page. A black record keeps its edge by the rim light it already had.
7. **Quick actions of the mini-vinyl** stay 8 pt above the bar and 8 pt from the sides: none lies on a tab. The price is a circle of about 185 pt
   around the disc (it was about 129); the phone decides whether the thumb reaches it.
8. **Home:** the mark and "Sonance" stand top left on the row of the two buttons, without glass, the search field under them. **No title stays
   while a list scrolls**, anywhere: section titles are rows. The A-Z index of Home shows from the first letter on.
9. **One page margin: 16 pt.** The pages pushed by Suono, Archivio and Informazioni and the full Statistiche stand on warm cards. A secondary
   button has a filled, an outlined and a disabled look of its own. The row that plays shows three small bars that move with the music.
10. **Each automatic playlist has a cover of its own:** one emblem in the hand line, cream with one warm part, on a ground of its own hue. The
    colours are fixed: they do not follow the record that plays. The seven were approved by the user on a contact sheet. The user's own
    playlists keep theirs.

11. **Every icon the app draws is a house glyph** (the user, 12-31: "tutte le icone dovrebbero seguire questo stile disegnato a mano ...
    sempre risultando non infantile, ma professionale"). 59 glyphs, 36 of them new; in menus, swipe actions and bars they are template images
    made from the same outlines. This replaces ADR 0061 #3 where it left SF Symbols in menus and context menus. What stays the system's: the
    back button, the search field's lens and clear button, the tick of a chosen menu item, the handles of a list in edit mode, switches and
    sliders, pickers, alerts, the share sheet, the keyboard. The pill of the audio output is our glyph under the system's route picker,
    which is there with a clear tint. The transport's glyphs are 36 pt, play and pause 40, in 68 pt targets.

12. **Covers and artists stand in hand-drawn frames** (the user, 12-31: "cerchio e quadrato disegnati a mano"). A cover is cut by a hand-drawn
    square, one of three drawings chosen by its file, so an album keeps its shape everywhere; no line around it, only a closed, faint rim
    inside the edge of dark covers. An artist is in a hand-drawn circle with a sand line that never closes. The play button's circle and the
    six pills of the player are the same circle, one fixed drawing per control. The cut is made once into the cached thumbnail, off the main
    actor. A line around every cover, and a geometric image under a hand line, were drawn and rejected (noise in a list; two edges that
    disagree).
13. **The player's time line is one hand line that never moves:** what was heard is the same line, firmer; the knob's centre is the instant.
    **Selectors of a few choices are chips** (Libreria's sections, the equalizer's preamp) as the periods of Ascolti are; chips hold words,
    so they stay geometric.
14. **The rule:** drawn by hand what is a sign or frames an image; geometric what holds text (cards, fields, buttons, separators) and what the
    system draws (switches, sliders, the search field). The tab bar, the mini-vinyl's well and the buttons' outlines were drawn by hand on a
    sheet and left as they are. The bars of the listening chart are signs: a round, slightly uneven top and flanks from 22 pt of width,
    less below, a plain round top up to 9 pt (the month's bars); the highest point of a bar is its value, always.

## Not done, and why
- The cover that opens into its album page (the system's zoom transition): its drag to dismiss competes with the lists' scrolling, and an album
  opens from places that have no cover to start from. Backlog.
- The search field keeps the system's look: a tint from outside could leave a patch inside its capsule, and nothing here can show it.

## Consequences
- About 2,750 lines leave the app against 2,000 that arrive. Old speed and dislike values stay on the phone unread.
- No UI test deletes the track that is on the disc any more: the player has no such entry.
- The plan's later slices take ADR 0063 (delivery) and 0064 (trimming).
