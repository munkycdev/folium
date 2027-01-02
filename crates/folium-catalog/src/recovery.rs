//! Recovery points: whole, checked copies of the catalog (ADR 009).
//!
//! They are not encrypted, so for now they stay on this Mac beside the catalog.
//! Nothing here replaces or removes a file. A copy that was interrupted has no
//! seal, stays where it is, and is refused by `check`.

use crate::renditions::{self, Store};
use crate::{MIGRATIONS, Result, SqliteCatalog, failed};
use folium_domain::{ContentDigest, ContentHasher};
use folium_engine::ports::CatalogError;
use rusqlite::types::ValueRef;
use rusqlite::{Connection, OpenFlags, params};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

/// What a recovery point is one of.
pub(crate) struct Kind {
    pub(crate) name: &'static str,
    pub(crate) ending: &'static str,
    /// The newest schema that this Folium knows.
    pub(crate) schema: usize,
}

const CATALOG: Kind =
    Kind { name: "Folium catalog", ending: "foliumcatalog", schema: MIGRATIONS.len() };

/// A recovery point whose contents were read back and matched its seal.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RecoveryPoint {
    /// The file.
    pub path: PathBuf,
    /// Which catalog it came from. Empty before the second schema.
    pub catalog: String,
    /// When it was taken, in seconds since 1970.
    pub taken: i64,
    /// Schema version of the contents.
    pub schema: usize,
    /// Files it knows about.
    pub files: u64,
    /// Finished pictures of edits that it needs and that are not in the folder beside it, or not in
    /// their full size. Their content is not read. The recovery point does not contain them, because every recovery point would be gigabytes large.
    pub pictures_missing: u64,
}

/// A file that says that it is a recovery point. Nobody has read it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PossiblePoint {
    /// The file.
    pub path: PathBuf,
    /// When it was written.
    pub written: SystemTime,
    /// Its length in bytes.
    pub size: u64,
}

const DAY: Duration = Duration::from_secs(24 * 60 * 60);
/// Nothing here is ever removed. One of a large library each day would fill the disk in a year.
const LARGE: u64 = 20 << 20;

impl SqliteCatalog {
    /// The recovery points in a folder, the newest first.
    pub fn recovery_points(folder: &Path) -> Result<Vec<PossiblePoint>> {
        points(folder, &CATALOG)
    }

    /// Saves one if the last whole one is a day old, or a week if it is large. `free` is the space
    /// on the disk, if that is known.
    pub fn save_recovery_point_if_due(
        &self,
        folder: &Path,
        free: Option<u64>,
    ) -> Result<Option<RecoveryPoint>> {
        let saved = save_if_due(&self.db, folder, free, &CATALOG)?;
        saved.map(|path| Self::check_recovery_point(&path)).transpose()
    }

    /// Saves a new recovery point in `folder` and reads it back.
    pub fn save_recovery_point(&self, folder: &Path) -> Result<RecoveryPoint> {
        save(&self.db, folder)
    }

    /// Reads a recovery point in full without changing it.
    pub fn check_recovery_point(point: &Path) -> Result<RecoveryPoint> {
        check(&open_read_only(point)?, point)
    }

    /// Restores into a new file, brings its schema up to date and opens it. The
    /// recovery point and any catalog in use stay as they are. Every photo's
    /// availability still has to be checked again, and a card asked for again.
    pub fn restore(point: &Path, to: &Path) -> Result<Self> {
        restore_file(point, to, &CATALOG)?;
        // The recovery point already holds what a schema change would start from.
        let mut new = Self::prepare(Connection::open(to).map_err(failed)?, None)?;
        // `VACUUM INTO` leaves it to the system when the copy reaches the disk. Moving a change into
        // the file waits for all of it.
        new.db
            .execute_batch(&format!(
                "PRAGMA user_version = {}; PRAGMA wal_checkpoint(FULL);",
                MIGRATIONS.len()
            ))
            .map_err(failed)?;
        new.renditions = Store::beside(Some(to));
        crate::orders::pause_all(&new.db)?;
        crate::thumbnails::attach(&new.db, Some(to))?;
        Ok(new)
    }
}

/// What is in a file that should be a catalog.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Condition {
    /// A catalog, or something that only opening it can tell.
    Usable,
    /// Nothing yet. Whoever began it did not get far.
    Blank,
    /// No catalog can be read from it.
    Damaged,
}

impl SqliteCatalog {
    /// The catalog in use in a folder that holds nothing else of its kind, and the name for a new
    /// one. Nothing here is replaced or removed, so one that is restored or begun anew takes the
    /// next number, as in `catalog-2.sqlite`. The highest is in use.
    pub fn catalog_in(folder: &Path) -> (Option<PathBuf>, PathBuf) {
        latest_of(folder, "catalog", |_| true)
    }

    /// Looks into a file without changing it and without reading all of it.
    pub fn condition(path: &Path) -> Condition {
        let read = || -> Result<i64> {
            let db = open_read_only(path)?;
            db.query_row("SELECT count(*) FROM sqlite_schema", [], |r| r.get::<_, i64>(0))
                .map_err(failed)?;
            db.query_row("PRAGMA user_version", [], |r| r.get(0)).map_err(failed)
        };
        match read() {
            Ok(0) => Condition::Blank,
            Err(error) if is_damage(&error) => Condition::Damaged,
            _ => Condition::Usable,
        }
    }
}

/// Whether SQLite says that the contents of a file are not what they were.
pub fn is_damage(error: &CatalogError) -> bool {
    error.0.contains("malformed") || error.0.contains("not a database")
}

fn is_sealed(point: &Path) -> bool {
    let read = |db: Connection| {
        db.query_row("SELECT EXISTS (SELECT 1 FROM recovery_seal)", [], |r| r.get(0))
            .map_err(failed)
    };
    open_read_only(point).and_then(read).unwrap_or(false)
}

/// The file with the highest number that counts, such as `catalog-2.sqlite`, and the name for the next one.
pub(crate) fn latest_of(
    folder: &Path,
    stem: &str,
    counts: impl Fn(&Path) -> bool,
) -> (Option<PathBuf>, PathBuf) {
    let named = |number: usize| match number {
        1 => folder.join(format!("{stem}.sqlite")),
        _ => folder.join(format!("{stem}-{number}.sqlite")),
    };
    let taken = fs::read_dir(folder).into_iter().flatten().flatten().filter_map(|entry| {
        let name = entry.file_name().into_string().ok()?;
        let number = name.strip_prefix(stem)?.strip_suffix(".sqlite")?;
        if number.is_empty() { Some(1) } else { number.strip_prefix('-')?.parse().ok() }
    });
    let mut taken: Vec<usize> = taken.filter(|number| *number > 0).collect();
    taken.sort_unstable();
    let next = named(taken.last().map_or(1, |last| last + 1));
    (taken.into_iter().rev().map(named).find(|file| counts(file)), next)
}

/// The recovery points of a kind in a folder, the newest first.
pub(crate) fn points(folder: &Path, kind: &Kind) -> Result<Vec<PossiblePoint>> {
    let mut found = Vec::new();
    for entry in fs::read_dir(folder).map_err(failed)? {
        let entry = entry.map_err(failed)?;
        let path = entry.path();
        if path.extension().is_some_and(|ending| ending == kind.ending) {
            let about = entry.metadata().map_err(failed)?;
            let written = about.modified().map_err(failed)?;
            found.push(PossiblePoint { path, written, size: about.len() });
        }
    }
    found.sort_by(|a, b| (b.written, &b.path).cmp(&(a.written, &a.path)));
    Ok(found)
}

/// Saves one if the last whole one is a day old, or a week if it is large.
pub(crate) fn save_if_due(
    db: &Connection,
    folder: &Path,
    free: Option<u64>,
    kind: &Kind,
) -> Result<Option<PathBuf>> {
    let size: u64 = db
        .query_row(
            "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size",
            [],
            |r| r.get(0),
        )
        .map_err(failed)?;
    // What is written until the disk is full would stay, and the stars need room, too.
    if free.is_some_and(|free| free < 2 * size + (500 << 20)) {
        return Ok(None);
    }
    // One that was cut off has no seal and is none.
    let last = points(folder, kind)?.into_iter().find(|point| is_sealed(&point.path));
    let is_due = last.is_none_or(|last| {
        // A clock that was set back makes none.
        let age = last.written.elapsed().unwrap_or_default();
        age >= if last.size > LARGE { 7 * DAY } else { DAY }
    });
    if is_due { save_as(db, folder, kind).map(Some) } else { Ok(None) }
}

/// Saves a new recovery point of a catalog and reads it back.
pub(crate) fn save(db: &Connection, folder: &Path) -> Result<RecoveryPoint> {
    SqliteCatalog::check_recovery_point(&save_as(db, folder, &CATALOG)?)
}

/// Saves a new recovery point. Whoever asked for it reads it back.
pub(crate) fn save_as(db: &Connection, folder: &Path, kind: &Kind) -> Result<PathBuf> {
    let time: String = db
        .query_row("SELECT strftime('%Y-%m-%d %H%M%S', 'now')", [], |r| r.get(0))
        .map_err(failed)?;
    let (name, ending) = (kind.name, kind.ending);
    let mut path = folder.join(format!("{name} {time}.{ending}"));
    let mut attempt = 1;
    while path.try_exists().map_err(failed)? {
        attempt += 1;
        path = folder.join(format!("{name} {time} {attempt}.{ending}"));
    }
    copy(db, &path)?;
    seal(&path, fingerprint(db)?)?;
    Ok(path)
}

/// Copies a recovery point into a new file. The seal goes with it, so the copy is held to the same contents.
pub(crate) fn restore_file(point: &Path, to: &Path, kind: &Kind) -> Result<()> {
    if to.try_exists().map_err(failed)? {
        return Err(CatalogError("a file with that name already exists".into()));
    }
    let saved = open_read_only(point)?;
    check_file(&saved, kind)?;
    copy(&saved, to)?;
    check_file(&open_read_only(to)?, kind).map(drop)
}

/// SQLite refuses to write into a file that already has contents.
fn copy(db: &Connection, to: &Path) -> Result<()> {
    let to = to.to_str().ok_or_else(|| CatalogError("the path is not readable text".into()))?;
    db.execute("VACUUM INTO ?1", [to]).map(drop).map_err(failed)
}

/// Adds the expected contents to a finished copy. This is also what forces the
/// copy to the disk, because `VACUUM INTO` alone does not.
fn seal(path: &Path, contents: ContentDigest) -> Result<()> {
    let db =
        Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_WRITE).map_err(failed)?;
    db.execute_batch(
        "PRAGMA synchronous = FULL;
         PRAGMA fullfsync = ON;
         BEGIN;
         CREATE TABLE IF NOT EXISTS recovery_seal (
             id       INTEGER PRIMARY KEY,
             taken    INTEGER NOT NULL DEFAULT (unixepoch()),
             contents TEXT NOT NULL
         ) STRICT;",
    )
    .map_err(failed)?;
    db.execute("INSERT INTO recovery_seal (contents) VALUES (?1)", params![contents.to_string()])
        .map_err(failed)?;
    db.execute_batch("COMMIT").map_err(failed)
}

pub(crate) fn open_read_only(path: &Path) -> Result<Connection> {
    let db = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(failed)?;
    db.execute_batch("PRAGMA trusted_schema = OFF; PRAGMA cell_size_check = ON;")
        .map_err(failed)?;
    Ok(db)
}

/// When it was taken and its schema, if it is still what was saved.
pub(crate) fn check_file(db: &Connection, kind: &Kind) -> Result<(i64, usize)> {
    let (taken, contents): (i64, String) = db
        .query_row("SELECT taken, contents FROM recovery_seal ORDER BY id DESC LIMIT 1", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .map_err(|e| CatalogError(format!("not a finished recovery point: {e}")))?;
    let schema: usize = db.query_row("PRAGMA user_version", [], |r| r.get(0)).map_err(failed)?;
    if schema > kind.schema {
        return Err(CatalogError(format!("made by a newer version of Folium (schema {schema})")));
    }
    let sound: String =
        db.query_row("PRAGMA integrity_check(1)", [], |r| r.get(0)).map_err(failed)?;
    if sound != "ok" {
        return Err(CatalogError(format!("the recovery point is damaged: {sound}")));
    }
    // The digest leaves the seal out. A letter that changed in its own definition would get
    // through here, and the restored copy would have no seal.
    let sealed: bool = db
        .query_row(
            "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table'
                 AND name = 'recovery_seal' AND tbl_name = 'recovery_seal'
                 AND sql GLOB 'CREATE TABLE recovery_seal (*')",
            [],
            |r| r.get(0),
        )
        .map_err(failed)?;
    if !sealed || fingerprint(db)?.to_string() != contents {
        return Err(CatalogError("the recovery point does not match what was saved".into()));
    }
    Ok((taken, schema))
}

fn check(db: &Connection, path: &Path) -> Result<RecoveryPoint> {
    let (taken, schema) = check_file(db, &CATALOG)?;
    let catalog = if schema < 2 {
        String::new()
    } else {
        db.query_row("SELECT id FROM catalog_identity", [], |r| r.get(0)).map_err(failed)?
    };
    let files = db.query_row("SELECT count(*) FROM assets", [], |r| r.get(0)).map_err(failed)?;
    let pictures_missing = if schema < 16 {
        0
    } else {
        renditions::unfinished(db, &Store::beside(Some(path)))?.len() as u64
    };
    Ok(RecoveryPoint { path: path.to_owned(), catalog, taken, schema, files, pictures_missing })
}

/// A digest of the schema and every row of every table, apart from the search index, which
/// SQLite checks itself.
fn fingerprint(db: &Connection) -> Result<ContentDigest> {
    let read = || -> rusqlite::Result<ContentDigest> {
        let mut hasher = ContentHasher::default();
        let mut add = |bytes: &[u8]| {
            hasher.update(&(bytes.len() as u64).to_le_bytes());
            hasher.update(bytes);
        };
        add(&db.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))?.to_le_bytes());
        let tables: Vec<String> = db
            .prepare(
                "SELECT name FROM sqlite_schema WHERE type = 'table' AND name <> 'recovery_seal' COLLATE NOCASE
                 AND name NOT GLOB 'sqlite_*' AND name NOT GLOB 'asset_names*' ORDER BY name",
            )?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        let schema = "SELECT type, name, tbl_name, coalesce(sql, '') FROM sqlite_schema
             WHERE name <> 'recovery_seal' COLLATE NOCASE ORDER BY type, name";
        let rows = tables.iter().map(|t| format!("SELECT * FROM \"{t}\" ORDER BY rowid"));
        for query in std::iter::once(schema.to_owned()).chain(rows) {
            // Part of every seal since the first one, so its words never change.
            add(query.replace(" COLLATE NOCASE", "").as_bytes());
            let mut rows = db.prepare(&query)?;
            let columns = rows.column_count();
            let mut rows = rows.query([])?;
            while let Some(row) = rows.next()? {
                for column in 0..columns {
                    match row.get_ref(column)? {
                        ValueRef::Null => add(b"n"),
                        ValueRef::Integer(i) => add(&i.to_le_bytes()),
                        ValueRef::Real(f) => add(&f.to_le_bytes()),
                        ValueRef::Text(t) => add(&[b"t", t].concat()),
                        ValueRef::Blob(b) => add(&[b"b", b].concat()),
                    }
                }
            }
        }
        Ok(hasher.finish())
    };
    read().map_err(failed)
}
