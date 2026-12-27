-- A card can be read before anything can be copied from it (ADR 018, part 3). A pending
-- item with an asset was read, and is not copied yet.

-- What an earlier import read at the same path, size and date of this card. It only saves
-- reading the file ahead again, and never says what the file holds now.
ALTER TABLE batch_items ADD COLUMN known_id INTEGER REFERENCES assets;
CREATE INDEX batch_items_by_known ON batch_items (known_id) WHERE known_id IS NOT NULL;
-- What still has to be read ahead.
CREATE INDEX batch_items_unseen ON batch_items (batch_id, id)
    WHERE state = 'pending' AND asset_id IS NULL AND known_id IS NULL;
