//! Pictures of photos that only a card can give, while its import is approved.
//!
//! `?1` is always the list of approved batches. The engine decides about each reading,
//! so a mistake here cannot open a file that nobody approved.

use crate::{Result, SqliteCatalog, ThumbnailJob, failed};
use folium_engine::ports::Revision;
use rusqlite::{OptionalExtension, Row, params};

/// The card that has a file, by the batch that was approved for it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OnCard {
    /// The batch.
    pub batch: i64,
    /// What the file was like when it was read or listed.
    pub revision: Revision,
}

const JOB: &str = "SELECT a.id, i.path, coalesce(a.embedded_at, 0),
     coalesce(a.embedded_size, a.size), a.kind = 4, i.batch_id, i.size, i.modified, a.name,
     a.embedded_at IS NOT NULL";
/// From the items to their files.
const ITEMS: &str = "FROM json_each(?1) b
     CROSS JOIN batch_items i ON i.batch_id = b.value AND i.state = 'pending'
     CROSS JOIN assets a ON a.id = coalesce(i.asset_id, i.known_id)";
/// From the photo `?2` to its items.
const PHOTO: &str = "FROM assets a CROSS JOIN batch_items i ON i.id IN
         (SELECT id FROM batch_items WHERE asset_id = a.id
          UNION ALL SELECT id FROM batch_items WHERE known_id = a.id)
     WHERE a.photo_id = ?2 AND i.state = 'pending'
          AND i.batch_id IN (SELECT value FROM json_each(?1))";
const NOT_ASIDE: &str = "a.id NOT IN (SELECT asset_id FROM temp.aside_on_card)";
const NO_PREVIEW: &str = "NOT EXISTS (SELECT 1 FROM assets o CROSS JOIN thumbnails.previews p
         ON p.asset_id = o.id AND p.sha256 = o.sha256 WHERE o.photo_id = a.photo_id)";

fn list(batches: &[i64]) -> String {
    format!("[{}]", batches.iter().map(i64::to_string).collect::<Vec<_>>().join(","))
}

fn job(r: &Row<'_>) -> rusqlite::Result<ThumbnailJob> {
    let start: u64 = r.get(2)?;
    Ok(ThumbnailJob {
        asset: r.get(0)?,
        path: r.get(1)?,
        part: start..start + r.get::<_, u64>(3)?,
        is_video: r.get(4)?,
        card: Some(OnCard {
            batch: r.get(5)?,
            revision: Revision { size: r.get(6)?, modified: r.get(7)? },
        }),
    })
}

impl SqliteCatalog {
    /// The next thumbnail to make from a card. Files of the `visible` captures come first.
    pub fn next_card_thumbnail(
        &self,
        batches: &[i64],
        visible: &[i64],
    ) -> Result<Option<ThumbnailJob>> {
        let batches = list(batches);
        let sql = format!(
            "{JOB} {PHOTO} AND a.thumbnail IS NULL AND a.kind IN (1, 2, 4) AND {NOT_ASIDE} LIMIT 1"
        );
        for capture in visible {
            if let Some(found) = self.first(&sql, params![batches, capture])? {
                return Ok(Some(found));
            }
        }
        for kind in ["a.kind IN (1, 2)", "a.kind = 4"] {
            let sql = format!(
                "{JOB} {ITEMS} WHERE a.thumbnail IS NULL AND {kind} AND {NOT_ASIDE}
                 ORDER BY i.id DESC LIMIT 1"
            );
            if let Some(found) = self.first(&sql, [&batches])? {
                return Ok(Some(found));
            }
        }
        Ok(None)
    }

    /// What to read for the large picture of one photo, if it has none yet.
    pub fn card_preview(&self, batches: &[i64], capture: i64) -> Result<Option<ThumbnailJob>> {
        let sql = format!(
            "{JOB} {PHOTO} AND a.kind IN (1, 2) AND {NO_PREVIEW} AND {NOT_ASIDE}
             ORDER BY a.kind DESC LIMIT 1"
        );
        self.first(&sql, params![list(batches), capture])
    }

    /// The next large picture to make from a card while nobody waits for one.
    pub fn next_card_preview(&self, batches: &[i64]) -> Result<Option<ThumbnailJob>> {
        let sql = format!(
            "{JOB} {ITEMS} WHERE a.kind IN (1, 2) AND {NO_PREVIEW} AND {NOT_ASIDE}
             ORDER BY i.id DESC LIMIT 1"
        );
        let Some(found) = self.first(&sql, [list(batches)])? else { return Ok(None) };
        // The rendered picture of the same photo is the better one.
        let photo = "SELECT photo_id FROM assets WHERE id = ?1";
        let photo = self.all(photo, [found.asset], |r| r.get::<_, i64>(0))?;
        let best = photo.first().map(|photo| self.card_preview(batches, *photo)).transpose()?;
        Ok(best.flatten().or(Some(found)))
    }

    /// The file that shows a photo in its actual size, its name, and whether only a picture
    /// inside it is to be read.
    pub fn card_original(
        &self,
        batches: &[i64],
        capture: i64,
    ) -> Result<Option<(ThumbnailJob, String, bool)>> {
        let sql = format!("{JOB} {PHOTO} AND a.kind IN (1, 2) ORDER BY a.kind DESC LIMIT 1");
        self.db
            .prepare_cached(&sql)
            .and_then(|mut s| {
                s.query_row(params![list(batches), capture], |r| {
                    Ok((job(r)?, r.get(8)?, r.get(9)?))
                })
                .optional()
            })
            .map_err(failed)
    }

    /// Where the video that a photo is or has lies on the cards.
    pub fn card_video(&self, batches: &[i64], capture: i64) -> Result<Option<ThumbnailJob>> {
        let sql = format!("{JOB} {PHOTO} AND a.kind = 4 LIMIT 1");
        self.first(&sql, params![list(batches), capture])
    }

    /// Where a whole file is on the cards.
    pub(crate) fn whole_on_card(
        &self,
        batches: &[i64],
        asset: i64,
    ) -> Result<Option<ThumbnailJob>> {
        let sql = "SELECT a.id, i.path, 0, i.size, a.kind = 4, i.batch_id, i.size, i.modified
             FROM batch_items i JOIN assets a ON a.id = ?2
             WHERE i.id IN (SELECT id FROM batch_items WHERE asset_id = a.id
                            UNION ALL SELECT id FROM batch_items WHERE known_id = a.id)
                  AND i.state = 'pending' AND i.batch_id IN (SELECT value FROM json_each(?1))
             LIMIT 1";
        self.first(sql, params![list(batches), asset])
    }

    /// How many photos and videos still wait for a picture that these cards can give. `large`
    /// says whether there is room for large ones.
    pub fn card_pictures_left(&self, batches: &[i64], large: bool) -> Result<u64> {
        let sql = format!(
            "SELECT count(DISTINCT a.photo_id) {ITEMS} WHERE {NOT_ASIDE}
             AND ((a.thumbnail IS NULL AND a.kind IN (1, 2, 4))
                  OR (?2 AND a.kind IN (1, 2) AND {NO_PREVIEW}))"
        );
        self.db
            .prepare_cached(&sql)
            .and_then(|mut s| s.query_row(params![list(batches), large], |r| r.get(0)))
            .map_err(failed)
    }

    fn first(&self, sql: &str, params: impl rusqlite::Params) -> Result<Option<ThumbnailJob>> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_row(params, job).optional())
            .map_err(failed)
    }
}
