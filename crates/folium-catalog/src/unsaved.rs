//! Photos that no counted copy protects, and the cards that have to be kept for them.

use crate::{Result, SqliteCatalog, failed};
use rusqlite::{Transaction, params};

/// Files on one card that never had a counted copy on the archive.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unsaved {
    /// The card's friendly name.
    pub card: String,
    /// How many files.
    pub files: u64,
    /// How many photos and videos they make.
    pub photos: u64,
    /// Whether the card had them when it was last listed as a whole. If not, no other
    /// card has them either.
    pub there: bool,
}

/// The file `a` never had a counted copy, and no source that Folium follows has it. One that
/// lost its copy is another matter: its card was emptied with good reason.
const NEVER_SAVED: &str = "a.archived_on IS NULL
     AND NOT EXISTS (SELECT 1 FROM archive_copies v
         WHERE v.asset_id = a.id AND v.verified_at IS NOT NULL)
     AND NOT EXISTS (SELECT 1 FROM source_copies e JOIN feeds f ON f.source_id = e.source_id
         WHERE e.asset_id = a.id AND e.available AND f.connected)";

impl SqliteCatalog {
    /// What only cards hold, for each card.
    pub fn unsaved(&self) -> Result<Vec<Unsaved>> {
        self.all(
            &format!(
                "SELECT o.label, count(DISTINCT a.id), count(DISTINCT a.photo_id), s.available
                 FROM assets a JOIN source_copies s ON s.asset_id = a.id
                      JOIN sources o ON o.id = s.source_id
                 WHERE {NEVER_SAVED} AND (s.available OR NOT EXISTS
                     (SELECT 1 FROM source_copies t WHERE t.asset_id = a.id AND t.available))
                 GROUP BY o.id, s.available ORDER BY o.id, s.available DESC"
            ),
            [],
            |r| {
                Ok(Unsaved {
                    card: r.get(0)?,
                    files: r.get(1)?,
                    photos: r.get(2)?,
                    there: r.get(3)?,
                })
            },
        )
    }
}

/// Remembers for each item of a new batch what an earlier one read there.
pub(crate) fn recognise(tx: &Transaction<'_>, batch: i64) -> Result<()> {
    tx.execute(
        "UPDATE batch_items SET known_id = (SELECT s.asset_id FROM source_copies s
             WHERE s.source_id = (SELECT source_id FROM batches WHERE id = ?1)
             AND s.path = batch_items.path AND s.size = batch_items.size
             AND s.modified = batch_items.modified AND s.available
             ORDER BY s.last_seen DESC, s.id DESC LIMIT 1)
         WHERE batch_id = ?1",
        [batch],
    )
    .map(drop)
    .map_err(failed)
}

/// A card was listed as a whole. Files that are not there any more are not asked for
/// again. An empty list may come from a damaged card, so it proves nothing.
pub(crate) fn compare_card(tx: &Transaction<'_>, batch: i64) -> Result<()> {
    let run = |sql: &str| tx.execute(sql, [batch]).map(drop).map_err(failed);
    run(&format!(
        "UPDATE source_copies SET available = EXISTS (SELECT 1 FROM batch_items i
             WHERE i.batch_id = ?1 AND i.path = source_copies.path AND i.size = source_copies.size)
         WHERE source_id = (SELECT source_id FROM batches WHERE id = ?1 AND scope = 'everything')
         AND EXISTS (SELECT 1 FROM batch_items WHERE batch_id = ?1)
         AND EXISTS (SELECT 1 FROM assets a WHERE a.id = source_copies.asset_id AND {NEVER_SAVED})"
    ))?;
    run("UPDATE batch_items SET state = 'attention:source-missing' WHERE state = 'pending'
         AND batch_id IN (SELECT old.id FROM batches old JOIN batches new
             ON new.source_id = old.source_id
             WHERE new.id = ?1 AND old.id < ?1 AND new.scope = 'everything')
         AND EXISTS (SELECT 1 FROM batch_items WHERE batch_id = ?1)
         AND path NOT IN (SELECT path FROM batch_items WHERE batch_id = ?1)")
}

/// A place on a card holds one file. What it gave before is not there any more.
pub(crate) fn replaced(tx: &Transaction<'_>, item: i64, asset: i64) -> Result<()> {
    tx.execute(
        &format!(
            "UPDATE source_copies SET available = 0
             FROM batch_items i JOIN batches b ON b.id = i.batch_id
             WHERE i.id = ?1 AND i.remote IS NULL AND source_copies.source_id = b.source_id
             AND source_copies.path = i.path AND source_copies.asset_id <> ?2
             AND EXISTS (SELECT 1 FROM assets a WHERE a.id = source_copies.asset_id
                 AND {NEVER_SAVED})"
        ),
        params![item, asset],
    )
    .map(drop)
    .map_err(failed)
}
