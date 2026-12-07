# 0029 — Database: system SQLite with an own thin wrapper, FTS5, WAL, versioned migrations

Status: **Accepted** (slice 4.0, 2026-12-08). Settles the "Decidi con ADR" of SPEC 12 (Dati). The direction
"system SQLite, no dependency" is part of the Phase 4 plan the user approved at the Phase 3 gate (12-06).

## Context
- SPEC 12 recommends SQLite (GRDB) with FTS5 and accepts SwiftData if the criteria are met. It also asks for
  minimal external dependencies, versioned migrations, a crash-safe DB (WAL) and ≤ ~200 MB with 10,000 tracks.
- ADR 0011: backup/restore lands in Phase 4, so migrations are versioned from the first schema.
- ADR 0015: pure code is tested on Linux CI; there is no local compiler. ADR 0022: the library lives in
  `Application Support/Library/`, the database next to the audio, the database inside the iCloud backup.
- The library is mostly untagged (user, 12-05): recognition state, aliases and an Inbox must be queryable fast,
  and search must be instant on thousands of rows.

## Options
- **GRDB:** mature, FTS5, migrations, observation. It is an external package (a dependency to pin and audit),
  more API than we need, and its Linux support is not its main target.
- **SwiftData:** no dependency, but Apple-only (no Linux tests), opaque migrations, no FTS5, and its
  performance on large lists is hard to reason about.
- **System SQLite + own thin wrapper:** no dependency; the same C library on iOS, macOS and Linux; we write
  ~400 lines (connection, statement, errors, migrator) and keep full control of SQL, indexes and FTS5.

## Decision
1. **System SQLite through a C module map** (`src/CSQLite`: `module.modulemap` + `shim.h`, `link "sqlite3"`),
   the same module on every platform, without `pkgConfig` (a Homebrew `sqlite3.pc` must not leak macOS paths
   into the iOS build). iOS and macOS take it from the SDK; Linux CI installs Ubuntu's `libsqlite3-dev`, which the
   `swift:6.3.3-noble` image lacks (SPEC 17 request approved by the user, 2026-12-08).
2. **Own thin wrapper in `SonanceData`** (pure, Linux-tested): `SQLiteConnection` (one owner, not Sendable),
   `SQLiteStatement`, `SQLiteError` (codes and SQLite's message, never bound values: they can carry real file
   names), `Migrator`, `DatabaseEngineInfo` (version and FTS5 for Diagnostics). No ORM, no reflection.
3. **Connection settings:** `journal_mode=WAL`, `synchronous=NORMAL` (durable across app crashes; the last
   transactions can be lost only on power loss), `foreign_keys=ON`, a busy timeout.
4. **Migrations:** an ordered list `1...N` keyed by `PRAGMA user_version`. Each migration and its version bump
   run in one transaction; a failure leaves the previous version intact. A shipped migration is never edited,
   only followed by a new one. A database newer than the app is refused, never downgraded or wiped. Foreign keys
   are switched off around each migration transaction and `PRAGMA foreign_key_check` runs before the commit
   (SQLite's 12-step table rebuild), so rebuilding a parent table never cascades into its children. A busy
   database is reported as SQLite's busy error, not as a failed migration.
5. **Search:** FTS5 virtual tables kept in sync by the data layer (schema in 4.1). FTS5 availability is checked
   by creating a probe table, not by compile options, and is shown in the Diagnostics report.
6. **Concurrency (from 4.1):** one serial writer (an actor owning the connection); readers on their own
   connections when the UI needs them, thanks to WAL. Nothing touches the database on the main actor except the
   in-memory engine probe of the Diagnostics report.
7. **Location:** `Application Support/Library/sonance.sqlite` (+ `-wal`, `-shm`), included in the backup
   (ADR 0022 #2). Caches never go in this file (ADR 0022 #3).

## Consequences
- Slice 4.1 writes the schema (SPEC 12 entities, ADR 0012 seams `Track.recognition`, `MetadataCache`,
  `Album.sideBreaks`, `Track.envelope`) as migration 1, with Linux tests.
- The Linux CI job gains one install step on every run (~5 s, one retry for mirror hiccups).
- If the wrapper ever grows past its thin scope (observation, complex queries), revisit GRDB in a new ADR.
- Device values (iOS SQLite version, FTS5) are confirmed from the Diagnostics report after C4 (no install
  before then, ADR 0020).
