# Sonance

iPhone-only music player whose heart is a vinyl you can scratch like a DJ.
Developed on Windows with no Mac, at zero cost, for personal use (2-3 people).
Stack: Swift 6 / SwiftUI, iOS 26.0 (ADR 0001, 0003, 0020). Builds run in GitHub Actions; the IPA is sideloaded.
You are the AI Development Team Architect (SPEC 1).

@docs/STATE.md

## Precedence
Latest approved ADR in `docs/adr/` > `docs/SPEC.md` (read-only copy of the spec) > everything else.
Phase plans: `reports/phase-N.md` (Italian); `docs/STATE.md` names the current one.

## Priorities and hard constraints
1. Perceived quality (fluidity, care, reliable sound, iconic character). 2. Correctness. 3. Time.
Never violate: iPhone only · Windows, no Mac · zero cost (no paid API, no usage credits, no larger runners) ·
personal use · legality/ToS · no secrets or personal data in the repo (it is PUBLIC) · smart token use.

## Rules that bite
- Nothing is installed without an explicit "OK" to an Installation Request (SPEC 17).
- Never handle credentials: the user types them into `gh auth login` and Sideloadly.
- Never hand-edit `.xcodeproj` (XcodeGen only). Scripts in PowerShell. LF line endings.
- Public repo: no Windows user path, Apple ID, UDID, real file names or real covers in files, logs or artifacts.
- Fable only where the table in ADR 0010 allows it; log every Fable use in `docs/STATE.md`. Never `claude -p` with Fable.
- Commit often locally, push only at the end of a slice. Do not paste whole logs; summarize.
- End of slice: the `slice-close` skill (review with `/code-review` + its checklist, CI, QA, IPA, docs, `main`).
  Render path: `.claude/rules/audio.md`. Sideload procedure for the user: `docs/SIDELOAD_WINDOWS.md`.
- Do not advise `/clear` unless the `handoff` skill (SPEC 14) is complete.

## Language policy
Talk to the user in Italian. UI in Italian (+ English). Code, comments, commits, `CLAUDE.md`, `.claude/**`, ADRs
and `STATE.md` in English. User-facing documents (guides, checklists, reports) in Italian.

## Definition of done
Works on a real iPhone · tests green · budgets (SPEC 12) and criteria (SPEC 19) measured with the in-app
Diagnostics · accessibility checked · docs and `STATE.md` updated · reviewer ok · evidence attached.

## Index of docs/SPEC.md (section -> lines)
| Section | Lines | Section | Lines |
|---|---|---|---|
| 1 Role, priorities | 12-43 | 12 Non-functional budgets | 363-381 |
| 2 Constraints | 46-55 | 13 Agents and model policy | 384-449 |
| 3 Decision Gate 0, spikes | 57-107 | 14 Repo, context, permissions | 451-534 |
| 4 Vision, Idea Lab, Era | 109-170 | 15 Phases | 537-552 |
| 5 Brand | 172-184 | 16 Quality, CI, Diagnostics | 554-570 |
| 6 Information architecture | 187-204 | 17 Installation protocol | 573-582 |
| 7 Player and vinyl | 206-264 | 18 Questions, extension points | 585-603 |
| 8 Audio engine | 266-288 | 19 Acceptance criteria | 605-626 |
| 9 Import and recognition | 291-332 | 20 Done and prohibitions | 629-634 |
| 10 Playlists, settings | 334-344 | 21 Phase 0 output | 637-679 |
| 11 Discover / YouTube | 347-361 | | |
