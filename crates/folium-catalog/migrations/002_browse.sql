-- Tells this catalog's recovery points apart from another's.
CREATE TABLE catalog_identity (id TEXT NOT NULL) STRICT;
INSERT INTO catalog_identity (id) VALUES (lower(hex(randomblob(16))));

-- A capture is one shutter release or recording (ADR 002). Every asset starts in
-- a capture of its own. Pairing points one capture at another and is undone by
-- clearing that pointer, so nothing about either file is lost.
CREATE TABLE captures (
    id        INTEGER PRIMARY KEY,
    -- Local camera time, or '' when unknown, which sorts after every date.
    captured  TEXT NOT NULL,
    -- Kinds of its files, including paired ones: 1 raw, 2 image, 4 video, 8 other.
    kinds     INTEGER NOT NULL,
    lead_id   INTEGER REFERENCES captures
) STRICT;

ALTER TABLE assets ADD COLUMN capture_id INTEGER REFERENCES captures;
ALTER TABLE assets ADD COLUMN name TEXT NOT NULL DEFAULT '';
ALTER TABLE assets ADD COLUMN kind INTEGER NOT NULL DEFAULT 8;
-- A volume known to hold a verified copy, kept by the triggers below so that
-- gaps can be found without reading every copy. archive_copies stays the evidence.
ALTER TABLE assets ADD COLUMN archived_on TEXT;
-- What the file says about itself.
ALTER TABLE assets ADD COLUMN camera TEXT;
ALTER TABLE assets ADD COLUMN lens TEXT;
ALTER TABLE assets ADD COLUMN width INTEGER;
ALTER TABLE assets ADD COLUMN height INTEGER;
ALTER TABLE assets ADD COLUMN exposure REAL;
ALTER TABLE assets ADD COLUMN aperture REAL;
ALTER TABLE assets ADD COLUMN iso INTEGER;
ALTER TABLE assets ADD COLUMN focal_length REAL;
-- Where a RAW holds a JPEG rendering of itself.
ALTER TABLE assets ADD COLUMN embedded_at INTEGER;
ALTER TABLE assets ADD COLUMN embedded_size INTEGER;
-- NULL until a thumbnail was tried, then 1 for ready or 0 for impossible.
ALTER TABLE assets ADD COLUMN thumbnail INTEGER;

-- Each scan of a drive and what it covered. One without an end was interrupted,
-- so it proves nothing about files it did not meet.
CREATE TABLE scans (
    id           INTEGER PRIMARY KEY,
    volume       TEXT NOT NULL,
    started      INTEGER NOT NULL DEFAULT (unixepoch()),
    ended        INTEGER,
    -- Where to continue.
    after        TEXT,
    -- Copies recorded later than this were made while the scan ran.
    known_copies INTEGER NOT NULL,
    media        INTEGER NOT NULL DEFAULT 0,
    other        INTEGER NOT NULL DEFAULT 0,
    incomplete   INTEGER NOT NULL DEFAULT 0,
    unreadable   INTEGER NOT NULL DEFAULT 0
) STRICT;
CREATE INDEX scans_by_volume ON scans (volume, id);
CREATE TABLE scan_problems (
    id      INTEGER PRIMARY KEY,
    scan_id INTEGER NOT NULL REFERENCES scans,
    path    TEXT NOT NULL,
    reason  TEXT NOT NULL
) STRICT;
CREATE INDEX scan_problems_by_scan ON scan_problems (scan_id, path);
ALTER TABLE archive_copies ADD COLUMN modified INTEGER;
ALTER TABLE archive_copies ADD COLUMN last_scan INTEGER REFERENCES scans;

-- Suggestions and the photographer's answers. An answer outlives rescans.
CREATE TABLE pairings (
    id         INTEGER PRIMARY KEY,
    lead_id    INTEGER NOT NULL REFERENCES captures,
    other_id   INTEGER NOT NULL REFERENCES captures,
    basis      TEXT NOT NULL,
    decision   TEXT NOT NULL CHECK (decision IN ('suggested', 'together', 'separate')),
    -- Who decided: Folium by rule, or the photographer.
    decided_by TEXT NOT NULL DEFAULT 'rule' CHECK (decided_by IN ('rule', 'photographer')),
    changed_at INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (lead_id, other_id)
) STRICT;

-- Substring search on file names, by asset.
CREATE VIRTUAL TABLE asset_names USING fts5 (name, content = '', tokenize = 'trigram');

-- Files recorded by the first schema.
UPDATE assets SET
    name = coalesce(
        (SELECT path FROM source_copies WHERE asset_id = assets.id ORDER BY id LIMIT 1),
        (SELECT path FROM archive_copies WHERE asset_id = assets.id ORDER BY id LIMIT 1), '');
UPDATE assets SET kind = folium_kind(name),
    archived_on = (SELECT volume FROM archive_copies WHERE asset_id = assets.id
        AND state IN ('verified', 'found-identical') LIMIT 1);
INSERT INTO captures (id, captured, kinds)
    SELECT id, coalesce((SELECT min(captured) FROM source_copies WHERE asset_id = assets.id), ''), kind
    FROM assets;
UPDATE assets SET capture_id = id;
INSERT INTO asset_names (rowid, name) SELECT id, name FROM assets;

CREATE INDEX captures_by_time ON captures (captured, id, kinds) WHERE lead_id IS NULL;
CREATE INDEX pairings_to_answer ON pairings (id) WHERE decision = 'suggested';
CREATE INDEX pairings_by_other ON pairings (other_id);
CREATE INDEX captures_by_lead ON captures (lead_id) WHERE lead_id IS NOT NULL;
CREATE INDEX assets_by_capture ON assets (capture_id);
CREATE INDEX assets_without_thumbnail ON assets (archived_on, id) WHERE thumbnail IS NULL AND kind IN (1, 2);
CREATE INDEX assets_by_archive ON assets (archived_on);
CREATE INDEX archive_copies_by_state ON archive_copies (asset_id, state, volume);
CREATE INDEX source_copies_by_asset ON source_copies (asset_id);
CREATE INDEX source_copies_by_path ON source_copies (source_id, path);

CREATE TRIGGER keep_captures BEFORE DELETE ON captures BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_identity BEFORE DELETE ON catalog_identity BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_scans BEFORE DELETE ON scans BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_scan_problems BEFORE DELETE ON scan_problems BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_pairings BEFORE DELETE ON pairings BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

CREATE TRIGGER note_new_copy AFTER INSERT ON archive_copies
WHEN new.state IN ('verified', 'found-identical')
BEGIN UPDATE assets SET archived_on = new.volume WHERE id = new.asset_id; END;
-- A copy that stops being verified must reappear as a gap.
CREATE TRIGGER note_changed_copy AFTER UPDATE OF state ON archive_copies
BEGIN UPDATE assets SET archived_on = (SELECT volume FROM archive_copies
    WHERE asset_id = new.asset_id AND state IN ('verified', 'found-identical') LIMIT 1)
WHERE id = new.asset_id; END;
