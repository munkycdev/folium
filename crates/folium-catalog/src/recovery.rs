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
use std::path::{Path, PathBuf};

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

impl SqliteCatalog {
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
        if to.try_exists().map_err(failed)? {
            return Err(CatalogError("a file with that name already exists".into()));
        }
        let saved = open_read_only(point)?;
        check(&saved, point)?;
        copy(&saved, to)?;
        // The copy carries the seal, so it can be held to the same contents.
        check(&open_read_only(to)?, to)?;
        // The recovery point already holds what a schema change would start from.
        let mut new = Self::prepare(Connection::open(to).map_err(failed)?, None)?;
        new.renditions = Store::beside(Some(to));
        crate::thumbnails::attach(&new.db, Some(to))?;
        Ok(new)
    }
}

pub(crate) fn save(db: &Connection, folder: &Path) -> Result<RecoveryPoint> {
    let name: String = db
        .query_row("SELECT strftime('Folium catalog %Y-%m-%d %H%M%S', 'now')", [], |r| r.get(0))
        .map_err(failed)?;
    let mut path = folder.join(format!("{name}.foliumcatalog"));
    let mut attempt = 1;
    while path.try_exists().map_err(failed)? {
        attempt += 1;
        path = folder.join(format!("{name} {attempt}.foliumcatalog"));
    }
    copy(db, &path)?;
    seal(&path, fingerprint(db)?)?;
    check(&open_read_only(&path)?, &path)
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

fn open_read_only(path: &Path) -> Result<Connection> {
    let db = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(failed)?;
    db.execute_batch("PRAGMA trusted_schema = OFF; PRAGMA cell_size_check = ON;")
        .map_err(failed)?;
    Ok(db)
}

fn check(db: &Connection, path: &Path) -> Result<RecoveryPoint> {
    let (taken, contents): (i64, String) = db
        .query_row("SELECT taken, contents FROM recovery_seal ORDER BY id DESC LIMIT 1", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .map_err(|e| CatalogError(format!("not a finished recovery point: {e}")))?;
    let schema: usize = db.query_row("PRAGMA user_version", [], |r| r.get(0)).map_err(failed)?;
    if schema > MIGRATIONS.len() {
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
