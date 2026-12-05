# 0006 — Signing: Sideloadly first, one fixed Apple ID, SideStore time-boxed

Status: Accepted (Gate 0a, 2026-11-30). Updated by later evidence:
- S0.1b validated the widget extension (ADR 0014).
- The user chose not to evaluate SideStore (`reports/spike-0.md` S0.1a).
- Sideloadly's background re-signing is its own claim, not yet observed. 2026-12-05: the user enabled
  auto-refresh; the check is whether the expiry shown in Sideloadly moves past 2026-12-12 21:42 (re-signed
  with build 10) without a manual re-sign (`docs/SIDELOAD_WINDOWS.md` §4). Result pending.

## Context
Free signing: 7-day validity, 3 apps per device, 10 App IDs, extensions consume extra App IDs. Verified
2026-11-30: Sideloadly v0.71.0 states support for iOS 7-27+, needs the web versions of iTunes and iCloud (not
the Microsoft Store ones) and re-signs automatically in the background. SideStore releases up to 0.6.4 have
broken sign-in, the fix exists only in 0.7.0-alpha, and errors are reported from iOS 26.4. The user asked to
evaluate SideStore in S0.1.

## Decision
- Primary: Sideloadly. Backup: AltServer. SideStore is evaluated in S0.1b within 45 minutes and is never a
  dependency of the plan.
- One Apple ID for sideloading, chosen before the first install and never changed: a different Apple ID means
  a different team, the app installs as a different app and its data is lost. A dedicated Apple ID is recommended.
- Bundle ID is unique, fixed and immutable. No app extension until S0.1b validates the capabilities.
- The iPhone stays on iOS 26.2.1, automatic updates off, until S0.1 passes.
- Do not install the "Apple Devices" app: after it is installed iTunes no longer manages the iPhone.
- The user types all credentials into the tools. Nothing about the Apple ID or UDID enters the repo.

## Consequences
- The PC must be on about once a week for the renewal.
- Stop rule: if both Sideloadly and AltServer fail in S0.1a, the Gate is reopened (ADR 0001).
- Each other user signs with their own Apple ID; onboarding guide in Italian, written in Phase 9.
