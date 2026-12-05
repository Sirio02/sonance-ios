# 0019 — Tag reading: AVFoundation first, own parsers as fallback

Status: Accepted (S0.5, 2026-12-05). Settles SPEC 9.2 step (1) ("FLAC/Vorbis via AVFoundation historically
unreliable → verify in S0.5"). Evidence: `reports/spike-0.md` S0.5 (iPhone 15, iOS 26.2.1, IPA 0.1.0 (9)).

## Context
12 code-generated fixtures (MP3 ID3v2.3/2.4, FLAC Vorbis + PICTURE, WAV LIST/INFO ASCII and UTF-8, WAV `id3 `,
M4A AAC/ALAC with `ilst` + freeform ReplayGain/iTunNORM, one untagged control per format) were read on the device
by AVFoundation (async `load`, all `availableMetadataFormats`), AudioToolbox (`kAudioFilePropertyInfoDictionary`)
and our pure parsers. Results on iOS 26.2.1:
- AVFoundation: 12/12 fields correct for MP3, FLAC (`org.xiph.vorbis-comment`), WAV-ID3, M4A AAC and ALAC;
  **nothing** for WAV LIST/INFO (`public.unknown`, 0 items). macOS 26 read part of INFO: the Mac is not a proxy.
- AudioToolbox: basic fields only; no album artist, disc, ReplayGain, Sound Check; artwork only for FLAC/M4A.
- Own parsers: correct everywhere, including WAV INFO. 0 false positives for every reader on untagged files.
- The user's real files (4 × M4A) carry no tags at all, and the user states the library is mostly untagged.

## Decision
1. **AVFoundation is the primary tag reader** for MP3, M4A/ALAC, FLAC, WAV-ID3 (and AIFF, same ID3 path, not
   measured). Items are copied into Sendable values inside the async load; mapping is by normalized key name
   (`AVTagMapper`): ID3 frames, iTunes atoms, iTunes long keys (`com.apple.iTunes.replaygain_*`, `iTunNORM`),
   Vorbis comments (incl. TRACKTOTAL/DISCTOTAL); ReplayGain from TXXX / freeform / Vorbis, Sound Check from
   COMM `iTunNORM` / freeform.
2. **Own parsers stay in `SonanceCore/Sources/Tags`** (Linux-tested, bounded, never trap) as the **only** reader
   for WAV LIST/INFO and as fallback when AVFoundation returns no metadata. Files are read by seeking
   (`OwnTagFileReader`): only the ID3 tag, FLAC metadata blocks, RIFF LIST/id3 chunks or `moov`, capped at 64 MiB.
3. **AudioToolbox is not used** for tags.
4. Limits: ID3v2.2 is not parsed by us (AVFoundation handles what it can); INFO text has no charset, decoded as
   UTF-8 with Latin-1 fallback by our parser.
5. `SonanceFixtures` (writers) is a test/spike dependency; it leaves the app binary when the spike lab is removed
   (Phase 2).

## Consequences
- Loudness normalization (SPEC 8) can use tag gains when present; most of the user's files will need the
  computed loudness at import.
- With a mostly untagged library, **recognition (SPEC 9.2 steps 2-3: filename + online) is the main path**, not
  a fallback: its accuracy targets (SPEC 19) carry the import quality. Design notes: `docs/design/recognition-notes.md`.
