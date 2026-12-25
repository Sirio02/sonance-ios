# 0023 — CI complete: Release codegen gate, run-number build, privacy gate, UI smoke on dispatch

Status: **Accepted** (slice 2.3, 2026-12-06). Implements the 2.3 row and condition C2 of ADR 0020.
Evidence: `reports/slice-2.3.md`, `reports/ci-budget.md`, runs cited below.

## Decision
1. **C2 gate.**
   - The render block calls only `sonance_render_entry` (`@_silgen_name`, `@inline(never)`, `RenderState.swift`).
   - `tools/ci/Test-RenderCodegen.ps1` walks the Release device binary (`otool -tV`) from it and from the render
     closure. It follows `bl`/`b`, conditional branches to other functions and tail calls.
   - It fails on: forbidden runtime symbols (retain/release, allocation, `swift_beginAccess`, `swift_once`,
     dynamic casts, metadata lookups, `objc_*`, locks, dispatch, logging); any external call outside the
     allow-list (`mach_absolute_time`, `memcpy`, `memmove`, `memset`, `bzero`); indirect calls other than
     `adr`-based jump tables; a missing closure or thunk; fewer than 2 functions reached.
   - Six saved listings in `tools/ci/fixtures/` self-test it on every run.
   - Runs on every push (job `release-codegen`, which replaces the Debug type-check) and before every IPA.
2. **First run found real problems** (run 47643893339): 11 retain/release pairs from `unowned(unsafe)`, and
   `UnsafeMutableAudioBufferListPointer` not inlined (coroutine, indirect calls). Fixed with `Unmanaged` +
   `_withUnsafeGuaranteedRef` and pointer arithmetic, now rules in `audio.md`. Result: 26 functions reached, 0
   problems.
3. **Accepted exception:** the compiler-generated block thunk does one `swift_retain`/`swift_release` of the
   closure context per callback. It is uncontended, takes no lock and allocates nothing. The check allows
   exactly one of each, in the thunk only. Reserve: a C render shim (phase-0b §4).
4. **`@_noLocks`/`@_noAllocation` rejected** (run 47645722301): they refuse every callee whose body is not in the
   module (`mach_absolute_time`, the DSP kernel), in Debug too.
5. **Build number** = run number of Build IPA, passed as `CURRENT_PROJECT_VERSION`. The built `CFBundleVersion`
   is checked, and the artifact is `Sonance-unsigned-ipa-b<N>`. `project.yml` keeps `1`. Renaming the workflow
   restarts the count: then add an offset above the last installed build (ExitMarker reads a build change as a
   reinstall).
6. **Privacy gate.** `tools/ci/Test-PersonalData.ps1` (PS 5.1 and 7) runs on every push and before a local push.
   - It checks file contents, file names (binaries included) and commit metadata and messages for user paths,
     emails, UDIDs and private terms.
   - Private terms come from the `PRIVATE_TERMS` secret, or locally from the git-ignored
     `tmp/private-terms.txt`.
   - It prints `file:line: category` only.
   - On 12-06, at the user's request, the agent set the secret from that file; only the file's structure was
     shown.
7. **Secret scanning:** GitHub native scanning and push protection (enabled, checked 12-06), no gitleaks.
8. **Tests:**
   - `SonanceTests` (hosted) run on every push on the newest iOS 26 iPhone Simulator.
   - `SonanceUITests` (smoke, 3 screenshots, artifact kept 7 days) run on manual dispatch only.
   - Elements are found by `accessibilityIdentifier`.
   - Setup lives in `.github/actions/xcode-project`.
   - 12-25 (slice 8.3): the UI shards build first, boot the Simulator, wait until the machine is idle (at most 6 min), then test.
     No automatic retry of a failed test: it would hide a defect that shows only sometimes.
9. **No caches yet.** Median push-to-green is 6.4 min, driven by the app unit tests at about 7 min. If it nears
   ~15 min (ADR 0020), first try `build-for-testing` with a DerivedData cache.

## Consequences
- Every push runs 3 macOS and 2 Linux jobs; a manual dispatch adds the UI smoke.
- A render-path change that brings back refcounting, allocation or dynamic dispatch fails before any IPA.
