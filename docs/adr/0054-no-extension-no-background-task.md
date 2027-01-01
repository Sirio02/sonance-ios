# ADR 0054 — No extension, no background task, no entitlements

Status: Accepted (2026-12-26, plan of Phase 9 approved by the user). Amends ADR 0013 and 0014; closes the backlog item "After C4 closes".

## Context
The probes of S0.1b were still in the app: a widget extension with a Live Activity, an App Group and a shared keychain group that free signing
does not grant, and a `BGProcessingTask` that does nothing (`MaintenanceTask`, kept for condition C4 of Gate 0b, closed on 12-11). The full log
of IPA #63 showed what they cost:
- iOS launched the whole app for the empty task, several times a day (166 runs in all).
- In those launches the App initializer reads `applicationState == .active`, so the exit marker took them for sessions of the user: the four
  "unclean exits" more of 12-25 (24 → 28) were these, not crashes.
- Every play wrote to a keychain group that refuses it, one line of log each: 370 of 3,084 lines.

## Decision
1. **The widget goes** (the user's decision), with the test Live Activity it draws, `Shared/`, the App Group and the shared keychain. The product
   widget ADR 0014 left open (static: brand and shortcut) is not built. The lock screen stays the "now playing" surface.
2. **No background task.** `UIBackgroundModes` is `audio` only. At launch the app cancels what an older build may have left pending.
3. **No entitlements file.** The IPA is signed ad hoc without any; Sideloadly adds what the free profile gives.
4. **A launch counts as "in the background" until the scene is active**, whatever `applicationState` says. The price: a crash before the first
   frame is not counted.

## Consequences
- One App ID instead of two for each installation (the free limit is 10 in 7 days).
- The report has no lines about App Group, shared keychain, extension, Live Activity and `BGProcessingTask`.
- The count of unclean exits keeps its old value (28): what matters is that it stops growing.
- To check on the device: the update over #63 keeps library and settings (same bundle ID and team), the widget disappears from the Home Screen.
