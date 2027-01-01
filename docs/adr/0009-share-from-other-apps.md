# 0009 — Receiving audio from other apps without a Share Extension

Status: Accepted (Gate 0a, 2026-11-30). Mechanism confirmed in S0.1a (`reports/spike-0.md`).

## Context
The user wants to receive audio shared from other apps (for example WhatsApp -> Share -> Sonance). The user
confirmed that only music files matter. WhatsApp voice notes are Ogg/Opus, which SPEC 8 leaves out of v1.
Apple's documentation does not state that declaring document types alone makes an app appear in the share sheet.

## Decision
- Declare audio document types (`CFBundleDocumentTypes`) and handle incoming files with `onOpenURL`, feeding
  the normal import pipeline through `ImportSource`. No Share Extension in v1.
- Test it in S0.1a with a music file shared from WhatsApp.
- Voice notes and other unsupported formats go to the Inbox as "unsupported format", never into the library.

## Consequences
- If S0.1a shows that document types are not enough, a Share Extension becomes a capability check in S0.1b
  (extra App ID, App Group under free signing) and this ADR is revised.
- Ogg/Opus decoding is not investigated in S0.5.
