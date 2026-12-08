/// The library schema as versioned migrations (ADR 0029 #4, slice 4.1).
///
/// Scope rule (ADR 0012, no speculative code): migration 1 holds only what import (4.2) and Home / Library / search
/// (4.4) need from the library itself. The import queue, alias rules, the metadata cache, playlists, play events and
/// lyrics arrive as migrations 2+ with their slices. A shipped migration is never edited.
public enum LibrarySchema {
    /// Latest schema version of this build.
    public static var latestVersion: Int { return migrations.count }

    public static let migrations: [Migration] = [
        Migration(version: 1, name: "library core: artist, album, track, track_artist, track_search", sql: LibrarySchema.migration1),
    ]

    // Conventions for every table below:
    // - `STRICT` (SQLite 3.37, 2021; iOS 26 ships 3.4x, Ubuntu noble 3.45): a column keeps its declared type, so a bug
    //   binding text to an INTEGER column fails loudly instead of storing text.
    // - Times are INTEGER milliseconds since 1970 (UTC).
    // - `*_key` columns hold `SearchKey.make(...)` of the display text: NFC, case and diacritics folded, typographic
    //   punctuation mapped to ASCII. They are the dedup key and the sort key. The display column keeps the spelling of
    //   the first track that created the row.
    // - Enumerated text columns (`rec_state`, `rec_reason`, `role`) carry no CHECK except `role`, so a future app can
    //   add a state without a table rebuild; readers treat an unknown value as "needs a human" (never trap).
    static let migration1: String = """
        CREATE TABLE artist (
            id          INTEGER PRIMARY KEY,
            name        TEXT    NOT NULL,
            name_key    TEXT    NOT NULL UNIQUE,
            mbid        TEXT,
            created_at  INTEGER NOT NULL
        ) STRICT;

        -- UNIQUE (title_key, album_artist_id) does NOT dedup albums without an artist: SQLite treats NULLs as
        -- distinct in a UNIQUE index. The store therefore looks an album up with `album_artist_id IS ?` before it
        -- inserts one, and is the only writer of this table.
        CREATE TABLE album (
            id               INTEGER PRIMARY KEY,
            title            TEXT    NOT NULL,
            title_key        TEXT    NOT NULL,
            album_artist_id  INTEGER REFERENCES artist(id) ON DELETE SET NULL,
            year             INTEGER,
            mbid             TEXT,
            palette          TEXT,      -- PaletteCodec text, see ADR 0012 PressingPalette
            side_breaks      TEXT,      -- ADR 0012 Album.sideBreaks: filled by the import slices, opaque here
            created_at       INTEGER NOT NULL,
            UNIQUE (title_key, album_artist_id)
        ) STRICT;
        CREATE INDEX album_by_artist ON album(album_artist_id);

        -- content_hash is the file name in Application Support/Library (ADR 0022 #1) and the dedup key.
        -- source_name is the original file name: local only (never logged), kept for the Inbox and re-recognition.
        CREATE TABLE track (
            id                INTEGER PRIMARY KEY,
            content_hash      TEXT    NOT NULL UNIQUE,
            file_ext          TEXT    NOT NULL,
            byte_size         INTEGER NOT NULL,
            duration_ms       INTEGER,
            sample_rate       INTEGER,
            channels          INTEGER,
            codec             TEXT,
            title             TEXT    NOT NULL,
            title_key         TEXT    NOT NULL,
            version           TEXT,      -- Live / Remix / Remastered ... kept as an attribute (SPEC 9.2)
            album_id          INTEGER REFERENCES album(id) ON DELETE SET NULL,
            track_no          INTEGER,
            disc_no           INTEGER,
            year              INTEGER,
            genre             TEXT,
            source_name       TEXT,
            rec_state         TEXT    NOT NULL,   -- RecognitionKind raw value
            rec_score         REAL,               -- auto_accepted / to_verify
            rec_source        TEXT,               -- auto_accepted / to_verify
            rec_reason        TEXT,               -- inbox
            recording_mbid    TEXT,
            rg_track_gain     REAL,               -- ReplayGain, dB
            rg_track_peak     REAL,               -- linear, 1.0 = full scale
            rg_album_gain     REAL,
            rg_album_peak     REAL,
            itunnorm_gain_db  REAL,
            envelope          BLOB,               -- ADR 0012 Track.envelope: filled by a later slice
            added_at          INTEGER NOT NULL,
            updated_at        INTEGER NOT NULL
        ) STRICT;

        -- Keyset paging: ORDER BY title_key, id and ORDER BY added_at DESC, id DESC walk these indexes (a backward
        -- scan serves DESC), and the row-value comparison `(title_key, id) > (?, ?)` seeks into them.
        CREATE INDEX track_by_title  ON track(title_key, id);
        CREATE INDEX track_by_added  ON track(added_at, id);
        CREATE INDEX track_by_album  ON track(album_id, disc_no, track_no);
        -- Inbox / "da verificare": rec_state IN (...) ordered by added_at.
        CREATE INDEX track_by_state  ON track(rec_state, added_at, id);

        -- Credits of a track in display order. Position is the primary key part, so the order is stable and a
        -- track cannot list two credits at the same place. Deleting a track or an artist removes the credits.
        CREATE TABLE track_artist (
            track_id   INTEGER NOT NULL REFERENCES track(id)  ON DELETE CASCADE,
            artist_id  INTEGER NOT NULL REFERENCES artist(id) ON DELETE CASCADE,
            role       TEXT    NOT NULL CHECK (role IN ('primary', 'featured')),
            position   INTEGER NOT NULL,
            PRIMARY KEY (track_id, position)
        ) STRICT;
        CREATE INDEX track_artist_by_artist ON track_artist(artist_id);

        -- Full-text index, rowid = track.id. No triggers: the artists live in another table, so the store rewrites
        -- the row in the same transaction as every track / artist / album write. `prefix` adds 2- and 3-letter
        -- prefix indexes so "as-you-type" queries stay instant on 10,000 tracks.
        CREATE VIRTUAL TABLE track_search USING fts5(
            title, artists, album,
            tokenize = 'unicode61 remove_diacritics 2',
            prefix = '2 3'
        );
        """
}
