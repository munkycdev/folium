-- Videos get a picture too. Photos keep an index of their own, because they come first.
CREATE INDEX videos_without_thumbnail ON assets (archived_on, id) WHERE thumbnail IS NULL AND kind = 4;
