//! Small originals, for editing a photo while the drive with its file is away (ADR 038). They share the
//! file of the thumbnails and its rules: each can be made again, none counts as a copy of anything, and
//! none is removed for another.

use crate::{Result, SqliteCatalog, failed};
use folium_domain::VolumeId;
use rusqlite::{OptionalExtension, params};

/// The part of the room beside the catalog that is theirs, in bytes.
pub(crate) const ROOM: u64 = 5_000_000_000;

/// A file that has no small original yet and should have one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WithoutSmall {
    /// Its photo.
    pub photo: i64,
    /// The file.
    pub asset: i64,
    /// Whether it is a RAW file.
    pub is_raw: bool,
}

/// How many of the photos that should have one have it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SmallOriginals {
    /// Those that can be edited without their files.
    pub ready: u64,
    /// All of them, without those that can have none.
    pub wanted: u64,
}

/// The photos that should have one: in the Lightbox, picked, with four or five stars, or edited. `c` is
/// the photo and `a` its file: the one that was edited, or else the RAW file.
const WANTED: &str = "SELECT c.id AS photo, a.id AS file, a.kind = 1, CASE WHEN c.gathered THEN 0 WHEN c.flagged THEN 1
         WHEN c.rating > 3 THEN 2 ELSE 3 END AS rank, c.captured
     FROM (SELECT id FROM captures WHERE lead_id IS NULL AND gathered
           UNION SELECT id FROM captures WHERE lead_id IS NULL AND flagged
           UNION SELECT id FROM captures WHERE lead_id IS NULL AND rating > 3
           UNION SELECT e.photo_id FROM drafts d JOIN assets e ON e.id = d.asset_id) w
     CROSS JOIN captures c ON c.id = w.id
     CROSS JOIN assets a ON a.id = (SELECT b.id FROM assets b WHERE b.photo_id = c.id AND b.kind IN (1, 2)
         ORDER BY (SELECT max(d.id) FROM drafts d WHERE d.asset_id = b.id) DESC NULLS LAST, b.kind, b.id
         LIMIT 1)";

impl SqliteCatalog {
    /// The small original of a file, if this release of the engine has made one of this very content.
    pub fn small_original(&self, asset: i64, release: &str) -> Result<Option<Vec<u8>>> {
        self.db
            .prepare_cached(
                "SELECT s.small FROM assets a JOIN thumbnails.small_originals s
                      ON s.asset_id = a.id AND s.sha256 = a.sha256
                 WHERE a.id = ?1 AND s.release = ?2 AND s.small IS NOT NULL",
            )
            .and_then(|mut s| {
                s.query_row([&asset as &dyn rusqlite::ToSql, &release], |r| r.get(0)).optional()
            })
            .map_err(failed)
    }

    /// The files of a photo that have one.
    pub fn have_small_originals(&self, photo: i64, release: &str) -> Result<Vec<i64>> {
        self.all(
            "SELECT a.id FROM assets a JOIN thumbnails.small_originals s
                  ON s.asset_id = a.id AND s.sha256 = a.sha256
             WHERE a.photo_id = ?1 AND s.release = ?2 AND s.size > 0 ORDER BY a.id",
            params![photo, release],
            |r| r.get(0),
        )
    }

    /// Whether another one may be kept. They take at most a sixteenth of what the disk could give.
    pub fn has_room_for_small(&self, free: u64) -> Result<bool> {
        let used = self.taken_by_small()?;
        Ok(used < ROOM.min((used + free) / 16))
    }

    /// What they take now, in bytes.
    pub(crate) fn taken_by_small(&self) -> Result<u64> {
        self.db
            .prepare_cached("SELECT coalesce(sum(size), 0) FROM thumbnails.small_originals")
            .and_then(|mut s| s.query_row([], |r| r.get(0)))
            .map_err(failed)
    }

    /// Keeps the small original that this release of the engine has made of a file, or notes that it makes
    /// none of it.
    pub fn keep_small_original(
        &mut self,
        asset: i64,
        release: &str,
        small: Option<&[u8]>,
    ) -> Result<()> {
        let before = self.db.total_changes();
        let size = small.map_or(0, <[u8]>::len) as i64;
        self.run(
            "INSERT INTO thumbnails.small_originals (asset_id, sha256, release, size, small)
             SELECT id, sha256, ?2, ?3, ?4 FROM assets WHERE id = ?1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, release = excluded.release,
                 size = excluded.size, small = excluded.small",
            params![asset, release, size, small],
        )?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The next file to make one of, among those that the volume can give. First come the photos in the
    /// Lightbox, then the picked ones, those with many stars and those that were edited before, and in each
    /// of these the latest. `passed` were tried in vain in this session.
    pub fn next_small_original(
        &self,
        volume: &VolumeId,
        release: &str,
        passed: &[i64],
    ) -> Result<Option<WithoutSmall>> {
        let passed: String = passed.iter().map(|asset| format!(", {asset}")).collect();
        self.db
            .prepare(&format!(
                "{WANTED} WHERE a.id NOT IN (0{passed})
                      AND NOT EXISTS (SELECT 1 FROM thumbnails.small_originals s WHERE s.asset_id = a.id
                          AND s.sha256 = a.sha256 AND s.release = ?2)
                      AND EXISTS (SELECT 1 FROM archive_copies k WHERE k.asset_id = a.id
                          AND k.volume = ?1 AND k.state IN ('verified', 'found-identical', 'aside'))
                 ORDER BY rank, c.captured DESC, c.id DESC LIMIT 1"
            ))
            .and_then(|mut s| {
                s.query_row(params![volume.as_str(), release], |r| {
                    Ok(WithoutSmall { photo: r.get(0)?, asset: r.get(1)?, is_raw: r.get(2)? })
                })
                .optional()
            })
            .map_err(failed)
    }

    /// How far they have come.
    pub fn small_originals(&self, release: &str) -> Result<SmallOriginals> {
        self.db
            .prepare_cached(&format!(
                "SELECT count(s.size), count(*) FROM ({WANTED}) w JOIN assets a ON a.id = w.file
                 LEFT JOIN thumbnails.small_originals s ON s.asset_id = a.id AND s.sha256 = a.sha256
                      AND s.release = ?1
                 WHERE s.size IS NULL OR s.size > 0"
            ))
            .and_then(|mut s| {
                s.query_row([release], |r| {
                    Ok(SmallOriginals { ready: r.get(0)?, wanted: r.get(1)? })
                })
            })
            .map_err(failed)
    }
}
