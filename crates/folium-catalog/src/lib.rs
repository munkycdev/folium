//! The local SQLite catalog.
#![forbid(unsafe_code)]

pub mod atlas;
mod browse;
mod card_pictures;
mod collections;
#[cfg(test)]
mod collections_tests;
mod colours;
#[cfg(test)]
mod colours_tests;
mod departed;
mod editable;
mod edits;
#[cfg(test)]
mod edits_tests;
mod exports;
mod faces;
mod feeds;
mod folder;
mod located;
#[cfg(test)]
mod located_tests;
mod marks;
#[cfg(test)]
mod marks_tests;
mod moves;
mod orders;
#[cfg(test)]
mod orders_tests;
mod pairing;
mod people;
#[cfg(test)]
mod people_tests;
mod presets;
mod previews;
mod recovery;
mod renditions;
mod rules;
mod scans;
mod series;
#[cfg(test)]
mod series_tests;
pub mod shared;
mod small_originals;
#[cfg(test)]
mod small_originals_tests;
mod sought;
#[cfg(test)]
mod sought_tests;
mod strokes;
#[cfg(feature = "synthetic")]
mod synthetic;
mod tagging;
#[cfg(test)]
mod tagging_tests;
mod text;
mod thumbnails;
mod trips;
mod turns;
mod unsaved;

pub use browse::{
    Bucket, Coverage, Cursor, FileEvidence, Filter, GridEntry, Left, Loss, Occurrence, Order,
    Outlook, Set, Unit, Within,
};
pub use card_pictures::OnCard;
pub use collections::{Choice, Collection, Discovery, Found, Theme};
pub use colours::{ColourShares, FoundColour, Measured, measure};
pub use departed::Departed;
pub use editable::EditableFile;
pub use edits::{Draft, Edit, NewEdit};
pub use exports::Exportable;
pub use faces::{FaceLook, FaceProgress, FoundFace, PictureForFaces};
pub use feeds::{FeedReport, MissingParts, Provider};
pub use located::{Place, PlaceCount, Places, Whereabouts};
pub use marks::{Mark, Pin, Tally, Together, Verdict};
pub use moves::{
    AsideReport, DateOrigin, DuplicateGroup, Duplicates, Listed, MadeMove, NotOffered, OnlyAside,
    Undated,
};
pub use orders::{ExportOrder, OrderStep};
pub use pairing::{Pairing, Suggestion};
pub use people::{FaceInPhoto, FaceQuestion, NewName, PeopleInPhoto, Person, SeenFace};
pub use presets::{Preset, PresetValues};
pub use previews::NextPreview;
pub use recovery::{Condition, PossiblePoint, RecoveryPoint, is_damage};
pub use renditions::{Finished, Kept, Store};
pub use scans::ScanReport;
pub use series::{InSeries, Likeness};
pub use small_originals::WithoutSmall;
pub use sought::{NearWords, SoughtWord, near_words};
pub use strokes::Stroke;
pub use tagging::{OnlySuggested, PictureToSee, Seen, SuggestedTag, TagLook, TagProgress, TookOff};
pub use thumbnails::ThumbnailJob;
pub use trips::Trip;
pub use unsaved::Unsaved;

use folium_domain::{
    ArchivePath, CardId, ContentDigest, ItemId, MediaFacts, MediaKind, Ratio, VolumeId,
};
use folium_engine::ports::*;
use rusqlite::functions::FunctionFlags;
use rusqlite::{Connection, OptionalExtension, Params, Row, params};
use std::cell::RefCell;
use std::collections::BTreeSet;
use std::path::Path;
use text::{copy_state, item_state, parse_item_state};

const MIGRATIONS: &[&str] = &[
    include_str!("../migrations/001_import.sql"),
    include_str!("../migrations/002_browse.sql"),
    include_str!("../migrations/003_feeds.sql"),
    include_str!("../migrations/004_collections.sql"),
    include_str!("../migrations/005_marks.sql"),
    include_str!("../migrations/006_posters.sql"),
    include_str!("../migrations/007_search.sql"),
    include_str!("../migrations/008_sorting.sql"),
    include_str!("../migrations/009_drive.sql"),
    include_str!("../migrations/010_ahead.sql"),
    include_str!("../migrations/011_background.sql"),
    include_str!("../migrations/012_types.sql"),
    include_str!("../migrations/013_moves.sql"),
    include_str!("../migrations/014_departed.sql"),
    include_str!("../migrations/015_words.sql"),
    include_str!("../migrations/016_edits.sql"),
    include_str!("../migrations/017_places.sql"),
    include_str!("../migrations/018_folder.sql"),
    include_str!("../migrations/019_tag_answers.sql"),
    include_str!("../migrations/020_strokes.sql"),
    include_str!("../migrations/021_presets.sql"),
    include_str!("../migrations/022_export_orders.sql"),
    include_str!("../migrations/023_colours.sql"),
    include_str!("../migrations/024_likeness.sql"),
    include_str!("../migrations/025_people.sql"),
];

/// For migrations: the same classification the engine uses.
fn add_functions(db: &Connection) -> rusqlite::Result<()> {
    db.create_scalar_function(
        "folium_kind",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| Ok(browse::kind_bit(MediaKind::of(&call.get::<String>(0)?))),
    )?;
    db.create_scalar_function(
        "folium_stem",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| {
            let path = call.get::<String>(0)?;
            Ok(folium_domain::stem(&path).to_owned())
        },
    )?;
    // The folder that something is in. Everything is in the top, which has no name.
    db.create_scalar_function(
        "folium_above",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| {
            let path = call.get::<String>(0)?;
            Ok(path.rsplit_once('/').map_or(String::new(), |(above, _)| above.to_owned()))
        },
    )?;
    db.create_scalar_function(
        "folium_aside",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| Ok(folium_domain::is_aside(&call.get::<String>(0)?)),
    )?;
    db.create_scalar_function(
        "folium_base",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| {
            let path = call.get::<String>(0)?;
            Ok(path.rsplit('/').next().unwrap_or(&path).to_ascii_uppercase())
        },
    )?;
    // What two tags have in common that are the same but for capitals and a plural.
    db.create_scalar_function(
        "folium_tag",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |call| Ok(folium_domain::same_tag(&call.get::<String>(0)?)),
    )
}

type Notify = Box<dyn FnMut(&ItemId) + Send>;

/// An open catalog. Only one may write at a time, and the lock enforces that.
pub struct SqliteCatalog {
    db: Connection,
    verified: Option<Notify>,
    join_exact_pairs: bool,
    thumbnail_changes: u64,
    /// Changes that the window is told about later, together with others.
    held_changes: u64,
    previews: previews::Progress,
    tagging: tagging::State,
    people: RefCell<people::State>,
    renditions: renditions::Store,
    /// Edits whose finished picture was found to be damaged.
    damaged: RefCell<BTreeSet<i64>>,
}

/// A copy that was verified before this catalog existed or by another job.
#[derive(Clone, Debug)]
pub struct KnownCopy {
    /// Where it is on the volume.
    pub path: ArchivePath,
    /// Length in bytes.
    pub size: u64,
    /// Digest of its bytes.
    pub digest: ContentDigest,
}

fn failed(error: impl ToString) -> CatalogError {
    CatalogError(error.to_string())
}

type Result<T> = std::result::Result<T, CatalogError>;

/// How Folium keeps everything that nobody could make again: one program at a time, and each change is on
/// the disk before the next one.
fn set_up(db: &Connection) -> Result<()> {
    db.execute_batch(
        "PRAGMA locking_mode = EXCLUSIVE;
         PRAGMA journal_mode = WAL;
         PRAGMA synchronous = FULL;
         PRAGMA fullfsync = ON;
         PRAGMA foreign_keys = ON;
         PRAGMA trusted_schema = OFF;
         PRAGMA temp_store = MEMORY;
         -- So that a name that was erased is not left in the file (ADR 045).
         PRAGMA secure_delete = ON;",
    )
    .map_err(failed)?;
    // Reading one photo takes more statements than the 16 that are kept otherwise, and making
    // them again took ten times as long as running them.
    db.set_prepared_statement_cache_capacity(256);
    Ok(())
}

/// The schema of a file, unless it is newer than `newest`.
fn version_of(db: &Connection, newest: usize) -> Result<usize> {
    let version = db.query_row("PRAGMA user_version", [], |r| r.get(0)).map_err(failed)?;
    if version > newest {
        return Err(CatalogError(format!(
            "schema {version} is newer than this version of Folium understands"
        )));
    }
    Ok(version)
}

fn bring_up_to_date(db: &mut Connection, migrations: &[&str], version: usize) -> Result<()> {
    for (index, migration) in migrations.iter().enumerate().skip(version) {
        let tx = db.transaction().map_err(failed)?;
        tx.execute_batch(migration).map_err(failed)?;
        tx.pragma_update(None, "user_version", index + 1).map_err(failed)?;
        tx.commit().map_err(failed)?;
    }
    Ok(())
}

impl SqliteCatalog {
    /// Synthetic: as if nothing but the picture inside this RAW file could be shown.
    pub fn show_only_inside(&mut self, name: &str, at: u64, size: u64) -> Result<()> {
        let set =
            "UPDATE assets SET embedded_at = ?2, embedded_size = ?3 WHERE name LIKE '%' || ?1";
        self.db.execute(set, params![name, at, size]).map(|_| ()).map_err(failed)
    }

    /// For checks: refuses every change until it is lifted again, as a full disk does.
    pub fn refuse_changes(&self, refuse: bool) -> Result<()> {
        self.db.pragma_update(None, "query_only", refuse).map_err(failed)
    }

    /// Opens or creates a catalog file and brings its schema up to date. Before
    /// changing an older schema it saves a recovery point in the same folder.
    pub fn open(path: &Path) -> Result<Self> {
        let mut new = Self::prepare(Connection::open(path).map_err(failed)?, path.parent())?;
        new.renditions = renditions::Store::beside(Some(path));
        thumbnails::attach(&new.db, Some(path))?;
        Ok(new)
    }

    /// A catalog that disappears with the process.
    pub fn in_memory() -> Result<Self> {
        let new = Self::prepare(Connection::open_in_memory().map_err(failed)?, None)?;
        thumbnails::attach(&new.db, None)?;
        Ok(new)
    }

    fn prepare(mut db: Connection, folder: Option<&Path>) -> Result<Self> {
        set_up(&db)?;
        add_functions(&db).map_err(failed)?;
        let version = version_of(&db, MIGRATIONS.len())?;
        if let Some(folder) = folder
            && (1..MIGRATIONS.len()).contains(&version)
        {
            recovery::save(&db, folder)?;
        }
        bring_up_to_date(&mut db, MIGRATIONS, version)?;
        orders::pause_restored(&db)?;
        Ok(Self {
            db,
            verified: None,
            join_exact_pairs: true,
            thumbnail_changes: 0,
            held_changes: 0,
            previews: previews::Progress::default(),
            tagging: tagging::State::default(),
            people: RefCell::default(),
            renditions: renditions::Store::beside(None),
            damaged: RefCell::default(),
        })
    }

    /// What names this catalog wherever it is, also after it was moved or restored.
    pub fn identity(&self) -> Result<String> {
        self.db.query_row("SELECT id FROM catalog_identity", [], |r| r.get(0)).map_err(failed)
    }

    /// Changes whenever anything in this catalog does, except thumbnails. For
    /// noticing, and only within one session.
    pub fn revision(&self) -> u64 {
        self.db.total_changes()
            - self.thumbnail_changes
            - self.held_changes
            - self.people.borrow().own_changes
    }

    /// Does something that `revision` leaves out until `release` is called.
    pub fn hold<T>(&mut self, work: impl FnOnce(&mut Self) -> T) -> T {
        let before = self.db.total_changes();
        let done = work(self);
        self.held_changes += self.db.total_changes() - before;
        done
    }

    /// Lets `revision` tell of everything that was held.
    pub fn release(&mut self) {
        self.held_changes = 0;
    }

    /// Records copies that are already verified on a volume.
    pub fn record_verified(&mut self, volume: &VolumeId, copies: &[KnownCopy]) -> Result<()> {
        self.previews.start_again();
        let tx = self.db.transaction().map_err(failed)?;
        for copy in copies {
            let asset = upsert_asset(&tx, copy.digest, copy.size, copy.path.as_str(), None)?;
            tx.execute(
                "INSERT INTO archive_copies (volume, path, asset_id, state, created, verified_at)
                 SELECT ?1, ?2, ?3, CASE WHEN folium_aside(?2) THEN 'aside' ELSE 'verified' END,
                     1, unixepoch()
                 WHERE NOT EXISTS (SELECT 1 FROM archive_copies
                     WHERE volume = ?1 AND path = ?2 AND asset_id = ?3
                     AND state IN ('verified', 'aside'))",
                params![volume.as_str(), copy.path.as_str(), asset],
            )
            .map_err(failed)?;
        }
        tx.commit().map_err(failed)
    }

    /// Calls `notify` each time a new copy is recorded as verified, after the
    /// record is durable.
    pub fn on_verified(&mut self, notify: impl FnMut(&ItemId) + Send + 'static) {
        self.verified = Some(Box::new(notify));
    }

    fn run(&self, sql: &str, params: impl Params) -> Result<usize> {
        self.db.prepare_cached(sql).and_then(|mut s| s.execute(params)).map_err(failed)
    }

    fn all<T>(
        &self,
        sql: &str,
        params: impl Params,
        read: impl Fn(&Row<'_>) -> rusqlite::Result<T>,
    ) -> Result<Vec<T>> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_map(params, |row| read(row))?.collect())
            .map_err(failed)
    }

    /// The most recent batch of a card that meets a condition.
    fn batch_of(&self, card: &CardId, condition: &str) -> Result<Option<Batch>> {
        self.db
            .prepare_cached(&format!(
                "SELECT b.id, b.scope FROM batches b
                 JOIN sources s ON s.id = b.source_id
                 WHERE s.identity = ?1 AND {condition} ORDER BY b.id DESC LIMIT 1"
            ))
            .and_then(|mut s| {
                s.query_row([card.as_str()], |r| {
                    let everything = r.get::<_, String>(1)? == "everything";
                    Ok(Batch {
                        id: r.get(0)?,
                        scope: if everything {
                            BatchScope::Everything
                        } else {
                            BatchScope::Selection
                        },
                    })
                })
                .optional()
            })
            .map_err(failed)
    }

    fn exists(&self, sql: &str, params: impl Params) -> Result<bool> {
        self.db.prepare_cached(sql).and_then(|mut s| s.exists(params)).map_err(failed)
    }
}

/// Finds or adds the asset with this content. A new asset gets a capture of its
/// own, named after where it was first seen.
fn upsert_asset(
    db: &Connection,
    digest: ContentDigest,
    size: u64,
    name: &str,
    captured: Option<&str>,
) -> Result<i64> {
    let known = db
        .prepare_cached("SELECT id FROM assets WHERE sha256 = ?1 AND size = ?2")
        .and_then(|mut s| s.query_row(params![digest.to_string(), size], |r| r.get(0)).optional())
        .map_err(failed)?;
    if let Some(id) = known {
        become_a_photo(db, id, name)?;
        // A date may arrive with a later copy. A date already known stays.
        if let Some(captured) = captured {
            db.prepare_cached(
                "UPDATE captures SET captured = ?2 WHERE captured = ''
                 AND id = (SELECT capture_id FROM assets WHERE id = ?1)",
            )
            .and_then(|mut s| s.execute(params![id, captured]))
            .map_err(failed)?;
        }
        return Ok(id);
    }
    let kind = browse::kind_bit(MediaKind::of(name));
    let add = || -> rusqlite::Result<i64> {
        db.prepare_cached("INSERT INTO captures (captured, kinds) VALUES (?1, ?2)")?
            .execute(params![captured.unwrap_or(""), kind])?;
        let capture = db.last_insert_rowid();
        db.prepare_cached(
            "INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES (?1, ?2, ?3, ?4, ?5)",
        )?
        .execute(params![digest.to_string(), size, capture, name, kind])?;
        let asset = db.last_insert_rowid();
        db.prepare_cached("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)")?
            .execute(params![asset, name])?;
        Ok(asset)
    };
    add().map_err(failed)
}

/// A file that was first seen as a companion, or as an unknown type, and now under the name of a
/// photo or video is one: `GOPR1.LRV` as `holiday.mp4`. Otherwise the grid would not show it.
fn become_a_photo(db: &Connection, asset: i64, name: &str) -> Result<()> {
    let kind = browse::kind_bit(MediaKind::of(name));
    if kind >= 8 {
        return Ok(());
    }
    let change = || -> rusqlite::Result<()> {
        let before: Option<String> = db
            .prepare_cached("SELECT name FROM assets WHERE id = ?1 AND kind >= 8")?
            .query_row([asset], |r| r.get(0))
            .optional()?;
        let Some(before) = before else { return Ok(()) };
        db.prepare_cached(
            "UPDATE assets SET name = ?2, kind = ?3, thumbnail = NULL WHERE id = ?1",
        )?
        .execute(params![asset, name, kind])?;
        db.prepare_cached(
            "UPDATE captures SET kinds = (kinds & 7) | ?2
             WHERE id = (SELECT capture_id FROM assets WHERE id = ?1)",
        )?
        .execute(params![asset, kind])?;
        db.prepare_cached(
            "INSERT INTO asset_names (asset_names, rowid, name) VALUES ('delete', ?1, ?2)",
        )?
        .execute(params![asset, before])?;
        db.prepare_cached("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)")?
            .execute(params![asset, name])?;
        Ok(())
    };
    change().map_err(failed)
}

/// Adds what a file says about itself. A fact already known stays.
fn describe(db: &Connection, asset: i64, facts: &MediaFacts) -> Result<()> {
    let ratio = |r: Option<Ratio>| r.map(|(a, b)| f64::from(a) / f64::from(b));
    let embedded = facts.embedded_image.as_ref();
    db.prepare_cached(
        "UPDATE assets SET camera = coalesce(camera, ?2), lens = coalesce(lens, ?3),
             width = coalesce(width, ?4), height = coalesce(height, ?5),
             exposure = coalesce(exposure, ?6), aperture = coalesce(aperture, ?7),
             iso = coalesce(iso, ?8), focal_length = coalesce(focal_length, ?9),
             embedded_at = coalesce(embedded_at, ?10), embedded_size = coalesce(embedded_size, ?11),
             live_photo = coalesce(live_photo, ?12), duration = coalesce(duration, ?13)
         WHERE id = ?1",
    )
    .and_then(|mut s| {
        s.execute(params![
            asset,
            facts.camera,
            facts.lens,
            facts.dimensions.map(|d| d.0),
            facts.dimensions.map(|d| d.1),
            ratio(facts.exposure),
            ratio(facts.aperture),
            facts.iso,
            ratio(facts.focal_length),
            embedded.map(|r| r.start),
            embedded.map(|r| r.end - r.start),
            facts.live_photo,
            ratio(facts.duration),
        ])
    })
    .map_err(failed)?;
    located::record(db, asset, facts.located)?;
    pairing::join_live_photo(db, asset)
}

/// Reads a value whose text form is defined by Folium itself.
fn parsed<T: std::str::FromStr>(row: &Row<'_>, column: usize) -> rusqlite::Result<T>
where
    T::Err: std::error::Error + Send + Sync + 'static,
{
    row.get::<_, String>(column)?.parse().map_err(|e| {
        rusqlite::Error::FromSqlConversionFailure(column, rusqlite::types::Type::Text, Box::new(e))
    })
}

fn archive_path(row: &Row<'_>, column: usize) -> rusqlite::Result<ArchivePath> {
    ArchivePath::new(row.get::<_, String>(column)?).map_err(|e| {
        let kind = rusqlite::types::Type::Text;
        rusqlite::Error::FromSqlConversionFailure(column, kind, Box::new(e))
    })
}

/// What is pending, photos first and then their companions. Each has an index of its own, and
/// has to use it: with any other, every file would be looked at for each one that is copied.
const PENDING: [&str; 2] = [
    "batch_items i INDEXED BY batch_items_photos WHERE i.state = 'pending' AND i.kind <> 'sidecar'",
    "batch_items i INDEXED BY batch_items_companions
     WHERE i.state = 'pending' AND i.kind = 'sidecar'",
];

const ITEM: &str = "i.id, i.path, i.size, i.modified, i.captured, i.state,
     (SELECT sha256 FROM assets WHERE id = i.asset_id),
     (SELECT sha256 FROM assets WHERE id = coalesce(i.asset_id, i.known_id))";

fn item(row: &Row<'_>) -> rusqlite::Result<BatchItem> {
    let revision = match (row.get(2)?, row.get(3)?) {
        (Some(size), Some(modified)) => Some(Revision { size, modified }),
        _ => None,
    };
    let digest = |column| {
        let text: Option<String> = row.get(column)?;
        Ok::<_, rusqlite::Error>(text.and_then(|digest| digest.parse().ok()))
    };
    Ok(BatchItem {
        id: row.get(0)?,
        item: ItemId::new(row.get::<_, String>(1)?),
        revision,
        captured: row.get::<_, Option<String>>(4)?.and_then(|t| t.parse().ok()),
        state: parse_item_state(&row.get::<_, String>(5)?),
        seen: digest(6)?,
        known: digest(7)?,
    })
}

impl SqliteCatalog {
    /// What a folder of a drive holds under names that begin like this one: the path, the kind
    /// and the photo it belongs to. A file that was listed and not read yet has no photo.
    /// Capitals do not count.
    fn names_like(
        &self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<Vec<(String, i64, Option<i64>)>> {
        let path = path.as_str();
        let folder = path.rfind('/').map_or(0, |at| at + 1);
        let root = path[folder..].find('.').map_or(path, |at| &path[..folder + at]);
        self.all(
            "SELECT k.path, a.kind, a.photo_id
             FROM archive_copies k JOIN assets a ON a.id = k.asset_id
             WHERE k.volume = ?1 AND lower(k.path) >= lower(?2) AND lower(k.path) < lower(?2) || '~'
                 AND k.state IN ('verified', 'found-identical')
             UNION ALL SELECT f.path, folium_kind(f.path), NULL FROM drive_files f
             WHERE f.volume = ?1 AND lower(f.path) >= lower(?2) AND lower(f.path) < lower(?2) || '~'
                 AND f.asset_id IS NULL AND NOT f.incomplete AND folium_kind(f.path) < 16
                 AND f.look >= (SELECT max(id) FROM scans WHERE volume = ?1 AND ended IS NOT NULL)",
            params![volume.as_str(), root],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
    }
}

impl Catalog for SqliteCatalog {
    fn create_batch(&mut self, card: &CardId, label: &str, scope: BatchScope) -> Result<i64> {
        let tx = self.db.transaction().map_err(failed)?;
        feeds::refuse_as_card(&tx, card.as_str())?;
        let source: i64 = tx
            .query_row(
                "INSERT INTO sources (identity, label) VALUES (?1, ?2)
                 ON CONFLICT DO UPDATE SET label = excluded.label RETURNING id",
                params![card.as_str(), label],
                |r| r.get(0),
            )
            .map_err(failed)?;
        let scope = match scope {
            BatchScope::Everything => "everything",
            BatchScope::Selection => "selection",
        };
        tx.execute(
            "INSERT INTO batches (source_id, scope) VALUES (?1, ?2)",
            params![source, scope],
        )
        .map_err(failed)?;
        let id = tx.last_insert_rowid();
        tx.commit().map_err(failed)?;
        Ok(id)
    }

    fn set_inventory(&mut self, batch: i64, items: &[NewItem]) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        {
            let mut insert = tx
                .prepare_cached(
                    "INSERT INTO batch_items (batch_id, path, size, modified, captured, kind, state)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                )
                .map_err(failed)?;
            for new in items {
                insert
                    .execute(params![
                        batch,
                        new.item.as_str(),
                        new.revision.map(|r| r.size),
                        new.revision.map(|r| r.modified),
                        new.captured.map(|t| t.to_string()),
                        new.kind.as_str(),
                        item_state(new.state),
                    ])
                    .map_err(failed)?;
            }
        }
        // A file of an unknown type that the photographer chose by name earlier, and that is
        // still waiting, stays chosen.
        tx.execute(
            "UPDATE batch_items SET state = 'pending' WHERE batch_id = ?1 AND state = 'unrecognised'
             AND path IN (SELECT i.path FROM batch_items i JOIN batches old ON old.id = i.batch_id
                 JOIN batches new ON new.source_id = old.source_id
                 WHERE new.id = ?1 AND old.id < ?1 AND i.state = 'pending')",
            [batch],
        )
        .map_err(failed)?;
        tx.execute(
            "UPDATE batch_items SET state = 'superseded' WHERE state = 'pending'
             AND batch_id IN (SELECT old.id FROM batches old JOIN batches new
                 ON new.source_id = old.source_id WHERE new.id = ?1 AND old.id < ?1)
             AND path IN (SELECT path FROM batch_items WHERE batch_id = ?1)",
            [batch],
        )
        .map_err(failed)?;
        unsaved::recognise(&tx, batch)?;
        unsaved::compare_card(&tx, batch)?;
        departed::after_card(&tx, batch)?;
        let fixed = tx
            .execute(
                "UPDATE batches SET inventoried = 1 WHERE id = ?1 AND inventoried = 0",
                [batch],
            )
            .map_err(failed)?;
        if fixed != 1 {
            return Err(CatalogError("a batch inventory can be set once".into()));
        }
        tx.commit().map_err(failed)
    }

    fn latest_batch(&self, card: &CardId) -> Result<Option<Batch>> {
        self.batch_of(card, "1")
    }

    fn unfinished_batch(&self, card: &CardId) -> Result<Option<Batch>> {
        self.batch_of(
            card,
            "EXISTS (SELECT 1 FROM batch_items i WHERE i.batch_id = b.id
                 AND i.state IN ('pending', 'copying', 'awaiting-verification'))",
        )
    }

    fn items(&self, batch: i64) -> Result<Vec<BatchItem>> {
        self.all(
            &format!("SELECT {ITEM} FROM batch_items i WHERE i.batch_id = ?1 ORDER BY i.id"),
            [batch],
            item,
        )
    }

    fn next_pending(&self, batch: i64) -> Result<Option<BatchItem>> {
        for pending in PENDING {
            let found = self.all(
                &format!("SELECT {ITEM} FROM {pending} AND i.batch_id = ?1 ORDER BY i.id LIMIT 1"),
                [batch],
                item,
            )?;
            if let Some(item) = found.into_iter().next() {
                return Ok(Some(item));
            }
        }
        Ok(None)
    }

    fn photo_of(&self, item: &BatchItem, volume: &VolumeId) -> Result<Option<Beside>> {
        let found = self.all(
            "WITH beside(path, captured, asset_id) AS (
                 SELECT p.path, p.captured, p.asset_id FROM batch_items i
                     JOIN batch_items p ON p.batch_id = i.batch_id
                         AND p.path >= ?2 AND p.path < ?2 || '~'
                     WHERE i.id = ?1
                 UNION ALL SELECT f.path, a.captured, f.asset_id FROM batch_items i
                     JOIN batches b ON b.id = i.batch_id
                     JOIN feed_files f ON f.source_id = b.source_id
                         AND f.path >= ?2 AND f.path < ?2 || '~' AND f.available
                     JOIN (SELECT s.id, c.captured FROM assets s
                         JOIN captures c ON c.id = s.capture_id) a ON a.id = f.asset_id
                     WHERE i.id = ?1 AND i.remote IS NOT NULL)
             SELECT path, nullif(captured, ''),
                 (SELECT k.path FROM archive_copies k WHERE k.asset_id = beside.asset_id
                      AND k.volume = ?3 AND k.created AND k.state = 'verified'
                      ORDER BY k.id DESC LIMIT 1) AS place, asset_id
             FROM beside
             WHERE (path = ?2 OR folium_stem(path) = ?2) AND folium_kind(path) IN (1, 2, 4)
             ORDER BY path <> ?2, place IS NULL, nullif(captured, '') IS NULL, folium_kind(path)
             LIMIT 1",
            params![item.id, folium_domain::stem(item.item.as_str()), volume.as_str()],
            |r| {
                let place: Option<String> = r.get(2)?;
                Ok(Beside {
                    asset: r.get(3)?,
                    name: r.get(0)?,
                    captured: r.get::<_, Option<String>>(1)?.and_then(|text| text.parse().ok()),
                    place: place.and_then(|path| ArchivePath::new(path).ok()),
                })
            },
        )?;
        Ok(found.into_iter().next())
    }

    fn is_beside_another(
        &self,
        volume: &VolumeId,
        path: &ArchivePath,
        photo: Option<i64>,
    ) -> Result<bool> {
        let photo: Option<i64> = photo
            .map(|photo| {
                self.all("SELECT photo_id FROM assets WHERE id = ?1", [photo], |r| r.get(0))
            })
            .transpose()?
            .and_then(|found| found.into_iter().next());
        let mut there = self.names_like(volume, path)?;
        there.retain(|(name, kind, _)| *kind != 8 && folium_domain::is_beside(path.as_str(), name));
        Ok(!there.is_empty() && !there.iter().any(|(.., own)| own.is_some() && *own == photo))
    }

    fn has_other_companions(&self, volume: &VolumeId, path: &ArchivePath) -> Result<bool> {
        let there = self.names_like(volume, path)?;
        let stem = folium_domain::stem(path.as_str());
        let companions = there
            .iter()
            .any(|(name, kind, _)| *kind == 8 && folium_domain::is_beside(name, path.as_str()));
        // With a photo of that name they are its own.
        Ok(companions
            && !there.iter().any(|(name, kind, _)| {
                *kind != 8 && folium_domain::stem(name).eq_ignore_ascii_case(stem)
            }))
    }

    fn next_unseen(&self, batch: i64) -> Result<Option<BatchItem>> {
        let found = self.all(
            &format!(
                "SELECT {ITEM} FROM batch_items i WHERE i.batch_id = ?1 AND i.state = 'pending'
                 AND i.asset_id IS NULL AND i.known_id IS NULL ORDER BY i.id LIMIT 1"
            ),
            [batch],
            item,
        )?;
        Ok(found.into_iter().next())
    }

    fn pin_revision(&mut self, item: i64, revision: Revision) -> Result<()> {
        self.run(
            // With another date only the content can tell, so what was known has to be it.
            "UPDATE batch_items SET size = ?2, modified = ?3,
                 asset_id = CASE WHEN size IS NULL THEN asset_id
                     ELSE coalesce(asset_id, known_id) END
             WHERE id = ?1
             AND (size IS NULL OR (size = ?2 AND coalesce(asset_id, known_id) IS NOT NULL))",
            params![item, revision.size, revision.modified],
        )
        .map(drop)
    }

    fn observe(
        &mut self,
        item: &BatchItem,
        digest: ContentDigest,
        facts: &MediaFacts,
    ) -> Result<Asset> {
        let Some(revision) = item.revision else {
            return Err(CatalogError("an unopened item has no content".into()));
        };
        let tx = self.db.transaction().map_err(failed)?;
        let captured = item.captured.map(|t| t.to_string());
        let name = item.item.as_str();
        let id = upsert_asset(&tx, digest, revision.size, name, captured.as_deref())?;
        describe(&tx, id, facts)?;
        tx.execute(
            "INSERT INTO source_copies (source_id, path, size, modified, captured, asset_id)
             SELECT b.source_id, i.path, ?2, ?3, ?4, ?5
             FROM batch_items i JOIN batches b ON b.id = i.batch_id WHERE i.id = ?1
             ON CONFLICT DO UPDATE SET last_seen = unixepoch(), available = 1",
            params![item.id, revision.size, revision.modified, captured, id],
        )
        .map_err(failed)?;
        tx.execute(
            "UPDATE batch_items SET asset_id = ?2, captured = coalesce(captured, ?3) WHERE id = ?1",
            params![item.id, id, captured],
        )
        .map_err(failed)?;
        unsaved::replaced(&tx, item.id, id)?;
        feeds::observed(&tx, item.id, id)?;
        // An older version that is gone by now is no other match for this file.
        departed::after_reading(&tx, item.id, id)?;
        pairing::relate_on_source(&tx, item.id, id, self.join_exact_pairs)?;
        tx.commit().map_err(failed)?;
        Ok(Asset { id, digest })
    }

    fn unread_copy(&self, volume: &VolumeId, asset: &Asset) -> Result<Option<(i64, ArchivePath)>> {
        let found = self.all(
            "SELECT id, path FROM archive_copies
             WHERE asset_id = ?1 AND volume = ?2 AND state = 'written' LIMIT 1",
            params![asset.id, volume.as_str()],
            |r| Ok((r.get(0)?, archive_path(r, 1)?)),
        )?;
        Ok(found.into_iter().next())
    }

    fn path_known(&self, volume: &VolumeId, path: &ArchivePath) -> Result<bool> {
        // Neither a file that never came to exist nor one that is gone occupies its name.
        self.exists(
            "SELECT 1 FROM archive_copies WHERE volume = ?1 AND path = ?2
             AND state NOT IN ('never-created', 'name-taken', 'missing', 'replaced', 'gone')
             UNION ALL SELECT 1 FROM drive_files WHERE volume = ?1 AND path = ?2
             AND look >= (SELECT max(id) FROM scans WHERE volume = ?1 AND ended IS NOT NULL)",
            params![volume.as_str(), path.as_str()],
        )
    }

    fn plan_copy(
        &mut self,
        item: &BatchItem,
        asset: &Asset,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<i64> {
        self.run(
            "INSERT INTO archive_copies (volume, path, asset_id, batch_item_id, state)
             VALUES (?1, ?2, ?3, ?4, 'planned')",
            params![volume.as_str(), path.as_str(), asset.id, item.id],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    fn written(&mut self, copy: i64, item: &BatchItem, revision: Revision) -> Result<()> {
        self.run(
            "UPDATE archive_copies SET modified = ?2 WHERE id = ?1",
            params![copy, revision.modified],
        )?;
        self.settle(copy, CopyState::Written, item, ItemState::AwaitingVerification)
    }

    fn settle(
        &mut self,
        copy: i64,
        state: CopyState,
        item: &BatchItem,
        next: ItemState,
    ) -> Result<()> {
        // Reaching any of these states means the file exists.
        let created = !matches!(
            state,
            CopyState::Planned
                | CopyState::NameTaken
                | CopyState::FoundIdentical
                | CopyState::NeverCreated
        );
        self.previews.start_again();
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute(
            "UPDATE archive_copies SET state = ?2, created = max(created, ?3),
             verified_at = CASE WHEN ?2 IN ('verified', 'found-identical')
                 THEN unixepoch() ELSE verified_at END
             WHERE id = ?1",
            params![copy, copy_state(state), created],
        )
        .map_err(failed)?;
        if matches!(state, CopyState::Verified | CopyState::FoundIdentical) {
            scans::proved(&tx, copy)?;
        }
        tx.execute(
            "UPDATE batch_items SET state = ?2 WHERE id = ?1",
            params![item.id, item_state(next)],
        )
        .map_err(failed)?;
        departed::after_copy(&tx, copy)?;
        tx.commit().map_err(failed)?;
        if state == CopyState::Verified
            && let Some(notify) = &mut self.verified
        {
            notify(&item.item);
        }
        Ok(())
    }

    fn set_item(&mut self, item: &BatchItem, state: ItemState) -> Result<()> {
        self.run(
            "UPDATE batch_items SET state = ?2 WHERE id = ?1",
            params![item.id, item_state(state)],
        )
        .map(drop)
    }

    fn open_copies(&self, volume: &VolumeId) -> Result<Vec<OpenCopy>> {
        self.all(
            &format!(
                "SELECT {ITEM}, c.id, c.path, a.sha256, c.state = 'written'
                 FROM archive_copies c
                 JOIN assets a ON a.id = c.asset_id
                 JOIN batch_items i ON i.id = c.batch_item_id
                 WHERE c.volume = ?1 AND c.state IN ('planned', 'copying', 'written')
                 AND (i.state NOT LIKE 'attention:%' OR i.state = 'attention:source-missing')
                 ORDER BY c.id"
            ),
            [volume.as_str()],
            |row| {
                Ok(OpenCopy {
                    item: item(row)?,
                    id: row.get(8)?,
                    path: archive_path(row, 9)?,
                    digest: parsed(row, 10)?,
                    written: row.get(11)?,
                })
            },
        )
    }

    fn files_created(&self, batch: i64) -> Result<u64> {
        self.db
            .prepare_cached(
                "SELECT count(*) FROM archive_copies c JOIN batch_items i ON i.id = c.batch_item_id
                 WHERE i.batch_id = ?1 AND c.created = 1",
            )
            .and_then(|mut s| s.query_row([batch], |r| r.get(0)))
            .map_err(failed)
    }
}

#[cfg(test)]
mod tests;
