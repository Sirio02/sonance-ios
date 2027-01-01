# ADR 0063 — A file by link: the mailbox with the user's personal bot

Status: Accepted (2026-12-31, slice 10.6; decided by the user on 2026-12-30 with the plan of Phase 10, the feasibility proved the same day by a
probe the user ran twice). Follows ADR 0059. Device: not checked yet; no call of this ADR has ever reached the real service from the app. What
only the phone can judge is in `docs/archive/checklist-10.6.md`.

## Context
The user owns a personal Telegram bot, running on the home computer, that delivers audio files: until now a file went from the chat to the app
through "Apri con". The user asked for the same thing from inside the app: hand the bot a link, get the file into the library. There is no
server and no cost allowed, the app has no extension and no background task (ADR 0054), and the repo is public.

## Decision
1. **"Aggiungi da link"** is an entry of Home's "Importa" menu. It opens a sheet: the link page (once), then the address field and the open
   requests with their state in plain words.
2. **No server: the Bot API alone, both sides with the same token.** Two lists of commands of the bot, under the scope of the user's own chat,
   are two boxes: language `aa` holds the requests and is written by the app only; `ab` holds the results and is written by the bot only. One
   writer a box, the whole list every time, so nothing is ever merged. The menu the user sees in the chat is a third list, never touched.
   Documented calls only: `getMe`, `getChat`, `getMyCommands`, `setMyCommands`, `deleteMyCommands`, `getFile`.
3. **The contract, version 1.** A request is `r` + 6-12 characters of `0-9a-z` with the description `1 <address>` (250 characters at most, http
   or https, no spaces). A result has the request's command and a description: `q` (seen) · `w 1|2|3` (working) · `d <bytes> <file id> <name>`
   · `e <code>`. Any state may be skipped; an unknown letter or code is a failure. A box holds at most 8 entries and stays under 4,000
   characters (measured room: about 5,000). The app removes a request to acknowledge the file or to give it up; the bot then drops its result.
4. **The app keeps no copy of the queue.** It reads its own box at launch, after linking and after a write that failed; it reads the results
   every 2 s only while a request is open and the app is in front. No result of any kind within 15 s: "il computer di casa sembra spento"; the
   request stays and is served when the computer is on. Nothing happens in the background.
5. **The secret.** The token and the chat's number are typed by the user, proved with `getMe` and `getChat` (a private chat only) and kept in
   the Keychain, this device only. They are in no backup, no Diagnostics report, no log; the client's errors carry no text and no address (the
   Bot API puts the token in the path of its addresses); its session keeps no cache and no cookies. The token is never shown again.
6. **The file** (20 MB at most, what `getFile` gives) is fetched into `Library/Mailbox/<request>/` and handed to the importer as an opened file:
   no new kind in the database, no migration. A track with a title and an artist in its tags enters as it is; the rest goes through recognition
   or to the Inbox, as any import. The same bytes twice are one track (the importer's SHA-256 rule); a file already judged leaves a marker, so a
   relaunch never imports it again.
7. **Words.** In this repo the feature is "a personal Telegram bot that delivers audio files", nothing more: no site, no tool, no name of the
   bot or of its project.

## Consequences
- It works only while the home computer is on and the bot runs; the app says so and waits.
- One iPhone a bot: two players on the same boxes would overwrite each other.
- A request that the bot is already sending when it is removed still leaves its file in the chat.
- A track deleted from the library between the import and the acknowledgement comes back once.

## Not done, and why
- Lists of tracks, the choice of the format, files over 20 MB: the chat serves them as before.
- A share extension ("Condividi → Sonance" from another app): ADR 0054.
- A heartbeat that tells the computer is on: an idle bot must write nothing.
- The pinned message of the chat as a third box: it works (probe), kept as a spare.

## Not confirmed
Every shape of the Bot API in the client is written from memory (`docs/API_NOTES.md`) and proved only against fakes · how often a list may be
written before the service asks to slow down (reads: 40 of 40 at one a second, measured) · whether the room of a list counts characters or
bytes (the app counts bytes) · whether the system's own network log hides the address of a request.
