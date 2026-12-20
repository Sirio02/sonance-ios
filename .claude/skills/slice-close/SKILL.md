---
name: slice-close
description: Close a slice - review, CI with UI smoke, screenshot QA, IPA, docs, fast-forward main (SPEC 16, ADR 0020, 0023).
---
# Slice close

Run in order on the slice branch `wip/slice-X.Y`. Push only from step 4 on. Never bump the build number.

1. **Code complete.** All slice commits local; `git status` clean; tests for new pure logic in a pure package.
2. **Review.** `/code-review` (high) on `main..HEAD`, fix what holds, then walk `checklist.md` (this folder) on the
   whole slice diff; report each finding as file:line, "n/a" only when the diff cannot touch the point. After later
   fixes, walk the checklist again on those commits only (full `/code-review` again only if logic changed).
3. **Privacy.** `powershell -NoProfile -ExecutionPolicy Bypass -File tools/ci/Test-PersonalData.ps1`: 0 findings.
4. **CI.** `git push origin wip/slice-X.Y`, then `gh workflow run ci.yml --ref wip/slice-X.Y` (the UI smoke runs only
   on dispatch). Wait with `gh run watch <id> --exit-status` in the background, never poll.
   - Cancelled jobs (runner capacity): `gh run rerun <id> --failed`.
   - Unit, package and UI failures: "Failure details" step in `gh run view <id> --log`. "Timed out while launching
     application via Xcode" = the Simulator, not the app: rerun. Read the run's `conclusion`, not a wait command's exit code.
   - UI smoke failures: `gh run download <id> -p 'ui-smoke-screenshots-*' -D <scratchpad>/ui<id>` (one subfolder per shard, heavy and rest); each `manifest.json`
     maps names to files; the failing test has a "Complete Issue Description" txt and, if the app did not launch,
     a `launch-failed` screenshot. A one-off launch hang with an `.ips` showing `AURemoteIO::Initialize` /
     `_ReportRPCTimeout` is the Simulator audio server: rerun before debugging.
5. **QA.** Map the slice's screenshots with `manifest.json`, hand them to `qa-engineer` with the list of known
   deferred items (STATE "Done", Phase 5 backlog). Check its main findings yourself on the PNGs before acting;
   fix what belongs to the slice, defer the rest to the backlog with a one-line reason. Re-run step 4 after fixes.
6. **IPA.** `gh workflow run build-ipa.yml --ref wip/slice-X.Y`; the run number is the IPA number. Built, not
   installed unless STATE says installs are allowed.
7. **Docs.** `docs/ARCHITECTURE.md` (modules table + the slice's section), `docs/API_NOTES.md` for every new Apple
   API, the slice ADR if a decision changed, `docs/STATE.md` (Done entry with IPA number, next step, device checks
   added to the post-install batch; <= 80 lines). Commit, privacy check, push.
8. **Main.** `git fetch`; if `origin/main` is an ancestor of HEAD: `git push origin HEAD:main` and
   `git branch -f main HEAD` (standing OK, STATE "Decided by the user"). Never force-push `main`.
9. **Tell the user** in Italian: what the slice delivered, what was deferred, the IPA number, the next step.
