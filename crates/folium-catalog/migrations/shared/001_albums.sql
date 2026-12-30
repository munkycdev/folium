-- Shared albums (ADR 030). They belong to Folium and not to a catalog, so they are in a file of their own
-- beside the catalogs. Rows are only added, never changed or removed. The one exception is that somebody can erase words.

-- An album that guests see at an address that says nothing about it.
CREATE TABLE albums (
    id INTEGER PRIMARY KEY,
    address TEXT NOT NULL UNIQUE,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- A photo of an album. It has the same address in every edition, and another one in another album.
CREATE TABLE photos (
    id INTEGER PRIMARY KEY,
    album_id INTEGER NOT NULL REFERENCES albums,
    address TEXT NOT NULL UNIQUE
) STRICT;
CREATE INDEX photos_by_album ON photos (album_id);

-- Which file a photo shows: its checksum, and the identity of the catalog that it came from, never a path or a
-- title. A photo that was read from the site has none until somebody shares it again from here.
CREATE TABLE origins (
    id INTEGER PRIMARY KEY,
    photo_id INTEGER NOT NULL REFERENCES photos,
    original TEXT NOT NULL,
    catalog TEXT NOT NULL CHECK (length(catalog) = 32 AND catalog NOT GLOB '*[^0-9a-f]*'),
    made_at INTEGER NOT NULL DEFAULT (unixepoch()),
    UNIQUE (photo_id, original, catalog)
) STRICT;
CREATE INDEX origins_by_file ON origins (original);

-- The two pictures that guests get of a photo. `source` is the checksum of the picture that they were made
-- from, and `recipe` says how.
CREATE TABLE copies (
    id INTEGER PRIMARY KEY,
    source TEXT NOT NULL,
    recipe INTEGER NOT NULL,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    small TEXT NOT NULL,
    large TEXT NOT NULL,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX copies_by_source ON copies (source, recipe);

-- Where the pictures are in the folder beside this file. A checksum has another file if the first one was damaged.
CREATE TABLE files (
    id INTEGER PRIMARY KEY,
    sha256 TEXT NOT NULL,
    size INTEGER NOT NULL,
    file TEXT NOT NULL,
    UNIQUE (sha256, file)
) STRICT;

-- What was approved, or what the site was found to show. `collection` is the album or Smart Album in `catalog` that
-- was shared, if it was one.
CREATE TABLE editions (
    id INTEGER PRIMARY KEY,
    album_id INTEGER NOT NULL REFERENCES albums,
    catalog TEXT CHECK (length(catalog) = 32 AND catalog NOT GLOB '*[^0-9a-f]*'),
    collection INTEGER CHECK (collection IS NULL OR catalog IS NOT NULL),
    cover_id INTEGER NOT NULL REFERENCES photos,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX editions_by_album ON editions (album_id);

-- The title and the introduction of an edition. Dave wants to be able to erase them (29 December 2026). Then the row stays,
-- says when, and is empty.
CREATE TABLE words (
    edition_id INTEGER PRIMARY KEY REFERENCES editions,
    title TEXT NOT NULL,
    introduction TEXT NOT NULL,
    erased_at INTEGER
) STRICT;

CREATE TABLE edition_photos (
    edition_id INTEGER NOT NULL REFERENCES editions,
    place INTEGER NOT NULL,
    photo_id INTEGER NOT NULL REFERENCES photos,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    small TEXT NOT NULL,
    large TEXT NOT NULL,
    PRIMARY KEY (edition_id, place),
    UNIQUE (edition_id, photo_id)
) STRICT;

-- A code that opens an album. The code itself and its checksum are in another file, which recovery points do not contain.
CREATE TABLE invitations (
    id INTEGER PRIMARY KEY,
    album_id INTEGER NOT NULL REFERENCES albums,
    address TEXT NOT NULL UNIQUE,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX invitations_by_album ON invitations (album_id);

-- What the site is to be told, in the order in which somebody asked for it.
CREATE TABLE line (
    id INTEGER PRIMARY KEY,
    album_id INTEGER NOT NULL REFERENCES albums,
    kind TEXT NOT NULL CHECK (kind IN ('live', 'closed', 'invited', 'revoked')),
    edition_id INTEGER REFERENCES editions CHECK ((edition_id IS NOT NULL) = (kind = 'live')),
    invitation_id INTEGER REFERENCES invitations
        CHECK ((invitation_id IS NOT NULL) = (kind IN ('invited', 'revoked'))),
    asked_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX line_by_album ON line (album_id);

-- What will not be sent any more, and why.
CREATE TABLE ended (
    line_id INTEGER PRIMARY KEY REFERENCES line,
    why TEXT NOT NULL
        CHECK (why IN ('stopped', 'replaced', 'taken back', 'restored', 'needless', 'code lost')),
    ended_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- Written before an entry is sent. Without an outcome nobody knows whether the site has it.
CREATE TABLE attempts (
    id INTEGER PRIMARY KEY,
    line_id INTEGER NOT NULL REFERENCES line,
    number INTEGER NOT NULL,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX attempts_by_line ON attempts (line_id);

CREATE TABLE outcomes (
    attempt_id INTEGER PRIMARY KEY REFERENCES attempts,
    arrived INTEGER NOT NULL
) STRICT;

-- What the journal of the site is known to say. Without a line it is something that this Folium does not know.
CREATE TABLE journal (
    number INTEGER PRIMARY KEY,
    line_id INTEGER UNIQUE REFERENCES line,
    album_id INTEGER REFERENCES albums,
    kind TEXT NOT NULL,
    known_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;
CREATE INDEX journal_by_album ON journal (album_id);

-- Pictures that the site has.
CREATE TABLE uploads (
    sha256 TEXT PRIMARY KEY,
    known_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- Which file on this disk this was. A copy of it is another one, such as after a restore, and then nobody knows
-- whether what waited is still wanted.
CREATE TABLE homes (
    id INTEGER PRIMARY KEY,
    file INTEGER NOT NULL,
    since INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- That this file knows everything that the site knew. Until then one that was restored or begun anew asks at each start,
-- even if it holds no album.
CREATE TABLE looks (
    home_id INTEGER PRIMARY KEY REFERENCES homes,
    ended_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- That somebody has looked through the albums that guests could see, after this file was restored or begun anew. What was
-- closed or revoked before that may be open again. The first file of all has nothing to look through.
CREATE TABLE reviews (
    home_id INTEGER PRIMARY KEY REFERENCES homes,
    made_at INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

CREATE TRIGGER keep_albums BEFORE DELETE ON albums BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_albums BEFORE UPDATE ON albums BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_photos BEFORE DELETE ON photos BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_photos BEFORE UPDATE ON photos BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_copies BEFORE DELETE ON copies BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_copies BEFORE UPDATE ON copies BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_files BEFORE DELETE ON files BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_files BEFORE UPDATE ON files BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_editions BEFORE DELETE ON editions BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_editions BEFORE UPDATE ON editions BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_words BEFORE DELETE ON words BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_words BEFORE UPDATE ON words
    WHEN NOT (NEW.edition_id = OLD.edition_id AND NEW.title = '' AND NEW.introduction = ''
              AND OLD.erased_at IS NULL AND NEW.erased_at IS NOT NULL)
    BEGIN SELECT RAISE(ABORT, 'history stays as it is, but for words that are erased'); END;
CREATE TRIGGER keep_edition_photos BEFORE DELETE ON edition_photos BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_edition_photos BEFORE UPDATE ON edition_photos BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_invitations BEFORE DELETE ON invitations BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_invitations BEFORE UPDATE ON invitations BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_line BEFORE DELETE ON line BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_line BEFORE UPDATE ON line BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_ended BEFORE DELETE ON ended BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_ended BEFORE UPDATE ON ended BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_attempts BEFORE DELETE ON attempts BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_attempts BEFORE UPDATE ON attempts BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_outcomes BEFORE DELETE ON outcomes BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_outcomes BEFORE UPDATE ON outcomes BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_journal BEFORE DELETE ON journal BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_journal BEFORE UPDATE ON journal BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_uploads BEFORE DELETE ON uploads BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_uploads BEFORE UPDATE ON uploads BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_origins BEFORE DELETE ON origins BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_origins BEFORE UPDATE ON origins BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_homes BEFORE DELETE ON homes BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_homes BEFORE UPDATE ON homes BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_reviews BEFORE DELETE ON reviews BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_reviews BEFORE UPDATE ON reviews BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
CREATE TRIGGER keep_looks BEFORE DELETE ON looks BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER fix_looks BEFORE UPDATE ON looks BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
