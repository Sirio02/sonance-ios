# 0002 — Public repo, pinned runner and Xcode, fail-fast type-check lane

Status: Accepted (Gate 0a, 2026-11-30)

## Context
Verified 2026-11-30: standard GitHub-hosted runners are free in public repos; larger runners are billed even
there. A private repo on the Free plan has $12/month, about 193 macOS minutes. `macos-26` (arm64, also
`macos-latest`) ships Xcode 26.0.1-26.6, default 26.6, with iOS simulators 26.2/26.4/26.5. Xcode 26.6 includes
Swift 6.3; Xcode 27.2 includes Swift 6.4. An `xcode-27` image exists with no declared GA/beta status.

## Decision
- GitHub public repo, standard runners only. Never a `-large`/`-xlarge` label.
- macOS jobs on `macos-26` with Xcode 26.6 selected explicitly (never `macos-latest`).
- Swift 6.3.x everywhere: Xcode, the Linux job for the pure packages, and the Windows toolchain (ADR 0005).
- CI stage 1 is a type-check-only lane (target 2-3 min) that fails before the full build; `tools/api-probe/`
  holds small files used to check an Apple API signature before relying on it.
- Third-party actions pinned by SHA; caches for SPM and DerivedData; low `retention-days`; cancel superseded runs.
- Codemagic (500 free min/month) is a fallback only if Actions is unavailable; billing never enabled.

## Consequences
- Estimated Phase 1 usage: 500-700 macOS minutes, at no cost. Reported in `reports/ci-budget.md`.
- Everything in the repo, logs and artifacts is public: no names, local paths, account identifiers or real file names in them.
- Moving to Xcode 27 needs a new ADR (it changes the Swift version and the SDK).
