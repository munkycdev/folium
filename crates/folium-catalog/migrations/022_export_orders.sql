-- Exports that wait for the original (ADR 039). One version, which never changes, and the folder that
-- was picked for it, with the number that the disk gave that folder. `copy` counts the recovery points
-- that the catalog had come out of by then, one after another.
CREATE TABLE export_orders (
    id            INTEGER PRIMARY KEY,
    edit_id       INTEGER NOT NULL REFERENCES edits,
    folder        TEXT NOT NULL CHECK (folder <> ''),
    folder_number INTEGER NOT NULL,
    copy          INTEGER NOT NULL,
    made_at       INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX export_orders_by_edit ON export_orders (edit_id);

-- What happened to one. The latest row counts, and without any it waits. `writing` comes before the file,
-- so that a crash leaves its name and its checksum. `broken` and `paused` wait for somebody to ask, and
-- `again` is the answer. `paused` comes once after each recovery point, and says after which one. After `done` and `withdrawn` nothing follows.
CREATE TABLE export_steps (
    id       INTEGER PRIMARY KEY,
    order_id INTEGER NOT NULL REFERENCES export_orders,
    kind     TEXT NOT NULL CHECK (kind IN ('writing', 'broken', 'paused', 'again', 'done', 'withdrawn')),
    file     TEXT,
    digest   TEXT,
    copy     INTEGER,
    made_at  INTEGER NOT NULL DEFAULT (unixepoch()),
    CHECK ((kind = 'writing') = (file IS NOT NULL AND digest IS NOT NULL)),
    CHECK ((kind = 'paused') = (copy IS NOT NULL))
) STRICT;
CREATE INDEX export_steps_by_order ON export_steps (order_id, id);

CREATE TRIGGER keep_export_orders BEFORE DELETE ON export_orders BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_export_orders BEFORE UPDATE ON export_orders BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_export_steps BEFORE DELETE ON export_steps BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_export_steps BEFORE UPDATE ON export_steps BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
