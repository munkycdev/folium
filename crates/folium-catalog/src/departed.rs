//! Files that were deleted at their source and that no other place has (ADR 022).

use crate::browse::PHOTO;
use crate::{Result, SqliteCatalog, collections, failed, marks, people, scans, tagging};
use rusqlite::{Connection, OptionalExtension, Params, params};

/// Somewhere lies a file of this size that nobody has read, so it may be any file of this size.
/// A source may have given it another identity, and on the drive it may be a copy that Folium did
/// not make. What lies in a folder that cannot be opened now is still there. A type or a damaged
/// copy that Folium never reads is no reason to wait. `more` narrows it down.
fn may_be_there(size: &str, more: &str) -> String {
    let (at_a_source, on_the_drive) =
        (more.replace("$path", "x.path"), more.replace("$path", "d.path"));
    format!(
        "(EXISTS (SELECT 1 FROM feed_files x WHERE x.size = {size} AND x.asset_id IS NULL
             AND x.available AND folium_kind(x.path) <> 16 {at_a_source})
         OR EXISTS (SELECT 1 FROM drive_files d WHERE d.size = {size} AND d.asset_id IS NULL
             AND NOT d.incomplete {on_the_drive}
             AND NOT EXISTS (SELECT 1 FROM scans z WHERE z.id = (SELECT max(id) FROM scans
                     WHERE volume = d.volume AND ended IS NOT NULL)
                 AND z.id > d.look AND NOT EXISTS (SELECT 1 FROM problems p
                     WHERE p.scan_id = z.id AND {}))))",
        scans::closed("d.path")
    )
}

/// The file `a` is gone: the archive never had it, no card and no source has it, and a source
/// that once had it said so, or a look at a folder that Folium follows (ADR 028). Whatever is not
/// certain counts as there. An export only speaks for what it brings, so what one has brought is
/// never gone (ADR 014).
const GONE: &str =
    "((EXISTS (SELECT 1 FROM source_copies s JOIN feeds f ON f.source_id = s.source_id
             WHERE s.asset_id = a.id)
         OR EXISTS (SELECT 1 FROM archive_copies v JOIN folders f ON f.volume = v.volume
             WHERE v.asset_id = a.id AND v.state IN ('missing', 'replaced')))
     AND NOT EXISTS (SELECT 1 FROM source_copies s JOIN feeds f ON f.source_id = s.source_id
         WHERE s.asset_id = a.id AND f.scope <> 'whole')
     AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
         AND v.state NOT IN ('never-created', 'name-taken', 'interrupted')
         AND NOT (v.state IN ('missing', 'replaced') AND v.volume IN (SELECT volume FROM folders)))
     AND NOT EXISTS (SELECT 1 FROM source_copies s WHERE s.asset_id = a.id AND s.available
         AND s.source_id NOT IN (SELECT source_id FROM feeds))
     AND NOT EXISTS (SELECT 1 FROM feed_files x WHERE x.asset_id = a.id AND x.available)
     -- It changed there, and nobody has read it since.
     AND NOT EXISTS (SELECT 1 FROM batch_items i JOIN batches b ON b.id = i.batch_id
         JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
         WHERE i.asset_id = a.id AND x.available AND x.asset_id IS NULL))";

/// Judges again whether these files are gone. `which` is a question for their numbers. A file that
/// is gone does not come back for one that only has its size, but for one that has its name too.
fn judge(db: &Connection, which: &str, values: impl Params) -> Result<()> {
    let changed: Vec<i64> = db
        .prepare_cached(&format!(
            "UPDATE assets AS a SET departed = CASE WHEN a.departed IS NULL THEN unixepoch() END
         WHERE a.id IN ({which}) AND CASE WHEN a.departed IS NULL THEN {GONE} AND NOT {}
             ELSE NOT {GONE} OR {} END RETURNING id",
            may_be_there("a.size", ""),
            may_be_there("a.size", "AND folium_base($path) = folium_base(a.name)"),
        ))
        .and_then(|mut s| s.query_map(values, |r| r.get(0))?.collect())
        .map_err(failed)?;
    changed.into_iter().try_for_each(|asset| hand_on(db, asset))
}

/// If this file is gone and its source has a newer version of it, that one takes over what was said
/// about its photo (Dave, ADR 022). A file with another capture time is another photo that has the
/// name now, and what came before it has nothing to do with what comes after it. A photo that is
/// still in view, such as the RAW beside an edited JPEG, goes its own way from then on.
fn hand_on(db: &Connection, asset: i64) -> Result<()> {
    let photos: Vec<(i64, i64, Option<i64>)> = db
        .prepare_cached(
            "WITH versions AS MATERIALIZED (
                 SELECT b.source_id, i.remote, i.id AS item, g.id AS asset, g.photo_id AS photo,
                     CASE WHEN EXISTS (SELECT 1 FROM given_dates d
                         WHERE d.capture_id = c.id AND d.day IS NOT NULL)
                     THEN '' ELSE c.captured END AS taken
                 FROM batch_items h JOIN batches k ON k.id = h.batch_id
                 JOIN batch_items i ON i.remote = h.remote
                 JOIN batches b ON b.id = i.batch_id AND b.source_id = k.source_id
                 JOIN assets g ON g.id = i.asset_id JOIN captures c ON c.id = g.capture_id
                 WHERE h.asset_id = ?1)
             SELECT DISTINCT o.photo, n.photo,
                 CASE WHEN p.departed IS NULL THEN a.departed END
             FROM assets a JOIN captures p ON p.id = a.photo_id
             JOIN versions o ON o.asset = a.id
             JOIN feed_files x ON x.source_id = o.source_id AND x.remote = o.remote AND x.available
             JOIN versions n ON n.source_id = o.source_id AND n.remote = o.remote
                 AND n.asset = x.asset_id
             WHERE a.id = ?1 AND a.departed IS NOT NULL AND n.photo <> o.photo
             AND (o.taken = n.taken AND o.taken <> '' OR '' IN (o.taken, n.taken)
                 AND NOT EXISTS (SELECT 1 FROM versions v WHERE v.source_id = o.source_id
                     AND v.remote = o.remote AND v.item > o.item
                     AND v.taken NOT IN ('', max(o.taken, n.taken))))",
        )
        .and_then(|mut s| {
            s.query_map([asset], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect()
        })
        .map_err(failed)?;
    for (from, to, until) in photos {
        marks::hand_on(db, from, to, until)?;
        collections::hand_on(db, from, to, until)?;
        tagging::hand_on(db, from, to, until)?;
        people::hand_on(db, from, to, until)?;
    }
    Ok(())
}

/// A page of a source was about this file, by its name there. All of the page is known by now.
pub(crate) fn after_page(db: &Connection, source: i64, remote: &str) -> Result<()> {
    judge(
        db,
        "SELECT i.asset_id FROM batch_items i JOIN batches b ON b.id = i.batch_id
         WHERE i.remote = ?2 AND i.asset_id IS NOT NULL AND b.source_id = ?1",
        params![source, remote],
    )?;
    // An earlier version may be gone for long, and the newer one only came back.
    let versions: Vec<i64> = db
        .prepare_cached(
            "SELECT DISTINCT i.asset_id FROM batch_items i JOIN batches b ON b.id = i.batch_id
             WHERE i.remote = ?2 AND i.asset_id IS NOT NULL AND b.source_id = ?1",
        )
        .and_then(|mut s| s.query_map(params![source, remote], |r| r.get(0))?.collect())
        .map_err(failed)?;
    versions.into_iter().try_for_each(|asset| hand_on(db, asset))
}

/// A file of this size appeared somewhere or went away, and nobody has read it. Those that are
/// not gone only wait for the last such file, so they are not looked at before that. A camera
/// can write thousands of files of one size.
pub(crate) fn after_size(db: &Connection, size: u64) -> Result<()> {
    judge(
        db,
        &format!(
            "SELECT id FROM assets WHERE size = ?1 AND archived_on IS NULL
                 AND departed IS NOT NULL
             UNION ALL SELECT id FROM assets WHERE size = ?1 AND archived_on IS NULL
                 AND NOT {}",
            may_be_there("?1", "")
        ),
        [size],
    )
}

/// A drive was listed to its end, so other files may lie there unread than before.
pub(crate) fn after_look(db: &Connection) -> Result<()> {
    judge(db, "SELECT id FROM assets WHERE archived_on IS NULL", [])
}

/// Another file is at this place in a folder that Folium follows.
pub(crate) fn after_change(db: &Connection, volume: &str, path: &str) -> Result<()> {
    judge(
        db,
        "SELECT asset_id FROM archive_copies WHERE volume = ?1 AND path = ?2
             AND state = 'replaced'",
        [volume, path],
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
             AND g.archived_on IS NULL",
        [batch],
    )
}

/// What is known and nowhere any more.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Departed {
    /// Photos with a file that is gone.
    pub photos: u64,
    /// Those of the others that still have another file, and are shown as before.
    pub in_part: u64,
    /// Those where the source has a newer version of each file that is gone.
    pub replaced: u64,
    /// Files that were deleted before anybody had read them. The report of their source has
    /// their names.
    pub unread: u64,
}

/// The item `i` was deleted at its source before it was read, so nothing can be done about it.
pub(crate) const DELETED_UNREAD: &str = "(i.remote IS NOT NULL AND i.asset_id IS NULL
     AND i.state = 'attention:source-missing' AND EXISTS (SELECT 1 FROM batches b
         JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
         WHERE b.id = i.batch_id AND NOT x.available))";

/// The item `i` has not only another identity now, because no file of its name and size is known.
const NOT_MOVED: &str = "(NOT EXISTS (SELECT 1 FROM assets g WHERE g.size = i.size
         AND folium_base(g.name) = folium_base(i.path))
     AND NOT EXISTS (SELECT 1 FROM feed_files y WHERE y.size = i.size AND y.asset_id IS NULL
         AND y.available AND folium_base(y.path) = folium_base(i.path)))";

/// The source has a newer version of each file of the photo `c` that is gone. In a folder that is
/// another file under the same name.
pub(crate) const ONLY_REPLACED: &str = "NOT EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id
     AND a.departed IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM archive_copies v JOIN folders f ON f.volume = v.volume
         JOIN drive_files d ON d.volume = v.volume AND d.path = v.path
         WHERE v.asset_id = a.id AND v.state = 'replaced' AND d.asset_id IS NOT NULL)
     AND NOT EXISTS (SELECT 1 FROM batch_items i
         JOIN batches b ON b.id = i.batch_id
         JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
         WHERE i.asset_id = a.id AND x.available))";

/// Whether this file is gone because its source has a newer version of it.
pub(crate) fn older(asset: &str) -> String {
    format!(
        "(EXISTS (SELECT 1 FROM assets g JOIN batch_items gi ON gi.asset_id = g.id
             JOIN batches gb ON gb.id = gi.batch_id
             JOIN feed_files gx ON gx.source_id = gb.source_id AND gx.remote = gi.remote
             WHERE g.id = {asset} AND g.departed IS NOT NULL AND gx.available)
         OR EXISTS (SELECT 1 FROM assets g JOIN archive_copies gv ON gv.asset_id = g.id
             JOIN folders gf ON gf.volume = gv.volume
             JOIN drive_files gd ON gd.volume = gv.volume AND gd.path = gv.path
             WHERE g.id = {asset} AND g.departed IS NOT NULL AND gv.state = 'replaced'
             AND gd.asset_id IS NOT NULL))"
    )
}

impl SqliteCatalog {
    /// Photos and files that were deleted at their source and that no other place has.
    pub fn departed(&self) -> Result<Departed> {
        self.db
            .prepare_cached(&format!(
                "SELECT count(*), coalesce(sum(c.departed IS NULL AND NOT {ONLY_REPLACED}), 0),
                     coalesce(sum({ONLY_REPLACED}), 0),
                     (SELECT count(*) FROM (SELECT DISTINCT h.source_id, i.remote
                         FROM batch_items i JOIN batches h ON h.id = i.batch_id
                         WHERE {DELETED_UNREAD} AND {NOT_MOVED}))
                 FROM captures c WHERE {WITH_DEPARTED} AND {PHOTO}"
            ))
            .and_then(|mut s| {
                s.query_row([], |r| {
                    Ok(Departed {
                        photos: r.get(0)?,
                        in_part: r.get(1)?,
                        replaced: r.get(2)?,
                        unread: r.get(3)?,
                    })
                })
            })
            .map_err(failed)
    }
}

/// The photo `c` has a file that is gone.
pub(crate) const WITH_DEPARTED: &str =
    "c.id IN (SELECT photo_id FROM assets WHERE departed IS NOT NULL)";

/// The captures of photos of which nothing is left, also those that joined another.
pub(crate) const OUT_OF_VIEW: &str = "(SELECT id FROM captures WHERE departed IS NOT NULL
     UNION ALL SELECT m.id FROM captures l CROSS JOIN captures m ON m.lead_id = l.id
         WHERE l.departed IS NOT NULL)";
