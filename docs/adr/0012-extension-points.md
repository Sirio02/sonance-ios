# 0012 — Extension points: seams kept open, each added with its first user

Status: **Accepted** (slice 2.4, 2026-12-06; draft at Gate 0a). Implements SPEC 18.2 with ADR 0014, 0016, 0018,
0021 and 0022. Extras stay unimplemented until the end of Phase 7. Idea Lab items need the user's OK and an ADR.

## Decision
1. **"Prepare" means decided, not coded.** Name, home and contract are fixed here. The code arrives with the
   phase's first real user, never as an empty protocol ahead of time (no speculative code, SPEC 20).
2. **Seams.** "In code" = exists today.

| Seam | Home | Contract | Enables | When |
|---|---|---|---|---|
| `PlatterConfig` (rpm, pitch, start/brake/release, slip) | SonanceCore | value type read by the kernel | pitch fader, backspin, 33/45/78, Era wow | in code |
| `AudioEffectSlot` | SonanceAudio | after the kernel, before the EQ; reads the platter mailbox; empty = true bypass (bit-exact test) | vinyl mode, night mode, Era, cut fader | Phase 5 |
| `DiscModel` + root overlay | App | one shared disc (ADR 0018) | mini-vinyl, disc ritual, patina | in code |
| `DiscSkin` | App | texture provider for `DiscModel` | waveform grooves, Era skins | Phase 3 |
| `PressingPalette` | SonanceCore (+ DB in Phase 4) | OKLCH palette per album | pressing, Aura, themes | in code |
| `EraProfile`, `Track.eraOverride` | SonanceCore | audio preset + theme tokens + skin + rpm | Era (not approved) | only if approved |
| `ImportSource` | SonanceData | yields file URLs into `Application Support/Library` (ADR 0022) | folder picker, open-in/share (ADR 0009), Documents inbox, Wi-Fi Transfer | Phase 4 |
| `RecognitionProvider` | SonanceServices | `candidates(for: RecognitionQuery) async -> ProviderOutcome` | MusicBrainz, iTunes witness; later AcoustID | Phase 4 |
| `ProviderOutcome` | SonanceCore | `.matches([Candidate])`, `.notFound`, `.busy(retryAfter:)`, `.failed`; busy is never not-found | load shedding (ADR 0021 #5) | Phase 4 |
| `ProviderQueue` | SonanceServices | one priority scheduler (SPEC 9.3: visible > background across hosts) with per-host spacing and `Retry-After`; cancellable, offline-safe | every web source | Phase 4 |
| `RecognitionScorer` | SonanceCore (Linux tests) | ADR 0021 score and thresholds as config | tuning on the real corpus | Phase 4 |
| `Track.recognition` | SonanceData | `tagged`, `autoAccepted(score, source)`, `toVerify`, `inbox(reason)`, `userConfirmed` + persistent aliases | Inbox "Da rivedere", "ricorda questa scelta" | Phase 4 |
| `FingerprintProvider` | SonanceServices | PCM in, fingerprint out; per-user key in Keychain | AcoustID + Chromaprint port | Phase 4 decision |
| `ArtworkProvider` | SonanceServices | embedded → Cover Art Archive (MBID) → Deezer (after its ToS check) → generated; never iTunes | covers, lock screen as vinyl | Phase 4-6 |
| `MetadataCache` | SonanceData | per provider, TTL + negative caching (SPEC 9.3) | offline, quota | Phase 4 |
| `OnlinePolicy` | SonanceCore | global off switch + one kill-switch per source (`docs/DATA_SOURCES.md`) | privacy, ToS changes | Phase 4 |
| `Album.sideBreaks`, `Track.envelope` | SonanceData | computed at import | Side A/B, grooves, loudness | Phase 4 |
| `SigningInfo` / capabilities | App (ADR 0014) | Live Activity yes, static widget, no shared container | widget, Live Activity | in code |

   **Realized as (Phase 4, 2026-12-09):** `ImportSource` is a protocol in `App/Sources/Import/` (kinds in
   SonanceCore `ImportSourceKind`); `RecognitionProvider` became the concrete `MusicBrainzProvider` and
   `ITunesProvider` driven by `RecognitionEngine` (SonanceServices); `ArtworkProvider` = embedded cover at import
   + `CoverArtProvider`; `MetadataCache` = `ResponseCache` protocol + app `StoreResponseCache` (table
   `metadata_cache`); `OnlinePolicy` = app `RecognitionSettings`; `FingerprintProvider` not built (no fingerprint,
   user decision 2026-12-05). ADR 0030, 0031 hold the details.
3. **Module names** (`SonanceData`, `SonanceServices`) follow SPEC 14. Each is created by the phase that first
   needs it, pure parts in SonanceCore so they test on Linux (ADR 0015).

## Consequences
- With every slot empty the audio path stays a true bypass (SPEC 4.1 #8). The Phase 5 slot adds a bit-exact test,
  and the C2 codegen check (ADR 0023) covers it.
- Every web source must be listed in `docs/DATA_SOURCES.md` before its first request.
