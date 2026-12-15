---
name: parallel-agents-shared-files
description: In Sonance slices other agents (app-ui, architect) edit UITests, Localizable.xcstrings, SettingsView, SonanceApp concurrently with vinyl-ui work
metadata:
  type: project
---
During a slice the architect runs vinyl-ui-engineer and app-ui-engineer in parallel on the same branch (seen in slice 5.1, 2026-12-15).
App-ui owned `App/UITests/*`, `Localizable.xcstrings`, `SettingsView.swift`, `BackupSettings.swift`; the architect owned `SonanceApp.swift` and `PlayerModel.swift`.

**Why:** concurrent edits to the same file clobber each other (no locking; nothing compiles locally to catch it).
**How to apply:** run `git status --short` before touching a shared file; if it is already modified by someone else and not named in my brief, leave it and report the needed change instead. Lab/Diagnostics strings stay Italian and need no catalog entry (ADR 0028).
