# 0004 — Liquid Glass: own components for persistent chrome

Status: Accepted (Gate 0a, 2026-11-30). The choice of own components is the user's decision (Q1).

## Context
Apps built with the Xcode 26 SDK or later adopt Liquid Glass on system controls. `UIDesignRequiresCompatibility`
is documented as temporary and is ignored when building for iOS 27 or later.

## Decision
- Persistent chrome is ours: tab bar, sheets, the disc, the mini-vinyl.
- Transient system surfaces stay system-drawn and will show glass: alerts, menus, share sheet, pickers, keyboard.
  The visual language must sit well next to them.
- `UIDesignRequiresCompatibility` is not set.
- Sheets are built once as `SonanceSheet` on a UIKit custom presentation (`UIPresentationController`): the look
  is fully ours while modality, VoiceOver focus containment and dismissal come from the system.
- The custom tab bar implements accessibility and Dynamic Type itself and is covered by UI tests.

## Consequences
- S0.3b tests our tab bar + root overlay + shared transition; there is no system tab bar to coexist with.
- The SDK version no longer decides the look of the main UI.
