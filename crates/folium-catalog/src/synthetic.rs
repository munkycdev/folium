//! Fills a catalog with made-up records, to measure it at scale.

use crate::{Result, SqliteCatalog, failed};

impl SqliteCatalog {
    /// Adds `captures` synthetic captures to an empty catalog. Nine in ten are a
    /// confirmed RAW and JPEG pair, the rest videos. One file in a thousand is
    /// not archived. The rows go straight into the tables, because importing a
    /// million files one transaction at a time would measure something else.
    pub fn fill_synthetic(&mut self, captures: u32) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute_batch(&format!(
            "INSERT INTO sources (id, identity, label) VALUES (1, 'synthetic', 'Synthetic');
             INSERT INTO feeds (source_id, provider, scope, due) VALUES (1, 'onedrive', 'whole', 0);
             CREATE TEMP TABLE n AS WITH RECURSIVE s(i) AS
                 (SELECT 1 UNION ALL SELECT i + 1 FROM s WHERE i < {captures})
                 SELECT i, strftime('%Y-%m-%dT%H:%M:%S', '2006-01-01',
                     '+' || (abs(i * 7919) % 7300) || ' days',
                     '+' || (28800 + abs(i * 104729) % 43200) || ' seconds') AS captured,
                     i % 10 = 0 AS video
                 FROM s;
             INSERT INTO captures (id, captured, kinds)
                 SELECT i, captured, CASE WHEN video THEN 4 ELSE 3 END FROM n;
             INSERT INTO captures (id, captured, kinds, lead_id)
                 SELECT i + {captures}, captured, 2, i FROM n WHERE NOT video;
             INSERT INTO assets (id, sha256, size, capture_id, name, kind)
                 SELECT i, printf('%064x', i), 50000000 + i, i,
                     printf('DCIM/DSCF%06d.%s', i, CASE WHEN video THEN 'MOV' ELSE 'RAF' END),
                     CASE WHEN video THEN 4 ELSE 1 END FROM n;
             INSERT INTO assets (id, sha256, size, capture_id, name, kind)
                 SELECT i + {captures}, printf('%064x', i + {captures}), 9000000 + i, i + {captures},
                     printf('DCIM/DSCF%06d.JPG', i), 2 FROM n WHERE NOT video;
             UPDATE assets SET iso = 100 << (id % 8), exposure = 1.0 / (1 << (id % 12)),
                 camera = CASE WHEN id % 20 = 0 THEN NULL WHEN id % 3 = 0 THEN 'FUJIFILM X-T5'
                     ELSE 'FUJIFILM X100VI' END,
                 lens = CASE WHEN id % 7 = 0 THEN 'XF90mmF2 R LM WR' ELSE 'XF16-55mmF2.8 R LM WR' END;
             INSERT INTO asset_names (rowid, name) SELECT id, name FROM assets;
             INSERT INTO source_copies (source_id, path, size, modified, captured, asset_id)
                 SELECT 1, a.name, a.size, 0, c.captured, a.id
                 FROM assets a JOIN captures c ON c.id = a.capture_id;
             INSERT INTO archive_copies (volume, path, asset_id, state, created, verified_at)
                 SELECT 'field', a.name, a.id, 'verified', 1, 0 FROM assets a
                 WHERE a.id % 1000 <> 0 AND a.id % 100 <> 7;
             INSERT INTO scans (id, volume, ended, known_copies) VALUES (1, 'field', 0, 0);
             INSERT INTO drive_files (volume, path, size, modified, look, asset_id)
                 SELECT 'field', a.name, a.size, 1, 1, a.id FROM assets a
                 WHERE a.id % 1000 <> 0 AND a.id % 100 <> 7;
             UPDATE assets SET departed = 1 WHERE id % 100 = 7;
             -- Of ten photos seven say where they were taken, at 3000 places, and one was not read.
             INSERT INTO places (id, name, region, country, latitude, longitude, near, version, words)
                 SELECT i, 'Place ' || i, 'Region ' || (i % 50), 'Country ' || (i % 9), i * 100000,
                     i * 200000, 0, 1, printf('place %d region %d country %d', i, i % 50, i % 9)
                 FROM n WHERE i <= 3000;
             UPDATE assets SET coloured_by = 2, amber = id % 311, terracotta = id % 223,
                 moss = id % 401, teal = id % 251, blue = id % 503, violet = id % 201,
                 slate = id % 701, likeness = CAST(printf('%016d', id / 6) AS BLOB) WHERE id % 50 <> 3;
             UPDATE assets SET located_by = 1, located = 1 WHERE id % 10 BETWEEN 7 AND 8;
             UPDATE assets SET located_by = 1, located = 2, place_id = 1 + id % 2999,
                 latitude = id, longitude = id WHERE id % 10 < 7;
             -- The latest photos are edited in six steps. The Catalog shows the third of them.
             CREATE TEMP TABLE e AS SELECT id AS asset FROM captures
                 WHERE lead_id IS NULL AND kinds = 3 ORDER BY captured DESC LIMIT {captures} / 100;
             INSERT INTO edits (id, asset_id, parent_id, format, adjustments, instructions, release,
                     plain)
                 SELECT (e.rowid - 1) * 6 + s.value, e.asset,
                     CASE WHEN s.value > 1 THEN (e.rowid - 1) * 6 + s.value - 1 END, 1,
                     printf('{{\"exposure\":%d}}', s.value), printf('%.2000c', 'x'), 'greycard 0', 0
                 FROM e, json_each('[1, 2, 3, 4, 5, 6]') s ORDER BY 1;
             INSERT INTO drafts (asset_id, edit_id, tip_id) SELECT asset_id, id, id FROM edits;
             INSERT INTO versions (edit_id, name) SELECT id, 'Print' FROM edits WHERE id % 6 IN (3, 5);
             INSERT INTO preferences (asset_id, edit_id)
                 SELECT asset_id, id FROM edits WHERE id % 6 = 3;
             INSERT INTO renditions (edit_id, release, width, height, sha256, size, file)
                 SELECT id, 'greycard 0', 3, 2, printf('%064x', id), 1, printf('%064x.jpg', id)
                 FROM edits WHERE id % 6 = 3;"
        ))
        .map_err(failed)?;
        tx.commit().map_err(failed)?;
        self.db.execute_batch("PRAGMA optimize = 0x10002").map_err(failed)
    }
}

impl SqliteCatalog {
    /// Makes it a catalog from before Folium asked files where they were taken.
    pub fn forget_positions(&mut self) -> Result<()> {
        self.db
            .execute(
                "UPDATE assets SET located = NULL, located_by = 0, latitude = NULL,
                     longitude = NULL, place_id = NULL",
                [],
            )
            .map(drop)
            .map_err(failed)
    }
}
