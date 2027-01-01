# 0001 — Stack: native Swift/SwiftUI (prior A)

Status: Accepted as prior at Gate 0a (2026-11-30). Confirmed at Gate 0b (ADR 0020, 2026-12-05).

## Context
Xcode and the iOS SDK exist only on macOS; development happens on Windows at zero cost. The heart of the app
is audio-engine heavy (scratch, EQ, crossfade, gapless, background) and gesture-to-audio latency is critical.

## Options
- A — Swift/SwiftUI native: best audio and latency; slow CI-only iteration.
- B — React Native/Expo: fast JS loop, but still needs a native Swift audio module, the same CI and the
  same free signing. It keeps A's risks.
- C — PWA: no signing, instant iteration; weak on a 5,000-track local library, background audio and scratch.

## Decision
A. C remains the only real exit if free signing turns out not to work (S0.1a stop rule).

## Consequences
- Every iOS API error costs a CI cycle: mitigated by ADR 0005, ADR 0008 and the type-check lane (ADR 0002).
- Gate 0b realistic outcomes: A confirmed, A with reduced scope, or reopening the choice after a signing failure.
