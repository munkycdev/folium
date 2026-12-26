-- What the archive drive showed when it was last listed, one row for each media
-- file (ADR 018). A row whose look is older than the latest is about a file that is
-- no longer there. archive_copies stays the history of what Folium knew of a copy.
CREATE TABLE drive_files (
    volume     TEXT NOT NULL,
    path       TEXT NOT NULL,
    size       INTEGER NOT NULL,
    modified   INTEGER NOT NULL,
    -- An unfinished or damaged copy is never read as a photo.
    incomplete INTEGER NOT NULL DEFAULT 0,
    look       INTEGER NOT NULL REFERENCES scans,
    -- The content, once it was read at this size and date.
    asset_id   INTEGER REFERENCES assets,
    head       TEXT,
    -- The look during which it was last read.
    proven     INTEGER REFERENCES scans,
    -- Why it could not be read.
    problem    TEXT,
    PRIMARY KEY (volume, path)
) STRICT;
CREATE INDEX drive_files_by_asset ON drive_files (asset_id) WHERE asset_id IS NOT NULL;
CREATE INDEX drive_files_unread ON drive_files (volume, path)
    WHERE asset_id IS NULL AND problem IS NULL AND NOT incomplete;
CREATE INDEX drive_files_unread_by_size ON drive_files (volume, size, head, path)
    WHERE asset_id IS NULL AND problem IS NULL AND NOT incomplete;

-- What an earlier scan read is still known. A copy that Folium wrote has no date
-- yet, so the first look reads it again.
INSERT INTO drive_files (volume, path, size, modified, look, asset_id)
SELECT c.volume, c.path, a.size, c.modified, c.last_scan, c.asset_id
FROM archive_copies c JOIN assets a ON a.id = c.asset_id
WHERE c.modified IS NOT NULL AND c.last_scan IS NOT NULL
    AND c.state IN ('verified', 'found-identical')
ON CONFLICT DO NOTHING;

-- The look that found a copy to be gone, unreadable, or replaced by other content.
ALTER TABLE archive_copies ADD COLUMN lost_in INTEGER REFERENCES scans;
-- What became of it: still 'open', 'found' elsewhere on the drive, or 'copied' again.
ALTER TABLE archive_copies ADD COLUMN loss TEXT
    CHECK (loss IN ('open', 'found', 'copied'));
UPDATE archive_copies SET loss = 'open' WHERE state IN ('missing', 'replaced');
CREATE INDEX archive_copies_lost ON archive_copies (volume, loss, lost_in, asset_id)
    WHERE loss IS NOT NULL;
-- How many losses the photographer knew of when they said: go on.
ALTER TABLE scans ADD COLUMN let_go INTEGER NOT NULL DEFAULT 0;
CREATE INDEX archive_copies_changed ON archive_copies (volume, path) WHERE state = 'changed';
-- Whether the listing met it, and not the reading of a file.
ALTER TABLE scan_problems ADD COLUMN listed INTEGER NOT NULL DEFAULT 0;

CREATE TRIGGER keep_drive_files BEFORE DELETE ON drive_files BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
-- A lost copy is looked for among the items that once brought it.
CREATE INDEX batch_items_by_asset ON batch_items (asset_id) WHERE asset_id IS NOT NULL;
