# ADR 0053 — Adding a record of Discover to the library

Status: Accepted (2026-12-25, plan of slice 8.3 approved by the user). Details ADR 0051 #3.

## Context
A record of the Internet Archive is up to 40 files and 400 MB from a slow site: the download must survive a closed app and never hold back
the music. A Creative Commons licence asks that author, licence and link stay with the tracks.

## Decision
1. **A folder per attempt**, `Library/Discover/<hash of the item and a UUID>/` (an import left over from a record that was
   given up never meets the files of the next attempt), out of every backup: `record.json` first, then a file per track, then the
   cover. The folder is the state: after a relaunch only the tracks that are missing are asked for. No table for the work in progress.
2. **One download at a time, still** (ADR 0052 #7): `GuestDemand.keep` is the least urgent. Only the track the user waits for interrupts it.
   The file comes through the temporary folder and is copied, so a track already listened to is not downloaded again.
3. **Off Wi-Fi** the app says the size and asks: now, or when Wi-Fi is back. The yes is stored with the record; without it a Wi-Fi that
   drops stops the work between two states, and its return resumes it.
4. **Space:** twice what is missing, once what is here (the import copies it) and 200 MB must be free, checked again before the import.
5. **No background `URLSession`:** with the app closed the work stops and goes on at the next opening. With music playing it goes on anyway.
6. **The one import pipeline** takes the folder (`ImportSourceKind.discover`): duplicates, hash, validation and resume are the ones of any
   file. Title, artist, album, number and year come from the page, not from the tags; genre, gain and picture stay the file's. The record's
   cover is used when the file has none. The source removes its folder when the batch ends or is cancelled.
7. **Origin** (migration 16, `track_origin`): item, file, author, licence, date. In the database, so in the backup. A file the library had
   already keeps its data and only gains the origin.
8. **No lookup online** for these tracks (`enriched_at` is set at once) nor for their album: a namesake would bring a wrong cover or a list
   of tracks the record never had.
   The cover has one chance only, so the import waits for it once, and the record can be given up meanwhile; at the second
   try it goes in without it. An album of which less than half comes from Scopri is looked up as before.
9. **A track that is in the library plays from there**, with its listens and likes, the others of the record as guests; the guest that is
   on the disc is not cut short. A queue that plays while the record comes in does the same by itself: every entry but the
   current one becomes the library's track, the current one when it is left (user, 12-26).

## Consequences
- A batch whose folder is gone (a backup, a record given up after a failed import) is dropped in silence.
- Migration 16 does not go back: a backup before installing the IPA.
- A track the site no longer has is left out; the record goes in without it, and "Aggiungi i brani mancanti" tries it again later.
