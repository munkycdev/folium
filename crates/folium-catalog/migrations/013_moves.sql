-- Two moves on the archive drive, and putting back (ADR 020).

-- Everything that somebody asked for at once, so that all of it can be put back at once.
CREATE TABLE move_requests (
    id       INTEGER PRIMARY KEY,
    kind     TEXT NOT NULL CHECK (kind IN ('aside', 'dated', 'back')),
    asked_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE TRIGGER keep_move_requests BEFORE DELETE ON move_requests BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- Every move, written down before it happens. While one is 'planned' nobody knows for certain
-- where its file is. 'returned' means that the file is where it was before.
CREATE TABLE moves (
    id             INTEGER PRIMARY KEY,
    volume         TEXT NOT NULL,
    kind           TEXT NOT NULL CHECK (kind IN ('aside', 'dated', 'back')),
    request_id     INTEGER NOT NULL REFERENCES move_requests,
    copy_id        INTEGER NOT NULL REFERENCES archive_copies,
    from_path      TEXT NOT NULL,
    to_path        TEXT NOT NULL,
    size           INTEGER NOT NULL,
    modified       INTEGER NOT NULL,
    -- For a duplicate: the identical file that stayed, and its date.
    stays          TEXT,
    stays_modified INTEGER,
    state          TEXT NOT NULL DEFAULT 'planned'
        CHECK (state IN ('planned', 'moved', 'left', 'unclear', 'damaged', 'returned')),
    planned_at     INTEGER NOT NULL DEFAULT (unixepoch()),
    ended_at       INTEGER
) STRICT;
CREATE INDEX moves_open ON moves (volume, id) WHERE state = 'planned';
CREATE INDEX moves_by_copy ON moves (copy_id, id);
CREATE TRIGGER keep_moves BEFORE DELETE ON moves BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- What somebody said about the date of a photo that has none of its own. While it is open, its
-- files leave the folder for undated photos as soon as they can.
CREATE TABLE given_dates (
    capture_id INTEGER PRIMARY KEY REFERENCES captures,
    -- Empty if it was taken back.
    day        TEXT,
    -- The time, if somebody knows it.
    time       TEXT,
    origin     TEXT NOT NULL CHECK (origin IN ('typed', 'name')),
    open       INTEGER NOT NULL CHECK (open IN (0, 1)),
    request_id INTEGER NOT NULL REFERENCES move_requests,
    -- The look during which it was tried last.
    tried_in   INTEGER REFERENCES scans,
    given_at   INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX given_dates_open ON given_dates (capture_id) WHERE open;
CREATE TRIGGER keep_given_dates BEFORE DELETE ON given_dates BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- Suggestions that somebody does not want: identical files that all stay where they are, and
-- dates that Folium found and that are wrong.
ALTER TABLE assets ADD COLUMN keep_all INTEGER NOT NULL DEFAULT 0;
ALTER TABLE captures ADD COLUMN keep_undated INTEGER NOT NULL DEFAULT 0;

-- A file in the folder for duplicates never counts as a copy, because that folder is there to be
-- cleaned. It is 'aside' while it is there and 'gone' after that, and neither is a loss.
UPDATE archive_copies SET state = CASE WHEN state IN ('verified', 'found-identical')
        THEN 'aside' ELSE 'gone' END, loss = NULL, lost_in = NULL
    WHERE folium_aside(path)
    AND state IN ('verified', 'found-identical', 'changed', 'missing', 'replaced');
-- So it does not answer for a file that was lost outside.
UPDATE archive_copies SET loss = 'open' WHERE loss = 'found' AND NOT EXISTS
    (SELECT 1 FROM archive_copies v WHERE v.asset_id = archive_copies.asset_id
     AND v.volume = archive_copies.volume AND v.state IN ('verified', 'found-identical'));
-- What lies beside a file, whatever the capitals in its name.
CREATE INDEX archive_copies_by_name ON archive_copies (volume, lower(path));
CREATE INDEX drive_files_by_name ON drive_files (volume, lower(path));
CREATE INDEX archive_copies_aside ON archive_copies (volume, asset_id) WHERE state = 'aside';
