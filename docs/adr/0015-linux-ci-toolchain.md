# 0015 — Toolchain for the pure packages: Linux in CI (supersedes 0005)

Status: Accepted (Phase 1, S0.2, 2026-12-02). Chosen by the user.

## Context
ADR 0005 chose Swift for Windows as the local toolchain. Swift 6.3.3 (`winget` `Swift.Toolchain`) and the
VS 2022 Build Tools were installed on 2026-12-02. After a reboot `swift --version` still exits with
`0xC0E90002`. The Windows Code Integrity log shows the cause: **Smart App Control** is on, and it blocks
`swift.exe` from loading the toolchain's unsigned DLLs (`mimalloc.dll`, `TSCBasic.dll`). Smart App Control has no
per-app exceptions, and turning it off cannot be undone without resetting Windows.

## Options
- Turn Smart App Control off: the local toolchain works, but it lowers the PC's security for good. Rejected by the user.
- Linux job in GitHub Actions: free for a public repo, nothing to install, already planned (STATE step 4).
  The loop is slower (one push per iteration, a few minutes each).
- WSL2 + Swift for Linux: a fast local loop, but hardware virtualization is off in firmware (ADR 0005), so it
  needs a manual BIOS change plus its own Installation Request.
- GitHub Codespaces: nothing installed locally, within the free personal quota; needs a devcontainer and an eye
  on the quota.

## Decision
`swift build --build-tests && swift test` in `src/` (SonanceKit) runs on Linux in CI (job `swift-test-linux`,
image `swift:6.3.3-noble` pinned by digest), and that job is the reference check for the pure packages.
Swift 6.3 stays the language version (ADR 0002). Work branches named `wip/**` also run CI, so the compile/fix
loop never pushes unfinished work to `main`. If the CI loop proves too slow, the next step is WSL2 (BIOS change and
Installation Request) or Codespaces, recorded in a new ADR.

## Consequences
- There is no local Swift compiler. Every compile goes through CI, so batch the fixes per push and summarize
  failing logs (never paste whole logs).
- The installed Windows toolchain is unused. Uninstalling it is the user's decision.
- The pure packages are checked on Linux (Swift 6.3.3) and type-checked for iOS on macOS (`typecheck` job).
  Code must still not depend on platform-specific Foundation behaviour.
