//! Finished pictures of edits (ADR 023). They are files beside the catalog and no cache: an engine
//! of a later release may draw another picture, and the photo itself may be gone. None is ever
//! changed, replaced or removed.

use crate::{Edit, Result, SqliteCatalog, failed};
use folium_domain::ContentDigest;
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, OptionalExtension, params};
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};

/// The folder beside the catalog.
const FOLDER: &str = "Finished edits";
/// More files of one name than this mean that the disk cannot be trusted.
const NAMES: u32 = 9;

/// Where the pictures are.
pub(crate) enum Store {
    Folder(PathBuf),
    /// For a catalog that disappears with the process.
    Memory(HashMap<String, Vec<u8>>),
}

impl Store {
    pub(crate) fn beside(catalog: Option<&Path>) -> Self {
        catalog.and_then(Path::parent).map_or_else(
            || Self::Memory(HashMap::new()),
            |folder| Self::Folder(folder.join(FOLDER)),
        )
    }

    fn read(&self, name: &str) -> Option<Vec<u8>> {
        match self {
            Self::Folder(folder) => fs::read(folder.join(name)).ok(),
            Self::Memory(files) => files.get(name).cloned(),
        }
    }

    fn size(&self, name: &str) -> Option<u64> {
        match self {
            Self::Folder(folder) => fs::metadata(folder.join(name)).ok().map(|file| file.len()),
            Self::Memory(files) => files.get(name).map(|file| file.len() as u64),
        }
    }

    /// Writes a new file and returns its name. One that was left unfinished stays as it is, and
    /// the picture gets another name.
    fn keep(&mut self, digest: ContentDigest, picture: &[u8]) -> Result<String> {
        for attempt in 1..=NAMES {
            let name = if attempt == 1 {
                format!("{digest}.jpg")
            } else {
                format!("{digest}-{attempt}.jpg")
            };
            match self {
                Self::Memory(files) => drop(files.insert(name.clone(), picture.to_owned())),
                Self::Folder(folder) => {
                    match fs::create_dir(&*folder) {
                        Err(e) if e.kind() != ErrorKind::AlreadyExists => return Err(failed(e)),
                        _ => {}
                    }
                    match File::create_new(folder.join(&name)) {
                        Ok(mut file) => {
                            file.write_all(picture)
                                .and_then(|()| file.sync_all())
                                .map_err(failed)?;
                            // So that its name is there as well after a power cut.
                            File::open(&*folder).and_then(|f| f.sync_all()).map_err(failed)?;
                        }
                        Err(e) if e.kind() == ErrorKind::AlreadyExists => {}
                        Err(e) => return Err(failed(e)),
                    }
                }
            }
            if self.read(&name).is_some_and(|found| found == picture) {
                return Ok(name);
            }
        }
        Err(CatalogError("the finished picture could not be stored".into()))
    }
}

/// States that need a finished picture: those with a name, and those that the Catalog shows.
const NEEDED: &str = "SELECT v.edit_id AS id FROM versions v WHERE v.name IS NOT NULL
         AND v.id = (SELECT max(w.id) FROM versions w WHERE w.edit_id = v.edit_id)
     UNION SELECT p.edit_id FROM preferences p WHERE p.edit_id IS NOT NULL
         AND p.id = (SELECT max(q.id) FROM preferences q WHERE q.asset_id = p.asset_id)";

/// The pictures that a catalog needs and that are not in its folder, or not as they were.
pub(crate) fn missing(db: &Connection, store: &Store) -> Result<u64> {
    let mut missing = 0;
    let mut pictures = db
        .prepare(&format!(
            "SELECT edit_id, file, sha256 FROM renditions WHERE edit_id IN ({NEEDED})
             ORDER BY edit_id, id DESC"
        ))
        .map_err(failed)?;
    let mut rows = pictures.query([]).map_err(failed)?;
    let mut last = (0, true);
    while let Some(row) = rows.next().map_err(failed)? {
        let (edit, file, digest): (i64, String, String) =
            (row.get(0).map_err(failed)?, row.get(1).map_err(failed)?, row.get(2).map_err(failed)?);
        if last.0 != edit {
            missing += u64::from(!last.1);
            last = (edit, false);
        }
        last.1 |= store.read(&file).is_some_and(|p| ContentDigest::of(&p).to_string() == digest);
    }
    Ok(missing + u64::from(!last.1))
}

impl SqliteCatalog {
    /// Keeps the finished picture of a state for good. The file comes first and its row after it.
    pub fn keep_rendition(
        &mut self,
        edit: i64,
        release: &str,
        (width, height): (u32, u32),
        picture: &[u8],
    ) -> Result<()> {
        if self.edit(edit)?.is_none() {
            return Err(CatalogError("there is no such edit".into()));
        }
        let digest = ContentDigest::of(picture);
        let file = self.renditions.keep(digest, picture)?;
        self.run(
            "INSERT INTO renditions (edit_id, release, width, height, sha256, size, file)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![edit, release, width, height, digest.to_string(), picture.len(), file],
        )
        .map(drop)
    }

    /// The finished picture of a state, if there is one that is still what it was.
    pub fn rendition(&self, edit: i64) -> Result<Option<Vec<u8>>> {
        let kept: Vec<(String, String)> = self
            .db
            .prepare_cached(
                "SELECT file, sha256 FROM renditions WHERE edit_id = ?1 ORDER BY id DESC",
            )
            .and_then(|mut s| s.query_map([edit], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
            .map_err(failed)?;
        Ok(kept.into_iter().find_map(|(file, digest)| {
            self.renditions.read(&file).filter(|p| ContentDigest::of(p).to_string() == digest)
        }))
    }

    /// The states that need a finished picture and have none, or whose picture is gone from its
    /// folder. The latest first.
    pub fn unfinished(&self) -> Result<Vec<Edit>> {
        let pictures = self.all(
            &format!(
                "SELECT n.id, r.file, r.size FROM ({NEEDED}) n
                 LEFT JOIN renditions r ON r.edit_id = n.id ORDER BY n.id DESC"
            ),
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        let mut unfinished = vec![];
        for states in pictures.chunk_by(|a: &(i64, Option<String>, Option<u64>), b| a.0 == b.0) {
            let is_there = states.iter().any(|(_, file, size)| {
                file.as_deref().is_some_and(|file| self.renditions.size(file) == *size)
            });
            if !is_there {
                unfinished.extend(self.edit(states[0].0)?);
            }
        }
        Ok(unfinished)
    }

    /// Keeps the small picture of a finished one, for the grid, or that none can be made of it.
    /// It can be made again.
    pub fn store_edit_thumbnail(&mut self, edit: i64, jpeg: Option<&[u8]>) -> Result<()> {
        let before = self.db.total_changes();
        self.run(
            "INSERT INTO thumbnails.edits (edit_id, sha256, jpeg)
             SELECT edit_id, sha256, ?2 FROM renditions WHERE edit_id = ?1 ORDER BY id DESC LIMIT 1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, jpeg = excluded.jpeg",
            params![edit, jpeg],
        )?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The small picture of a state. The checksum keeps a restored catalog from showing the
    /// picture of another one.
    pub(crate) fn edit_thumbnail(&self, edit: i64) -> Result<Option<Vec<u8>>> {
        self.db
            .prepare_cached(
                "SELECT t.jpeg FROM thumbnails.edits t WHERE t.edit_id = ?1 AND t.jpeg IS NOT NULL
                 AND t.sha256 IN (SELECT sha256 FROM renditions WHERE edit_id = ?1)",
            )
            .and_then(|mut s| s.query_row([edit], |r| r.get(0)).optional())
            .map_err(failed)
    }

    /// A finished picture that has no small one, such as after the file of the small ones was lost.
    pub fn next_edit_thumbnail(&self) -> Result<Option<(i64, Vec<u8>)>> {
        let without: Vec<i64> = self
            .db
            .prepare_cached(&format!(
                "SELECT n.id FROM ({NEEDED}) n WHERE EXISTS (SELECT 1 FROM renditions r
                     WHERE r.edit_id = n.id) AND NOT EXISTS (SELECT 1 FROM thumbnails.edits t
                     JOIN renditions r ON r.edit_id = t.edit_id AND r.sha256 = t.sha256
                     WHERE t.edit_id = n.id) ORDER BY n.id DESC"
            ))
            .and_then(|mut s| s.query_map([], |r| r.get(0))?.collect())
            .map_err(failed)?;
        for edit in without {
            if let Some(picture) = self.rendition(edit)? {
                return Ok(Some((edit, picture)));
            }
        }
        Ok(None)
    }
}
