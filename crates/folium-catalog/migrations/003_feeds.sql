-- Connected sources: cloud drives, export folders and selections (ADR 006). Their
-- files queue as batch items with a remote name, one batch per page.

CREATE TABLE feeds (
    source_id  INTEGER PRIMARY KEY REFERENCES sources,
    provider   TEXT NOT NULL,
    -- 'whole' lists everything it holds. 'partial' never says what is left out.
    scope      TEXT NOT NULL CHECK (scope IN ('whole', 'partial')),
    connected  INTEGER NOT NULL DEFAULT 1,
    -- Where the listing continues, or NULL for the top.
    cursor     TEXT,
    -- Counts listings from the top. Until one reaches its end, it proves nothing
    -- about the files that it did not mention.
    round      INTEGER NOT NULL DEFAULT 1,
    round_open INTEGER NOT NULL DEFAULT 1,
    due        INTEGER NOT NULL DEFAULT 1,
    failure    TEXT,
    checked_at INTEGER
) STRICT;

-- The latest word of each source on each file. Earlier revisions stay in
-- source_copies once read, and in batch_items.
CREATE TABLE feed_files (
    id         INTEGER PRIMARY KEY,
    source_id  INTEGER NOT NULL REFERENCES feeds,
    remote     TEXT NOT NULL,
    path       TEXT NOT NULL,
    size       INTEGER NOT NULL,
    modified   INTEGER NOT NULL,
    companion  TEXT,
    provenance TEXT,
    -- Why the original cannot be fetched, if it cannot.
    withheld   TEXT,
    available  INTEGER NOT NULL DEFAULT 1,
    round      INTEGER NOT NULL,
    asset_id   INTEGER REFERENCES assets,
    UNIQUE (source_id, remote)
) STRICT;
CREATE INDEX feed_files_by_path ON feed_files (source_id, path);
CREATE INDEX feed_files_by_companion ON feed_files (source_id, companion) WHERE companion IS NOT NULL;

CREATE TABLE delivery_parts (
    id         INTEGER PRIMARY KEY,
    source_id  INTEGER NOT NULL REFERENCES feeds,
    delivery   TEXT NOT NULL,
    part       INTEGER NOT NULL,
    parts      INTEGER NOT NULL,
    arrived_at INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (source_id, delivery, part)
) STRICT;

-- A source that no longer has a file. The record of it stays.
ALTER TABLE source_copies ADD COLUMN available INTEGER NOT NULL DEFAULT 1;
-- Shared by the still and the motion of a Live Photo, and by their edits.
ALTER TABLE assets ADD COLUMN live_photo TEXT;
CREATE INDEX assets_by_live_photo ON assets (live_photo) WHERE live_photo IS NOT NULL;
ALTER TABLE batch_items ADD COLUMN remote TEXT;
CREATE INDEX batch_items_to_fetch ON batch_items (id) WHERE state = 'pending' AND remote IS NOT NULL;
CREATE INDEX batch_items_by_remote ON batch_items (remote) WHERE remote IS NOT NULL;

CREATE TRIGGER keep_feeds BEFORE DELETE ON feeds BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_feed_files BEFORE DELETE ON feed_files BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_delivery_parts BEFORE DELETE ON delivery_parts BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
