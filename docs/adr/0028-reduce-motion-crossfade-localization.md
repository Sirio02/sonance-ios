# 0028 — Reduce Motion cross-fade, string catalog, visual review loop

Status: **Accepted** (slice 3.4, 2026-12-06; implements DESIGN.md / ADR 0026 items left open in 3.3).

## Decision
1. **Reduce Motion transition:** no flight. The player chrome cross-fades over `MotionToken.reducedCrossFade`
   (0.2 s); the one shared disc dips out where it is (0.1 s), moves while invisible, and dips in at the other end
   (0.1 s). A landing rect reported during the open moves the disc without animation. Still one disc (ADR 0018),
   still transforms and opacity only. Direct response (drag, scratch) is never reduced.
2. **Localization:** Italian is the development language (`developmentLanguage: it`); English lives in
   `App/Resources/Localizable.xcstrings`. Product strings are translated (tab bar, Home, Settings top level,
   themes, mini-vinyl and disc VoiceOver, player buttons, disc label lines). Labs, Diagnostics and the signing
   section stay Italian: tools for the 2-3 users of a personal build. UI text passes `LocalizedStringKey`, never a
   `String` variable, to `Text`.
3. **Visual review loop (SPEC 16):** `StatesUITests` screenshots the main states with launch-argument defaults
   (theme, pressing, mini-vinyl position, Dynamic Type, language); the `qa-engineer` agent (SPEC 13, sonnet,
   read-only) inspects them before the user. Runs with the UI smoke on manual dispatch only (CI budget, ADR 0023).

## Consequences
- New product strings need a catalog entry in the same slice (review checklist #7).
- Transition measurements under Reduce Motion record the dip (first moving frame = the jump); the budget is
  judged without Reduce Motion.
