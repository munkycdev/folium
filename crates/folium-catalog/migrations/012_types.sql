-- More types of files, and companions that are no photos (ADR 019).

-- A companion has the bit 8. A file of an unknown type that somebody chose by name has 16.
UPDATE assets SET kind = folium_kind(name) WHERE kind = 8 AND folium_kind(name) <> 8;
UPDATE captures AS c SET kinds =
    (SELECT max(a.kind & 1) + max(a.kind & 2) + max(a.kind & 4) + max(a.kind & 8)
         + max(a.kind & 16)
     FROM captures m JOIN assets a ON a.capture_id = m.id WHERE m.id = c.id OR m.lead_id = c.id)
    WHERE kinds & 8;

-- A source that only reports changes would never name these again. What it has withdrawn or
-- changed since is not asked for. What was left on a card comes with its next import.
UPDATE batch_items SET state = 'pending' WHERE state = 'unrecognised' AND folium_kind(path) <> 16
    AND remote IS NOT NULL AND EXISTS (SELECT 1 FROM batches b
        JOIN feed_files f ON f.source_id = b.source_id AND f.remote = batch_items.remote
        WHERE b.id = batch_items.batch_id AND f.available AND f.withheld IS NULL
        AND f.size = batch_items.size AND f.modified = batch_items.modified);
-- What is away now comes when the source has it again.
UPDATE batch_items SET state = 'superseded' WHERE state = 'unrecognised'
    AND folium_kind(path) <> 16 AND remote IS NOT NULL;
UPDATE batch_items SET kind = CASE folium_kind(path)
    WHEN 1 THEN 'raw' WHEN 2 THEN 'image' WHEN 4 THEN 'video' ELSE 'sidecar' END
    WHERE kind = 'unrecognised' AND folium_kind(path) <> 16;

-- More types can be shown now, so what had no picture is tried once more.
UPDATE assets SET thumbnail = NULL WHERE thumbnail = 0;

-- Photos are copied first, and then their companions, so that those can lie beside them.
CREATE INDEX batch_items_photos ON batch_items (batch_id, id)
    WHERE state = 'pending' AND kind <> 'sidecar';
CREATE INDEX batch_items_companions ON batch_items (batch_id, id)
    WHERE state = 'pending' AND kind = 'sidecar';
CREATE INDEX batch_items_photos_to_fetch ON batch_items (id)
    WHERE state = 'pending' AND remote IS NOT NULL AND kind <> 'sidecar';
CREATE INDEX batch_items_companions_to_fetch ON batch_items (id)
    WHERE state = 'pending' AND remote IS NOT NULL AND kind = 'sidecar';
-- They are counted for the archive status.
CREATE INDEX assets_companions ON assets (id) WHERE kind = 8;
