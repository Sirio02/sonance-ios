# Audio render path: real-time rules (ADR 0008, 0016, 0020 C2)

Applies to `src/SonanceDSP/`, the Swift sources of `src/SonanceAudio/` and `src/SonanceCore/Sources/Platter*.swift`.

## What counts as the render path
These run on the audio thread:
- The `AVAudioSourceNode` block in `AudioGraph`.
- `RenderState.render`, and everything it reaches: `ScratchKernel`, `VariableRateReader`, `PCMWindow`, the
  `PlatterModel`/`PlatterMath` step, `ScratchCommandRing.pop`, `PlatterStateMailbox.publish`, the consumer side
  of `FeedExchange`, and `LatencyHistogram` recording.
- Equalizer and limiter (ADR 0040): `OutputStage`, `Equalizer`, `PeakLimiter`, and the consumer side of
  `EqualizerExchange`. `EqualizerTable` (coefficients) is main-thread only.
- "Analogico" (ADR 0067): `AnalogStage`, and the load of `AnalogSwitch`. `AnalogTable` is main-thread only.
- Crossfade (ADR 0040): `RenderState.renderCrossfading`, `CrossfadeDeck`, `CrossfadeGeometry`, and the kernel's
  `render` with a `CrossfadeVoice`.
- Output capture (ADR 0070): `CaptureRing.capture`, after the gate. `CaptureReader` and `OutputTap` (the tap on the main
  mixer, with a lock) never run on the audio thread.

Every function on that path starts with a `// REAL-TIME:` comment. Add one when you add or reach a new function.

## Forbidden on the render path
- **Allocation:**
  - `Array`, `String`, `Dictionary` or `Set` creation, growth or copy-on-write;
  - class `init`, escaping closures, boxing into `any`/`Any`;
  - `throws` (error boxes), string interpolation.
- **Reference counting and dynamic checks:**
  - strong class references in captured or stored render state;
  - Objective-C messaging, so no AVFoundation calls;
  - dynamic casts, unspecialized generics, existentials;
  - exclusivity checks on class stored properties or globals;
  - lazy `static let` or globals of non-trivial type (`swift_once`).
- **Waiting:** locks, `Mutex`, semaphores, `DispatchQueue`, `Task`, `async`/`await`, actors, `@MainActor`,
  sleeping, and any loop not bounded by `frameCount`.
- **I/O and logging:** `print`, `os_log`, `DiagLog`, files, network, and Foundation in general. The only clock
  is `mach_absolute_time`.

## How state crosses threads
| Direction | Channel |
|---|---|
| UI → render | `ScratchCommandRing` (SPSC) |
| render → UI | `PlatterStateMailbox`, single writer, sequence-checked |
| decoder ↔ render | `FeedExchange` `published` / `acknowledged` slots |
| UI → render (EQ) | `EqualizerExchange`, one atomic, the last value wins |
| UI → render (Analogico) | `AnalogSwitch`, one atomic flag |
| render → sender (finished sound) | `CaptureRing`: the writer overwrites and never waits, a late reader counts what it lost; anchor and stream are sequence-checked |

- Atomics come only from `Synchronization` (`Atomic`), with explicit orderings.
- The non-audio side may allocate, but it never waits for the audio thread.
- `RenderState` lives in an `UnsafeMutablePointer` that is allocated once.
- Class instances inside it are `Unmanaged` and used only inside `_withUnsafeGuaranteedRef { }`: their owner
  (`AudioGraph`) outlives every callback. `unowned(unsafe)` is not enough: in Release it still emitted a
  retain/release pair around each use (C2 check, ADR 0023).
- No CoreAudio overlay helpers on the path: `UnsafeMutableAudioBufferListPointer` is not inlined (metadata
  accessor, `_read` coroutine). Read `AudioBufferList` by pointer arithmetic.
- Teardown: stop and detach the node before `deinitialize`/`deallocate`.
- Buffers are preallocated by the caller; the kernel works on `Unsafe*BufferPointer` and value types.

## Package and build
- `SonanceCore` and `SonanceDSP` stay pure: no Foundation behaviour that differs by platform, and they build and
  test on Linux CI (ADR 0015).
- Only optimized builds are real-time safe. Measure on the Release IPA, never on Debug.

## Verification (none of these is optional for a change on this path)
- Linux unit tests for kernel and model behaviour (`src/SonanceDSP/Tests`, `src/SonanceCore/Tests`).
- On the device, Diagnostics must show 0 starved frames and a callback max well under the IO buffer
  (2.5 ms buffer: S0.3a measured 0.15 ms).
- The Release codegen check (`tools/ci/Test-RenderCodegen.ps1`, every push and before every IPA, ADR 0023)
  walks every call from `sonance_render_entry` and the render closure in the device binary, conditional
  branches and tail calls included. It fails on:
  - retain/release, allocation, `swift_beginAccess`, `swift_once`, dynamic casts, metadata lookups, `objc_*`,
    locks, `dispatch_*`, logging;
  - any external call outside the allow-list (`mach_absolute_time`, `memcpy`, `memmove`, `memset`, `bzero`);
  - any indirect call except `adr`-based switch jump tables.
  Its job summary lists every function reached: read it when the path changes. The block thunk's single
  retain/release of the closure context is the one accepted exception (ADR 0023).
- `@_noLocks` / `@_noAllocation` are not used: they reject every callee whose body is not in the module
  (`mach_absolute_time`, the SonanceDSP kernel), in Debug too (slice 2.3, ADR 0023).
