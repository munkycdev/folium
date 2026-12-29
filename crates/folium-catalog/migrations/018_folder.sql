-- Folders that somebody picked and that Folium only reads (ADR 028). They play the archive drive and
-- are none: whoever owns the photos goes on working in them.
CREATE TABLE folders (
    volume TEXT PRIMARY KEY,
    picked INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

-- What a look at such a folder could not see. It looks many times a day and nothing here is ever
-- removed, so this has one row for a place, with the looks that met it.
CREATE TABLE folder_problems (
    volume     TEXT NOT NULL REFERENCES folders,
    path       TEXT NOT NULL,
    reason     TEXT NOT NULL,
    first_look INTEGER NOT NULL REFERENCES scans,
    last_look  INTEGER NOT NULL REFERENCES scans,
    PRIMARY KEY (volume, path)
) STRICT;

CREATE VIEW problems (scan_id, path, reason) AS
    SELECT scan_id, path, reason FROM scan_problems
    UNION ALL SELECT s.id, p.path, p.reason FROM scans s
        JOIN folder_problems p ON p.volume = s.volume AND s.id BETWEEN p.first_look AND p.last_look;

CREATE TRIGGER keep_folders BEFORE DELETE ON folders BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
CREATE TRIGGER keep_folder_problems BEFORE DELETE ON folder_problems BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
