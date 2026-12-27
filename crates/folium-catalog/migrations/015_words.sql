-- When something was said about a photo, for each word apart. A new version of a file takes over
-- what was said about the old one, unless something else was said about it since (ADR 022).
-- Nothing if nobody ever said it.
ALTER TABLE marks ADD COLUMN rated_at INTEGER;
ALTER TABLE marks ADD COLUMN judged_at INTEGER;
ALTER TABLE marks ADD COLUMN gathered_at INTEGER;
UPDATE marks SET
    rated_at = CASE WHEN rating > 0 THEN changed_at END,
    judged_at = CASE WHEN flagged OR rejected THEN changed_at END,
    gathered_at = CASE WHEN gathered THEN changed_at END;

-- What was said about one photo in all collections.
CREATE INDEX choices_by_capture ON collection_choices (capture_id);
