# STATE

Updated: 2026-11-30 · Phase: **1 — Spikes** (Gate 0a approved 2026-11-30; plan in `reports/phase-0b.md`)

## Done
- Phase 0A (opus) and 0B (fable). Plan approved. Plan persisted: spec copy, ADR 0001-0012, this file, `CLAUDE.md`.
- No tool installed yet. No remote, no push yet.

## First step on resume (new session on `opus`)
1. Ask the user to paste `/usage` and confirm the pre-flight (SPEC 13.1).
2. Installation Request for GitHub CLI `gh`; the user runs `gh auth login`.
3. Set the commit identity to the user's GitHub noreply address, then
   `git commit --amend --reset-author` on the initial commit (it was made with a placeholder identity),
   create the PUBLIC repo, first push.
4. Minimal skeleton: `.claude/settings.json` (SPEC 14; check every rule with `/permissions`, in particular
   whether `Agent(model:fable)` is honoured), skill `handoff`, agents `scout` and `ci-release-engineer`.
5. Spike S0.4 (API smoke test from PowerShell), then S0.1a.

## Spike order and exit criteria
S0.4 -> S0.1a -> S0.1b -> S0.2 -> S0.3a -> S0.3b -> S0.5. Criteria: table in `reports/phase-0b.md` section 1.
Stop rule: if both Sideloadly and AltServer fail in S0.1a, reopen the Gate (option C or stop).

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 target iOS 26.0 ·
0004 own components, no compatibility key · 0005 Swift for Windows as local toolchain ·
0006 Sideloadly, fixed Apple ID, SideStore time-boxed · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension, voice notes out of v1 ·
0010 no advisor, Fable table · 0011 backup moved to Phase 4 · 0012 extension points (draft)

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC (the user did not say).
- Parser corpus is synthetic only until the user exports real file names (SPEC 19 #5 must say so).
- Slip mode ships in the core but is off by default.
- Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz paths are "not verified".

## Open questions for the user
- Which Apple ID for sideloading (dedicated recommended)? Must be fixed before the first install (ADR 0006).
- GitHub account name.
- Export of real file names (optional, local only).
- UI name of the Era (candidates in the plan, section 5). Decide in Phase 3 or later.
- Idea Lab: the 5 ideas in the plan are proposals; none is approved yet.

## Standing reminders for the user
- Do not update the iPhone to iOS 27, and keep automatic updates off, until S0.1 passes.
- Do not install the "Apple Devices" app (it takes device management away from iTunes).
- Usage credits stay disabled; advisor stays off.

## Unverified facts to close in spikes (NON CONFERMATO)
- S0.1a: Developer Mode switch appears without a Mac · document types alone put Sonance in the share sheet.
- S0.1b: free-signing capabilities (App Groups, BGProcessingTask, MetricKit, extensions).
- At install time: `swift test` works on Windows with Swift 6.3.x.
- Codemagic behaviour when free minutes run out (only relevant if it is ever used).

## Risks being watched
Apple-side changes breaking free signing · library loss on Team ID change · real-time safety of the Swift kernel ·
personal data in a public repo · the user's device-test time is the bottleneck.

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect (main session) · Phase 0B plan + persistence · 1% weekly before the session;
  value after the session: to be pasted by the user at the next session start.

## Fable budget (ADR 0010)
Phase 1: 2 invocations left (PlatterModel + DSP kernel design; Gate 0b). Amber at 70%, red at 90% of the Fable bar.
