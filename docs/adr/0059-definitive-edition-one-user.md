# ADR 0059 — The definitive edition: one user, one look, few choices

Status: Accepted (2026-12-30, plan of Phase 10 approved by the user: `reports/phase-10-piano.md`). Amends the scope of SPEC 2.4 ("personal use or very few
people"), SPEC 10 (settings), ADR 0026 (four themes), ADR 0028 (English), and the definition of done.

## Context
All the phases of the SPEC are closed and IPA #66 is stable. The user asked for a "definitive" Sonance: the app is used by **one person**, the owner, on one
iPhone. What was left in the way: 13 groups of settings, the test and diagnostic material in sight, a correct but generic mark and splash, no motion on the
small gestures, no icons of its own. A rewrite from scratch was considered and **rejected**: audio, data, import and recognition
are proven by 66 IPAs and by the Linux tests; what needs work is the presentation layer.

## Decision
1. **One user.** No welcome pages, no guide for other users, no choice that only another person would need. `docs/archive/GUIDA_SONANCE.md` is archived at the end
   of the phase.
2. **Few choices.** A setting stays only if the owner changes it in normal use: crossfade, equalizer, backup, storage. Every other setting becomes a fixed
   value (ADR 0060). The fourth tab opens on the statistics; sound, archive and information are reached from there (slice 10.4).
3. **One look.** A single dark, warm theme; Italian only, with the motto in English. The cover of the record that plays may give the accent (decided at
   the identity gate).
4. **No workshop in sight.** Diagnostics, self-test and report stay in the code behind a hidden door (ADR 0060 #3): without a Mac the in-app log is the only
   way to understand a fault on the phone. Labs, trials and probes are deleted.
5. **A stronger identity,** chosen by the user on a concept board before any of it is built (gate A): mark, splash, icons, motion, tab bar. The guiding
   idea proposed is "one groove": a record has one continuous line.
6. **Accessibility** keeps what costs nothing and still serves the owner: labels and actions on custom controls, Reduce Motion, contrast AA, targets of 44 pt,
   Dynamic Type up to the first accessibility sizes. The audits at the largest text sizes and the classic mini bar go.
7. **The engine is not rewritten.** `SonanceDSP` and the render path of `SonanceAudio` change only where a removed feature lived.

## Consequences
- The definition of done reads "labels and text up to XL checked" instead of "accessibility checked".
- UI tests and CI lose the states of what no longer exists; screenshots keep their names where the screen is the same.
- Version 1.0.0 at the end of the phase.
- The concept board is a private page of the user, not a file of this repository; what is chosen there is written in `docs/DESIGN.md` (slice 10.2).
