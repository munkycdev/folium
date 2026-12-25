-- Albums, Smart Albums and the discoveries that lead to them (ADR 005). All of it
-- is about captures. Nothing here says anything about a file or a copy of one.

CREATE TABLE collections (
    id         INTEGER PRIMARY KEY,
    kind       TEXT NOT NULL CHECK (kind IN ('album', 'smart')),
    name       TEXT NOT NULL,
    -- The discovery it was saved from, so that it is not suggested again.
    discovery  TEXT,
    -- Out of the sidebar, and back again whenever the photographer wants.
    put_away   INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- The latest rule of a Smart Album counts. Earlier ones stay.
CREATE TABLE rules (
    id            INTEGER PRIMARY KEY,
    collection_id INTEGER NOT NULL REFERENCES collections,
    created_at    INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX rules_by_collection ON rules (collection_id, id);

-- The groups and conditions of a rule, parents before children, in order.
CREATE TABLE rule_parts (
    id        INTEGER PRIMARY KEY,
    rule_id   INTEGER NOT NULL REFERENCES rules,
    parent_id INTEGER REFERENCES rule_parts,
    part      TEXT NOT NULL,
    text      TEXT,
    until     TEXT,
    low       REAL,
    high      REAL
) STRICT;
CREATE INDEX rule_parts_by_rule ON rule_parts (rule_id, id);

-- The photographer's own word on a capture in a collection. It outranks a rule.
CREATE TABLE collection_choices (
    id            INTEGER PRIMARY KEY,
    collection_id INTEGER NOT NULL REFERENCES collections,
    capture_id    INTEGER NOT NULL REFERENCES captures,
    choice        TEXT NOT NULL CHECK (choice IN ('include', 'exclude', 'none')),
    changed_at    INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (collection_id, capture_id)
) STRICT;

-- Suggestions the photographer did not want, and how many photos they had then.
CREATE TABLE dismissals (
    discovery  TEXT PRIMARY KEY,
    photos     INTEGER NOT NULL,
    dismissed  INTEGER NOT NULL DEFAULT 1,
    changed_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

CREATE TRIGGER keep_collections BEFORE DELETE ON collections BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_rules BEFORE DELETE ON rules BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_rule_parts BEFORE DELETE ON rule_parts BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_choices BEFORE DELETE ON collection_choices BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_dismissals BEFORE DELETE ON dismissals BEGIN SELECT RAISE(ABORT, 'history is kept'); END;

-- The photo a file is shown with: its capture, or the capture that one is joined
-- to. Kept by the triggers below so that a rule can be asked of a million photos
-- without looking for companions each time. captures.lead_id stays the evidence.
ALTER TABLE assets ADD COLUMN photo_id INTEGER REFERENCES captures;
UPDATE assets SET photo_id =
    (SELECT coalesce(lead_id, id) FROM captures WHERE id = assets.capture_id);
CREATE INDEX assets_by_photo ON assets
    (photo_id, kind, camera, lens, iso, aperture, focal_length, exposure);
CREATE TRIGGER note_new_file AFTER INSERT ON assets WHEN new.capture_id IS NOT NULL
BEGIN UPDATE assets SET photo_id =
    (SELECT coalesce(lead_id, id) FROM captures WHERE id = new.capture_id)
WHERE id = new.id; END;
CREATE TRIGGER note_moved_file AFTER UPDATE OF capture_id ON assets
BEGIN UPDATE assets SET photo_id =
    (SELECT coalesce(lead_id, id) FROM captures WHERE id = new.capture_id)
WHERE id = new.id; END;
CREATE TRIGGER note_joined_capture AFTER UPDATE OF lead_id ON captures
BEGIN UPDATE assets SET photo_id = coalesce(new.lead_id, new.id) WHERE capture_id = new.id; END;
