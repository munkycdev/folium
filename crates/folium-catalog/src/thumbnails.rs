//! Small pictures for the grid, so it works with every drive disconnected.
//!
//! They live in a file of their own beside the catalog. They can be made again
//! from the originals, so they stay out of recovery points and never count as a
//! copy of anything.

use crate::{OnCard, Result, SqliteCatalog, failed};
use folium_domain::VolumeId;
use rusqlite::{Connection, OptionalExtension, params};
use std::ops::Range;
use std::path::Path;

/// A file that has no thumbnail yet and can be read from the archive or a card.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ThumbnailJob {
    /// The file.
    pub asset: i64,
    /// Where it is on the volume, or on the card.
    pub path: String,
    /// Whether it is a video.
    pub is_video: bool,
    /// The part of it to decode.
    pub part: Range<u64>,
    /// The card, if it is not on the archive.
    pub card: Option<OnCard>,
}

/// Opens the thumbnails beside the catalog. If that file cannot be used, this
/// session keeps them in memory and leaves the file alone.
pub(crate) fn attach(db: &Connection, catalog: Option<&Path>) -> Result<()> {
    let open = |place: &str| {
        db.execute("ATTACH ?1 AS thumbnails", [place])?;
        db.execute_batch(
            "PRAGMA thumbnails.synchronous = NORMAL;
             CREATE TABLE IF NOT EXISTS thumbnails.pictures (
                 asset_id INTEGER PRIMARY KEY,
                 sha256   TEXT NOT NULL,
                 jpeg     BLOB NOT NULL
             ) STRICT;
             CREATE TABLE IF NOT EXISTS thumbnails.previews (
                 asset_id INTEGER PRIMARY KEY,
                 sha256   TEXT NOT NULL,
                 jpeg     BLOB
             ) STRICT;",
        )
    };
    let place =
        catalog.and_then(|path| path.with_extension("thumbnails").to_str().map(String::from));
    if place.is_none_or(|place| open(&place).is_err()) {
        let _ = db.execute_batch("DETACH thumbnails");
        open(":memory:").map_err(failed)?;
    }
    // A new, replaced or older thumbnail file means that some have to be made again.
    db.execute(
        "UPDATE assets SET thumbnail = NULL WHERE thumbnail = 1 AND NOT EXISTS
             (SELECT 1 FROM thumbnails.pictures p
              WHERE p.asset_id = assets.id AND p.sha256 = assets.sha256)",
        [],
    )
    .map_err(failed)?;
    db.execute_batch("CREATE TEMP TABLE set_aside (asset_id INTEGER PRIMARY KEY) STRICT")
        .map_err(failed)
}

impl SqliteCatalog {
    /// The next thumbnail to make from a volume. Files of the `visible` captures
    /// come first.
    pub fn next_thumbnail(
        &self,
        volume: &VolumeId,
        visible: &[i64],
    ) -> Result<Option<ThumbnailJob>> {
        let job = |r: &rusqlite::Row<'_>| {
            let start: u64 = r.get(2)?;
            Ok(ThumbnailJob {
                asset: r.get(0)?,
                path: r.get(1)?,
                is_video: r.get(4)?,
                part: start..start + r.get::<_, u64>(3)?,
                card: None,
            })
        };
        let select =
            "SELECT a.id, k.path, coalesce(a.embedded_at, 0), coalesce(a.embedded_size, a.size),
                    a.kind = 4
             FROM assets a JOIN archive_copies k ON k.asset_id = a.id AND k.volume = ?1
                  AND k.state IN ('verified', 'found-identical')
             WHERE a.thumbnail IS NULL
                  AND a.id NOT IN (SELECT asset_id FROM temp.set_aside)";
        let mut first = self
            .db
            .prepare_cached(&format!(
                "{select} AND a.kind IN (1, 2, 4) AND a.capture_id IN
                     (SELECT id FROM captures WHERE id = ?2 OR lead_id = ?2) LIMIT 1"
            ))
            .map_err(failed)?;
        for capture in visible {
            let found = first
                .query_row(params![volume.as_str(), capture], job)
                .optional()
                .map_err(failed)?;
            if found.is_some() {
                return Ok(found);
            }
        }
        // Each condition has an index. Photos come before videos, which take longer.
        for kind in ["a.kind IN (1, 2)", "a.kind = 4"] {
            let found = self
                .db
                .prepare_cached(&format!(
                    "{select} AND {kind} AND a.archived_on = ?1 ORDER BY a.id DESC LIMIT 1"
                ))
                .and_then(|mut s| s.query_row([volume.as_str()], job).optional())
                .map_err(failed)?;
            if found.is_some() {
                return Ok(found);
            }
        }
        Ok(None)
    }

    /// Passes over a file that could not be read. It is tried again when the
    /// catalog is next opened.
    pub fn set_thumbnail_aside(&mut self, asset: i64) -> Result<()> {
        let before = self.db.total_changes();
        self.run("INSERT OR IGNORE INTO temp.set_aside (asset_id) VALUES (?1)", [asset])?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// Stores a thumbnail, or records that the file cannot be shown.
    pub fn store_thumbnail(&mut self, asset: i64, jpeg: Option<&[u8]>) -> Result<()> {
        let before = self.db.total_changes();
        let tx = self.db.transaction().map_err(failed)?;
        if let Some(jpeg) = jpeg {
            tx.execute(
                "INSERT INTO thumbnails.pictures (asset_id, sha256, jpeg)
                 SELECT id, sha256, ?2 FROM assets WHERE id = ?1
                 ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, jpeg = excluded.jpeg",
                params![asset, jpeg],
            )
            .map_err(failed)?;
        }
        tx.execute(
            "UPDATE assets SET thumbnail = ?2 WHERE id = ?1",
            params![asset, jpeg.is_some()],
        )
        .map_err(failed)?;
        tx.commit().map_err(failed)?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The picture for a capture, preferably from the camera's own rendering. A Live
    /// Photo shows its photo.
    pub fn thumbnail(&self, capture: i64) -> Result<Option<Vec<u8>>> {
        self.db
            .prepare_cached(
                // The checksum keeps a restored catalog from showing another
                // catalog's picture.
                "SELECT p.jpeg FROM captures m JOIN assets a ON a.capture_id = m.id
                 JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
                 WHERE m.id = ?1 OR m.lead_id = ?1 ORDER BY a.kind = 4, a.kind DESC LIMIT 1",
            )
            .and_then(|mut s| s.query_row([capture], |r| r.get(0)).optional())
            .map_err(failed)
    }
}
