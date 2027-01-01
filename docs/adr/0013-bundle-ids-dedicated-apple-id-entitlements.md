# 0013 — Bundle IDs, dedicated Apple ID, entitlements embedded at packaging

Status: Accepted (Phase 1, 2026-12-01)

## Context
ADR 0006 asked for a fixed bundle ID and one fixed Apple ID chosen before the first install. S0.1a installed the
app for the first time; S0.1b needed entitlements (App Groups) even though CI builds with signing off, so Xcode
does not embed them.

## Decision
- App bundle ID: `io.github.sirio02.sonance` (derived from the public GitHub handle; no personal data). Immutable.
- Extension bundle IDs are children of it (`io.github.sirio02.sonance.widget`); each one costs one free App ID.
- App Group identifier, if ever available: `group.io.github.sirio02.sonance`.
- Sideloading uses a dedicated free Apple ID (user decision, 2026-12-01). It is never signed in on the iPhone
  itself and never written anywhere in the repo.
- `build-ipa.yml` signs ad hoc (`codesign -s -`, inner bundles first) with the committed `.entitlements` files,
  so that sideloading tools can read the entitlements and request them from Apple. CI never signs for real.

## Consequences
- Changing the bundle ID or the Apple ID means a new app on the device and loss of its data.
- Entitlements live in `App/Sonance.entitlements` and `Widget/SonanceWidget.entitlements`, not in the Xcode
  project; the packaging step prints the embedded group so a regression is visible in the CI log.
- S0.1b: Sideloadly (free) did not put the App Group into the profile. What capabilities are usable is decided
  in the S0.1b capability ADR, not here.
