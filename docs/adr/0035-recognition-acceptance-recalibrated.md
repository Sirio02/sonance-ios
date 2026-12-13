# ADR 0035 — SPEC 19 #5 recalibrated: end-to-end recognition result on the real corpus

Status: Accepted (2026-12-13, Phase 4 gate, approved by the user). Recalibrates SPEC 19 #5 as SPEC 19 allows ("ricalibrale con un ADR").

## Context
- SPEC 19 #5 asks for ≥ 95% parser accuracy on a corpus of ≥ 500 names (real, or synthetic if declared) and
  precision ≥ 99% above the 0.85 threshold, always with the number of cases.
- The synthetic corpus (1036 invented names) passes. The user's real library is ~100 mostly untagged files (12-05:
  recognition is the main path), not 500. On the real corpus (91 names) the parser reaches 79% (66% before 4.5b):
  the misses are names without a separator, cut at 60 characters, or without an artist. More rules would add
  wrong splits on the names that work today.
- What the user needs is the track ending with the right title and artist, not the parser being right alone: the
  catalog search (ADR 0031) and "Da rivedere" recover most parser misses.
- Device trials (`reports/slice-4.5-prova.md`): trial 3 (90 files) 62% automatic, 1 wrong of 56 (the right
  recording credited under the artist's former stage name, a MusicBrainz alias); most of the 34 to review had the
  right top candidate (user). Trial 4 (IPA #42, 40 new files): all recognisable names recognised right (user).

## Decision
1. **#5a Parser, synthetic:** ≥ 95% on the synthetic corpus (≥ 500 names), as today; a regression gate in CI.
2. **#5b End-to-end, real:** ≥ 80% of the real corpus ends with the right title and artists either automatically or
   with one tap on the top candidate in "Da rivedere". Measured on the device with the corpus share (ADR 0031),
   case count always reported; the user's judgment decides the "right" column for review items.
3. **#5c Precision:** ≥ 99% above 0.85 kept. A match is correct when the recording is right and the credited
   artist is the same MusicBrainz artist (a former name or alias counts). Under 100 automatic cases the floor
   reads as "0 wrong recordings", with the count reported.
4. The real-corpus parser accuracy stays in the report as a diagnostic, not a gate.

## Consequences
- Phase 4 passes #5 with trial 3-4 numbers (≥ 80% end-to-end estimated, 0 wrong recordings in 56).
- The parser work stops at rules; names that stay unrecognisable are fixed by hand in "Da rivedere" (typed title
  and artist, ADR 0031).
- Exact end-to-end counts need the corpus share to record review confirmations: a Phase 6 item.
