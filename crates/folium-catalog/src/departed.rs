//! Files that were deleted at their source and that no other place has (ADR 022).

use crate::browse::PHOTO;
use crate::{Result, SqliteCatalog, failed};
use rusqlite::{Connection, OptionalExtension, Params, params};

/// The file `a` is gone: the archive never had it, no card and no source has it, and a source
/// that once had it said so. Whatever is not certain counts as there.
const GONE: &str =
    "(EXISTS (SELECT 1 FROM source_copies s JOIN feeds f ON f.source_id = s.source_id
         WHERE s.asset_id = a.id)
     AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
         AND v.state NOT IN ('never-created', 'name-taken', 'interrupted', 'damaged'))
     AND NOT EXISTS (SELECT 1 FROM source_copies s WHERE s.asset_id = a.id AND s.available
         AND s.source_id NOT IN (SELECT source_id FROM feeds))
     AND NOT EXISTS (SELECT 1 FROM feed_files x WHERE x.asset_id = a.id AND x.available)
     -- It changed there, and nobody has read it since.
     AND NOT EXISTS (SELECT 1 FROM batch_items i JOIN batches b ON b.id = i.batch_id
         JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
         WHERE i.asset_id = a.id AND x.available AND x.asset_id IS NULL)
     -- A source may have given the same file another identity.
     AND NOT EXISTS (SELECT 1 FROM feed_files x WHERE x.size = a.size
         AND x.asset_id IS NULL AND x.available))";

/// Judges again whether these files are gone. `which` is a question for their numbers.
fn judge(db: &Connection, which: &str, values: impl Params) -> Result<()> {
    db.prepare_cached(&format!(
        "UPDATE assets AS a SET departed = CASE WHEN a.departed IS NULL THEN unixepoch() END
         WHERE a.id IN ({which}) AND (a.departed IS NULL) = {GONE}"
    ))
    .and_then(|mut s| s.execute(values))
    .map(drop)
    .map_err(failed)
}

/// A page of a source was about this file, by its name there. All of the page is known by now.
pub(crate) fn after_page(db: &Connection, source: i64, remote: &str) -> Result<()> {
    judge(
        db,
        "SELECT i.asset_id FROM batch_items i JOIN batches b ON b.id = i.batch_id
         WHERE i.remote = ?2 AND i.asset_id IS NOT NULL AND b.source_id = ?1",
        params![source, remote],
    )
}

/// A file of this size appeared somewhere or went away, and nobody has read it. Those that are
/// not gone only wait for the last such file, so they are not looked at before that. A camera
/// can write thousands of files of one size.
pub(crate) fn after_size(db: &Connection, size: u64) -> Result<()> {
    judge(
        db,
        "SELECT id FROM assets WHERE size = ?1 AND departed IS NOT NULL
         UNION ALL SELECT id FROM assets WHERE size = ?1 AND archived_on IS NULL
             AND NOT EXISTS (SELECT 1 FROM feed_files WHERE size = ?1 AND asset_id IS NULL
                 AND available)",
        [size],
    )
}

/// The content of an item is known now. Others may have waited for that.
pub(crate) fn after_reading(db: &Connection, item: i64, asset: i64) -> Result<()> {
    judge(
        db,
        "SELECT ?2 UNION SELECT o.asset_id FROM batch_items i
             JOIN batch_items o ON o.remote = i.remote AND o.asset_id IS NOT NULL
             WHERE i.id = ?1",
        [item, asset],
    )?;
    let size: Option<u64> = db
        .prepare_cached("SELECT size FROM batch_items WHERE id = ?1 AND remote IS NOT NULL")
        .and_then(|mut s| s.query_row([item], |r| r.get(0)).optional())
        .map_err(failed)?;
    size.map_or(Ok(()), |size| after_size(db, size))
}

/// A copy came to its end, whichever that was.
pub(crate) fn after_copy(db: &Connection, copy: i64) -> Result<()> {
    judge(db, "SELECT asset_id FROM archive_copies WHERE id = ?1", [copy])
}

/// A card was listed as a whole for this batch.
pub(crate) fn after_card(db: &Connection, batch: i64) -> Result<()> {
    judge(
        db,
        "SELECT s.asset_id FROM source_copies s JOIN assets g ON g.id = s.asset_id
             WHERE s.source_id = (SELECT source_id FROM batches WHERE id = ?1)
             AND NOT s.available AND g.archived_on IS NULL",
        [batch],
    )
}

/// What is known and nowhere any more.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Departed {
    /// Photos of which no file is left.
    pub photos: u64,
    /// Files that were deleted before anybody had read them. The report of their source has
    /// their names.
    pub unread: u64,
}

/// The item `i` was deleted at its source before it was read.
pub(crate) const DELETED_UNREAD: &str = "(i.remote IS NOT NULL AND i.asset_id IS NULL
     AND i.state = 'attention:source-missing' AND EXISTS (SELECT 1 FROM batches b
         JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
         WHERE b.id = i.batch_id AND NOT x.available))";

impl SqliteCatalog {
    /// Photos and files that were deleted at their source and that no other place has.
    pub fn departed(&self) -> Result<Departed> {
        self.db
            .prepare_cached(&format!(
                "SELECT (SELECT count(*) FROM captures c WHERE c.departed IS NOT NULL AND {PHOTO}),
                     (SELECT count(*) FROM (SELECT DISTINCT h.source_id, i.remote
                         FROM batch_items i JOIN batches h ON h.id = i.batch_id
                         WHERE {DELETED_UNREAD}))"
            ))
            .and_then(|mut s| {
                s.query_row([], |r| Ok(Departed { photos: r.get(0)?, unread: r.get(1)? }))
            })
            .map_err(failed)
    }
}
