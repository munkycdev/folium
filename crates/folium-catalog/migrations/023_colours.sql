-- How much of a picture has a colour, in thousandths (ADR 041). Measured on the small picture of the
-- original, and NULL until then or if it could not be. `coloured_by` is the version of the measure, so
-- a better one does it again. What share counts is not said here.
ALTER TABLE assets ADD COLUMN coloured_by INTEGER NOT NULL DEFAULT 0;
ALTER TABLE assets ADD COLUMN terracotta INTEGER;
ALTER TABLE assets ADD COLUMN amber INTEGER;
ALTER TABLE assets ADD COLUMN moss INTEGER;
ALTER TABLE assets ADD COLUMN teal INTEGER;
ALTER TABLE assets ADD COLUMN blue INTEGER;
ALTER TABLE assets ADD COLUMN violet INTEGER;
ALTER TABLE assets ADD COLUMN slate INTEGER;
CREATE INDEX assets_to_measure ON assets (coloured_by, photo_id) WHERE thumbnail = 1;
-- With what a question about a colour reads besides, so it never has to look at the files themselves.
CREATE INDEX assets_by_terracotta ON assets (terracotta, photo_id, kind);
CREATE INDEX assets_by_amber ON assets (amber, photo_id, kind);
CREATE INDEX assets_by_moss ON assets (moss, photo_id, kind);
CREATE INDEX assets_by_teal ON assets (teal, photo_id, kind);
CREATE INDEX assets_by_blue ON assets (blue, photo_id, kind);
CREATE INDEX assets_by_violet ON assets (violet, photo_id, kind);
CREATE INDEX assets_by_slate ON assets (slate, photo_id, kind);
