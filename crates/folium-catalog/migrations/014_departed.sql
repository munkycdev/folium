-- Photos that were deleted at their source and that no other place has (ADR 022).

-- When Folium noticed that this file is gone. No place that Folium knows has it, and a source
-- said so. Nothing if it is somewhere, or if nobody knows. Nothing is worked out for what was
-- deleted before this column: no catalog had followed a source until then.
ALTER TABLE assets ADD COLUMN departed INTEGER;
-- The same for a photo, if all of its files are gone. A companion has an entry of its own.
ALTER TABLE captures ADD COLUMN departed INTEGER;

CREATE INDEX assets_departed ON assets (photo_id) WHERE departed IS NOT NULL;
CREATE INDEX assets_by_size ON assets (size, archived_on);
CREATE INDEX feed_files_unread_by_size ON feed_files (size) WHERE asset_id IS NULL AND available;
CREATE INDEX drive_files_unread_of_size ON drive_files (size) WHERE asset_id IS NULL;
CREATE INDEX captures_departed ON captures (captured DESC, id DESC) WHERE departed IS NOT NULL;

-- Every view leaves these photos out, so its index does.
DROP INDEX captures_by_time;
CREATE INDEX captures_by_time ON captures (captured, id, kinds) WHERE lead_id IS NULL AND departed IS NULL;
DROP INDEX captures_by_rating;
CREATE INDEX captures_by_rating ON captures (rating DESC, captured DESC, id DESC)
    WHERE lead_id IS NULL AND departed IS NULL;
DROP INDEX captures_flagged;
CREATE INDEX captures_flagged ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND departed IS NULL AND flagged;
DROP INDEX captures_gathered;
CREATE INDEX captures_gathered ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND departed IS NULL AND gathered;
DROP INDEX captures_rejected;
CREATE INDEX captures_rejected ON captures (captured DESC, id DESC)
    WHERE lead_id IS NULL AND departed IS NULL AND rejected;
DROP INDEX captures_by_arrival;
CREATE INDEX captures_by_arrival ON captures (coalesce(arrival, id) DESC, found_at DESC, id DESC)
    WHERE lead_id IS NULL AND departed IS NULL;
DROP INDEX assets_by_archive;
CREATE INDEX assets_by_archive ON assets (archived_on, departed);

-- A photo that has lost its RAW is no RAW any more. One that has nothing left shows what it was.
CREATE TRIGGER note_departed AFTER UPDATE OF departed, photo_id ON assets
BEGIN UPDATE captures SET
        departed = (SELECT CASE count(*) WHEN count(a.departed) THEN max(a.departed) END
            FROM assets a WHERE a.photo_id = captures.id),
        kinds = coalesce((SELECT max(a.kind & 1) + max(a.kind & 2) + max(a.kind & 4)
                + max(a.kind & 8) + max(a.kind & 16) FROM assets a WHERE a.photo_id = captures.id
            AND (a.departed IS NULL OR NOT EXISTS (SELECT 1 FROM assets o
                WHERE o.photo_id = captures.id AND o.departed IS NULL))), kinds)
    WHERE id IN (new.photo_id, old.photo_id); END;

-- Whoever finds a good copy, the file is there.
CREATE TRIGGER note_new_return AFTER INSERT ON archive_copies
WHEN new.state IN ('verified', 'found-identical', 'aside')
BEGIN UPDATE assets SET departed = NULL WHERE id = new.asset_id AND departed IS NOT NULL; END;
CREATE TRIGGER note_return AFTER UPDATE OF state ON archive_copies
WHEN new.state IN ('verified', 'found-identical', 'aside')
BEGIN UPDATE assets SET departed = NULL WHERE id = new.asset_id AND departed IS NOT NULL; END;
