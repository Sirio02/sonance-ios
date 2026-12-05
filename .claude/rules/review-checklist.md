---
paths:
  - "**/*.swift"
  - "project.yml"
  - ".github/workflows/**"
---
# Review checklist (SPEC 16; reviewer = `/code-review` + this list, ADR 0020)

Before every push at the end of a slice, run `/code-review` on the slice diff, then walk this list. Report each
finding as file:line. Mark a point "n/a" only when the diff cannot touch it.

1. **Real-time:** for any change on the render path, apply `.claude/rules/audio.md` in full. Also check that the
   non-audio side never waits for the audio thread.
2. **Memory:**
   - retain cycles in closures, observers, `Task`s and display links (`[weak self]` where the owner outlives the
     callback);
   - unbounded caches;
   - large buffers freed on track change.
3. **Main thread:** UI only on the main actor, nothing blocking on it (decoding, file I/O, network, tag parsing).
   Swift 6 strict concurrency stays clean, with no new `@unchecked Sendable` unless a comment explains it.
4. **Apple APIs exist:** every API new to the codebase is in `docs/API_NOTES.md` with its signature, minimum iOS
   (target 26.0, ADR 0003) and source. Anything unverified is NOT CONFIRMED and gets a `scout` lookup before the
   push.
5. **Secrets and privacy (PUBLIC repo):** in code, tests, logs, Diagnostics output and CI artifacts, look for:
   - Windows user paths, emails, Apple IDs, UDIDs;
   - real music file names or covers;
   - tokens.
   Diagnostics and reports carry counts or sanitized values only.
6. **ToS and API limits:** rate limits respected (per-provider serialization, backoff on 403/429/503), an
   identifying User-Agent where required, the source listed in `docs/DATA_SOURCES.md`, no paid API.
7. **Accessibility:**
   - VoiceOver labels and actions on custom controls (the disc included);
   - Dynamic Type;
   - Reduce Motion alternatives;
   - contrast;
   - UI strings localizable, Italian and English.
8. **Battery:** no timers or display links running off-screen or while paused; background work only when the
   feature needs it (audio, BGProcessingTask, ADR 0014).
9. **Correctness and tests:** new pure logic lives in `SonanceCore`/`SonanceDSP` with Linux tests; regressions get
   a test; edge cases (empty, huge, malformed input) covered.
10. **Project rules:**
    - no `.xcodeproj` edits (XcodeGen only);
    - LF line endings;
    - nothing installed without a request;
    - ADR and `docs/STATE.md` updated when a decision or measurement changed;
    - budgets (SPEC 12) measured with Diagnostics on the device before "done".
