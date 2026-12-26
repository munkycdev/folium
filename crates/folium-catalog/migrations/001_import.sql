-- Vocabulary follows ADR 002. An asset is a distinct file by content. A copy is
-- one occurrence of it, on a source or on the archive.

CREATE TABLE sources (
    id          INTEGER PRIMARY KEY,
    identity    TEXT NOT NULL UNIQUE,
    label       TEXT NOT NULL,
    first_seen  INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

CREATE TABLE assets (
    id          INTEGER PRIMARY KEY,
    sha256      TEXT NOT NULL,
    size        INTEGER NOT NULL,
    first_seen  INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (sha256, size)
) STRICT;

-- One row per file revision seen on a source. A changed file is a new row, so
-- the earlier observation survives.
CREATE TABLE source_copies (
    id          INTEGER PRIMARY KEY,
    source_id   INTEGER NOT NULL REFERENCES sources,
    path        TEXT NOT NULL,
    size        INTEGER NOT NULL,
    modified    INTEGER NOT NULL,
    captured    TEXT,
    asset_id    INTEGER NOT NULL REFERENCES assets,
    first_seen  INTEGER NOT NULL DEFAULT (unixepoch()),
    last_seen   INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (source_id, path, size, modified, asset_id)
) STRICT;

CREATE TABLE batches (
    id          INTEGER PRIMARY KEY,
    source_id   INTEGER NOT NULL REFERENCES sources,
    scope       TEXT NOT NULL CHECK (scope IN ('everything', 'selection')),
    inventoried INTEGER NOT NULL DEFAULT 0,
    approved_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX batches_by_source ON batches (source_id, id);

CREATE TABLE batch_items (
    id          INTEGER PRIMARY KEY,
    batch_id    INTEGER NOT NULL REFERENCES batches,
    path        TEXT NOT NULL,
    size        INTEGER,
    modified    INTEGER,
    captured    TEXT,
    kind        TEXT NOT NULL,
    state       TEXT NOT NULL,
    asset_id    INTEGER REFERENCES assets,
    UNIQUE (batch_id, path)
) STRICT;
CREATE INDEX batch_items_by_state ON batch_items (batch_id, state, id);

-- Every attempt to create a file on an archive volume, recorded before the file
-- is created. Partial and damaged files stay listed, because they stay on disk.
CREATE TABLE archive_copies (
    id            INTEGER PRIMARY KEY,
    volume        TEXT NOT NULL,
    path          TEXT NOT NULL,
    asset_id      INTEGER NOT NULL REFERENCES assets,
    batch_item_id INTEGER REFERENCES batch_items,
    state         TEXT NOT NULL,
    created       INTEGER NOT NULL DEFAULT 0,
    planned_at    INTEGER NOT NULL DEFAULT (unixepoch()),
    verified_at   INTEGER
) STRICT;
CREATE INDEX archive_copies_by_asset ON archive_copies (volume, asset_id, state);
CREATE INDEX archive_copies_by_path ON archive_copies (volume, path);
CREATE INDEX archive_copies_by_item ON archive_copies (batch_item_id);

-- History outlives the code that writes it.
CREATE TRIGGER keep_sources BEFORE DELETE ON sources BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_assets BEFORE DELETE ON assets BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_source_copies BEFORE DELETE ON source_copies BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_batches BEFORE DELETE ON batches BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_batch_items BEFORE DELETE ON batch_items BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_archive_copies BEFORE DELETE ON archive_copies BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
