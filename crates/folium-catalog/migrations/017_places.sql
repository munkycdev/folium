-- Where photos were taken (ADR 025).

-- A place with a name from the list inside the app, or a square of a tenth of a degree without
-- one. The position is that of the place and not of any photo. "Forks" and "Near Forks" are two.
-- `version` is that of the list and rule that gave the name. `words` is what a search reads, in
-- small letters without accents, with a space before and after each word.
CREATE TABLE places (
    id        INTEGER PRIMARY KEY,
    name      TEXT NOT NULL,
    region    TEXT NOT NULL,
    country   TEXT NOT NULL,
    latitude  INTEGER NOT NULL,
    longitude INTEGER NOT NULL,
    near      INTEGER NOT NULL,
    version   INTEGER NOT NULL,
    words     TEXT NOT NULL,
    UNIQUE (latitude, longitude, near, name, region, country)
) STRICT;
CREATE TRIGGER keep_places BEFORE DELETE ON places BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- What reading a file showed: 0 could not tell, 1 no position, 2 a position, or nothing before it
-- was read for this. A position is in ten-millionths of a degree. `located_by` is the version of
-- the reader that tried last.
ALTER TABLE assets ADD COLUMN located INTEGER;
ALTER TABLE assets ADD COLUMN located_by INTEGER NOT NULL DEFAULT 0;
ALTER TABLE assets ADD COLUMN latitude INTEGER;
ALTER TABLE assets ADD COLUMN longitude INTEGER;
ALTER TABLE assets ADD COLUMN place_id INTEGER REFERENCES places;
CREATE INDEX assets_by_reader ON assets (located_by, id);

-- The same for a photo, derived from its files: 1 no position, 2 a position, or nothing if that
-- is not known.
ALTER TABLE captures ADD COLUMN located INTEGER;
ALTER TABLE captures ADD COLUMN latitude INTEGER;
ALTER TABLE captures ADD COLUMN longitude INTEGER;
ALTER TABLE captures ADD COLUMN place_id INTEGER REFERENCES places;
CREATE INDEX captures_by_place ON captures (place_id, captured)
    WHERE place_id IS NOT NULL AND lead_id IS NULL AND departed IS NULL;
CREATE INDEX captures_without_place ON captures (captured DESC, id DESC)
    WHERE located = 1 AND lead_id IS NULL AND departed IS NULL;

-- The photo has the position of its own file before that of a companion, and of one that is at
-- hand before one that is gone. Only if every picture and video at hand says that it has none,
-- the photo has none.
CREATE TRIGGER note_place AFTER UPDATE OF located, latitude, longitude, place_id, departed, photo_id
    ON assets
WHEN new.located IS NOT NULL OR old.located IS NOT NULL OR new.photo_id IS NOT old.photo_id
    OR new.departed IS NOT old.departed
BEGIN
    UPDATE captures SET (latitude, longitude, place_id) = (
            SELECT a.latitude, a.longitude, a.place_id FROM assets a
            WHERE a.photo_id = captures.id AND a.located = 2
            ORDER BY a.departed IS NOT NULL, a.capture_id <> captures.id, a.id LIMIT 1),
        located = (SELECT CASE WHEN max(a.located) = 2 THEN 2
                WHEN min(coalesce(a.located, 0)) FILTER (WHERE a.kind & 7 AND (a.departed IS NULL
                    OR NOT EXISTS (SELECT 1 FROM assets o WHERE o.photo_id = captures.id
                        AND o.departed IS NULL AND o.kind & 7))) = 1 THEN 1 END
            FROM assets a WHERE a.photo_id = captures.id)
    WHERE id IN (new.photo_id, old.photo_id);
END;
