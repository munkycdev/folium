-- What was painted on a photo in Edit (ADR 036). A state of `edits` names the strokes that it has, so
-- each one is stored once, however many steps follow. Its number is a random one from the page.
-- Rows are only added, and one that no state names any more stays.
--
-- `points` is a list in JSON: right, down, right, down and so on, in hundred-thousandths of the width of
-- the photo as it was held. The radius counts in the same.
CREATE TABLE strokes (
    id         INTEGER PRIMARY KEY CHECK (id > 0),
    asset_id   INTEGER NOT NULL REFERENCES assets,
    radius     INTEGER NOT NULL CHECK (radius > 0),
    softness   INTEGER NOT NULL CHECK (softness BETWEEN 0 AND 100),
    strength   INTEGER NOT NULL CHECK (strength BETWEEN 1 AND 100),
    takes_away INTEGER NOT NULL CHECK (takes_away IN (0, 1)),
    points     TEXT NOT NULL CHECK (json_array_length(points) BETWEEN 2 AND 1000
                                    AND json_array_length(points) % 2 = 0),
    made_at    INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX strokes_by_asset ON strokes (asset_id);

CREATE TRIGGER keep_strokes BEFORE DELETE ON strokes BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_strokes BEFORE UPDATE ON strokes BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
