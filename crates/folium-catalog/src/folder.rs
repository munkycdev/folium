//! Folders that somebody picked and that Folium only reads (ADR 028).

use crate::{Result, SqliteCatalog, failed};
use folium_domain::VolumeId;
use rusqlite::{Connection, params};

/// Whether this volume is such a folder, and not an archive that Folium writes to.
pub(crate) fn is_folder(db: &Connection, volume: &str) -> Result<bool> {
    db.prepare_cached("SELECT 1 FROM folders WHERE volume = ?1")
        .and_then(|mut s| s.exists([volume]))
        .map_err(failed)
}

/// Keeps what a look at such a folder could not see. Returns `false` if this look is at another
/// volume. One row tells about all looks in a row that met it.
pub(crate) fn noted(db: &Connection, look: i64, path: &str, why: &str) -> Result<bool> {
    db.prepare_cached(
        "INSERT INTO folder_problems (volume, path, reason, first_look, last_look)
         SELECT s.volume, ?2, ?3, s.id, s.id FROM scans s JOIN folders f ON f.volume = s.volume
             WHERE s.id = ?1
         ON CONFLICT DO UPDATE SET reason = excluded.reason,
             first_look = iif(last_look >= (SELECT coalesce(max(id), 0) FROM scans
                 WHERE volume = excluded.volume AND id < ?1 AND ended IS NOT NULL),
                 first_look, excluded.first_look),
             last_look = max(last_look, excluded.last_look)",
    )
    .and_then(|mut s| s.execute(params![look, path, why]))
    .map(|rows| rows > 0)
    .map_err(failed)
}

impl SqliteCatalog {
    /// From now on this volume is a folder in which its owner goes on working. What is deleted
    /// there is deleted at its source, and no number of changes is a loss.
    pub fn follow_folder(&mut self, volume: &VolumeId) -> Result<()> {
        self.run(
            "INSERT INTO folders (volume) VALUES (?1) ON CONFLICT DO NOTHING",
            [volume.as_str()],
        )
        .map(drop)
    }

    /// For checks: how many rows say what a look at a folder could not see.
    pub fn problems_kept(&self) -> Result<u64> {
        self.db
            .query_row("SELECT (SELECT count(*) FROM folder_problems) + (SELECT count(*) FROM scan_problems)",
                [], |r| r.get(0))
            .map_err(failed)
    }
}
