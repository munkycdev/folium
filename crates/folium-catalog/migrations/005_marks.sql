-- What the photographer says about photos: stars, flags, keywords, the Lightbox and
-- pinned views. All of it is about captures. Nothing here says anything about a file.

-- The word given to each capture. The two files of a pair keep their own, so that
-- separating them loses nothing.
CREATE TABLE marks (
    capture_id INTEGER PRIMARY KEY REFERENCES captures,
    rating     INTEGER NOT NULL DEFAULT 0 CHECK (rating BETWEEN 0 AND 5),
    flagged    INTEGER NOT NULL DEFAULT 0 CHECK (flagged IN (0, 1)),
    -- In the Lightbox.
    gathered   INTEGER NOT NULL DEFAULT 0 CHECK (gathered IN (0, 1)),
    changed_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- What the grid shows for a capture and its companions together. marks stays the
-- evidence.
ALTER TABLE captures ADD COLUMN rating INTEGER NOT NULL DEFAULT 0;
ALTER TABLE captures ADD COLUMN flagged INTEGER NOT NULL DEFAULT 0;
ALTER TABLE captures ADD COLUMN gathered INTEGER NOT NULL DEFAULT 0;
CREATE INDEX captures_by_rating ON captures (rating DESC, captured DESC, id DESC)
    WHERE lead_id IS NULL;
CREATE INDEX captures_flagged ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND flagged;
CREATE INDEX captures_gathered ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND gathered;

CREATE TABLE keywords (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE
) STRICT;
-- A keyword that was taken off stays as a row that says so.
CREATE TABLE capture_keywords (
    capture_id INTEGER NOT NULL REFERENCES captures,
    keyword_id INTEGER NOT NULL REFERENCES keywords,
    present    INTEGER NOT NULL DEFAULT 1 CHECK (present IN (0, 1)),
    changed_at INTEGER NOT NULL DEFAULT (unixepoch()),
    PRIMARY KEY (capture_id, keyword_id)
) STRICT;
CREATE INDEX captures_by_keyword ON capture_keywords (keyword_id, capture_id) WHERE present;

-- A view of the library to come back to, in the words of the app that saved it.
CREATE TABLE pins (
    id         INTEGER PRIMARY KEY,
    name       TEXT NOT NULL,
    view       TEXT NOT NULL,
    put_away   INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

CREATE TRIGGER keep_marks BEFORE DELETE ON marks BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_keywords BEFORE DELETE ON keywords BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_capture_keywords BEFORE DELETE ON capture_keywords BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_pins BEFORE DELETE ON pins BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- Seconds of a video.
ALTER TABLE assets ADD COLUMN duration REAL;
