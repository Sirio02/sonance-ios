# ADR 0057 — The import trial: a large import measured on the phone

Status: Accepted (2026-12-26, slice 9.2; plan approved by the user the same day).

## Context
SPEC 19 #6 asks for 1,000 files with under 1% of the frames dropped, no duplicate on a second import, a resume after the app is closed and a folder
of 10,000 files within about 200 MB. The user's library has 130 tracks, nobody has 10,000 files at hand, and the Simulator's frames and memory
say nothing. The import pipeline was only tested with a few dozen files.

## Decision
1. **A page in Avanzate** ("Prova di importazione", Italian only like the rest of the Diagnostics) runs the whole trial by itself, with 1,000 or
   10,000 fake files. The phone gives the verdict, as for the self-test; the thresholds are the same (`SelfTestRules`).
2. **The real importer, a library of its own.** `Importer.standalone` works in `Application Support/ImportTrial/`: its database, music and
   covers. The user's library is only read, for the list that scrolls. The folder is out of the backup and is deleted at the end, on
   "Interrompi" and on an error. No recognition and no network: the trial's tracks never reach the coordinators.
3. **The files** (`ImportTrialPlan`, pure, in `SonanceFixtures`): one second of a tone as an M4A, the format of the user's files. Half carry tags and a cover,
   half only a name; two in a hundred are copies and one is no good. So the counts to find are known exactly. The app now links `SonanceFixtures`.
4. **While it imports a list scrolls by itself,** the user's own: a still screen would drop no frame and prove nothing. At the end the imported tracks
   are listed and scrolled as in Libreria > Brani.
5. **Closed half way, it goes on:** the step reached and the measures so far (every 500 files) are in `trial.json`; the import itself resumes through
   its own queue. The verdict on the resume needs both imports right. The memory peak is among the measures, so an
   app iOS closed for its memory does not pass unnoticed.

## Consequences
- What it does not measure: the reading of large files (streamed 1 MiB at a time), a folder on a PC share,
  the refresh of the user's lists after an import (they reload once, at the end of a batch). The covers of the imported tracks are not drawn.
- A trial cut half way and never opened again keeps its files (up to about 1.4 GB) until the page is opened: it offers to go on or to delete.
- The memory peak of the launch counts only when the trial raised it, as in the self-test (ADR 0041).

## First run on the phone (2026-12-27, #65)
1,000 files: all passed, resume too. 10,000: counts and frames right, **567 MB**: the first import stays at 114 MB, the second grows by 65 KB a file.
Cause: `ImportIO.partialKey` left what it read in the thread's autorelease pool, which a long run of quick files never lets empty. With real files it
would be up to 2 MB each. Fixed in 9.5 (`autoreleasepool` around every read, also in the tag reader). The test, run first on the old code (CI run 52094407436): 60 files of 2 MB kept 120 MB, the full hash none. A first run of 10,000 had stopped on a
full iPhone: the room asked for is now 1.4 GB, and a storage error says its step and code.
