//! Pictures large enough for a whole screen, for as many photos as there is room.
//!
//! They share the file of the thumbnails and its rules: they can be made again,
//! and they never count as a copy of anything. When the room is used up no more
//! are made. None is removed for another. The finished picture of an edit is no preview: it
//! is kept for good, and in full size.

use crate::{Result, SqliteCatalog, ThumbnailJob, failed, small_originals};
use folium_domain::VolumeId;
use rusqlite::{OptionalExtension, Row, params};

/// The most that the pictures beside the catalog may take, in bytes.
const ROOM: u64 = 20_000_000_000;

/// How many captures one question looks at, so that nobody waits long for the catalog.
const STEP: i64 = 4096;

/// How far down the captures the previews have been made in this session. A copy that
/// becomes verified starts it again.
#[derive(Default)]
pub(crate) struct Progress {
    below: Option<i64>,
    volume: Option<VolumeId>,
}

impl Progress {
    /// A file can be read now that may belong above the place that was reached.
    pub(crate) fn start_again(&mut self) {
        self.below = None;
    }
}

/// What to do for the previews next.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NextPreview {
    /// Make this one.
    Make(ThumbnailJob),
    /// Ask again. There are more photos to look at.
    Look,
    /// There is nothing to do, or no room.
    Nothing,
}

/// The file whose picture a capture shows, if it is a photo that can be read from
/// the volume `?1`. `c` is the capture. `CROSS JOIN` keeps SQLite from starting with all
/// the copies on the volume, which takes hundreds of times as long.
const READABLE: &str = "CROSS JOIN assets a ON a.id =
         (SELECT b.id FROM assets b
              CROSS JOIN archive_copies h ON h.asset_id = b.id AND h.volume = ?1
                   AND h.state IN ('verified', 'found-identical', 'aside')
          WHERE b.photo_id = c.id AND b.kind IN (1, 2)
          ORDER BY b.kind DESC LIMIT 1)
     CROSS JOIN archive_copies k ON k.asset_id = a.id AND k.volume = ?1
          AND k.state IN ('verified', 'found-identical', 'aside')";
/// The same without those that have a preview already.
const WITHOUT: &str = "WHERE NOT EXISTS (SELECT 1 FROM thumbnails.previews p
                       WHERE p.asset_id = a.id AND p.sha256 = a.sha256)
          AND a.id NOT IN (SELECT asset_id FROM temp.aside)";
const JOB: &str = "SELECT a.id, k.path, coalesce(a.embedded_at, 0),
     coalesce(a.embedded_size, a.size), c.id FROM captures c";

fn next_question() -> String {
    format!(
        "{JOB} {READABLE} {WITHOUT} AND c.id < ?2 AND c.id >= ?2 - {STEP} AND c.lead_id IS NULL
         ORDER BY c.id DESC LIMIT 1"
    )
}

fn job(r: &Row<'_>) -> rusqlite::Result<(ThumbnailJob, i64)> {
    let start: u64 = r.get(2)?;
    let part = start..start + r.get::<_, u64>(3)?;
    let job = ThumbnailJob { asset: r.get(0)?, path: r.get(1)?, is_video: false, part, card: None };
    Ok((job, r.get(4)?))
}

impl SqliteCatalog {
    /// What to read for the preview of one photo. `None` means that there is one
    /// already or that the volume cannot give it.
    pub fn preview_job(&self, volume: &VolumeId, capture: i64) -> Result<Option<ThumbnailJob>> {
        self.db
            .prepare_cached(&format!("{JOB} {READABLE} {WITHOUT} AND c.id = ?2 LIMIT 1"))
            .and_then(|mut s| s.query_row(params![volume.as_str(), capture], job).optional())
            .map(|found| found.map(|(job, _)| job))
            .map_err(failed)
    }

    /// The file that shows a photo in its actual size, if the volume has a verified copy of
    /// it: a rendered picture if there is one, or else the RAW file. Returns its name, and
    /// whether only a picture inside the file is to be read.
    pub fn original_job(
        &self,
        volume: &VolumeId,
        capture: i64,
    ) -> Result<Option<(ThumbnailJob, String, bool)>> {
        self.db
            .prepare_cached(&format!(
                "SELECT a.id, k.path, coalesce(a.embedded_at, 0),
                     coalesce(a.embedded_size, a.size), c.id, a.name, a.embedded_at IS NOT NULL
                 FROM captures c {READABLE} WHERE c.id = ?2 LIMIT 1"
            ))
            .and_then(|mut s| {
                s.query_row(params![volume.as_str(), capture], |r| {
                    Ok((job(r)?.0, r.get::<_, Option<_>>(5)?.unwrap_or_default(), r.get(6)?))
                })
                .optional()
            })
            .map_err(failed)
    }

    /// The name of the video that a photo is or has, and whether it is only the motion of a
    /// Live Photo.
    pub fn video_of(&self, capture: i64) -> Result<Option<(String, bool)>> {
        self.db
            .prepare_cached(
                "SELECT a.name, EXISTS (SELECT 1 FROM assets o
                                        WHERE o.photo_id = a.photo_id AND o.kind IN (1, 2))
                 FROM assets a WHERE a.photo_id = ?1 AND a.kind = 4 ORDER BY a.id LIMIT 1",
            )
            .and_then(|mut s| {
                let name = |r: &Row<'_>| r.get::<_, Option<_>>(0).map(Option::unwrap_or_default);
                s.query_row([capture], |r| Ok((name(r)?, r.get(1)?))).optional()
            })
            .map_err(failed)
    }

    /// Where the volume has a verified copy of that video.
    pub fn video_job(&self, volume: &VolumeId, capture: i64) -> Result<Option<ThumbnailJob>> {
        self.db
            .prepare_cached(
                "SELECT a.id, k.path, 0, a.size, a.photo_id
                 FROM assets a CROSS JOIN archive_copies k ON k.asset_id = a.id AND k.volume = ?1
                      AND k.state IN ('verified', 'found-identical', 'aside')
                 WHERE a.photo_id = ?2 AND a.kind = 4 ORDER BY a.id LIMIT 1",
            )
            .and_then(|mut s| s.query_row(params![volume.as_str(), capture], job).optional())
            .map(|found| found.map(|(job, _)| ThumbnailJob { is_video: true, ..job }))
            .map_err(failed)
    }

    /// The next preview to make while nothing else is wanted, with the photos that
    /// came last first. `free` is what the disk has left.
    pub fn next_preview(&mut self, volume: &VolumeId, free: u64) -> Result<NextPreview> {
        if !self.has_room(free)? {
            return Ok(NextPreview::Nothing);
        }
        if self.previews.volume.as_ref() != Some(volume) {
            self.previews = Progress { below: None, volume: Some(volume.clone()) };
        }
        let below = match self.previews.below {
            Some(below) => below,
            None => self
                .db
                .query_row("SELECT coalesce(max(id), 0) + 1 FROM captures", [], |r| r.get(0))
                .map_err(failed)?,
        };
        let found = self
            .db
            .prepare_cached(&next_question())
            .and_then(|mut s| s.query_row(params![volume.as_str(), below], job).optional())
            .map_err(failed)?;
        let (below, next) = match found {
            Some((job, capture)) => (capture, NextPreview::Make(job)),
            None if below > STEP => (below - STEP, NextPreview::Look),
            None => (0, NextPreview::Nothing),
        };
        self.previews.below = Some(below);
        Ok(next)
    }

    /// Whether another preview may be kept. The pictures take at most a quarter of
    /// what the disk could give them, with the small originals.
    pub fn has_room(&self, free: u64) -> Result<bool> {
        let size = |name| {
            self.db
                .query_row(&format!("PRAGMA thumbnails.{name}"), [], |r| r.get::<_, u64>(0))
                .map_err(failed)
        };
        // Small originals have room of their own, whether they use it or not.
        let all = size("page_count")? * size("page_size")?;
        let used = all.saturating_sub(self.taken_by_small()?);
        Ok(used < (ROOM - small_originals::ROOM).min((all + free) * 3 / 16))
    }

    /// Keeps a preview, or records that the file cannot be shown.
    pub fn store_preview(&mut self, asset: i64, jpeg: Option<&[u8]>) -> Result<()> {
        let before = self.db.total_changes();
        self.run(
            "INSERT INTO thumbnails.previews (asset_id, sha256, jpeg)
             SELECT id, sha256, ?2 FROM assets WHERE id = ?1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, jpeg = excluded.jpeg",
            params![asset, jpeg],
        )?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The RAW file whose own preview a photo shows, and that preview if the file has a picture at
    /// all. `None` if another file or a finished version is shown, or if nothing was made yet.
    pub fn raw_preview(&self, capture: i64) -> Result<Option<(i64, Option<Vec<u8>>)>> {
        if let Some(edit) = self.preferred(capture)?
            && self.is_finished(edit.id)?
        {
            return Ok(None);
        }
        self.db
            .prepare_cached(
                "SELECT a.id, p.jpeg FROM assets a CROSS JOIN thumbnails.previews p
                      ON p.asset_id = a.id AND p.sha256 = a.sha256
                 WHERE a.photo_id = ?1 AND a.kind = 1 AND NOT EXISTS
                      (SELECT 1 FROM assets o WHERE o.photo_id = a.photo_id AND o.kind = 2)
                 ORDER BY a.id LIMIT 1",
            )
            .and_then(|mut s| s.query_row([capture], |r| Ok((r.get(0)?, r.get(1)?))).optional())
            .map_err(failed)
    }

    /// The preview that is kept for a photo. For a chosen edit it is a copy of its finished
    /// picture, or nothing until that copy is made.
    pub fn preview(&self, capture: i64) -> Result<Option<Vec<u8>>> {
        if let Some(edit) = self.preferred(capture)?
            && self.is_finished(edit.id)?
        {
            return self.edit_preview(edit.id);
        }
        self.db
            .prepare_cached(
                "SELECT p.jpeg FROM assets a CROSS JOIN thumbnails.previews p
                      ON p.asset_id = a.id AND p.sha256 = a.sha256
                 WHERE a.photo_id = ?1 AND p.jpeg IS NOT NULL
                 ORDER BY a.kind DESC LIMIT 1",
            )
            .and_then(|mut s| s.query_row([capture], |r| r.get(0)).optional())
            .map_err(failed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A new catalog has no statistics, and SQLite then guesses. With 93 photos a wrong
    /// guess took half a second for each picture.
    #[test]
    fn a_new_catalog_looks_at_its_captures_and_not_at_every_copy() {
        let catalog = SqliteCatalog::in_memory().unwrap();
        let mut plan =
            catalog.db.prepare(&format!("EXPLAIN QUERY PLAN {}", next_question())).unwrap();
        let steps: Vec<String> = plan
            .query_map(params!["field", 9], |r| r.get(3))
            .unwrap()
            .collect::<rusqlite::Result<_>>()
            .unwrap();
        assert!(steps[0].starts_with("SEARCH c USING INTEGER PRIMARY KEY"), "{steps:#?}");
        for step in steps.iter().filter(|s| s.contains("archive_copies") || s.contains(" h ")) {
            assert!(step.contains("asset_id=?"), "{steps:#?}");
        }
    }
}
