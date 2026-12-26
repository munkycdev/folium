//! Photos that no counted copy protects, and the cards that have to be kept for them.

use crate::{Result, SqliteCatalog, failed};
use rusqlite::{Transaction, params};

/// Files that never had a counted copy on the archive, by the cards that hold them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unsaved {
    /// The friendly names of the cards. Any one of them has all of these files.
    pub cards: Vec<String>,
    /// How many files.
    pub files: u64,
    /// How many photos they make.
    pub photos: u64,
    /// How many videos. The motion of a Live Photo belongs to its photo.
    pub videos: u64,
    /// How many files that are neither.
    pub others: u64,
    /// Whether the cards had them when they were last listed as a whole. If not, no other
    /// card has them either.
    pub there: bool,
}

/// The file `a` never had a counted copy, and no source that Folium follows has it. One that
/// lost its copy is another matter: its card was emptied with good reason.
pub(crate) const NEVER_SAVED: &str = "a.archived_on IS NULL
     AND NOT EXISTS (SELECT 1 FROM archive_copies v
         WHERE v.asset_id = a.id AND v.verified_at IS NOT NULL AND v.state NOT IN ('aside', 'gone'))
     AND NOT EXISTS (SELECT 1 FROM source_copies e JOIN feeds f ON f.source_id = e.source_id
         WHERE e.asset_id = a.id AND e.available AND f.connected)";

impl SqliteCatalog {
    /// What only cards hold. `being_copied` is an item that is on its way.
    pub fn unsaved(&self, being_copied: Option<i64>) -> Result<Vec<Unsaved>> {
        self.all(
            &format!(
                "WITH held AS (SELECT DISTINCT a.id, a.photo_id, a.kind, s.source_id, s.available
                     FROM assets a JOIN source_copies s ON s.asset_id = a.id
                     WHERE {NEVER_SAVED} AND a.departed IS NULL AND s.source_id NOT IN (SELECT source_id FROM feeds)
                     AND (s.available OR NOT EXISTS (SELECT 1 FROM source_copies t
                         WHERE t.asset_id = a.id AND t.available
                         AND t.source_id NOT IN (SELECT source_id FROM feeds)))
                     AND a.id IS NOT (SELECT asset_id FROM batch_items WHERE id = ?1)),
                 files AS (SELECT id, photo_id, kind, available,
                         json_group_array(source_id ORDER BY source_id) AS cards
                     FROM held GROUP BY id)
                 SELECT (SELECT group_concat(o.label, char(31) ORDER BY o.id) FROM sources o
                         WHERE o.id IN (SELECT value FROM json_each(cards))),
                     count(*), count(DISTINCT CASE WHEN kind IN (1, 2) THEN photo_id END),
                     count(DISTINCT CASE WHEN kind IN (1, 2, 4) THEN photo_id END),
                     count(CASE WHEN kind NOT IN (1, 2, 4) THEN 1 END), available
                 FROM files GROUP BY cards, available ORDER BY cards, available DESC"
            ),
            [being_copied],
            |r| {
                let (photos, both): (u64, u64) = (r.get(2)?, r.get(3)?);
                let names: String = r.get(0)?;
                // Two cards can have one name.
                let mut cards: Vec<String> = Vec::new();
                for name in names.split('\u{1f}') {
                    if !cards.iter().any(|card| card == name) {
                        cards.push(name.to_owned());
                    }
                }
                Ok(Unsaved {
                    cards,
                    files: r.get(1)?,
                    photos,
                    videos: both - photos,
                    others: r.get(4)?,
                    there: r.get(5)?,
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
