//! What each scan of a drive covered, and what it learned.

use crate::{Result, SqliteCatalog, describe, failed, pairing, upsert_asset};
use folium_domain::VolumeId;
use folium_engine::inventory::{Finding, Known, OpenScan, ScanEnd, ScanStore};
use folium_engine::ports::{CatalogError, Revision};
use rusqlite::{OptionalExtension, params};

/// The coverage of the latest scan of a drive. A finished scan speaks only for
/// what the drive showed at that time.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ScanReport {
    /// When it started, in seconds since 1970.
    pub started: i64,
    /// When it reached the end, or `None` if it has not.
    pub ended: Option<i64>,
    /// Media files examined.
    pub media: u64,
    /// Files of other types, which were not read.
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
                      WHERE c.volume = scans.volume AND c.state = 'missing')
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

impl ScanStore for SqliteCatalog {
    fn open_scan(&mut self, volume: &VolumeId) -> Result<OpenScan> {
        let open = "SELECT id, after FROM scans WHERE volume = ?1 AND ended IS NULL
             ORDER BY id DESC LIMIT 1";
        let read = |r: &rusqlite::Row<'_>| Ok(OpenScan { id: r.get(0)?, after: r.get(1)? });
        if let Some(scan) = self.all(open, [volume.as_str()], read)?.pop() {
            return Ok(scan);
        }
        self.run(
            "INSERT INTO scans (volume, known_copies)
             SELECT ?1, coalesce(max(id), 0) FROM archive_copies",
            [volume.as_str()],
        )?;
        Ok(OpenScan { id: self.db.last_insert_rowid(), after: None })
    }

    fn known(&self, volume: &VolumeId, path: &str) -> Result<Known> {
        let found = self
            .db
            .prepare_cached(
                "SELECT c.state IN ('verified', 'found-identical'), a.size, c.modified
                 FROM archive_copies c JOIN assets a ON a.id = c.asset_id
                 WHERE c.volume = ?1 AND c.path = ?2
                 AND c.state NOT IN ('never-created', 'name-taken', 'missing', 'replaced')
                 ORDER BY c.id DESC LIMIT 1",
            )
            .and_then(|mut s| {
                s.query_row([volume.as_str(), path], |r| {
                    let (size, modified): (u64, Option<i64>) = (r.get(1)?, r.get(2)?);
                    Ok(if r.get(0)? {
                        Known::Verified(modified.map(|modified| Revision { size, modified }))
                    } else {
                        Known::Incomplete
                    })
                })
                .optional()
            })
            .map_err(failed)?;
        Ok(found.unwrap_or(Known::New))
    }

    fn record(&mut self, scan: i64, path: &str, finding: &Finding) -> Result<()> {
        if matches!(finding, Finding::Read(..)) {
            self.previews.start_again();
        }
        let tx = self.db.transaction().map_err(failed)?;
        let counter = match finding {
            Finding::Unchanged | Finding::Read(..) => "media",
            Finding::Incomplete => "incomplete",
            Finding::OtherType => "other",
            Finding::Unreadable(_) => "unreadable",
        };
        let volume: String = tx
            .query_row(
                &format!(
                    "UPDATE scans SET after = ?2, {counter} = {counter} + 1
                     WHERE id = ?1 AND ended IS NULL RETURNING volume"
                ),
                params![scan, path],
                |r| r.get(0),
            )
            .map_err(failed)?;
        match finding {
            Finding::Unchanged | Finding::Incomplete => tx
                .execute(
                    "UPDATE archive_copies SET last_scan = ?1 WHERE volume = ?2 AND path = ?3
                     AND state NOT IN ('missing', 'replaced')",
                    params![scan, volume, path],
                )
                .map(drop),
            Finding::OtherType => Ok(()),
            Finding::Unreadable(reason) => tx
                .execute(
                    "INSERT INTO scan_problems (scan_id, path, reason) VALUES (?1, ?2, ?3)",
                    params![scan, path, reason],
                )
                .map(drop),
            Finding::Read(revision, digest, facts) => {
                let captured = facts.captured.map(|t| t.to_string());
                let asset = upsert_asset(&tx, *digest, revision.size, path, captured.as_deref())?;
                describe(&tx, asset, facts)?;
                pairing::relate_on_volume(&tx, &volume, path, asset, self.join_exact_pairs)?;
                // Other content was here before. That row remains as history.
                tx.execute(
                    "UPDATE archive_copies SET state = 'replaced'
                     WHERE volume = ?1 AND path = ?2 AND asset_id <> ?3
                     AND state IN ('verified', 'found-identical', 'missing')",
                    params![volume, path, asset],
                )
                .and_then(|_| {
                    tx.execute(
                        "UPDATE archive_copies SET state = 'verified', verified_at = unixepoch(),
                             modified = ?4, last_scan = ?5
                         WHERE id = (SELECT id FROM archive_copies
                             WHERE volume = ?1 AND path = ?2 AND asset_id = ?3
                             AND state IN ('verified', 'found-identical', 'missing', 'replaced')
                             ORDER BY id DESC LIMIT 1)",
                        params![volume, path, asset, revision.modified, scan],
                    )
                })
                .and_then(|known| match known {
                    0 => tx.execute(
                        "INSERT INTO archive_copies
                             (volume, path, asset_id, state, verified_at, modified, last_scan)
                         VALUES (?1, ?2, ?3, 'verified', unixepoch(), ?4, ?5)",
                        params![volume, path, asset, revision.modified, scan],
                    ),
                    known => Ok(known),
                })
                .map(drop)
            }
        }
        .map_err(failed)?;
        tx.commit().map_err(failed)
    }

    fn complete_scan(&mut self, scan: i64) -> Result<ScanEnd> {
        let tx = self.db.transaction().map_err(failed)?;
        let expected = "volume = (SELECT volume FROM scans WHERE id = ?1)
             AND state IN ('verified', 'found-identical') AND last_scan IS NOT ?1";
        let empty: bool = tx
            .query_row(
                &format!(
                    "SELECT media + other + incomplete + unreadable = 0
                     AND EXISTS (SELECT 1 FROM archive_copies WHERE {expected})
                     FROM scans WHERE id = ?1"
                ),
                [scan],
                |r| r.get(0),
            )
            .map_err(failed)?;
        if empty {
            return Ok(ScanEnd::LooksEmpty);
        }
        // A copy inside a folder that could not be opened is not missing. Nor is
        // one that Folium wrote after this scan had passed its place.
        tx.execute(
            &format!(
                "UPDATE archive_copies SET state = 'missing' WHERE {expected}
                 AND id <= (SELECT known_copies FROM scans WHERE id = ?1)
                 AND NOT EXISTS (SELECT 1 FROM scan_problems p WHERE p.scan_id = ?1
                     AND (archive_copies.path = p.path
                         OR substr(archive_copies.path, 1, length(p.path) + 1) = p.path || '/'))"
            ),
            [scan],
        )
        .map_err(failed)?;
        let ended = tx
            .execute("UPDATE scans SET ended = unixepoch() WHERE id = ?1 AND ended IS NULL", [scan])
            .map_err(failed)?;
        if ended != 1 {
            return Err(CatalogError("a scan can end once".into()));
        }
        tx.commit().map_err(failed)?;
        Ok(ScanEnd::Complete)
    }
}
