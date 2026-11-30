---
name: handoff
description: Save state before /clear, a model switch or the end of a session (SPEC 14).
---
# Handoff

Run every step, in order. If one cannot be completed, do NOT tell the user that `/clear` is safe.

1. **No running work.** No subagent or background command still running; no build, test or CI debug half done
   without a note.
2. **Commit.** All work committed (or WIP on a dedicated branch, with a note in `STATE.md`). `git status` clean.
3. **Decisions and measurements on file.** One ADR (`docs/adr/NNNN-title.md`, <= 40 lines, English) for each
   decision taken; a report in `reports/` (Italian, <= 1 page) for each result measured.
4. **Update `docs/STATE.md`** (English, <= 80 lines): date and phase, current task, done / not done, files touched,
   live decisions, ASSUNTO, open questions, risks, Fable log (date · agent · purpose · bar) and the `/usage` values
   the user pasted, and a **"First step on resume"** list concrete enough to start without re-reading the chat.
5. **Privacy check before any push.** `git grep` for Windows user paths, email addresses, Apple ID, UDID and real
   file names: zero hits. Push only at the end of a slice.
6. **Commit the state update**, then tell the user in 3 lines, in Italian:
   > Puoi fare `/clear` ora. Stato salvato in `docs/STATE.md` (commit `<hash>`).
   > Dopo il `/clear`, `STATE.md` si ricarica da solo: scrivi solo «Prosegui da <passo>».
   > Prossimo passo: <one line>.
