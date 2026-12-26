-- A search looks for its words among the cameras and lenses that files name. There are few
-- names and many files, so each name is found by skipping from one to the next.
CREATE INDEX assets_by_camera ON assets (camera);
CREATE INDEX assets_by_lens ON assets (lens);
