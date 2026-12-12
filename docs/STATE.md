# STATE
Updated: 2026-12-12 (s19, handoff) · Phase: **4 — Library** · 4.0-4.5 code on `main` · 4.5b on its branch ·
**Next: check CI of `wip/slice-4.5b`, finish slice-close (QA, IPA, main), then the device re-measure.**

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Slices 4.0-4.3** (12-08; IPA #28, #29, #32, #33; details in ARCHITECTURE): ADR 0029 SQLite (10,000 tracks:
  search < 1 ms, page 1 ms); ADR 0030 import (folder/SMB, files, Share, Documents inbox, Inbox, screenshots 50-54);
  ADR 0031 recognition (`NameParser`/`RecognitionScorer` on 1036 invented names, floors 95%; `SonanceServices`;
  "Da rivedere", "Metadati online", screenshots 55-57). Each slice: `/code-review` fixed, QA ok.
- **Slice 4.4** (12-09, IPA #34): ADR 0032 library browsing (Home, Libreria, album/artist pages, search, A–Z,
  covers, play bridge `LibraryPlayback` until Phase 5, screenshots 58-63); review + QA fixed, rest in BACKLOG.
- **Review 12-09** (on `main`): `slice-close` skill, docs aligned with code, dead code removed, splits, new tests.
- **Slice 4.5 code** (12-12, IPA #36): ADR 0033 backup/restore (folder with DB snapshot + manifest + covers +
  optional audio, restore staged then applied at launch, `RestoreGate`, relink), real-corpus measurement on the
  device (SPEC 19 #5, counts only), screenshots 64-65. `/code-review` 7 findings fixed; CI green.
- **Device trial 12-12 (IPA #36, 91 real files):** corpus 31/91 parser failures, 2 wrong auto-accepts; search
  keyboard and recognition progress complaints. **Slice 4.5b** (branch `wip/slice-4.5b`): keyboard dismiss on
  scroll + mini-vinyl hidden under the keyboard, recognition status card on Home, six parser rules from the real
  patterns (ADR 0031 amendment), wrong-accept details in the private share. `/code-review` 5 findings fixed.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. C4 closed 12-11 (expired period never observed). Keep auto-refresh on; PC on, iPhone on the cable before expiry.
3. **Slice 4.5b (in progress, branch `wip/slice-4.5b`, pushed, HEAD a95e413 + this handoff):** code + review fixes
   done; CI dispatch run 48910937890 (on 2a551ab) was still running at handoff: Linux, macOS, Release green; App
   unit tests and UI smoke pending. On resume: `gh run view 48910937890` (rerun `ci.yml` on the branch if needed),
   fix failures, then `slice-close` from step 5: QA of screenshots 62 (search, no disc over the field), 66/67
   (recognition card running/paused), IPA, docs, fast-forward `main`. Doc steps already done: ADR 0031 amendment,
   ARCHITECTURE, STATE "Done" line; BACKLOG untouched.
4. **Device, after the 4.5b IPA:** the user re-runs Avanzate → Corpus reale → «Misura» (expected ≈ 19 failures
   instead of 31; `reports/slice-4.5-prova.md`), pastes the Diagnostics report (lines «Riconoscimento» with busy
   and s/brano, «Corpus reale») and the share text with the 2 wrong auto-accepts (now with applied vs expected).
   Decide then: scorer fix vs measurement false negative. Then the rest of `docs/checklist-4.5.md` (backup with
   audio to the PC share, delete + reinstall + restore, relink, remaining 4.2-4.4 checks).
5. Then: Phase 4 report (`reports/phase-4.md`, Italian): the parser 95% floor is not reachable on these names by
   rules (separator-less, truncated, artist missing); propose the end-to-end recognition result as the measure;
   gate decision. Gate without Fable (ADR 0010): `/code-review` + checklist, or `principal-engineer` with opus.
6. Installed: IPA **#36** (12-12, slice 4.5, 91 real files imported). Built, not installed: none newer.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4).
- 12-06: Phase 3 gate passed; I-11..I-13 discarded; Phase 4 plan approved; C4 in parallel with 4.0-4.4, no installs
  until then. Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-11: C4 closes on the Diagnostics report after the auto-refresh re-sign; deliberate expiry skipped. C4 closed 12-11.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user: GitHub "Keep my email private" on? Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · usage
  credits off, advisor off · PC on, Sideloadly in the tray, iPhone on the
  cable now and then. After the 4.2 install, Documents is visible in Files: do not delete `Diagnostics/` (C4 sentinel).

## NON CONFERMATO and risks
Recognition: a user-confirmed MusicBrainz match gets no cover yet (only automatic accepts fetch one); tracks deferred
one by one are not re-kicked when their `rec_next_at` passes in the same foreground (next kick/foreground does) ·
NON CONFERMATO: real hit rate · Import: files of a cancelled Documents batch are remembered until their size
changes (same file re-copied stays skipped; no retry UI yet) · cancelled "Apri con" copies stay in
`Documents/Inbox/` · signing: the expired-profile period itself never observed (C4 by re-sign) · MetricKit hang
payloads · Deezer ToS (Phase 6) · free-signing changes · library loss on Team
ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2
  failed tries; amber 70%, red 90%. Session starts (opus; session %/Fable %): s14 40/20 · s15 14/$4 · s16 6/9.
- 12-10 s17 · main agent on Fable 5.2 (the user's model choice) · planning only, no code changed · bar not noted.
- 12-11 s19 (opus, no Fable): start session 5% · week 56% · Fable 17%; end 12-12 not noted.
