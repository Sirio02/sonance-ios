# 0014 — Capabilities available with free Sideloadly signing

Status: Accepted (Phase 1, S0.1b, 2026-12-01)

## Context
ADR 0012 left the `SigningCapabilities` seam to be filled by S0.1b. S0.1b measured one IPA (app + WidgetKit
extension with a widget and a Live Activity) signed by Sideloadly v0.71.0 with the dedicated free Apple ID, on an
iPhone 15 with iOS 26.2.1, through the in-app Diagnostics report (`reports/spike-0.md`, S0.1b).

## Measured matrix
| Capability | Result | Evidence |
|---|---|---|
| Background audio, Now Playing, remote commands, lock screen | yes | background heartbeats; user checklist |
| Live Activity (lock screen + Dynamic Island) | yes | started and visible |
| Widget extension (install + render) | yes | rendered on the Home Screen |
| App Groups | no | profile has 0 application groups; container nil in app and widget |
| Shared keychain access group | no | profile lists 1 keychain group with a wildcard, but writes to `<TEAM>.<bundle>.shared` fail with `-34018` (missing entitlement) in app and widget: the signed binary only gets its default group |
| Signing expiry readable in app | yes | `embedded.mobileprovision`, exactly 7 days |
| `BGProcessingTask` | not verified | registered, request pending, Background App Refresh on, Low Power Mode off, 0 runs so far |
| MetricKit | not verified | subscribed, 0 payloads so far |

## Decision
`SigningCapabilities` for v1:
- `liveActivity = true`: the Live Activity is the "now playing" surface outside the app (lock screen, Dynamic
  Island). Its state comes from the app through ActivityKit, so no shared container is needed.
- `widget = static`: brand and shortcut only, no data from the app.
- `sharedContainer = false`: no App Group and no shared keychain group. App and extensions share nothing.
  Forcing a keychain group would need the team ID in the committed entitlements (forbidden by ADR 0013) or a
  different signing tool (excluded by ADR 0006).
- `backgroundProcessing = unverified`: no feature depends on `BGProcessingTask`. Maintenance work (e.g. analysis
  at import) runs in the foreground or during playback.
- `metricKit = unverified`: the in-app Diagnostics stays the source of metrics (SPEC 16).
SideStore was not evaluated (user decision, 2026-12-01): it needs the dedicated Apple ID typed into an app on the
iPhone (against ADR 0013), any App Group it granted would make it a dependency (against ADR 0006), it needs three
installations and it rewrites the bundle ID. This replaces the SideStore clause of ADR 0006.

## Consequences
- No "now playing" widget and no data sharing with any extension in v1; ideas that need it stay out of scope.
- Diagnostics keeps reporting `BGProcessingTask` and MetricKit; if either works, update its row. Reopen the
  rest only if Apple or Sideloadly change how entitlements are granted to free profiles.
