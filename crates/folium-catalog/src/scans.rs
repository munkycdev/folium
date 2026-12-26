//! What each look at a drive covered, and what it learned (ADR 018).

use crate::{Result, SqliteCatalog, describe, failed, pairing, upsert_asset};
use folium_domain::{MediaKind, VolumeId};
use folium_engine::inventory::{DriveEntry, DriveStore, Finding, Question, UnreadFile, Wanted};
use folium_engine::ports::{Asset, CatalogError, Revision};
use rusqlite::{OptionalExtension, Transaction, params};

/// If more known copies than this are gone at once, Folium asks before it writes.
const MANY: u64 = 20;

/// Where operating systems keep their own files, at the top of a drive.
const SYSTEM: [&str; 3] = ["System Volume Information", "$RECYCLE.BIN", "lost+found"];

/// Whether a file belongs to the system: the Trash, the companions that macOS writes,
/// and everything else that is hidden. None of these is ever a copy of a photo.
fn is_system(path: &str) -> bool {
    path.split('/').any(|part| part.starts_with('.'))
        || SYSTEM.contains(&path.split('/').next().unwrap_or_default())
}

/// The coverage of the latest scan of a drive. A finished scan speaks only for
/// what the drive showed at that time.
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
    /// Known copies that should have been there and were not.
    pub missing: u64,
}

impl SqliteCatalog {
    /// The latest scan of a drive, or `None` if it was never scanned.
    pub fn last_scan(&self, volume: &VolumeId) -> Result<Option<ScanReport>> {
        let found = self
            .all(
                "SELECT id, started, ended, media, other, incomplete,
                     (SELECT count(*) FROM archive_copies c
                      WHERE c.volume = scans.volume AND c.state = 'missing'),
                     (SELECT count(*) FROM drive_files f WHERE f.volume = scans.volume
                      AND f.look >= scans.id AND f.asset_id IS NULL AND f.problem IS NULL
                      AND NOT f.incomplete)
                 FROM scans WHERE volume = ?1 ORDER BY id DESC LIMIT 1",
                [volume.as_str()],
                |r| {
                    let report = ScanReport {
                        started: r.get(1)?,
                        ended: r.get(2)?,
                        media: r.get(3)?,
                        other: r.get(4)?,
                        incomplete: r.get(5)?,
                        unreadable: Vec::new(),
                        missing: r.get(6)?,
                        unread: r.get(7)?,
                    };
                    Ok((r.get::<_, i64>(0)?, report))
                },
            )?
            .pop();
        let Some((id, mut report)) = found else { return Ok(None) };
        report.unreadable = self.all(
            "SELECT path, reason FROM scan_problems WHERE scan_id = ?1 ORDER BY id",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        Ok(Some(report))
    }
}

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
    tx.prepare_cached(
        "INSERT INTO scan_problems (scan_id, path, reason, listed) VALUES (?1, ?2, ?3, ?4)",
    )
    .and_then(|mut s| s.execute(params![look, path, why, listed]))
    .map_err(failed)?;
    count(tx, look, "unreadable", 1)
}

fn volume_of(tx: &Transaction<'_>, look: i64) -> Result<String> {
    tx.query_row("SELECT volume FROM scans WHERE id = ?1", [look], |r| r.get(0)).map_err(failed)
}

/// Records one listed file, unless it is nothing that Folium keeps track of.
fn list(tx: &Transaction<'_>, look: i64, volume: &str, path: &str, now: Revision) -> Result<()> {
    // Whether the last that was heard of a copy here is that it was whole.
    let whole: Option<bool> = tx
        .prepare_cached(
            "SELECT state IN ('verified', 'found-identical', 'changed') FROM archive_copies
             WHERE volume = ?1 AND path = ?2
             AND state NOT IN ('never-created', 'name-taken', 'missing', 'replaced')
             ORDER BY id DESC LIMIT 1",
        )
        .and_then(|mut s| s.query_row([volume, path], |r| r.get(0)).optional())
        .map_err(failed)?;
    // A known copy is followed whatever its name says.
    if whole.is_none() && (is_system(path) || MediaKind::of(path) == MediaKind::Unrecognised) {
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
             incomplete = excluded.incomplete, look = max(look, excluded.look)",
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
                Err(why) => problem(&tx, look, path, why, true)?,
            }
        }
        tx.commit().map_err(failed)
    }

    fn complete_look(&mut self, look: i64, believe_empty: bool) -> Result<bool> {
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
        if empty && !believe_empty {
            return Ok(false);
        }
        let known =
            "volume = ?2 AND state IN ('verified', 'found-identical', 'changed', 'missing')";
        for (state, when) in [
            // It is back, or what was read says that it is still right.
            (
                "verified",
                format!(
                    "EXISTS (SELECT 1 FROM {MET} AND f.asset_id = archive_copies.asset_id)
                 AND state IN ('changed', 'missing')"
                ),
            ),
            // Other content is there now. This row remains as history.
            (
                "replaced",
                format!("EXISTS (SELECT 1 FROM {MET} AND f.asset_id <> archive_copies.asset_id)"),
            ),
            // It does not count until it was read again.
            ("changed", format!("EXISTS (SELECT 1 FROM {MET} AND f.asset_id IS NULL)")),
        ] {
            let sql =
                format!("UPDATE archive_copies SET state = '{state}' WHERE {known} AND {when}");
            tx.execute(&sql, params![look, volume]).map_err(failed)?;
        }
        // A copy inside a folder that could not be opened is not missing.
        let lost = tx
            .execute(
                &format!(
                    "UPDATE archive_copies SET state = 'missing', lost_in = ?1
                     WHERE {known} AND state <> 'missing' AND NOT EXISTS (SELECT 1 FROM {MET})
                     AND NOT EXISTS (SELECT 1 FROM scan_problems p WHERE p.scan_id = ?1
                         AND (archive_copies.path = p.path
                             OR substr(archive_copies.path, 1, length(p.path) + 1) = p.path || '/'))"
                ),
                params![look, volume],
            )
            .map_err(failed)?;
        let ended = tx
            .execute(
                "UPDATE scans SET ended = unixepoch(), asks = ?2 WHERE id = ?1 AND ended IS NULL",
                params![look, lost as u64 > MANY],
            )
            .map_err(failed)?;
        if ended != 1 {
            return Err(CatalogError("a look can end once".into()));
        }
        tx.commit().map_err(failed)?;
        Ok(true)
    }

    fn open_question(&self, look: i64) -> Result<Option<Question>> {
        let count = |sql: &str| {
            self.db
                .prepare_cached(sql)
                .and_then(|mut s| s.query_row([look], |r| r.get::<_, u64>(0)))
                .map_err(failed)
        };
        // Files that came back since do not need an answer any more.
        let gone = count(
            "SELECT count(*) FROM scans s JOIN archive_copies c ON c.volume = s.volume
                 AND c.lost_in = s.id AND c.state = 'missing'
             WHERE s.asks AND s.volume = (SELECT volume FROM scans WHERE id = ?1)",
        )?;
        if gone > MANY {
            return Ok(Some(Question::ManyGone(gone)));
        }
        let closed = count(
            "SELECT count(*) FROM scan_problems p JOIN scans s ON s.id = p.scan_id
             WHERE p.scan_id = ?1 AND p.listed AND NOT EXISTS (SELECT 1 FROM accepted_places a
                 WHERE a.volume = s.volume AND a.path = p.path)",
        )?;
        Ok((closed > 0).then_some(Question::Closed(closed)))
    }

    fn answer(&mut self, look: i64, question: Question) -> Result<()> {
        self.run(
            if matches!(question, Question::Closed(_)) {
                "INSERT INTO accepted_places (volume, path)
                 SELECT s.volume, p.path FROM scan_problems p JOIN scans s ON s.id = p.scan_id
                 WHERE p.scan_id = ?1 AND p.listed ON CONFLICT DO NOTHING"
            } else {
                "UPDATE scans SET asks = 0
                 WHERE asks AND volume = (SELECT volume FROM scans WHERE id = ?1)"
            },
            [look],
        )
        .map(drop)
    }

    fn next_unread(&self, look: i64, wanted: &Wanted) -> Result<Option<UnreadFile>> {
        const FOUND: &str = "SELECT f.path, f.size, f.modified FROM";
        const READABLE: &str = "f.look >= ?1 AND f.problem IS NULL AND NOT f.incomplete";
        const VOLUME: &str = "(SELECT volume FROM scans WHERE id = ?1)";
        let read = |r: &rusqlite::Row<'_>| {
            let revision = Revision { size: r.get(1)?, modified: r.get(2)? };
            Ok(UnreadFile { path: r.get(0)?, revision })
        };
        let found = match wanted {
            Wanted::Unknown => self.all(
                &format!(
                    "{FOUND} drive_files f WHERE f.volume = {VOLUME} AND f.asset_id IS NULL
                     AND {READABLE} ORDER BY f.path LIMIT 1"
                ),
                [look],
                read,
            ),
            Wanted::Doubtful => self.all(
                &format!(
                    "SELECT * FROM (
                         {FOUND} archive_copies c JOIN drive_files f
                             ON f.volume = c.volume AND f.path = c.path
                         WHERE c.volume = {VOLUME} AND c.state = 'changed'
                         AND f.asset_id IS NULL AND {READABLE} LIMIT 1)
                     UNION ALL SELECT * FROM (
                         {FOUND} archive_copies c JOIN assets a ON a.id = c.asset_id
                             JOIN drive_files f ON f.volume = c.volume AND f.size = a.size
                         WHERE c.volume = {VOLUME} AND c.state = 'missing'
                         AND f.asset_id IS NULL AND {READABLE} LIMIT 1)
                     LIMIT 1"
                ),
                [look],
                read,
            ),
            Wanted::Like(asset, size, head) => self.all(
                &format!(
                    "{FOUND} drive_files f WHERE f.volume = {VOLUME} AND f.size = ?2
                     AND (f.asset_id = ?3
                         OR f.asset_id IS NULL AND (f.head IS NULL OR f.head = ?4))
                     AND (f.proven IS NULL OR f.proven < ?1) AND {READABLE}
                     ORDER BY f.asset_id IS NULL, f.path LIMIT 1"
                ),
                params![look, size, asset.id, head.to_string()],
                read,
            ),
        }?;
        Ok(found.into_iter().next())
    }

    fn record_read(&mut self, look: i64, file: &UnreadFile, finding: &Finding) -> Result<()> {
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
                note("head = ?5", &head.to_string())?;
            }
            Finding::Unreadable(why) => {
                if note("problem = ?5", why)? == 1 {
                    problem(&tx, look, path, why, false)?;
                    count(&tx, look, "media", -1)?;
                }
            }
            Finding::Read(content, facts) => {
                let captured = facts.captured.map(|t| t.to_string());
                let asset = upsert_asset(&tx, content.digest, now.size, path, captured.as_deref())?;
                describe(&tx, asset, facts)?;
                if note("asset_id = ?5", &asset)? == 0 {
                    // Listed again in the meantime, and not the same any more.
                    return tx.commit().map_err(failed);
                }
                note("head = ?5", &content.head.to_string())?;
                note("proven = ?5", &look)?;
                pairing::relate_on_volume(&tx, &volume, path, asset, self.join_exact_pairs)?;
                has_copy(&tx, &volume, path, asset, now, look)?;
            }
        }
        tx.commit().map_err(failed)
    }

    fn has_proven_copy(&self, look: i64, asset: &Asset) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM drive_files WHERE asset_id = ?2 AND look >= ?1 AND proven >= ?1
             AND volume = (SELECT volume FROM scans WHERE id = ?1)",
            params![look, asset.id],
        )
    }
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
    // Other content was here before. That row remains as history.
    tx.execute(
        "UPDATE archive_copies SET state = 'replaced'
         WHERE volume = ?1 AND path = ?2 AND asset_id <> ?3
         AND state IN ('verified', 'found-identical', 'missing', 'changed')",
        params![volume, path, asset],
    )
    .map_err(failed)?;
    let known = tx
        .execute(
            "UPDATE archive_copies SET state = 'verified', verified_at = unixepoch(),
                 modified = ?4, last_scan = ?5
             WHERE id = (SELECT id FROM archive_copies
                 WHERE volume = ?1 AND path = ?2 AND asset_id = ?3
                 AND state IN ('verified', 'found-identical', 'missing', 'changed', 'replaced')
                 ORDER BY id DESC LIMIT 1)",
            params![volume, path, asset, now.modified, look],
        )
        .map_err(failed)?;
    if known == 0 {
        tx.execute(
            "INSERT INTO archive_copies
                 (volume, path, asset_id, state, verified_at, modified, last_scan)
             VALUES (?1, ?2, ?3, 'verified', unixepoch(), ?4, ?5)",
            params![volume, path, asset, now.modified, look],
        )
        .map_err(failed)?;
    }
    Ok(())
}

/// Notes a copy that Folium wrote or compared itself, so that the present look knows
/// it too. Earlier rows about the same file at the same place are history then.
pub(crate) fn proved(tx: &Transaction<'_>, copy: i64) -> Result<()> {
    tx.execute(
        "UPDATE archive_copies SET state = 'replaced' WHERE id <> ?1
         AND state IN ('missing', 'changed', 'verified', 'found-identical')
         AND (volume, path) = (SELECT volume, path FROM archive_copies WHERE id = ?1)",
        [copy],
    )
    .map_err(failed)?;
    tx.execute(
        "INSERT INTO drive_files (volume, path, size, modified, look, asset_id, proven)
         SELECT c.volume, c.path, a.size, c.modified, s.id, a.id, s.id
         FROM archive_copies c JOIN assets a ON a.id = c.asset_id
         JOIN (SELECT max(id) AS id, volume FROM scans GROUP BY volume) s ON s.volume = c.volume
         WHERE c.id = ?1 AND c.modified IS NOT NULL
         ON CONFLICT DO UPDATE SET size = excluded.size, modified = excluded.modified,
             incomplete = 0, look = excluded.look, asset_id = excluded.asset_id, head = NULL,
             proven = excluded.proven, problem = NULL",
        [copy],
    )
    .map_err(failed)?;
    // The drive already had it, so the look has met it and knows its date.
    tx.execute(
        "UPDATE drive_files SET asset_id = c.asset_id, proven = drive_files.look
         FROM archive_copies c WHERE c.id = ?1 AND c.modified IS NULL
         AND drive_files.volume = c.volume AND drive_files.path = c.path",
        [copy],
    )
    .map(drop)
    .map_err(failed)
}
