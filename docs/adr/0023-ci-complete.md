# 0023 — CI complete: Release codegen gate, run-number build, privacy gate, UI smoke on dispatch

Status: **Accepted** (slice 2.3, 2026-12-06). Implements the 2.3 row and condition C2 of ADR 0020.

## Context
- ADR 0020 asks slice 2.3 for app unit tests, one XCUITest smoke with a screenshot, the C2 codegen check, the
  build number from the run number, a personal-data step and `reports/ci-budget.md`.
- `.claude/rules/audio.md` asks to evaluate `@_noLocks` / `@_noAllocation` in this slice.
- Before 2.3 the render callback had no stable symbol, `CURRENT_PROJECT_VERSION` was bumped by hand, and the repo
  had no app test target.

## Decision
1. **C2: render codegen gate.**
   - The render block calls one function, `sonance_render_entry` (`@_silgen_name`, `@inline(never)`,
     `src/SonanceAudio/Sources/RenderState.swift`).
   - `tools/ci/Test-RenderCodegen.ps1` disassembles the Release device binary (`otool -tV`), starts at that
     symbol and at the render closure (found by demangled name), and follows every `bl`/`b` inside the binary.
   - It fails on retain/release, allocation, `swift_beginAccess`, `swift_once`, dynamic casts, metadata lookups,
     `objc_msgSend`, locks, `dispatch_*`, logging and sleeping, and on any indirect call (`blr`). It also fails
     when the check would be vacuous: no entry found, or fewer than 2 functions reached.
   - Three saved listings in `tools/ci/fixtures/` (clean, retain, indirect) self-test the checker on every run.
   - It runs on every push (job `release-codegen`, which replaces the Debug type-check) and before packaging
     every IPA.
2. **What the first run found, and the rule it leaves.**
   - Run 47643893339 failed on the real binary: 11 retain/release pairs in `RenderState.render`, one around each
     use of an `unowned(unsafe)` class reference.
   - The same run found `UnsafeMutableAudioBufferListPointer` not inlined: a metadata accessor, a `_read`
     coroutine and 5 indirect calls.
   - Fix: class references are `Unmanaged` and are used only inside `_withUnsafeGuaranteedRef`, and the
     `AudioBufferList` is read by pointer arithmetic (offset computed once in `init`). `audio.md` now states
     both rules.
   - Result (run 47644836182): 25 functions reached, 0 forbidden calls, 0 indirect calls; the only external
     calls are `mach_absolute_time` and `memcpy`.
3. **Accepted exception.**
   - The compiler-generated Objective-C block thunk retains and releases the closure context once per callback.
   - This is an uncontended atomic increment and decrement on an object only the block owns. There is no lock
     and no allocation, and the block keeps the object alive, so the release can never free it.
   - The check allows exactly `swift_retain`/`swift_release` there; anything else in the thunk fails.
   - If the device ever shows callback spikes that this explains, the reserve is a C render shim (phase-0b §4).
4. **`@_noLocks` / `@_noAllocation`: rejected.**
   - On `sonance_render_entry` (run 47645722301) the compiler refused every call whose body is not in the
     module: "called function is not available in this module and can have unpredictable performance".
     That covers `mach_absolute_time` and the SonanceDSP kernel.
   - It failed in Debug builds too.
   - The binary check is the guard.
5. **Build number.**
   - `build-ipa.yml` passes `CURRENT_PROJECT_VERSION=<run number of Build IPA>`, checks the built
     `CFBundleVersion` against it, and names the artifact `Sonance-unsigned-ipa-b<N>`.
   - `project.yml` keeps `1` for every other build.
   - The run number restarts if the workflow file is renamed. Then add an offset above the last installed
     build, because ExitMarker treats a build change as a reinstall.
6. **Personal-data gate.**
   - `tools/ci/Test-PersonalData.ps1` (PowerShell 5.1 and 7) runs on every push (job `privacy`, Linux) and
     locally before a push.
   - It checks tracked files, file names and the commit history: authors and committers must be noreply, and
     messages carry no emails.
   - It looks for user paths, emails, UDIDs, and private terms from the `PRIVATE_TERMS` secret or from the
     git-ignored `tmp/private-terms.txt`. On 12-06, at the user's request, the agent set the secret from that
     file with `gh secret set`; only the file's structure (line count, lengths, flags) was shown in the chat.
   - It prints `file:line: category` only, never the match.
7. **Secret scanning:** GitHub's native secret scanning and push protection, free on public repos (both
   `enabled` on the repo, checked through the API on 12-06). No gitleaks action (user decision 12-06).
8. **App tests.**
   - `SonanceTests` (hosted unit tests) run on every push on the newest iOS 26 iPhone Simulator of the runner.
     They cover the Info.plist, the tabs, and a Diagnostics report with no paths, emails or identifiers.
   - `SonanceUITests` (smoke: tab bar, mini-vinyl → player, 3 screenshots) runs only on manual dispatch
     (end of slice). The screenshots are exported from the xcresult and kept as an artifact for 7 days.
   - Tests find elements by `accessibilityIdentifier` (`tab.<raw value>`, `miniVinyl`). VoiceOver labels are
     unchanged.
   - A composite action (`.github/actions/xcode-project`) holds the pinned Xcode, XcodeGen and Simulator
     choice.
9. **No caches for now.** The package has no dependencies; build jobs take under 3 min and the app unit tests
   about 7 (Simulator boot + Debug build), so the median push-to-green is 6.4 min (`reports/ci-budget.md`). If
   it nears the ADR 0020 threshold (~15 min), first move: `build-for-testing` with a DerivedData cache.

## Consequences
- Every push runs 3 macOS jobs (Release + codegen, app tests, SonanceKit) and 2 Linux jobs. A dispatch adds the
  UI smoke. The free limit is 5 concurrent macOS jobs.
- A change on the render path that brings back reference counting, allocation or dynamic dispatch fails CI
  before any IPA is built.
- `STATE.md` no longer asks to bump the build number.
