# ADR 0065 — Search on YouTube: find a video, open it there or copy its link

Status: Accepted (2026-12-31, slice 10.6c, by the user on a sheet with the screens). Changes point 1 of ADR 0051 ("no YouTube, not even a link").
Device: not checked yet; no call of this ADR has reached Google from the app.

## Context
The user wants to look for a track on YouTube without leaving Sonance and take its link. Google's pages, read on 2026-12-31 (`docs/API_NOTES.md`):
`search.list` has its own allowance of 100 calls a day, apart from the 10,000 units of the rest, starting again at midnight Pacific time; results may
not be changed; YouTube has to be named with its logo, as a link; its terms and Google's privacy policy have to be linked and accepted.

## Decision
1. **Where:** the last row of the library's search ("Cerca «…» su YouTube"), in Home and in Libreria, which share that search. No tab, nothing in Scopri.
   Nothing is sent while typing: the tap on the row, "Cerca" on the keyboard, "Riprova" and a recent search are the only requests.
2. **What a result does:** the row opens the video in YouTube, the sign at its end copies the ordinary address. **Nothing of YouTube plays in Sonance
   and nothing is fetched from it but titles and pictures.** The page has no way to "Aggiungi da link" and must not get one: YouTube's terms and
   the project's own rule on legality.
3. **The count** is kept by the app and shown in the row and on the page. A search is counted before it leaves and given back only when there was no
   network (a connection that broke off counts). Google's own "quota exceeded" sets it to zero. At zero the row is off and says when the searches come back. The day is computed in
   the Pacific time zone, so the hour is right in the weeks when the clocks of America and Europe differ.
4. **The same words, the same day, are free:** the last five searches keep their results until the day ends, then only their words.
5. **The key** is the user's own, typed once, proved with a call that is not a search, kept in the Keychain (`KeychainItem`, this device only) and sent in
   a header, so that no address holds it. It is in no backup, preference, log or report. The page that asks for it is also where the terms are accepted.
6. **The pictures** are shown whole, square-cornered, with nothing over them: the length stands beside the channel, not on the picture as on the sheet,
   and there is no hand-cut frame. The logo is Google's file for dark grounds.

## Consequences
- No music filter: `videoCategoryId` would lose what its author filed elsewhere.
- Lengths need a second call (`videos.list`, 1 of 10,000 units); without its answer the results show no length.
- The key cannot be tied to the app's identifier: the sideload changes it. It should be restricted to the YouTube Data API v3 (`docs/CHIAVE_YOUTUBE.md`).
- Whether Google asks for a card when the key is made is not said on the pages read; a developer advocate of Google writes that it does not. If it
  does, the function stays off (zero cost).
- The wear of the record (I-05) is twice as bright in this slice, same marks and same thresholds: the user had never noticed it.
