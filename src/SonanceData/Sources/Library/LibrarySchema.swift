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
        Migration(version: 2, name: "import: track.partial_key, import_batch, import_item", sql: LibrarySchema.migration2),
        Migration(
            version: 3, name: "recognition: cache, candidates, aliases, track/album columns", sql: LibrarySchema.migration3),
        Migration(version: 4, name: "browsing: track.artist_key and its index", sql: LibrarySchema.migration4),
        Migration(version: 5, name: "enrichment: track.isrc, track.enriched_at", sql: LibrarySchema.migration5),
        Migration(version: 6, name: "ratings: track.rating, track.rated_at", sql: LibrarySchema.migration6),
        Migration(version: 7, name: "recognition: track.confirmed_by", sql: LibrarySchema.migration7),
        Migration(version: 8, name: "albums: album_tracklist, album_catalog_track", sql: LibrarySchema.migration8),
        Migration(version: 9, name: "artists: artist_image", sql: LibrarySchema.migration9),
        Migration(version: 10, name: "tracks: track_lyrics", sql: LibrarySchema.migration10),
        Migration(version: 11, name: "artists: artist_photo_choice", sql: LibrarySchema.migration11),
        Migration(version: 12, name: "lyrics: track_lyrics.song", sql: LibrarySchema.migration12),
        Migration(version: 13, name: "listening: play_event", sql: LibrarySchema.migration13),
        Migration(version: 14, name: "playlists: playlist, playlist_item", sql: LibrarySchema.migration14),
        Migration(version: 15, name: "loudness: track_loudness; statistics index", sql: LibrarySchema.migration15),
        Migration(version: 16, name: "discover: track_origin", sql: LibrarySchema.migration16),
        Migration(version: 17, name: "deletion: id_floor", sql: LibrarySchema.migration17),
        Migration(version: 18, name: "cut: track.trim_start_ms, track.trim_end_ms", sql: LibrarySchema.migration18),
        Migration(
            version: 19, name: "credits: track_artist with producers, name_alias.roles, recognition_candidate.guests",
            sql: LibrarySchema.migration19),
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

    // Migration 2 (slice 4.2, ADR 0030 #4 and #7): the partial dedup key of a track and the resumable import queue.
    // - `track.partial_key` is `PartialKey.canonical` ("<size>:<sha256 of first and last MiB>"). NULL for tracks that
    //   were added without the import pipeline. ADD COLUMN keeps the existing rows and works on a STRICT table.
    // - `import_batch.state` is 'running', 'finished' or 'cancelled' (no CHECK, like the recognition columns).
    //   `bookmark` is the security-scoped bookmark the source needs to be re-opened after a relaunch.
    // - `import_item.relative_path` stays in this local database only (never in logs or reports, ADR 0030 #7).
    //   `reason` is an `InboxReason` raw value for a failed item. `album_artist_tagged` remembers whether the file
    //   carried an album-artist tag, which the compilation rule needs at the end of the batch.
    static let migration2: String = """
        ALTER TABLE track ADD COLUMN partial_key TEXT;
        CREATE INDEX track_by_partial_key ON track(partial_key);

        CREATE TABLE import_batch (
            id           INTEGER PRIMARY KEY,
            source_kind  TEXT    NOT NULL,
            bookmark     BLOB,
            state        TEXT    NOT NULL,
            created_at   INTEGER NOT NULL,
            updated_at   INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX import_batch_by_state ON import_batch(state);

        CREATE TABLE import_item (
            id                   INTEGER PRIMARY KEY,
            batch_id             INTEGER NOT NULL REFERENCES import_batch(id) ON DELETE CASCADE,
            relative_path        TEXT    NOT NULL,
            byte_size            INTEGER NOT NULL,
            state                TEXT    NOT NULL CHECK (state IN ('queued', 'done', 'duplicate', 'failed')),
            reason               TEXT,
            track_id             INTEGER REFERENCES track(id) ON DELETE SET NULL,
            album_artist_tagged  INTEGER NOT NULL DEFAULT 0,
            updated_at           INTEGER NOT NULL,
            UNIQUE (batch_id, relative_path)
        ) STRICT;
        CREATE INDEX import_item_by_state ON import_item(batch_id, state);
        """

    // Migration 3 (slice 4.3b, ADR 0031 #5): online recognition.
    // - `track.source_folder` is `ImportPath.folder` of the import path ("" for a file at the top level of the source,
    //   NULL for a track that did not come from a scanned source: picked or opened files, tracks from before this
    //   migration whose import item was already pruned). Kept for "applica alla cartella"; local only, never logged.
    // - `track.rec_attempts` counts the times the provider queue answered busy; `track.rec_next_at` is the earliest
    //   time (ms) the next lookup may run (NULL: now). Both only matter while `rec_state` is 'pending'.
    // - `album.mbid` (migration 1) holds the MusicBrainz RELEASE-GROUP id (the Cover Art Archive key) and
    //   `track.recording_mbid` (migration 1) the MusicBrainz RECORDING id. `album.cover_file` is the file name inside
    //   Library/Covers (for example "<release-group-id>.jpg"), NULL until a cover was downloaded.
    // - `metadata_cache`: one row per provider request. `request_key` is the SHA-256 of the request URL, so no query
    //   text is stored. `body` is the response (hit) or NULL (miss). Hits and misses expire at different times.
    // - `recognition_candidate`: the best candidates of a track in the Inbox or "da verificare" for one-tap correction.
    //   `all_artists` is the credited names joined by U+001F, in credit order.
    // - `name_alias`: "ricorda questa scelta". `name_key` is `SearchKey.make` of the cleaned file name; same joined
    //   `all_artists` format.
    // - The backfill computes the folder in SQL: everything before the last "/" (rtrim with the complement of the
    //   slash-free characters leaves the path up to and including its last "/"), without surrounding slashes. Only
    //   batches of kind 'folder' and 'inbox' have a folder; 'files' and 'opened' stay NULL.
    static let migration3: String = """
        ALTER TABLE track ADD COLUMN source_folder TEXT;
        ALTER TABLE track ADD COLUMN rec_attempts INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE track ADD COLUMN rec_next_at INTEGER;
        CREATE INDEX track_rec_queue ON track(rec_state, rec_next_at, added_at, id);
        CREATE INDEX track_by_source_folder ON track(source_folder, rec_state);

        ALTER TABLE album ADD COLUMN cover_file TEXT;

        CREATE TABLE metadata_cache (
            provider     TEXT    NOT NULL,
            request_key  TEXT    NOT NULL,
            status       TEXT    NOT NULL CHECK (status IN ('hit', 'miss')),
            body         BLOB,
            fetched_at   INTEGER NOT NULL,
            expires_at   INTEGER NOT NULL,
            PRIMARY KEY (provider, request_key)
        ) STRICT;
        CREATE INDEX metadata_cache_by_expiry ON metadata_cache(expires_at);

        CREATE TABLE recognition_candidate (
            track_id            INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            rank                INTEGER NOT NULL,
            source              TEXT    NOT NULL,
            title               TEXT    NOT NULL,
            artist              TEXT    NOT NULL,
            all_artists         TEXT    NOT NULL,
            album               TEXT,
            album_artist        TEXT,
            year                INTEGER,
            recording_mbid      TEXT,
            release_group_mbid  TEXT,
            length_ms           INTEGER,
            score               REAL    NOT NULL,
            PRIMARY KEY (track_id, rank)
        ) STRICT;

        CREATE TABLE name_alias (
            name_key            TEXT    PRIMARY KEY,
            artist              TEXT    NOT NULL,
            all_artists         TEXT    NOT NULL,
            title               TEXT    NOT NULL,
            version             TEXT,
            album               TEXT,
            album_artist        TEXT,
            recording_mbid      TEXT,
            release_group_mbid  TEXT,
            created_at          INTEGER NOT NULL
        ) STRICT;

        UPDATE track SET source_folder = (
            SELECT i.batch_id || '/' || ltrim(rtrim(rtrim(i.relative_path, replace(i.relative_path, '/', '')), '/'), '/')
            FROM import_item i JOIN import_batch b ON b.id = i.batch_id
            WHERE i.track_id = track.id AND i.state = 'done' AND b.source_kind IN ('folder', 'inbox')
            ORDER BY i.id DESC LIMIT 1
        );
        """

    // Migration 4 (slice 4.4, ADR 0032 #3): the artist sort of the track list.
    // - `track.artist_key` is `SearchKey.make` of the name of the credit at position 0 ("" for a track without
    //   credits). `artist.name_key` is the same key (the store creates artists by `SearchKey` of the name), so the
    //   backfill copies it. The store keeps the column right on every write that changes credits.
    // - The list shows tracks with no artist after all others; the store reads the "" group as a second phase, so the
    //   index is walked by (artist_key, title_key, id) without a sort step.
    static let migration4: String = """
        ALTER TABLE track ADD COLUMN artist_key TEXT NOT NULL DEFAULT '';
        UPDATE track SET artist_key = COALESCE((
            SELECT a.name_key FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
            WHERE ta.track_id = track.id AND ta.position = 0
        ), '');
        CREATE INDEX track_by_artist ON track(artist_key, title_key, id);
        """

    // Migration 5 (slice 4.5c, ADR 0034 #4): catalog identifiers from tags and the one-time enrichment of tagged
    // tracks.
    // - `track.isrc` is the ISRC of the file's tags (upper case, no separators), NULL when absent.
    // - `track.enriched_at` (ms) is when a `tagged` track was looked up for its album and cover, whatever the result;
    //   NULL = never. Existing tagged tracks start NULL, so they are looked up once after the update. The lookup's
    //   busy back-off reuses `rec_attempts` / `rec_next_at` (tagged rows never used them).
    static let migration5: String = """
        ALTER TABLE track ADD COLUMN isrc TEXT;
        ALTER TABLE track ADD COLUMN enriched_at INTEGER;
        """

    // Migration 6 (slice 5.3a): track ratings ("Mi piace" / "Non mi piace").
    // - `track.rating` is 1 (liked), -1 (disliked) or 0 (no opinion, the default of every existing row). ADD COLUMN
    //   with NOT NULL needs a non-NULL default, and a CHECK on an added column is tested against the existing rows
    //   (the default 0 passes); both work on a STRICT table.
    // - `track.rated_at` (ms) is the time of the last rating change, clearing included; NULL = never rated.
    // - The partial index holds only rated rows (most tracks are never rated), so `ratings()` reads a few index
    //   entries and is covered by the index. The reading query must repeat `rating <> 0` for the planner to use it.
    // - The rating is a column of the track row and nothing else rewrites it: writes that change a track update the
    //   row in place, so a rating survives metadata edits, recognition and album merges. Deleting the track deletes
    //   the rating with it.
    static let migration6: String = """
        ALTER TABLE track ADD COLUMN rating INTEGER NOT NULL DEFAULT 0 CHECK (rating IN (-1, 0, 1));
        ALTER TABLE track ADD COLUMN rated_at INTEGER;
        CREATE INDEX track_rated ON track(rating, id) WHERE rating <> 0;
        """

    // Migration 7 (slice 6.0, ADR 0035 #5b): how the user confirmed a track.
    // - `track.confirmed_by` is a `RecognitionConfirmation` raw value, NULL unless `rec_state` is 'user_confirmed'
    //   (and for confirmations made before this migration that cannot be told).
    // - The backfill reads the candidates kept by a confirmation: the applied recording is the first candidate's or
    //   another's. Candidates without an ID (iTunes) are told apart by title and artist, and only when a single one
    //   fits; anything doubtful stays NULL. A typed, folder or remembered confirmation kept no candidates and stays NULL.
    static let migration7: String = """
        ALTER TABLE track ADD COLUMN confirmed_by TEXT;
        UPDATE track SET confirmed_by = CASE
            WHEN EXISTS (
                SELECT 1 FROM recognition_candidate c WHERE c.track_id = track.id AND c.rank = 0
                  AND c.recording_mbid = track.recording_mbid
            ) THEN 'top'
            WHEN EXISTS (
                SELECT 1 FROM recognition_candidate c WHERE c.track_id = track.id AND c.rank > 0
                  AND c.recording_mbid = track.recording_mbid
            ) THEN 'other'
            WHEN track.recording_mbid IS NULL AND (
                SELECT count(*) = 1 AND min(c.rank) = 0 FROM recognition_candidate c
                WHERE c.track_id = track.id AND c.recording_mbid IS NULL AND c.title = track.title
                  AND c.artist = (SELECT a.name FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
                                  WHERE ta.track_id = track.id ORDER BY ta.position LIMIT 1)
            ) THEN 'top'
        END
        WHERE rec_state = 'user_confirmed';
        """

    // Migration 8 (slice 6.1, ADR 0045): the catalog tracklist of an album.
    // - `album_tracklist`: the last answer for an album. `release_mbid` NULL = the catalog had nothing usable (a miss
    //   is remembered too). `release_group_mbid` is the group the answer is about (NULL: a miss of a search by name).
    //   When `album.mbid` is set and is another one, the answer belongs to an older reading of the album and is
    //   ignored. A group found by name stays here and never becomes `album.mbid`, which decides covers and enrichment.
    // - `fetched_at` is when the question was asked: a track that changed after that was not part of it.
    // - `album_catalog_track`: the tracks of the chosen edition, in order. They are not library tracks: nothing plays
    //   them and no list or search reads them.
    // - Both go away with the album.
    static let migration8: String = """
        CREATE TABLE album_tracklist (
            album_id            INTEGER PRIMARY KEY REFERENCES album(id) ON DELETE CASCADE,
            release_group_mbid  TEXT,
            release_mbid        TEXT,
            fetched_at          INTEGER NOT NULL
        ) STRICT;

        CREATE TABLE album_catalog_track (
            album_id        INTEGER NOT NULL REFERENCES album_tracklist(album_id) ON DELETE CASCADE,
            position        INTEGER NOT NULL,
            disc_no         INTEGER NOT NULL,
            track_no        INTEGER NOT NULL,
            title           TEXT    NOT NULL,
            artist          TEXT,
            length_ms       INTEGER,
            recording_mbid  TEXT,
            PRIMARY KEY (album_id, position)
        ) STRICT, WITHOUT ROWID;
        """

    // Migration 9 (slice 6.2, ADR 0045): the last answer about an artist's photo.
    // - `artist_mbid` NULL = nobody could be identified; `file_name` NULL = no photo (both misses are remembered).
    //   The identity stays here: `artist.mbid` is not written, as for the album groups found by name.
    // - `file_name` is a file of Library/Artists: a cache, not in the backup, so the row can outlive its file.
    // - `asked_at` is when the photo was asked for, `identified_at` when the artist was last identified (more often: at
    //   every change of the artist's recognized tracks). The row goes away with the artist.
    static let migration9: String = """
        CREATE TABLE artist_image (
            artist_id      INTEGER PRIMARY KEY REFERENCES artist(id) ON DELETE CASCADE,
            artist_mbid    TEXT,
            file_name      TEXT,
            author         TEXT,
            license        TEXT,
            page_url       TEXT,
            asked_at       INTEGER NOT NULL,
            identified_at  INTEGER NOT NULL
        ) STRICT;
        """

    // Migration 10 (slice 6.3, ADR 0046): the lyrics of a track, or the memory of a miss.
    // - `kind` is `LyricsKind`: 0 none found, 1 untimed, 2 timed, 3 instrumental, 4 taken away by the user.
    // - `synced` is the LRC text as received, `offset_ms` the user's correction (positive = later).
    // - The row goes away with the track, and into the backup with the database.
    static let migration10: String = """
        CREATE TABLE track_lyrics (
            track_id   INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
            kind       INTEGER NOT NULL CHECK (kind BETWEEN 0 AND 4),
            synced     TEXT,
            plain      TEXT,
            offset_ms  INTEGER NOT NULL DEFAULT 0,
            asked_at   INTEGER NOT NULL
        ) STRICT;
        """

    // Migration 11 (ADR 0045 #7): the user's word on an artist's photo; without a row, the automatic one.
    // - `file_name` is a file of Library/Covers (so the backup carries it), NULL when no photo is wanted.
    // - Apart from `artist_image`: a new automatic answer never touches it, and taking it back finds that answer again.
    static let migration11: String = """
        CREATE TABLE artist_photo_choice (
            artist_id  INTEGER PRIMARY KEY REFERENCES artist(id) ON DELETE CASCADE,
            file_name  TEXT,
            chosen_at  INTEGER NOT NULL
        ) STRICT;
        """

    // Migration 12 (ADR 0046): the song a text was found for (`LyricsSong.key`); NULL = stored before this column.
    // The misses are void: the search finds more now, and they would wait two weeks for it.
    static let migration12: String = """
        ALTER TABLE track_lyrics ADD COLUMN song TEXT;
        UPDATE track_lyrics SET asked_at = 0 WHERE kind = 0;
        """

    // Migration 13 (slice 7.0, ADR 0048 #4): one row per listen or skip.
    // - `is_listen` is 1 for a listen, 0 for a skip. `heard_ms` is the sound really played; it grows until the track is
    //   left.
    // - The row goes away with the track, and into the backup with the database.
    // - The index serves that cascade (without it every deleted track scans the table). None on `started_at`: the
    //   automatic playlists read every event.
    static let migration13: String = """
        CREATE TABLE play_event (
            id          INTEGER PRIMARY KEY,
            track_id    INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            started_at  INTEGER NOT NULL,
            heard_ms    INTEGER NOT NULL CHECK (heard_ms >= 0),
            is_listen   INTEGER NOT NULL CHECK (is_listen IN (0, 1))
        ) STRICT;
        CREATE INDEX play_event_by_track ON play_event(track_id);
        """

    // Migration 14 (slice 7.2, ADR 0048 #6 and #7): the user's playlists.
    // - `playlist.cover_file` is the user's own picture, a file of Library/Covers (so the backup carries it); NULL = the
    //   collage of the album covers. `updated_at` is the time of the last edit, the order of the list.
    // - `playlist_item`: a track is in a playlist once (the primary key). `position` gives the order and may have gaps.
    //   Its index is not UNIQUE, because a reorder passes through equal positions.
    // - An item goes away with its playlist and with its track; `playlist_item_by_track` serves the second cascade.
    static let migration14: String = """
        CREATE TABLE playlist (
            id          INTEGER PRIMARY KEY,
            name        TEXT    NOT NULL,
            cover_file  TEXT,
            created_at  INTEGER NOT NULL,
            updated_at  INTEGER NOT NULL
        ) STRICT;

        CREATE TABLE playlist_item (
            playlist_id  INTEGER NOT NULL REFERENCES playlist(id) ON DELETE CASCADE,
            track_id     INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            position     INTEGER NOT NULL,
            PRIMARY KEY (playlist_id, track_id)
        ) STRICT, WITHOUT ROWID;
        CREATE INDEX playlist_item_by_position ON playlist_item(playlist_id, position);
        CREATE INDEX playlist_item_by_track ON playlist_item(track_id);
        """

    // Migration 15 (slices 7.3 and 7.4, ADR 0049 and 0050): the measured loudness, and the time index of the statistics.
    // - `track_loudness`: one row per measured track. `lufs` NULL = measured with nothing to say (silence, a file that
    //   cannot be read), so it is not measured again. `peak` is the linear sample peak, 1 = full scale; NULL = unknown.
    // - The row goes away with the track, and into the backup with the database.
    // - Unused from slice 10.1 to 10.6d; even volume is back since 10.6e (ADR 0067).
    // - `play_event_by_start`: the statistics sum the time heard once per bar of their chart. Without the index every
    //   bar scans the whole table (6 ms each with 50,000 events); with it all the bars together read each event once,
    //   and a week reads only its own events.
    static let migration15: String = """
        CREATE TABLE track_loudness (
            track_id     INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
            lufs         REAL,
            peak         REAL,
            measured_at  INTEGER NOT NULL
        ) STRICT;

        CREATE INDEX play_event_by_start ON play_event(started_at);
        """

    // Migration 16 (slice 8.3, ADR 0053): where a track added from "Scopri" comes from.
    // - `item_id` is the item on the Internet Archive, `file_name` the path inside it, `author` the artist of the record,
    //   `license_url` the address of its Creative Commons licence.
    // - The same bytes may be in two records, so the key holds the record too.
    // - The rows go away with the track, and into the backup with the database. `track_origin_by_item` answers "is this
    //   record in the library".
    static let migration16: String = """
        CREATE TABLE track_origin (
            track_id     INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            item_id      TEXT    NOT NULL,
            file_name    TEXT    NOT NULL,
            author       TEXT    NOT NULL,
            license_url  TEXT    NOT NULL,
            added_at     INTEGER NOT NULL,
            PRIMARY KEY (track_id, item_id, file_name)
        ) STRICT, WITHOUT ROWID;
        CREATE INDEX track_origin_by_item ON track_origin(item_id);
        """

    // Migration 17 (slice 9.1, ADR 0056): the ID of a deleted track, album or artist is never given again.
    // - Without `AUTOINCREMENT` SQLite gives the highest ID again once its row is gone, and the app remembers IDs outside the
    //   database: the stored queue, a page of tracks being recognized or measured, the albums an import has finished.
    // - `id_floor` holds the highest ID ever deleted; `LibraryStore.newID` starts above it. A trigger, so that every way a
    //   row can go is covered. `AUTOINCREMENT` itself would need the three tables to be built again.
    static let migration17: String = """
        CREATE TABLE id_floor (
            name   TEXT    PRIMARY KEY,
            value  INTEGER NOT NULL
        ) STRICT, WITHOUT ROWID;
        INSERT INTO id_floor (name, value) VALUES ('track', 0), ('album', 0), ('artist', 0);

        CREATE TRIGGER track_id_floor AFTER DELETE ON track BEGIN
            UPDATE id_floor SET value = old.id WHERE name = 'track' AND value < old.id;
        END;
        CREATE TRIGGER album_id_floor AFTER DELETE ON album BEGIN
            UPDATE id_floor SET value = old.id WHERE name = 'album' AND value < old.id;
        END;
        CREATE TRIGGER artist_id_floor AFTER DELETE ON artist BEGIN
            UPDATE id_floor SET value = old.id WHERE name = 'artist' AND value < old.id;
        END;
        """

    // Migration 18 (slice 10.6b, ADR 0064): the cut of a track, two instants of its file (`TrackTrim`).
    // - NULL = that side is not cut: the file's own edge. `duration_ms` stays the length of the file.
    // - The CHECKs refuse what `TrackTrim` never holds. A cut beyond the end of the file is allowed: `TrackTrim` stops at
    //   the real end.
    // - Like the rating, the cut stays in the track row: metadata edits and recognition leave it, deleting the track takes
    //   it away, the backup carries it.
    static let migration18: String = """
        ALTER TABLE track ADD COLUMN trim_start_ms INTEGER CHECK (trim_start_ms > 0);
        ALTER TABLE track ADD COLUMN trim_end_ms INTEGER CHECK (trim_end_ms > COALESCE(trim_start_ms, 0));
        """

    // Migration 19 (slice 10.6d, ADR 0066): the producers, and who is really a guest.
    // - `track_artist` is built again because a CHECK cannot be changed. Nothing refers to it (no foreign key, trigger or
    //   view), and the migrator has the foreign keys off meanwhile. Its index goes with the old table.
    // - Until now 'featured' was every artist after the first, a duet partner too: those rows become 'primary'.
    // - An artist may be twice on a track, as performer and as producer: whatever counts tracks counts distinct ones.
    // - `name_alias.roles` goes with `all_artists`, one `ArtistRole` per name, joined the same way.
    //   `recognition_candidate.guests` holds the names of `all_artists` that the catalogue credits after a "feat.". NULL
    //   (every row of before) = everybody 'primary'.
    static let migration19: String = """
        CREATE TABLE track_artist_new (
            track_id   INTEGER NOT NULL REFERENCES track(id)  ON DELETE CASCADE,
            artist_id  INTEGER NOT NULL REFERENCES artist(id) ON DELETE CASCADE,
            role       TEXT    NOT NULL CHECK (role IN ('primary', 'featured', 'producer')),
            position   INTEGER NOT NULL,
            PRIMARY KEY (track_id, position)
        ) STRICT;
        INSERT INTO track_artist_new (track_id, artist_id, role, position)
            SELECT track_id, artist_id, 'primary', position FROM track_artist ORDER BY track_id, position;
        DROP TABLE track_artist;
        ALTER TABLE track_artist_new RENAME TO track_artist;
        CREATE INDEX track_artist_by_artist ON track_artist(artist_id);

        ALTER TABLE name_alias ADD COLUMN roles TEXT;
        ALTER TABLE recognition_candidate ADD COLUMN guests TEXT;
        """
}
