-- People, and what somebody said about the faces in photos (ADR 045). Where faces are and which are alike is not here,
-- because macOS can be asked again.

CREATE TABLE people (
    id         INTEGER PRIMARY KEY,
    -- Empty after it was erased.
    name       TEXT NOT NULL,
    -- A word that tells two people of one name apart.
    apart      TEXT NOT NULL DEFAULT '',
    -- This is the same person as that one.
    joined_to  INTEGER REFERENCES people CHECK (joined_to <> id),
    taken_off  INTEGER NOT NULL DEFAULT 0,
    erased_at  INTEGER CHECK (erased_at IS NULL OR name = '' AND apart = ''),
    created_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX people_joined ON people (joined_to) WHERE joined_to IS NOT NULL;

-- One row for each answer. Only `taken_back` changes afterwards.
CREATE TABLE face_answers (
    id         INTEGER PRIMARY KEY,
    -- All answers of one click are taken back together.
    click      INTEGER NOT NULL,
    -- The file whose picture was seen.
    asset_id   INTEGER NOT NULL REFERENCES assets,
    -- Nobody if the face is left out.
    person_id  INTEGER REFERENCES people,
    answer     TEXT NOT NULL CHECK (answer IN ('is', 'is not', 'left out')),
    -- The width and height of that picture, and the face in ten-thousandths of it, upright and from the upper
    -- left corner. Nothing if the answer is about the whole photo.
    wide INTEGER, high INTEGER,
    x INTEGER, y INTEGER, width INTEGER, height INTEGER,
    said_at    INTEGER NOT NULL DEFAULT (unixepoch()),
    taken_back INTEGER NOT NULL DEFAULT 0,
    CHECK ((person_id IS NULL) = (answer = 'left out')),
    CHECK (wide IS NULL AND high IS NULL AND x IS NULL AND y IS NULL AND width IS NULL AND height IS NULL
           AND answer <> 'left out'
           OR wide > 0 AND high > 0 AND x >= 0 AND y >= 0 AND width > 0 AND height > 0)
) STRICT;
CREATE INDEX face_answers_by_asset ON face_answers (asset_id);
CREATE INDEX face_answers_by_person ON face_answers (person_id);
CREATE INDEX face_answers_by_click ON face_answers (click);

-- The other files that an answer is about too: those of the same photo, or those of a newer version.
CREATE TABLE face_answers_beside (
    id         INTEGER PRIMARY KEY,
    answer_id  INTEGER NOT NULL REFERENCES face_answers,
    asset_id   INTEGER NOT NULL REFERENCES assets,
    -- It was said about an earlier version of this file, so it is only a question here.
    is_earlier INTEGER NOT NULL,
    UNIQUE (asset_id, answer_id)
) STRICT;
CREATE INDEX face_answers_beside_by_answer ON face_answers_beside (answer_id);

CREATE TRIGGER keep_people BEFORE DELETE ON people BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_face_answers BEFORE DELETE ON face_answers BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_face_answers_beside BEFORE DELETE ON face_answers_beside BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_answers_as_given BEFORE UPDATE OF click, asset_id, person_id, answer, wide, high, x, y, width, height, said_at
    ON face_answers BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
-- Nothing brings a name back, not even undo.
CREATE TRIGGER keep_erased BEFORE UPDATE OF name, apart, erased_at ON people
WHEN old.erased_at IS NOT NULL AND (new.erased_at IS NULL OR new.name <> '' OR new.apart <> '')
BEGIN SELECT RAISE(ABORT, 'this name was erased'); END;
