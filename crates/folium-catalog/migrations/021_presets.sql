-- Light and colour under a name, for any photo (ADR 037). A photo that got a preset has a copy of its
-- values and does not know where they came from.
CREATE TABLE presets (
    id      INTEGER PRIMARY KEY,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- What a preset was called and did, and since when. The latest row counts. `adjustments` are Folium's own
-- values and `format` is their version, as in `edits`. What `with_exposure` or `with_balance` leaves out,
-- a photo keeps. `same_as` is the row that these values come from, if it is not this one: after another
-- name, or after going back. So each step back leads to what came before, and not to and fro.
CREATE TABLE preset_states (
    id            INTEGER PRIMARY KEY,
    preset_id     INTEGER NOT NULL REFERENCES presets,
    name          TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
    format        INTEGER NOT NULL,
    adjustments   TEXT NOT NULL,
    with_exposure INTEGER NOT NULL CHECK (with_exposure IN (0, 1)),
    with_balance  INTEGER NOT NULL CHECK (with_balance IN (0, 1)),
    away          INTEGER NOT NULL DEFAULT 0 CHECK (away IN (0, 1)),
    same_as       INTEGER REFERENCES preset_states,
    made_at       INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX preset_states_by_preset ON preset_states (preset_id, id);

CREATE TRIGGER keep_presets BEFORE DELETE ON presets BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_presets BEFORE UPDATE ON presets BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_preset_states BEFORE DELETE ON preset_states BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_preset_states BEFORE UPDATE ON preset_states BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
