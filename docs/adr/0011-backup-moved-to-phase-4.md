# 0011 — Backup/restore moved from Phase 7 to the end of Phase 4

Status: Accepted (Gate 0a, 2026-11-30). Changes the phase plan in SPEC 15.

## Context
With free signing the library can be lost in ways unrelated to app bugs: re-signing under a different team,
or having to delete the app after a signing problem. The spec places backup/restore among the Phase 7 settings,
after the user has already imported a real library.

## Decision
A first version of backup/restore (JSON + files, exported to a location chosen in Files) ships at the end of
Phase 4, as soon as the import pipeline and the database exist. The settings UI polish stays in Phase 7.

## Consequences
- One vertical slice moves earlier; database migrations must be versioned from the first schema.
- The device checklist of Phase 4 includes a restore after reinstalling the app.
