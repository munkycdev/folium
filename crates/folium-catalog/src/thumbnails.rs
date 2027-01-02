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
             -- Nothing here is a secret, and there is a lot of it.
             PRAGMA thumbnails.secure_delete = OFF;
             CREATE TABLE IF NOT EXISTS thumbnails.pictures (
                 asset_id INTEGER PRIMARY KEY,
                 sha256   TEXT NOT NULL,
                 jpeg     BLOB NOT NULL
             ) STRICT;
             CREATE TABLE IF NOT EXISTS thumbnails.previews (
                 asset_id INTEGER PRIMARY KEY,
                 sha256   TEXT NOT NULL,
                 jpeg     BLOB
             ) STRICT;
             CREATE TABLE IF NOT EXISTS thumbnails.edits (
                 edit_id INTEGER PRIMARY KEY,
                 sha256  TEXT NOT NULL,
                 jpeg    BLOB,
                 large   BLOB
             ) STRICT;
             -- For editing without the file (ADR 038). Without one the engine makes none of it.
             CREATE TABLE IF NOT EXISTS thumbnails.small_originals (
                 asset_id INTEGER PRIMARY KEY,
                 sha256   TEXT NOT NULL,
                 release  TEXT NOT NULL,
                 size     INTEGER NOT NULL,
                 small    BLOB
             ) STRICT;
             -- What a model said about the picture of a file (ADR 034), one word on a line.
             CREATE TABLE IF NOT EXISTS thumbnails.looks (
                 asset_id  INTEGER PRIMARY KEY,
                 sha256    TEXT NOT NULL,
                 model     TEXT NOT NULL,
                 side      INTEGER NOT NULL,
                 looked_at INTEGER NOT NULL DEFAULT (unixepoch()),
                 refused   INTEGER NOT NULL,
                 words     TEXT NOT NULL
             ) STRICT;
             -- Where macOS saw faces in the picture of a file, and which it holds for one person (ADR 045). One face on a
             -- line: its number there, its group or -, and its place. No line says that there is none.
             CREATE TABLE IF NOT EXISTS thumbnails.face_looks (
                 asset_id  INTEGER PRIMARY KEY,
                 sha256    TEXT NOT NULL,
                 -- Which collection of macOS the numbers and groups belong to.
                 mark      TEXT NOT NULL,
                 is_large  INTEGER NOT NULL,
                 wide      INTEGER NOT NULL,
                 high      INTEGER NOT NULL,
                 looked_at INTEGER NOT NULL DEFAULT (unixepoch()),
                 -- Whether the groups were made with these faces.
                 grouped   INTEGER NOT NULL,
                 faces     TEXT NOT NULL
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
    let compare = || {
        db.execute(
            "UPDATE assets SET thumbnail = NULL WHERE thumbnail = 1 AND NOT EXISTS
                 (SELECT 1 FROM thumbnails.pictures p
                  WHERE p.asset_id = assets.id AND p.sha256 = assets.sha256)",
            [],
        )
    };
    if compare().is_err() {
        // A damaged thumbnail file must not pass for a damaged catalog.
        db.execute_batch("DETACH thumbnails").map_err(failed)?;
        open(":memory:").map_err(failed)?;
        compare().map_err(failed)?;
    }
    db.execute_batch(
        // Nothing is removed from these. What was set aside before the last visit of a drive or
        // a card does not count any more.
        "CREATE TEMP TABLE visits (id INTEGER PRIMARY KEY) STRICT;
         INSERT INTO temp.visits DEFAULT VALUES;
         CREATE TEMP TABLE set_aside (asset_id INTEGER PRIMARY KEY, visit INTEGER) STRICT;
         CREATE TEMP VIEW aside AS SELECT asset_id FROM set_aside
             WHERE visit = (SELECT max(id) FROM visits);
         CREATE TEMP TABLE set_aside_on_card (asset_id INTEGER PRIMARY KEY, visit INTEGER) STRICT;
         CREATE TEMP VIEW aside_on_card AS SELECT asset_id FROM set_aside_on_card
             WHERE visit = (SELECT max(id) FROM visits);",
    )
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
                  AND k.state IN ('verified', 'found-identical', 'aside')
             WHERE a.thumbnail IS NULL
                  AND a.id NOT IN (SELECT asset_id FROM temp.aside)";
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

    /// Passes over a file that could not be read on the drive, or on its card. The other place
    /// may still give it. It is tried again after `try_set_aside_again`.
    pub fn set_thumbnail_aside(&mut self, asset: i64, on_card: bool) -> Result<()> {
        let before = self.db.total_changes();
        let table = if on_card { "set_aside_on_card" } else { "set_aside" };
        self.run(
            &format!(
                "INSERT INTO temp.{table} (asset_id, visit) SELECT ?1, max(id) FROM temp.visits
                 WHERE true ON CONFLICT DO UPDATE SET visit = excluded.visit"
            ),
            [asset],
        )?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// A drive or a card has come. What could not be read before may be readable now.
    pub fn try_set_aside_again(&mut self) -> Result<()> {
        self.run("INSERT INTO temp.visits DEFAULT VALUES", []).map(drop)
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
            // A picture that could not be measured may have been the fault of the one before.
            "UPDATE assets SET thumbnail = ?2,
                 coloured_by = CASE WHEN slate IS NULL THEN 0 ELSE coloured_by END WHERE id = ?1",
            params![asset, jpeg.is_some()],
        )
        .map_err(failed)?;
        tx.commit().map_err(failed)?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The picture for a capture: of the edit that was chosen for it, or preferably from the
    /// camera's own rendering. A Live Photo shows its photo.
    pub fn thumbnail(&self, capture: i64) -> Result<Option<Vec<u8>>> {
        if let Some(edit) = self.preferred(capture)?
            && let Some(picture) = self.edit_thumbnail(edit.id)?
        {
            return Ok(Some(picture));
        }
        self.db
            .prepare_cached(
                // The checksum keeps a restored catalog from showing another
                // catalog's picture.
                "SELECT p.jpeg FROM captures m JOIN assets a ON a.capture_id = m.id
                 JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
                 WHERE m.id = ?1 OR m.lead_id = ?1 
                 ORDER BY a.kind = 4, a.kind DESC, a.departed IS NOT NULL LIMIT 1",
            )
            .and_then(|mut s| s.query_row([capture], |r| r.get(0)).optional())
            .map_err(failed)
    }
}
