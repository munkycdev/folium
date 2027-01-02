-- What the photographer said about a tag that Folium suggested (ADR 034). What the model said is not
-- here, because it can be asked again. 'no' is an answer to a suggestion, 'off' comes from taking a keyword
-- off, and 'none' is what taking either back leaves.
CREATE TABLE tag_answers (
    id         INTEGER PRIMARY KEY,
    capture_id INTEGER NOT NULL REFERENCES captures,
    word       TEXT NOT NULL,
    answer     TEXT NOT NULL CHECK (answer IN ('no', 'off', 'none')),
    changed_at INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (capture_id, word)
) STRICT;

CREATE TRIGGER keep_tag_answers BEFORE DELETE ON tag_answers BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
