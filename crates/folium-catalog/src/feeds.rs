//! What connected sources said, and what they left out.

use crate::text::item_state;
use crate::{ITEM, Result, SqliteCatalog, departed, failed, item, pairing};
use folium_domain::{MediaKind, VolumeId};
use folium_engine::feeds::{
    FeedChange, FeedEntry, FeedId, FeedItem, FeedPage, FeedScope, FeedState, FeedStore,
};
use folium_engine::ports::{Attention, CatalogError, ItemState, Revision};
use rusqlite::{Connection, OptionalExtension, params};
use std::collections::{BTreeMap, BTreeSet};

/// The services Folium knows how to describe.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Provider {
    /// Microsoft OneDrive.
    OneDrive,
    /// Originals exported from Apple Photos.
    ApplePhotos,
    /// Google Takeout deliveries.
    GoogleTakeout,
    /// Selections made in the Google Photos picker.
    GooglePicker,
}

const PROVIDERS: [(Provider, &str); 4] = [
    (Provider::OneDrive, "onedrive"),
    (Provider::ApplePhotos, "apple-photos"),
    (Provider::GoogleTakeout, "google-takeout"),
    (Provider::GooglePicker, "google-picker"),
];

/// A delivery that is not whole.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MissingParts {
    /// Its name.
    pub delivery: String,
    /// The parts that have not arrived.
    pub parts: Vec<u32>,
    /// How many there should be.
    pub of: u32,
}

/// The coverage of one source. The gaps count even when every known file is
/// verified.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedReport {
    /// Which source.
    pub feed: FeedId,
    /// Name to show.
    pub label: String,
    /// Which service.
    pub provider: Provider,
    /// Whether it lists everything it holds.
    pub scope: FeedScope,
    /// Whether Folium still follows it.
    pub connected: bool,
    /// Whether its listing has further pages to read.
    pub listing: bool,
    /// When a listing last reached its end, in seconds since 1970.
    pub checked_at: Option<i64>,
    /// Why it is set aside, if it is.
    pub failure: Option<String>,
    /// Files it has, as far as it said.
    pub files: u64,
    /// How many of those have a verified copy on the archive.
    pub verified: u64,
    /// Files it had and has no longer.
    pub gone: u64,
    /// Files waiting to be fetched.
    pub waiting: u64,
    /// Files that stopped, with the reason.
    pub attention: Vec<(String, Attention)>,
    /// Files whose original the source does not give, with its reason.
    pub withheld: Vec<(String, String)>,
    /// Files it has that Folium does not fetch, because it does not know their type.
    pub unrecognised: Vec<String>,
    /// Live Photo stills whose motion the source names and never delivered, or
    /// whose motion no source has.
    pub motions_missing: Vec<String>,
    /// Deliveries with parts that never arrived.
    pub parts_missing: Vec<MissingParts>,
}

fn source_id(db: &Connection, feed: &FeedId) -> Result<i64> {
    db.prepare_cached(
        "SELECT f.source_id FROM feeds f JOIN sources s ON s.id = f.source_id WHERE s.identity = ?1",
    )
    .and_then(|mut s| s.query_row([&feed.0], |r| r.get(0)).optional())
    .map_err(failed)?
    .ok_or_else(|| CatalogError("this source is not connected".into()))
}

/// A connected source is never a card, so a card with its name is a mistake.
pub(crate) fn refuse_as_card(db: &Connection, identity: &str) -> Result<()> {
    match source_id(db, &FeedId(identity.to_owned())) {
        Ok(_) => Err(CatalogError("this card has the identity of a connected source".into())),
        Err(_) => Ok(()),
    }
}

/// Connects what a file turned out to be with what its source said about it.
pub(crate) fn observed(db: &Connection, item: i64, asset: i64) -> Result<()> {
    let file: Option<(i64, String, Option<String>)> = db
        .prepare_cached(
            "UPDATE feed_files SET asset_id = ?2
             FROM batch_items i JOIN batches b ON b.id = i.batch_id
             WHERE i.id = ?1 AND i.remote = feed_files.remote
             AND feed_files.source_id = b.source_id
             AND feed_files.size = i.size AND feed_files.modified = i.modified
             RETURNING feed_files.source_id, feed_files.path, feed_files.companion",
        )
        .and_then(|mut s| {
            s.query_row([item, asset], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).optional()
        })
        .map_err(failed)?;
    let Some((source, path, companion)) = file else { return Ok(()) };
    // Either half may arrive first, and either may name the other.
    let others: Vec<i64> = db
        .prepare_cached(
            "SELECT asset_id FROM feed_files WHERE source_id = ?1 AND path = ?2
                 AND asset_id IS NOT NULL
             UNION SELECT asset_id FROM feed_files WHERE source_id = ?1 AND companion = ?3
                 AND asset_id IS NOT NULL",
        )
        .and_then(|mut s| s.query_map(params![source, companion, path], |r| r.get(0))?.collect())
        .map_err(failed)?;
    others.into_iter().try_for_each(|other| pairing::join_companions(db, asset, other))
}

/// What was known about a file before a page mentioned it.
struct Before {
    path: String,
    revision: Revision,
    /// Whether this revision was ever put in the queue.
    queued: bool,
    /// Whether it is still there.
    waiting: bool,
    /// Whether its name kept it from being fetched.
    named_badly: bool,
}

struct PageWriter<'a> {
    db: &'a Connection,
    source: i64,
    round: i64,
    batch: Option<i64>,
    paths: BTreeSet<String>,
    /// The files that this page was about, and sizes of files that came or went.
    met: BTreeSet<String>,
    sizes: BTreeSet<u64>,
}

impl PageWriter<'_> {
    fn before(&self, remote: &str) -> Result<Option<Before>> {
        self.db
            .prepare_cached(
                "SELECT f.path, f.size, f.modified, coalesce(max(i.state <> 'superseded'), 0),
                     coalesce(max(i.state = 'pending'), 0),
                     coalesce(max(i.state IN ('unrecognised', 'attention:unusable-name')), 0)
                 FROM feed_files f LEFT JOIN batch_items i ON i.remote = f.remote
                     AND i.size = f.size AND i.modified = f.modified
                     AND i.batch_id IN (SELECT id FROM batches WHERE source_id = ?1)
                 WHERE f.source_id = ?1 AND f.remote = ?2 GROUP BY f.id",
            )
            .and_then(|mut s| {
                s.query_row(params![self.source, remote], |r| {
                    Ok(Before {
                        path: r.get(0)?,
                        revision: Revision { size: r.get(1)?, modified: r.get(2)? },
                        queued: r.get(3)?,
                        waiting: r.get(4)?,
                        named_badly: r.get(5)?,
                    })
                })
                .optional()
            })
            .map_err(failed)
    }

    fn present(&mut self, entry: &FeedEntry, withheld: Option<&str>) -> Result<()> {
        let before = self.before(&entry.remote)?;
        self.met.insert(entry.remote.clone());
        self.sizes.extend(before.as_ref().map(|b| b.revision.size));
        self.sizes.insert(entry.revision.size);
        let path = entry.path.as_str();
        self.db
            .prepare_cached(
                "INSERT INTO feed_files (source_id, remote, path, size, modified, companion,
                     provenance, withheld, round) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
                 ON CONFLICT (source_id, remote) DO UPDATE SET path = excluded.path,
                     asset_id = CASE WHEN size = excluded.size AND modified = excluded.modified
                         THEN asset_id END,
                     size = excluded.size, modified = excluded.modified,
                     companion = excluded.companion,
                     provenance = coalesce(excluded.provenance, provenance),
                     withheld = excluded.withheld, round = excluded.round, available = 1",
            )
            .and_then(|mut s| {
                s.execute(params![
                    self.source,
                    entry.remote,
                    path,
                    entry.revision.size,
                    entry.revision.modified,
                    entry.companion.as_ref().map(|c| c.as_str()),
                    entry.provenance,
                    withheld,
                    self.round
                ])
            })
            .map_err(failed)?;
        if withheld.is_none()
            && let Some(b) = &before
            && b.revision == entry.revision
            && b.queued
            && (b.path == path || !(b.waiting || b.named_badly))
        {
            if b.path != path {
                self.left(b)?;
            }
            return self.seen_again(entry);
        }
        self.settle_queue(&entry.remote, ItemState::Superseded)?;
        if before.as_ref().is_some_and(|b| b.named_badly) {
            // The new entry is judged by its new name.
            self.name_replaced(&entry.remote)?;
        }
        if let Some(b) = &before {
            // Reading the file again, if it is still there, says so.
            self.left(b)?;
        }
        if withheld.is_none() { self.queue(entry) } else { Ok(()) }
    }

    /// The same bytes as before, perhaps under another name or back again. A file
    /// that could not be read then is worth another try now.
    fn seen_again(&self, entry: &FeedEntry) -> Result<()> {
        self.db
            .prepare_cached(
                "UPDATE batch_items SET state = 'pending' WHERE remote = ?2
                 AND size = ?3 AND modified = ?4 AND state LIKE 'attention:source-%'
                 AND batch_id IN (SELECT id FROM batches WHERE source_id = ?1)",
            )
            .and_then(|mut s| {
                s.execute(params![
                    self.source,
                    entry.remote,
                    entry.revision.size,
                    entry.revision.modified
                ])
            })
            .and_then(|_| {
                self.db
                    .prepare_cached(
                        "INSERT INTO source_copies (source_id, path, size, modified, captured,
                             asset_id)
                         SELECT source_id, path, size, modified, ?3, asset_id FROM feed_files
                         WHERE source_id = ?1 AND remote = ?2 AND asset_id IS NOT NULL
                         ON CONFLICT DO UPDATE SET last_seen = unixepoch(), available = 1",
                    )?
                    .execute(params![
                        self.source,
                        entry.remote,
                        entry.captured.map(|t| t.to_string())
                    ])
            })
            .map(drop)
            .map_err(failed)
    }

    /// Marks a place where the source no longer has a file. The record stays.
    fn left(&self, place: &Before) -> Result<()> {
        self.db
            .prepare_cached(
                "UPDATE source_copies SET available = 0 WHERE source_id = ?1 AND path = ?2
                 AND size = ?3 AND modified = ?4",
            )
            .and_then(|mut s| {
                s.execute(params![
                    self.source,
                    place.path,
                    place.revision.size,
                    place.revision.modified
                ])
            })
            .map(drop)
            .map_err(failed)
    }

    fn settle_queue(&self, remote: &str, state: ItemState) -> Result<()> {
        self.db
            .prepare_cached(
                "UPDATE batch_items SET state = ?3 WHERE remote = ?2
                 AND (state = 'pending' OR state LIKE 'attention:source-%')
                 AND batch_id IN (SELECT id FROM batches WHERE source_id = ?1)",
            )
            .and_then(|mut s| s.execute(params![self.source, remote, item_state(state)]))
            .map(drop)
            .map_err(failed)
    }

    fn name_replaced(&self, remote: &str) -> Result<()> {
        self.db
            .prepare_cached(
                "UPDATE batch_items SET state = 'superseded' WHERE remote = ?2
                 AND state IN ('unrecognised', 'attention:unusable-name')
                 AND batch_id IN (SELECT id FROM batches WHERE source_id = ?1)",
            )
            .and_then(|mut s| s.execute(params![self.source, remote]))
            .map(drop)
            .map_err(failed)
    }

    fn queue(&mut self, entry: &FeedEntry) -> Result<()> {
        // A batch holds a path once. A second file there gets another batch.
        if self.batch.is_none() || !self.paths.insert(entry.path.as_str().to_owned()) {
            self.db
                .execute(
                    "INSERT INTO batches (source_id, scope, inventoried)
                     VALUES (?1, 'everything', 1)",
                    [self.source],
                )
                .map_err(failed)?;
            self.batch = Some(self.db.last_insert_rowid());
            self.paths = BTreeSet::from([entry.path.as_str().to_owned()]);
        }
        let kind = MediaKind::of(entry.path.as_str());
        let state = match kind {
            MediaKind::Unrecognised => ItemState::Unrecognised,
            _ => ItemState::Pending,
        };
        self.db
            .prepare_cached(
                "INSERT INTO batch_items (batch_id, path, size, modified, captured, kind, state,
                     remote) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            )
            .and_then(|mut s| {
                s.execute(params![
                    self.batch,
                    entry.path.as_str(),
                    entry.revision.size,
                    entry.revision.modified,
                    entry.captured.map(|t| t.to_string()),
                    kind.as_str(),
                    item_state(state),
                    entry.remote
                ])
            })
            .map(drop)
            .map_err(failed)
    }

    fn gone(&mut self, remote: &str) -> Result<()> {
        let Some(before) = self.before(remote)? else { return Ok(()) };
        self.met.insert(remote.to_owned());
        self.sizes.insert(before.revision.size);
        self.settle_queue(remote, ItemState::NeedsAttention(Attention::SourceMissing))?;
        self.left(&before)?;
        self.db
            .prepare_cached(
                "UPDATE feed_files SET available = 0 WHERE source_id = ?1 AND remote = ?2",
            )
            .and_then(|mut s| s.execute(params![self.source, remote]))
            .map(drop)
            .map_err(failed)
    }

    /// A whole listing that reached its end also speaks through its silence.
    /// Returns a warning if it was too silent to believe.
    fn end_of_round(&mut self) -> Result<Option<&'static str>> {
        let unmentioned: Vec<String> = self
            .db
            .prepare_cached(
                "SELECT remote FROM feed_files WHERE source_id = ?1 AND available = 1
                 AND round < ?2",
            )
            .and_then(|mut s| s.query_map([self.source, self.round], |r| r.get(0))?.collect())
            .map_err(failed)?;
        let mentioned: bool = self
            .db
            .prepare_cached("SELECT 1 FROM feed_files WHERE source_id = ?1 AND round = ?2 LIMIT 1")
            .and_then(|mut s| s.exists([self.source, self.round]))
            .map_err(failed)?;
        if !mentioned && !unmentioned.is_empty() {
            return Ok(Some("it looks empty, although it held files before"));
        }
        for remote in &unmentioned {
            self.gone(remote)?;
        }
        Ok(None)
    }
}

impl FeedStore for SqliteCatalog {
    fn feeds_to_list(&self) -> Result<Vec<FeedState>> {
        self.all(
            "SELECT s.identity, f.cursor FROM feeds f JOIN sources s ON s.id = f.source_id
             WHERE f.connected AND f.due AND f.failure IS NULL ORDER BY f.source_id",
            [],
            |r| Ok(FeedState { feed: FeedId(r.get(0)?), cursor: r.get(1)? }),
        )
    }

    fn record_page(&mut self, feed: &FeedId, page: &FeedPage) -> Result<()> {
        let source = source_id(&self.db, feed)?;
        let tx = self.db.transaction().map_err(failed)?;
        let (round, open, whole): (i64, bool, bool) = tx
            .query_row(
                "SELECT round, round_open, scope = 'whole' FROM feeds WHERE source_id = ?1",
                [source],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .map_err(failed)?;
        let mut writer = PageWriter {
            db: &tx,
            source,
            round,
            batch: None,
            paths: BTreeSet::new(),
            met: BTreeSet::new(),
            sizes: BTreeSet::new(),
        };
        for change in &page.changes {
            match change {
                FeedChange::Present(entry) => writer.present(entry, None)?,
                FeedChange::Withheld(entry, why) => writer.present(entry, Some(why))?,
                FeedChange::Gone(remote) => writer.gone(remote)?,
            }
        }
        let warning = if !page.more && open && whole { writer.end_of_round()? } else { None };
        for remote in &writer.met {
            departed::after_page(&tx, source, remote)?;
        }
        for size in &writer.sizes {
            departed::after_size(&tx, *size)?;
        }
        for part in &page.parts {
            tx.execute(
                "INSERT INTO delivery_parts (source_id, delivery, part, parts)
                 VALUES (?1, ?2, ?3, ?4) ON CONFLICT DO NOTHING",
                params![source, part.delivery, part.part, part.of],
            )
            .map_err(failed)?;
        }
        tx.execute(
            "UPDATE feeds SET cursor = ?2, due = ?3, failure = ?4,
                 round_open = round_open AND (?3 OR ?4 IS NOT NULL),
                 checked_at = CASE WHEN ?3 OR ?4 IS NOT NULL THEN checked_at ELSE unixepoch() END
             WHERE source_id = ?1",
            // An unbelievable listing starts again from the top next time.
            params![source, warning.is_none().then_some(&page.cursor), page.more, warning],
        )
        .map_err(failed)?;
        tx.commit().map_err(failed)
    }

    fn feed_failed(&mut self, feed: &FeedId, why: &str) -> Result<()> {
        let source = source_id(&self.db, feed)?;
        self.run("UPDATE feeds SET failure = ?2 WHERE source_id = ?1", params![source, why])
            .map(drop)
    }

    fn restart_feed(&mut self, feed: &FeedId) -> Result<()> {
        let source = source_id(&self.db, feed)?;
        self.run(
            "UPDATE feeds SET cursor = NULL, round = round + 1, round_open = 1, due = 1
             WHERE source_id = ?1",
            [source],
        )
        .map(drop)
    }

    fn check_feeds(&mut self) -> Result<()> {
        self.run("UPDATE feeds SET due = 1, failure = NULL WHERE connected", []).map(drop)
    }

    fn next_feed_item(&self) -> Result<Option<FeedItem>> {
        for (index, which) in [
            ("batch_items_photos_to_fetch", "i.kind <> 'sidecar'"),
            ("batch_items_companions_to_fetch", "i.kind = 'sidecar'"),
        ] {
            let found = self.all(
                &format!(
                    "SELECT {ITEM}, i.remote, s.identity FROM batch_items i INDEXED BY {index}
                     CROSS JOIN batches b ON b.id = i.batch_id
                     JOIN feeds f ON f.source_id = b.source_id AND f.connected
                         AND f.failure IS NULL
                     JOIN sources s ON s.id = b.source_id
                     WHERE i.state = 'pending' AND i.remote IS NOT NULL AND {which}
                     ORDER BY i.id LIMIT 1"
                ),
                [],
                |r| Ok(FeedItem { item: item(r)?, remote: r.get(8)?, feed: FeedId(r.get(9)?) }),
            )?;
            if let Some(item) = found.into_iter().next() {
                return Ok(Some(item));
            }
        }
        Ok(None)
    }

    fn queue_lost(&mut self, archive: &VolumeId) -> Result<usize> {
        // Only an item that has done its work is queued again. One that fails then
        // needs attention, so nothing is tried without end.
        self.run(
            "UPDATE batch_items SET state = 'pending' WHERE id IN (
                 SELECT max(i.id) FROM (SELECT DISTINCT asset_id FROM archive_copies
                         WHERE volume = ?1 AND loss = 'open') l
                     JOIN batch_items i ON i.asset_id = l.asset_id AND i.remote IS NOT NULL
                         AND i.state IN ('verified', 'already-archived')
                     JOIN batches b ON b.id = i.batch_id
                     JOIN feeds f ON f.source_id = b.source_id AND f.connected
                         AND f.failure IS NULL
                     JOIN feed_files x ON x.source_id = b.source_id AND x.remote = i.remote
                         AND x.size = i.size AND x.modified = i.modified
                         AND x.available AND x.withheld IS NULL
                 WHERE NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = l.asset_id
                         AND v.volume = ?1 AND v.state IN ('verified', 'found-identical'))
                     AND NOT EXISTS (SELECT 1 FROM batch_items o WHERE o.asset_id = l.asset_id
                         AND o.remote IS NOT NULL
                         AND o.state IN ('pending', 'copying', 'awaiting-verification'))
                 GROUP BY l.asset_id)",
            [archive.as_str()],
        )
    }
}

impl SqliteCatalog {
    /// Starts to follow a source. Connecting it again continues where it was.
    pub fn connect_feed(
        &mut self,
        feed: &FeedId,
        label: &str,
        provider: Provider,
        scope: FeedScope,
    ) -> Result<()> {
        let known =
            PROVIDERS.iter().find(|(p, _)| *p == provider).expect("every provider is listed");
        let scope = if scope == FeedScope::Whole { "whole" } else { "partial" };
        let tx = self.db.transaction().map_err(failed)?;
        let card: bool = tx
            .query_row(
                "SELECT EXISTS (SELECT 1 FROM sources s WHERE s.identity = ?1
                     AND NOT EXISTS (SELECT 1 FROM feeds f WHERE f.source_id = s.id))",
                [&feed.0],
                |r| r.get(0),
            )
            .map_err(failed)?;
        if card {
            return Err(CatalogError("a camera card cannot be followed as a source".into()));
        }
        tx.execute(
            "INSERT INTO sources (identity, label) VALUES (?1, ?2)
             ON CONFLICT DO UPDATE SET label = excluded.label",
            [&feed.0, label],
        )
        .and_then(|_| {
            tx.execute(
                "INSERT INTO feeds (source_id, provider, scope)
                 SELECT id, ?2, ?3 FROM sources WHERE identity = ?1
                 ON CONFLICT DO UPDATE SET connected = 1, due = 1, failure = NULL",
                [&feed.0, known.1, scope],
            )
        })
        .map_err(failed)?;
        tx.commit().map_err(failed)
    }

    /// Stops following a source. Everything known about it stays.
    pub fn disconnect_feed(&mut self, feed: &FeedId) -> Result<()> {
        let source = source_id(&self.db, feed)?;
        self.run("UPDATE feeds SET connected = 0 WHERE source_id = ?1", [source]).map(drop)
    }

    /// Lets a source's failed files be tried again.
    pub fn retry_feed(&mut self, feed: &FeedId) -> Result<usize> {
        let source = source_id(&self.db, feed)?;
        self.run(
            "UPDATE batch_items SET state = 'pending' WHERE state LIKE 'attention:%'
             AND state <> 'attention:unusable-name' AND remote IS NOT NULL
             AND batch_id IN (SELECT id FROM batches WHERE source_id = ?1)",
            [source],
        )
    }

    /// The coverage of every source that was ever connected, and how much of it
    /// has reached the archive.
    pub fn feed_reports(&self, archive: &VolumeId) -> Result<Vec<FeedReport>> {
        let found = self.all(
            "SELECT f.source_id, s.identity, s.label, f.provider, f.scope = 'whole', f.connected,
                 f.due, f.checked_at, f.failure,
                 (SELECT count(*) FROM feed_files x WHERE x.source_id = f.source_id AND x.available),
                 (SELECT count(*) FROM feed_files x WHERE x.source_id = f.source_id
                  AND NOT x.available),
                 (SELECT count(*) FROM batch_items i JOIN batches b ON b.id = i.batch_id
                  WHERE b.source_id = f.source_id AND i.state = 'pending'),
                 (SELECT count(*) FROM feed_files x WHERE x.source_id = f.source_id
                  AND x.available AND EXISTS (SELECT 1 FROM archive_copies c
                      WHERE c.asset_id = x.asset_id AND c.volume = ?1
                      AND c.state IN ('verified', 'found-identical')))
             FROM feeds f JOIN sources s ON s.id = f.source_id ORDER BY f.source_id",
            [archive.as_str()],
            |r| {
                let provider: String = r.get(3)?;
                let known = PROVIDERS.iter().find(|(_, name)| *name == provider);
                let report = FeedReport {
                    feed: FeedId(r.get(1)?),
                    label: r.get(2)?,
                    provider: known.map_or(Provider::OneDrive, |(p, _)| *p),
                    scope: if r.get(4)? { FeedScope::Whole } else { FeedScope::Partial },
                    connected: r.get(5)?,
                    listing: r.get(6)?,
                    checked_at: r.get(7)?,
                    failure: r.get(8)?,
                    files: r.get(9)?,
                    verified: r.get(12)?,
                    gone: r.get(10)?,
                    waiting: r.get(11)?,
                    attention: Vec::new(),
                    withheld: Vec::new(),
                    unrecognised: Vec::new(),
                    motions_missing: Vec::new(),
                    parts_missing: Vec::new(),
                };
                Ok((r.get::<_, i64>(0)?, report))
            },
        )?;
        found.into_iter().map(|(source, report)| self.gaps(source, report)).collect()
    }

    fn gaps(&self, source: i64, mut report: FeedReport) -> Result<FeedReport> {
        let attention = self.all(
            &format!(
                "SELECT {ITEM} FROM batch_items i JOIN batches b ON b.id = i.batch_id
                 JOIN feed_files f ON f.source_id = b.source_id AND f.remote = i.remote
                      AND f.size = i.size AND f.modified = i.modified
                 WHERE b.source_id = ?1 AND i.state LIKE 'attention:%' ORDER BY i.id"
            ),
            [source],
            item,
        )?;
        for stopped in attention {
            if let ItemState::NeedsAttention(why) = stopped.state {
                report.attention.push((stopped.item.to_string(), why));
            }
        }
        report.withheld = self.all(
            "SELECT path, withheld FROM feed_files WHERE source_id = ?1 AND available
             AND withheld IS NOT NULL ORDER BY path",
            [source],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        report.unrecognised = self.all(
            "SELECT f.path FROM feed_files f WHERE f.source_id = ?1 AND f.available
             AND EXISTS (SELECT 1 FROM batch_items i JOIN batches b ON b.id = i.batch_id
                 WHERE b.source_id = f.source_id AND i.remote = f.remote
                 AND i.size = f.size AND i.modified = f.modified AND i.state = 'unrecognised')
             ORDER BY f.path",
            [source],
            |r| r.get(0),
        )?;
        report.motions_missing = self.all(
            "SELECT f.path FROM feed_files f WHERE f.source_id = ?1
             AND f.companion IS NOT NULL AND NOT EXISTS (SELECT 1 FROM feed_files m
                 WHERE m.source_id = f.source_id AND m.path = f.companion)
             UNION SELECT f.path FROM feed_files f JOIN assets a ON a.id = f.asset_id
             WHERE f.source_id = ?1 AND a.live_photo IS NOT NULL AND a.kind <> 4
             AND NOT EXISTS (SELECT 1 FROM assets m
                 WHERE m.live_photo = a.live_photo AND m.kind = 4)
             ORDER BY 1",
            [source],
            |r| r.get(0),
        )?;
        let parts = self.all(
            "SELECT delivery, part, parts FROM delivery_parts WHERE source_id = ?1
             ORDER BY delivery, part",
            [source],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?, r.get::<_, u32>(2)?)),
        )?;
        let mut deliveries: BTreeMap<String, (BTreeSet<u32>, u32)> = BTreeMap::new();
        for (delivery, part, of) in parts {
            let entry = deliveries.entry(delivery).or_default();
            entry.0.insert(part);
            entry.1 = entry.1.max(of);
        }
        report.parts_missing = deliveries
            .into_iter()
            .map(|(delivery, (arrived, of))| {
                let parts = (1..=of).filter(|part| !arrived.contains(part)).collect();
                MissingParts { delivery, parts, of }
            })
            .filter(|delivery| !delivery.parts.is_empty())
            .collect();
        Ok(report)
    }
}
