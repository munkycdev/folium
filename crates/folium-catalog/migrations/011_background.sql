-- The drive is read by itself, the smallest files first (ADR 018, part 4). Many photos of a
-- camera can have the same size, so the order within one size has to come from the index.
CREATE INDEX drive_files_unread_in_order ON drive_files (volume, size, path)
    WHERE asset_id IS NULL AND problem IS NULL AND NOT incomplete;
-- Whether a file of the drive was ever seen in a source.
CREATE INDEX feed_files_by_asset ON feed_files (asset_id) WHERE asset_id IS NOT NULL;
