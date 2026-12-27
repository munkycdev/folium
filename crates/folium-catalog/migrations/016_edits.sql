-- What was done to a photo in Folium (ADR 023). Rows are only added, never changed or removed.

-- A state of the adjustments of one file. `adjustments` are Folium's own values and `format` is
-- their version. `instructions` are the words of the engine, as it wrote them. `plain` says that
-- nothing is set. Opening a version is a step like any other, so that no work is left behind. Its
-- state is `same_as` the version, which keeps the name and the finished picture.
CREATE TABLE edits (
    id INTEGER PRIMARY KEY,
    asset_id INTEGER NOT NULL REFERENCES assets,
    parent_id INTEGER REFERENCES edits,
    format INTEGER NOT NULL,
    adjustments TEXT NOT NULL,
    instructions TEXT NOT NULL,
    release TEXT NOT NULL,
    plain INTEGER NOT NULL,
    same_as INTEGER REFERENCES edits,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX edits_by_asset ON edits (asset_id);

-- Where the work on a file stands, and the end of the branch that Redo follows. The latest row
-- counts. Without a state it stands at the original.
CREATE TABLE drafts (
    id INTEGER PRIMARY KEY,
    asset_id INTEGER NOT NULL REFERENCES assets,
    edit_id INTEGER REFERENCES edits,
    tip_id INTEGER NOT NULL REFERENCES edits,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX drafts_by_asset ON drafts (asset_id, id);

-- A name for a state. The latest row counts, and without a name the version is put away.
CREATE TABLE versions (
    id INTEGER PRIMARY KEY,
    edit_id INTEGER NOT NULL REFERENCES edits,
    name TEXT,
    named_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX versions_by_edit ON versions (edit_id, id);

-- What the Catalog shows for a file. The latest row counts, and without a state it is the original.
CREATE TABLE preferences (
    id INTEGER PRIMARY KEY,
    asset_id INTEGER NOT NULL REFERENCES assets,
    edit_id INTEGER REFERENCES edits,
    chosen_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX preferences_by_asset ON preferences (asset_id, id);

-- Finished pictures of a state. They are files of their own beside the catalog, named by their
-- checksum, and no cache: an engine of a later release may draw another picture.
CREATE TABLE renditions (
    id INTEGER PRIMARY KEY,
    edit_id INTEGER NOT NULL REFERENCES edits,
    release TEXT NOT NULL,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    sha256 TEXT NOT NULL,
    size INTEGER NOT NULL,
    file TEXT NOT NULL,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX renditions_by_edit ON renditions (edit_id, id);

-- An edit belongs to one file for good, and so does everything that points to it.
CREATE TRIGGER edits_descend BEFORE INSERT ON edits WHEN new.parent_id IS NOT NULL
    AND (SELECT asset_id FROM edits WHERE id = new.parent_id) IS NOT new.asset_id
BEGIN SELECT raise(ABORT, 'the state before belongs to another file'); END;
CREATE TRIGGER edits_repeat BEFORE INSERT ON edits WHEN new.same_as IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM edits WHERE id = new.same_as AND asset_id = new.asset_id AND same_as IS NULL)
BEGIN SELECT raise(ABORT, 'the version belongs to another file'); END;
CREATE TRIGGER drafts_belong BEFORE INSERT ON drafts
    WHEN (SELECT asset_id FROM edits WHERE id = new.tip_id) IS NOT new.asset_id
        OR new.edit_id IS NOT NULL AND (SELECT asset_id FROM edits WHERE id = new.edit_id) IS NOT new.asset_id
BEGIN SELECT raise(ABORT, 'the state belongs to another file'); END;
CREATE TRIGGER preferences_belong BEFORE INSERT ON preferences WHEN new.edit_id IS NOT NULL
    AND (SELECT asset_id FROM edits WHERE id = new.edit_id) IS NOT new.asset_id
BEGIN SELECT raise(ABORT, 'the state belongs to another file'); END;

-- What was done stays as it was.
CREATE TRIGGER keep_edits BEFORE DELETE ON edits BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_edits BEFORE UPDATE ON edits BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_drafts BEFORE DELETE ON drafts BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_drafts BEFORE UPDATE ON drafts BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_versions BEFORE DELETE ON versions BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_versions BEFORE UPDATE ON versions BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_preferences BEFORE DELETE ON preferences BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_preferences BEFORE UPDATE ON preferences BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_renditions BEFORE DELETE ON renditions BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_renditions BEFORE UPDATE ON renditions BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
