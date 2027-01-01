# 0016 — Audio path, package layout, atomics and tests

Status: Accepted (Phase 1, S0.2, 2026-12-02). Device criterion met 2026-12-03: 0 starved frames in 19:54 on iPhone 15,
max callback 0.40 ms (`reports/spike-0.md`, S0.2).
**Amended by ADR 0040 (slice 5.3b):** the `AVAudioUnitEQ` node is gone. EQ and limiter run in our render block after the
kernel, and the crossfade is a second voice of the same kernel on the same platter, not a second deck.

## Context
The S0.2 local half (ADR 0008) compiles and passes 50 tests on Linux (ADR 0015). The CI half wires the kernel
into `AVAudioEngine`. SPEC 8 *suggests* two `AVAudioPlayerNode`s plus a hand-off to an `AVAudioSourceNode` on
touch, "to validate in S0.2", and asks for an ADR on atomics. The kernel turned out to be bit-exact against the
source at rate 1 (platter-dsp.md §8-9).

## Decision
1. **Kernel always in the path.** One `AVAudioSourceNode` per deck runs `ScratchKernel` all the time:
   source node → 10-band `AVAudioUnitEQ` (bypassed when flat) → main mixer. There is no `AVAudioPlayerNode` and
   no hand-off. At rate 1 the kernel copies samples bit-exactly, so the transparent path of SPEC 8 holds. A touch
   needs no swap, no alignment and no crossfade, so the hand-off click risk is gone. The clock master is the
   frames the kernel renders.
2. **Decoding is ours.** A decoder off the render thread reads `AVAudioFile` into non-interleaved Float32 PCM
   windows addressed by absolute track frame (platter-dsp.md §8 window contract, double buffer + atomic index).
   Gapless means one timeline across consecutive tracks. A track's encoder delay and padding are trimmed by
   `AVAudioFile` where the file carries the information (AAC/ALAC iTunSMPB, lossless). For MP3 without a
   LAME/Xing header, the padding cannot be recovered: this is a documented limit (SPEC 8). Crossfade (later)
   is a second deck.
3. **Package layout:** one package `src/Package.swift` (SonanceKit). `SonanceCore` and `SonanceDSP` are pure,
   with no AVFoundation, tested on Linux. `SonanceAudio` (AVFoundation: engine, decoder, EQ, session) is tested on
   macOS CI with manual rendering mode. The app consumes the products through XcodeGen `packages:`; the project
   is never edited by hand.
4. **Atomics:** `Synchronization` (`Atomic`, and `Mutex` off the render thread only). The target is iOS 26 (ADR 0003),
   so there is no C target and no `swift-atomics`. This answers SPEC 8 and question §18.1.
5. **Tests:** XCTest in every test target, which runs on Linux and macOS with the same toolchain.

## Consequences
- We own buffering, decoding, gapless and track changes. In exchange there is one path to make real-time safe
  and to measure, instead of two paths plus a seam.
- CPU is spent on the kernel even in plain playback. At rate 1 aligned it is a copy (cheap). Measured on device
  in S0.2.
- Fallback if the device shows underruns or the CPU is too high: the SPEC 8 hand-off (player node for plain
  playback) using the bit-exact seam of platter-dsp.md §8, in a new ADR.
- The package has to build optimized in the sideloaded IPA (Release); Debug builds are not real-time safe.
