# 0005 — Local toolchain: Swift for Windows

Status: Superseded by 0015 (2026-12-02: Smart App Control blocks the unsigned toolchain). Was accepted at Gate 0a, 2026-11-30.

## Context
A local compiler for the pure packages is the only local type-check available. On the development PC hardware
virtualization is disabled in firmware (checked 2026-11-30), so WSL2 would need a manual BIOS change.
Visual Studio is not installed.

## Options
- Swift for Windows (`winget` id `Swift.Toolchain` + Visual Studio 2022 with the Windows 11 SDK and MSVC x64
  components): native, commands run directly from PowerShell, no BIOS step. Heavy install.
- WSL2 + Ubuntu: same platform as the Linux CI job; needs the BIOS change; every command goes through `wsl`.
- GitHub Codespaces (120 free core-hours/month): no install, remote. Kept as a fallback.

## Decision
Swift 6.3.x for Windows, matching the Swift shipped with the pinned Xcode (ADR 0002). Installed only after an
approved Installation Request, at the start of S0.2.

## Consequences
- The pure packages compile on three platforms (Windows locally, Linux and macOS in CI); CI stays the judge.
- Not yet confirmed that `swift test` works on Windows with this version: check right after installing.
  If it fails within a one-hour time box, fall back to Codespaces or WSL2 with a new ADR.
- Code in the pure packages must not depend on platform-specific Foundation behaviour.
