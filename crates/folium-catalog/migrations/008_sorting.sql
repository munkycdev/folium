-- A reversible word against a photo while a shoot is sorted. It hides nothing, and no file
-- is touched or treated differently for it.
ALTER TABLE marks ADD COLUMN rejected INTEGER NOT NULL DEFAULT 0 CHECK (rejected IN (0, 1));
ALTER TABLE captures ADD COLUMN rejected INTEGER NOT NULL DEFAULT 0;
CREATE INDEX captures_rejected ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND rejected;
