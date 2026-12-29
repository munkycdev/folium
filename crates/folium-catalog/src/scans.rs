//! What each look at a drive covered, and what it learned (ADR 018).

use crate::folder::{self, is_folder};
use crate::{Result, SqliteCatalog, departed, describe, failed, pairing, upsert_asset};
use folium_domain::{MediaKind, VolumeId, is_aside};
use folium_engine::inventory::{DriveEntry, DriveFile, DriveStore, Finding, Wanted};
use folium_engine::ports::{Asset, CatalogError, Revision};
use rusqlite::{OptionalExtension, Params, Transaction, params};

/// Where Windows keeps its own files, at the top of a drive. `lost+found` is not among
/// them, because a repair of the drive puts photos there.
const SYSTEM: [&str; 2] = ["System Volume Information", "$RECYCLE.BIN"];

/// Folders that macOS shows as one file, in which other photo programs keep a library. They
/// hold small pictures and edited versions next to the originals. What is entered stays in the
/// catalog for ever, so nothing in them is, until somebody decides about it (ADR 018).
const LIBRARIES: [&str; 4] = ["photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary"];

/// Where Lightroom keeps small pictures of photos that are somewhere else, and its notes.
const PREVIEWS: [&str; 2] = ["lrdata", "lrcat-data"];

/// The outermost folder around a file, or the folder itself, whose name ends in one of `kinds`.
fn around<'a>(path: &'a str, kinds: &[&str]) -> Option<&'a str> {
    let mut end = 0;
    for part in path.split('/') {
        end += part.len();
        let kind = part.rsplit_once('.').map(|(_, kind)| kind.to_ascii_lowercase());
        if kind.is_some_and(|kind| kinds.contains(&kind.as_str())) {
            return Some(&path[..end]);
        }
        end += 1;
    }
    None
}

/// The date of a file whose date nobody has seen. No file has it, so the next look
/// asks for another reading.
const NO_DATE: i64 = i64::MIN;

/// Whether a file is in the library of another photo program.
pub(crate) fn in_library(path: &str) -> bool {
    around(path, &LIBRARIES).is_some()
}

/// Whether a file belongs to the system: the Trash, the companions that macOS writes,
/// and everything else that is hidden. None of these is ever a copy of a photo.
fn is_system(path: &str) -> bool {
    path.split('/').any(|part| part.starts_with('.'))
        || SYSTEM.contains(&path.split('/').next().unwrap_or_default())
}

/// The coverage of the latest look that ended, or of the latest one if none did. It
/// speaks only for what the drive showed at that time.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ScanReport {
    /// When it started, in seconds since 1970.
    pub started: i64,
    /// When the listing reached the end, or `None` if it has not.
    pub ended: Option<i64>,
    /// Media files found.
    pub media: u64,
    /// Those whose content is not known, because nobody has read them yet.
    pub unread: u64,
    /// Files of other types and files of the system, which are never read.
    pub other: u64,
    /// Unfinished or damaged copies that Folium keeps track of.
    pub incomplete: u64,
    /// Files and folders that could not be examined, with the reason.
    pub unreadable: Vec<(String, String)>,
    /// Libraries of other programs, which are left out as a whole.
    pub libraries: Vec<String>,
    /// Files whose copy is lost, and whose content is nowhere else on the drive.
    pub missing: u64,
    /// Files that were lost within the last 30 days, and copied to the drive again.
    pub restored: u64,
    /// A later look began and did not reach the end.
    pub interrupted: bool,
}

impl SqliteCatalog {
    /// The latest scan of a drive, or `None` if it was never scanned.
    pub fn last_scan(&self, volume: &VolumeId) -> Result<Option<ScanReport>> {
        let found = self
            .all(
                "SELECT id, started, ended, media, other, incomplete,
                     (SELECT count(DISTINCT c.asset_id) FROM archive_copies c
                      WHERE c.volume = scans.volume AND c.loss = 'open'
                      AND NOT EXISTS (SELECT 1 FROM archive_copies v
                          WHERE v.asset_id = c.asset_id AND v.volume = c.volume
                          AND v.state IN ('verified', 'found-identical'))),
                     (SELECT count(*) FROM drive_files f WHERE f.volume = scans.volume
                      AND f.look >= scans.id AND f.asset_id IS NULL AND f.problem IS NULL
                      AND NOT f.incomplete),
                     (SELECT count(DISTINCT c.asset_id) FROM archive_copies c
                      JOIN archive_copies v ON v.asset_id = c.asset_id AND v.volume = c.volume
                      WHERE c.volume = scans.volume AND c.loss = 'copied'
                      AND v.state = 'verified' AND v.created
                      AND v.verified_at > unixepoch() - 30 * 86400),
                     EXISTS (SELECT 1 FROM scans l
                      WHERE l.volume = scans.volume AND l.id > scans.id)
                 FROM scans WHERE volume = ?1 ORDER BY ended IS NULL, id DESC LIMIT 1",
                [volume.as_str()],
                |r| {
                    let report = ScanReport {
                        started: r.get(1)?,
                        ended: r.get(2)?,
                        media: r.get(3)?,
                        other: r.get(4)?,
                        incomplete: r.get(5)?,
                        unreadable: Vec::new(),
                        libraries: Vec::new(),
                        missing: r.get(6)?,
                        unread: r.get(7)?,
                        restored: r.get(8)?,
                        interrupted: r.get(9)?,
                    };
                    Ok((r.get::<_, i64>(0)?, report))
                },
            )?
            .pop();
        let Some((id, mut report)) = found else { return Ok(None) };
        for (path, why) in self.all(
            "SELECT path, reason FROM problems WHERE scan_id = ?1 ORDER BY path",
            [id],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
        )? {
            match why.as_str() {
                LEFT_OUT => report.libraries.push(path),
                NOT_KNOWN => {}
                _ => report.unreadable.push((path, why)),
            }
        }
        Ok(Some(report))
    }

    /// How many files have a verified copy on a volume and were never seen on a card or in a
    /// source. They were read in full, and there was nothing to compare them with.
    pub fn files_found_on(&self, volume: &VolumeId) -> Result<u64> {
        self.db
            .prepare_cached(
                "SELECT count(DISTINCT c.asset_id) FROM archive_copies c
                 WHERE c.volume = ?1 AND c.state = 'verified' AND NOT c.created
                 AND NOT EXISTS (SELECT 1 FROM batch_items i WHERE i.asset_id = c.asset_id)
                 AND NOT EXISTS (SELECT 1 FROM feed_files f WHERE f.asset_id = c.asset_id)",
            )
            .and_then(|mut s| s.query_row([volume.as_str()], |r| r.get(0)))
            .map_err(failed)
    }
}

/// The file after a size and a path that nobody has read, the smallest first.
pub(crate) const NEXT_UNKNOWN: &str = "SELECT path, size, modified FROM drive_files
     WHERE volume = (SELECT volume FROM scans WHERE id = ?1)
     AND asset_id IS NULL AND problem IS NULL AND NOT incomplete AND look >= ?1
     AND (size, path) > (?2, ?3)
     ORDER BY size, path LIMIT 1";

/// A file at `path` that this look has met. `?1` is the look.
const MET: &str = "drive_files f WHERE f.volume = archive_copies.volume
     AND f.path = archive_copies.path AND f.look >= ?1";

fn count(tx: &Transaction<'_>, look: i64, counter: &str, by: i64) -> Result<()> {
    tx.prepare_cached(&format!("UPDATE scans SET {counter} = {counter} + ?2 WHERE id = ?1"))
        .and_then(|mut s| s.execute(params![look, by]))
        .map(drop)
        .map_err(failed)
}

fn problem(tx: &Transaction<'_>, look: i64, path: &str, why: &str, listed: bool) -> Result<()> {
    note(tx, look, path, why, listed)?;
    count(tx, look, "unreadable", 1)
}

fn note(tx: &Transaction<'_>, look: i64, path: &str, why: &str, listed: bool) -> Result<()> {
    if folder::noted(tx, look, path, why)? {
        return Ok(());
    }
    tx.prepare_cached(
        "INSERT INTO scan_problems (scan_id, path, reason, listed) VALUES (?1, ?2, ?3, ?4)",
    )
    .and_then(|mut s| s.execute(params![look, path, why, listed]))
    .map(drop)
    .map_err(failed)
}

/// Says once that a library of another program was left out.
fn left_out(tx: &Transaction<'_>, look: i64, library: &str) -> Result<()> {
    let said = tx
        .prepare_cached("SELECT 1 FROM problems WHERE scan_id = ?1 AND path = ?2")
        .and_then(|mut s| s.exists(params![look, library]))
        .map_err(failed)?;
    if said { Ok(()) } else { problem(tx, look, library, LEFT_OUT, false) }
}

const LEFT_OUT: &str = "a library of another program, left out";

/// The problem `p` of a look kept it from seeing what is at this path. A library that was left out
/// was open. Nothing at all is known if the top could not be opened.
pub(crate) fn closed(path: &str) -> String {
    // By the places above it and not by comparing it with every problem, because a folder can hold
    // many thousands of each.
    format!(
        "p.reason <> '{LEFT_OUT}' AND p.path IN (WITH RECURSIVE up (place) AS (SELECT {path}
             UNION ALL SELECT folium_above(place) FROM up WHERE place <> '') SELECT place FROM up)"
    )
}
/// Such a file is never read. In the folder for duplicates it is named, because that folder is
/// there to be cleaned and nobody knows whether this one is anywhere else.
const NOT_KNOWN: &str = "Folium does not know this type of file";

fn volume_of(tx: &Transaction<'_>, look: i64) -> Result<String> {
    tx.prepare_cached("SELECT volume FROM scans WHERE id = ?1")
        .and_then(|mut s| s.query_row([look], |r| r.get(0)))
        .map_err(failed)
}

fn run(tx: &Transaction<'_>, sql: &str, values: impl Params) -> Result<usize> {
    tx.prepare_cached(sql).and_then(|mut s| s.execute(values)).map_err(failed)
}

/// Whether a known copy was missing at this place, and may be back.
fn was_missing(tx: &Transaction<'_>, volume: &str, path: &str) -> Result<bool> {
    tx.prepare_cached(
        "SELECT 1 FROM archive_copies WHERE volume = ?1 AND path = ?2 AND state = 'missing'",
    )
    .and_then(|mut s| s.exists([volume, path]))
    .map_err(failed)
}

/// Records one listed file, unless it is nothing that Folium keeps track of.
fn list(tx: &Transaction<'_>, look: i64, volume: &str, path: &str, now: Revision) -> Result<()> {
    // Whether the last that was heard of a copy here is that it was whole.
    let whole: Option<bool> = tx
        .prepare_cached(
            "SELECT state IN ('verified', 'found-identical', 'changed', 'aside') FROM archive_copies
             WHERE volume = ?1 AND path = ?2
             AND state NOT IN ('never-created', 'name-taken', 'missing', 'replaced', 'gone')
             ORDER BY id DESC LIMIT 1",
        )
        .and_then(|mut s| s.query_row([volume, path], |r| r.get(0)).optional())
        .map_err(failed)?;
    // A known copy is followed whatever its name says.
    if whole.is_none()
        && let Some(library) = around(path, &LIBRARIES)
        && !was_missing(tx, volume, path)?
    {
        return left_out(tx, look, library);
    }
    if whole.is_none()
        && (is_system(path)
            || around(path, &PREVIEWS).is_some()
            || MediaKind::of(path) == MediaKind::Unrecognised)
    {
        if is_aside(path) && !is_system(path) {
            note(tx, look, path, NOT_KNOWN, false)?;
        }
        return count(tx, look, "other", 1);
    }
    let incomplete = whole == Some(false);
    tx.prepare_cached(
        "INSERT INTO drive_files (volume, path, size, modified, incomplete, look)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)
         ON CONFLICT DO UPDATE SET
             asset_id = CASE WHEN size = excluded.size AND modified = excluded.modified
                 THEN asset_id END,
             head = CASE WHEN size = excluded.size AND modified = excluded.modified
                 THEN head END,
             problem = NULL, size = excluded.size, modified = excluded.modified,
             incomplete = excluded.incomplete, look = max(look, excluded.look)
         -- The page may be older than a copy that was finished and read meanwhile.
         WHERE coalesce(proven, 0) < excluded.look",
    )
    .and_then(|mut s| s.execute(params![volume, path, now.size, now.modified, incomplete, look]))
    .map_err(failed)?;
    count(tx, look, if incomplete { "incomplete" } else { "media" }, 1)
}

impl DriveStore for SqliteCatalog {
    fn open_look(&mut self, volume: &VolumeId) -> Result<i64> {
        self.run("INSERT INTO scans (volume, known_copies) VALUES (?1, 0)", [volume.as_str()])?;
        Ok(self.db.last_insert_rowid())
    }

    fn record_listing(&mut self, look: i64, page: &[DriveEntry]) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        let volume = volume_of(&tx, look)?;
        for DriveEntry { path, found } in page {
            match found {
                Ok(revision) => list(&tx, look, &volume, path, *revision)?,
                Err(_) if is_system(path) => count(&tx, look, "other", 1)?,
                // What is left out anyway raises no question. Known copies in it stay in doubt.
                Err(why) => {
                    let matters = around(path, &LIBRARIES).or(around(path, &PREVIEWS)).is_none();
                    problem(&tx, look, path, why, matters)?;
                }
            }
        }
        tx.commit().map_err(failed)
    }

    fn complete_look(&mut self, look: i64) -> Result<bool> {
        self.previews.start_again();
        let tx = self.db.transaction().map_err(failed)?;
        let volume = volume_of(&tx, look)?;
        let empty: bool = tx
            .query_row(
                "SELECT media + incomplete + unreadable = 0
                 AND EXISTS (SELECT 1 FROM archive_copies c WHERE c.volume = scans.volume
                     AND c.state IN ('verified', 'found-identical', 'changed'))
                 FROM scans WHERE id = ?1",
                [look],
                |r| r.get(0),
            )
            .map_err(failed)?;
        if empty {
            return Ok(false);
        }
        moved_back(&tx, look, &volume)?;
        // Where a file is whose move was interrupted, only the drive can tell. The engine asks
        // it right after this.
        let known = "volume = ?2 AND state IN ('verified', 'found-identical', 'changed', 'missing')
             AND NOT EXISTS (SELECT 1 FROM moves m
                 WHERE m.copy_id = archive_copies.id AND m.state = 'planned')";
        const LOST: &str = "loss = coalesce(loss, 'open'), lost_in = coalesce(lost_in, ?1)";
        // A copy inside a folder that could not be opened is neither lost nor confirmed.
        let closed = format!(
            "EXISTS (SELECT 1 FROM problems p WHERE p.scan_id = ?1 AND {})",
            closed("archive_copies.path")
        );
        for (set, when) in [
            // It is back, or what was read says that it is still right.
            (
                "state = 'verified', loss = NULL, lost_in = NULL",
                format!(
                    "state IN ('changed', 'missing') AND EXISTS
                     (SELECT 1 FROM {MET} AND f.asset_id = archive_copies.asset_id)"
                ),
            ),
            // Other content is there now. This row remains as history.
            (
                &format!("state = 'replaced', {LOST}"),
                format!("EXISTS (SELECT 1 FROM {MET} AND f.asset_id <> archive_copies.asset_id)"),
            ),
            // It does not count until it was read again. With another size it cannot be the
            // same content, so it is lost already.
            (
                &format!("state = 'changed', {LOST}"),
                format!(
                    "EXISTS (SELECT 1 FROM {MET} AND f.asset_id IS NULL AND f.size <>
                         (SELECT size FROM assets a WHERE a.id = archive_copies.asset_id))"
                ),
            ),
            (
                "state = 'changed'",
                format!(
                    "EXISTS (SELECT 1 FROM {MET} AND f.asset_id IS NULL)
                     OR NOT EXISTS (SELECT 1 FROM {MET}) AND {closed}"
                ),
            ),
            (
                &format!("state = 'missing', {LOST}"),
                format!("state <> 'missing' AND NOT EXISTS (SELECT 1 FROM {MET}) AND NOT {closed}"),
            ),
        ] {
            tx.execute(
                &format!("UPDATE archive_copies SET {set} WHERE {known} AND ({when})"),
                params![look, volume],
            )
            .map_err(failed)?;
        }
        // What is in the folder for duplicates, or is not any more, is no loss either way.
        let same = format!("EXISTS (SELECT 1 FROM {MET} AND f.asset_id = archive_copies.asset_id)");
        for (state, when) in [
            ("aside", format!("state = 'gone' AND {same}")),
            ("gone", format!("state = 'aside' AND NOT {same} AND NOT {closed}")),
        ] {
            tx.execute(
                &format!(
                    "UPDATE archive_copies SET state = '{state}' WHERE volume = ?2 AND {when}
                     AND NOT EXISTS (SELECT 1 FROM moves m
                         WHERE m.copy_id = archive_copies.id AND m.state = 'planned')"
                ),
                params![look, volume],
            )
            .map_err(failed)?;
        }
        settle_losses(&tx, "volume = ?1", params![volume])?;
        let ended = tx
            .execute("UPDATE scans SET ended = unixepoch() WHERE id = ?1 AND ended IS NULL", [look])
            .map_err(failed)?;
        if ended != 1 {
            return Err(CatalogError("a look can end once".into()));
        }
        departed::after_look(&tx)?;
        tx.commit().map_err(failed)?;
        Ok(true)
    }

    fn lost_at_once(&self, look: i64) -> Result<u64> {
        self.number(
            // One that was made good again still says how the drive is doing.
            "SELECT coalesce(max(n), 0) FROM (SELECT count(*) - s.let_go AS n
             FROM archive_copies c JOIN scans s ON s.id = c.lost_in
             WHERE c.volume = (SELECT volume FROM scans WHERE id = ?1)
             AND c.volume NOT IN (SELECT volume FROM folders)
             AND c.loss IN ('open', 'copied') GROUP BY s.id)",
            look,
        )
    }

    fn let_go(&mut self, look: i64) -> Result<()> {
        self.run(
            "UPDATE scans SET let_go = (SELECT count(*) FROM archive_copies c
                 WHERE c.volume = scans.volume AND c.lost_in = scans.id
                 AND c.loss IN ('open', 'copied'))
             WHERE volume = (SELECT volume FROM scans WHERE id = ?1)",
            [look],
        )
        .map(drop)
    }

    fn closed_places(&self, look: i64) -> Result<u64> {
        self.number("SELECT count(*) FROM scan_problems WHERE scan_id = ?1 AND listed", look)
    }

    fn next_unread(&self, look: i64, wanted: &Wanted) -> Result<Option<DriveFile>> {
        const FOUND: &str = "SELECT f.path, f.size, f.modified FROM";
        const UNREAD: &str = "f.asset_id IS NULL AND f.problem IS NULL AND NOT f.incomplete
             AND f.look >= ?1";
        const VOLUME: &str = "(SELECT volume FROM scans WHERE id = ?1)";
        let read = |r: &rusqlite::Row<'_>| {
            let revision = Revision { size: r.get(1)?, modified: r.get(2)? };
            Ok(DriveFile { path: r.get(0)?, revision })
        };
        let found = match wanted {
            // A lost copy that was made good again is not read a second time.
            Wanted::Doubtful => self.all(
                &format!(
                    "SELECT * FROM (
                         {FOUND} archive_copies c JOIN drive_files f
                             ON f.volume = c.volume AND f.path = c.path
                         WHERE c.volume = {VOLUME} AND c.state = 'changed'
                         AND coalesce(c.loss, 'open') = 'open'
                         AND {UNREAD} LIMIT 1)
                     UNION ALL SELECT * FROM (
                         {FOUND} archive_copies c JOIN assets a ON a.id = c.asset_id
                             JOIN drive_files f ON f.volume = c.volume AND f.size = a.size
                         WHERE c.volume = {VOLUME} AND c.loss = 'open'
                         AND {UNREAD} LIMIT 1)
                     LIMIT 1"
                ),
                [look],
                read,
            ),
            // Known files first. Then those that nobody has read, or whose first part
            // is the same.
            Wanted::Like(asset, size, head) => self.all(
                &format!(
                    "SELECT * FROM ({FOUND} drive_files f WHERE f.asset_id = ?3
                         AND NOT folium_aside(f.path) AND f.volume = {VOLUME} AND f.look >= ?1 AND f.problem IS NULL
                         AND NOT f.incomplete AND coalesce(f.proven, 0) < ?1 LIMIT 1)
                     UNION ALL SELECT * FROM ({FOUND} drive_files f WHERE f.volume = {VOLUME}
                         AND f.size = ?2 AND f.head = ?4 AND {UNREAD}
                         AND NOT folium_aside(f.path) LIMIT 1)
                     UNION ALL SELECT * FROM ({FOUND} drive_files f WHERE f.volume = {VOLUME}
                         AND f.size = ?2 AND f.head IS NULL AND {UNREAD}
                         AND NOT folium_aside(f.path) LIMIT 1)
                     LIMIT 1"
                ),
                params![look, size, asset.id, head.to_string()],
                read,
            ),
        }?;
        Ok(found.into_iter().next())
    }

    fn next_unknown(&self, look: i64, after: Option<&DriveFile>) -> Result<Option<DriveFile>> {
        let (size, path) = after.map_or((-1, ""), |f| (f.revision.size.cast_signed(), &*f.path));
        let found = self.all(NEXT_UNKNOWN, params![look, size, path], |r| {
            let revision = Revision { size: r.get(1)?, modified: r.get(2)? };
            Ok(DriveFile { path: r.get(0)?, revision })
        })?;
        Ok(found.into_iter().next())
    }

    fn record_read(
        &mut self,
        look: i64,
        file: &DriveFile,
        finding: &Finding,
        proves: bool,
    ) -> Result<()> {
        if matches!(finding, Finding::Read(..)) {
            self.previews.start_again();
        }
        let (path, now) = (file.path.as_str(), file.revision);
        let tx = self.db.transaction().map_err(failed)?;
        let volume = volume_of(&tx, look)?;
        let note = |set: &str, value: &dyn rusqlite::ToSql| {
            tx.prepare_cached(&format!(
                "UPDATE drive_files SET {set} WHERE volume = ?1 AND path = ?2 AND size = ?3
                 AND modified = ?4"
            ))
            .and_then(|mut s| s.execute(params![volume, path, now.size, now.modified, value]))
            .map_err(failed)
        };
        match finding {
            Finding::Different(head) => {
                // If it was known, it is not what it was. Reading it in full will tell.
                if note("asset_id = NULL, head = ?5", &head.to_string())? == 1 {
                    doubt(&tx, &volume, path, None)?;
                }
            }
            Finding::Unreadable(_) | Finding::Gone => {
                let why = match finding {
                    Finding::Unreadable(why) => why,
                    _ => "it was moved or changed while Folium read the drive",
                };
                // Being listed again does not make it readable, so its content is not known.
                if note("asset_id = NULL, problem = ?5", &why)? == 1 {
                    // What cannot be read cannot be a backup. What is gone may be somewhere
                    // else on the drive, and only the next look can tell.
                    let lost = matches!(finding, Finding::Unreadable(_)).then_some(look);
                    doubt(&tx, &volume, path, lost)?;
                    problem(&tx, look, path, why, false)?;
                    count(&tx, look, "media", -1)?;
                }
            }
            Finding::Read(content, facts) => {
                if note("head = ?5", &content.head.to_string())? == 0 {
                    // Listed again in the meantime, and not the same any more. Nothing in the
                    // catalog is ever removed, so nothing without a place may enter it.
                    return tx.commit().map_err(failed);
                }
                let captured = facts.captured.map(|t| t.to_string());
                let newest = newest_photo(&tx)?;
                let asset = upsert_asset(&tx, content.digest, now.size, path, captured.as_deref())?;
                if newest_photo(&tx)? != newest {
                    arrived(&tx, look, path)?;
                }
                describe(&tx, asset, facts)?;
                note("asset_id = ?5", &asset)?;
                let is_folder = is_folder(&tx, &volume)?;
                if is_folder {
                    // Its neighbours are to know that it takes the place of an older version.
                    replaced(&tx, &volume, path, asset, look)?;
                    departed::after_change(&tx, &volume, path)?;
                }
                if proves {
                    note("proven = ?5", &look)?;
                }
                pairing::relate_on_volume(&tx, &volume, path, asset, self.join_exact_pairs)?;
                if is_aside(path) && !is_folder {
                    is_put_aside(&tx, &volume, path, asset, now, look)?;
                } else {
                    has_copy(&tx, &volume, path, asset, now, look)?;
                }
                departed::after_size(&tx, now.size)?;
            }
        }
        tx.commit().map_err(failed)
    }

    fn proven_copy(&self, look: i64, asset: &Asset) -> Result<Option<DriveFile>> {
        let found = self.all(
            "SELECT path, size, modified FROM drive_files
             WHERE asset_id = ?2 AND look >= ?1 AND proven >= ?1 AND NOT folium_aside(path)
             AND volume = (SELECT volume FROM scans WHERE id = ?1) LIMIT 1",
            params![look, asset.id],
            |r| {
                let revision = Revision { size: r.get(1)?, modified: r.get(2)? };
                Ok(DriveFile { path: r.get(0)?, revision })
            },
        )?;
        Ok(found.into_iter().next())
    }
}

impl SqliteCatalog {
    fn number(&self, sql: &str, look: i64) -> Result<u64> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_row([look], |r| r.get(0)))
            .map_err(failed)
    }
}

fn newest_photo(tx: &Transaction<'_>) -> Result<Option<i64>> {
    tx.prepare_cached("SELECT max(id) FROM captures")
        .and_then(|mut s| s.query_row([], |r| r.get(0)))
        .map_err(failed)
}

/// The newest photo came with everything else that this look finds, from this place.
fn arrived(tx: &Transaction<'_>, look: i64, path: &str) -> Result<()> {
    tx.prepare_cached(
        "UPDATE scans SET arrival = (SELECT max(id) FROM captures)
         WHERE id = ?1 AND arrival IS NULL",
    )
    .and_then(|mut s| s.execute([look]))
    .map_err(failed)?;
    tx.prepare_cached(
        "UPDATE captures SET arrival = (SELECT arrival FROM scans WHERE id = ?1), found_at = ?2
         WHERE id = (SELECT max(id) FROM captures)",
    )
    .and_then(|mut s| s.execute(params![look, path]))
    .map_err(failed)?;
    Ok(())
}

/// A known copy at this place does not count any more, and is lost if a look says so.
pub(crate) fn doubt(
    tx: &Transaction<'_>,
    volume: &str,
    path: &str,
    lost: Option<i64>,
) -> Result<()> {
    run(
        tx,
        "UPDATE archive_copies SET state = 'changed',
             loss = CASE WHEN ?3 IS NULL THEN loss ELSE coalesce(loss, 'open') END,
             lost_in = coalesce(lost_in, ?3)
         WHERE volume = ?1 AND path = ?2 AND state IN ('verified', 'found-identical', 'changed')",
        params![volume, path, lost],
    )?;
    run(
        tx,
        "UPDATE archive_copies SET state = 'gone'
         WHERE volume = ?1 AND path = ?2 AND state = 'aside'",
        [volume, path],
    )?;
    settle_losses(tx, "volume = ?1 AND path = ?2", params![volume, path])
}

/// A copy is not lost if the drive has the same content somewhere else.
fn settle_losses(tx: &Transaction<'_>, which: &str, values: &[&dyn rusqlite::ToSql]) -> Result<()> {
    tx.prepare_cached(&format!(
        "UPDATE archive_copies SET loss = 'found' WHERE {which}
         AND loss = 'open' AND EXISTS (SELECT 1 FROM archive_copies v
             WHERE v.asset_id = archive_copies.asset_id AND v.volume = archive_copies.volume
             AND v.state IN ('verified', 'found-identical'))"
    ))
    .and_then(|mut s| s.execute(values))
    .map(drop)
    .map_err(failed)
}

/// A file that is where it was before a move, with the size and date it had then: the drive
/// forgot a rename that was not written yet, or somebody moved it back by hand. It is read
/// before it counts.
fn moved_back(tx: &Transaction<'_>, look: i64, volume: &str) -> Result<()> {
    const AT: &str = "SELECT 1 FROM drive_files f WHERE f.volume = m.volume AND f.look >= ?1";
    let returned = format!(
        "SELECT max(m.id) FROM moves m JOIN archive_copies c ON c.id = m.copy_id
         WHERE m.volume = ?2 AND m.state = 'moved' AND c.path = m.to_path
         AND NOT EXISTS ({AT} AND f.path = m.to_path)
         AND EXISTS ({AT} AND f.path = m.from_path AND f.size = m.size
             AND f.modified = m.modified)
         GROUP BY m.copy_id"
    );
    tx.execute(
        &format!(
            "UPDATE archive_copies SET path = m.from_path,
                 state = CASE WHEN folium_aside(m.from_path) THEN 'gone' ELSE 'changed' END
             FROM moves m WHERE m.copy_id = archive_copies.id AND m.id IN ({returned})"
        ),
        params![look, volume],
    )
    .map_err(failed)?;
    tx.execute(
        &format!("UPDATE moves SET state = 'returned' WHERE id IN (
             SELECT m.id FROM moves m JOIN archive_copies c ON c.id = m.copy_id
             WHERE m.volume = ?2 AND m.state = 'moved' AND c.path = m.from_path
             AND NOT EXISTS ({AT} AND f.path = m.to_path)
             AND m.id = (SELECT max(id) FROM moves l WHERE l.copy_id = c.id AND l.state = 'moved'))"),
        params![look, volume],
    )
    .map(drop)
    .map_err(failed)
}

/// Records that a file in the folder for duplicates holds this content. It is known, and never
/// counts as a copy.
fn is_put_aside(
    tx: &Transaction<'_>,
    volume: &str,
    path: &str,
    asset: i64,
    now: Revision,
    look: i64,
) -> Result<()> {
    run(
        tx,
        "UPDATE archive_copies SET state = 'gone' WHERE volume = ?1 AND path = ?2
         AND asset_id <> ?3 AND state = 'aside'",
        params![volume, path, asset],
    )?;
    let known = run(
        tx,
        "UPDATE archive_copies SET state = 'aside', verified_at = unixepoch(),
                 modified = ?4, last_scan = ?5 WHERE id = (SELECT max(id) FROM archive_copies
                 WHERE volume = ?1 AND path = ?2 AND asset_id = ?3
                 AND state IN ('aside', 'gone'))",
        params![volume, path, asset, now.modified, look],
    )?;
    if known == 0 {
        run(
            tx,
            "INSERT INTO archive_copies
                 (volume, path, asset_id, state, verified_at, modified, last_scan)
             VALUES (?1, ?2, ?3, 'aside', unixepoch(), ?4, ?5)",
            params![volume, path, asset, now.modified, look],
        )?;
    }
    Ok(())
}

/// Other content was here before. That row remains as history.
fn replaced(tx: &Transaction<'_>, volume: &str, path: &str, asset: i64, look: i64) -> Result<()> {
    run(
        tx,
        "UPDATE archive_copies SET state = 'replaced', loss = coalesce(loss, 'open'),
             lost_in = coalesce(lost_in, ?4)
         WHERE volume = ?1 AND path = ?2 AND asset_id <> ?3
         AND state IN ('verified', 'found-identical', 'missing', 'changed')",
        params![volume, path, asset, look],
    )
    .map(drop)
}

/// Records that a file on the drive holds this content.
fn has_copy(
    tx: &Transaction<'_>,
    volume: &str,
    path: &str,
    asset: i64,
    now: Revision,
    look: i64,
) -> Result<()> {
    replaced(tx, volume, path, asset, look)?;
    let known = run(
        tx,
        "UPDATE archive_copies SET state = 'verified', verified_at = unixepoch(),
                 modified = ?4, last_scan = ?5, loss = NULL, lost_in = NULL
             WHERE id = (SELECT id FROM archive_copies
                 WHERE volume = ?1 AND path = ?2 AND asset_id = ?3
                 AND state IN ('verified', 'found-identical', 'missing', 'changed', 'replaced')
                 ORDER BY id DESC LIMIT 1)",
        params![volume, path, asset, now.modified, look],
    )?;
    if known == 0 {
        run(
            tx,
            "INSERT INTO archive_copies
                 (volume, path, asset_id, state, verified_at, modified, last_scan)
             VALUES (?1, ?2, ?3, 'verified', unixepoch(), ?4, ?5)",
            params![volume, path, asset, now.modified, look],
        )?;
    }
    settle_losses(tx, "volume = ?1 AND (asset_id = ?2 OR path = ?3)", params![volume, asset, path])
}

/// Notes a copy that Folium wrote or compared itself, so that the present look knows
/// it too. Earlier rows about the same file at the same place are history then.
pub(crate) fn proved(tx: &Transaction<'_>, copy: i64) -> Result<()> {
    let run = |sql: &str, values: &[&dyn rusqlite::ToSql]| {
        tx.execute(sql, values).map(drop).map_err(failed)
    };
    run(
        "UPDATE archive_copies SET state = 'replaced' WHERE id <> ?1
         AND state IN ('missing', 'changed', 'verified', 'found-identical')
         AND (volume, path) = (SELECT volume, path FROM archive_copies WHERE id = ?1)",
        &[&copy],
    )?;
    // What the drive had before Folium came has the date that the look saw, if any did.
    run(
        "INSERT INTO drive_files (volume, path, size, modified, look, asset_id, proven)
         SELECT c.volume, c.path, a.size, coalesce(c.modified, ?2), s.id, a.id, s.id
         FROM archive_copies c JOIN assets a ON a.id = c.asset_id
         JOIN (SELECT max(id) AS id, volume FROM scans GROUP BY volume) s ON s.volume = c.volume
         WHERE c.id = ?1
         ON CONFLICT DO UPDATE SET size = excluded.size,
             modified = CASE WHEN excluded.modified = ?2 AND look = excluded.look
                 AND size = excluded.size THEN modified ELSE excluded.modified END,
             incomplete = 0, look = excluded.look, asset_id = excluded.asset_id, head = NULL,
             proven = excluded.proven, problem = NULL",
        &[&copy, &NO_DATE],
    )?;
    run(
        "UPDATE archive_copies SET loss = CASE WHEN c.created THEN 'copied' ELSE 'found' END
         FROM archive_copies c WHERE c.id = ?1 AND archive_copies.id <> ?1
         AND archive_copies.asset_id = c.asset_id AND archive_copies.volume = c.volume
         AND archive_copies.loss = 'open'",
        &[&copy],
    )
}
