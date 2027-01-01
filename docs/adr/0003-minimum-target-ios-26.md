# 0003 — Minimum deployment target: iOS 26.0

Status: Accepted (Gate 0a, 2026-11-30). Supersedes the Phase 0A assumption (iOS 18).

## Context
The only test device is an iPhone 15 on iOS 26.2.1. The user confirmed that the other 1-2 users are all on
iOS 26 or later. Without a Mac, any code path for an older iOS would be compiled but never run on a real device.

## Options
- iOS 18: wider device support (iPhone XS/XR), but untested branches and two system looks to design for.
- iOS 26: one behaviour to design and test.

## Decision
Deployment target iOS 26.0. No `#available` branches for older systems.

## Consequences
- The `Synchronization` module (`Atomic`, `Mutex`, iOS 18+) is available: no C atomics target is needed.
- iPhone XS/XR and anyone staying on iOS 18 are excluded.
- If a future user needs iOS 18, lowering the target requires a new ADR and that user becomes the tester.
