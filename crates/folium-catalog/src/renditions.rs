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
use std::sync::{Arc, Mutex, PoisonError};

/// The folder for them beside the catalog.
const FINISHED: &str = "Finished edits";

/// Where the pictures are. A copy of it can read and write them without the catalog, so that
/// nobody waits for the catalog while many megabytes are on their way.
#[derive(Clone)]
pub struct Store(Place);

#[derive(Clone)]
enum Place {
    Folder(PathBuf),
    /// For a catalog that disappears with the process.
    Memory(Arc<Mutex<HashMap<String, Vec<u8>>>>),
}

/// A picture that is in the folder, and not in the catalog yet.
pub struct Kept {
    pub(crate) file: String,
    pub(crate) digest: ContentDigest,
    pub(crate) size: usize,
}

/// Where the finished pictures of one state are, the latest first.
pub struct Finished {
    /// The state.
    pub edit: i64,
    files: Vec<(String, String)>,
    store: Store,
}

impl Finished {
    /// The latest one that is still what it was.
    #[must_use]
    pub fn read(&self) -> Option<Vec<u8>> {
        self.files.iter().find_map(|(file, digest)| {
            self.store.read(file).filter(|p| ContentDigest::of(p).to_string() == *digest)
        })
    }

    /// The checksum of the latest one.
    #[must_use]
    pub fn digest(&self) -> Option<ContentDigest> {
        self.files.first().and_then(|(_, digest)| digest.parse().ok())
    }
}

impl Store {
    pub(crate) fn beside(catalog: Option<&Path>) -> Self {
        Self::called(FINISHED, catalog)
    }

    /// The folder of this name beside a file.
    pub(crate) fn called(name: &str, file: Option<&Path>) -> Self {
        Self(file.and_then(Path::parent).map_or_else(
            || Place::Memory(Arc::default()),
            |folder| Place::Folder(folder.join(name)),
        ))
    }

    pub(crate) fn read(&self, name: &str) -> Option<Vec<u8>> {
        match &self.0 {
            Place::Folder(folder) => fs::read(folder.join(name)).ok(),
            Place::Memory(files) => {
                files.lock().unwrap_or_else(PoisonError::into_inner).get(name).cloned()
            }
        }
    }

    pub(crate) fn size(&self, name: &str) -> Option<u64> {
        match &self.0 {
            Place::Folder(folder) => fs::metadata(folder.join(name)).ok().map(|file| file.len()),
            Place::Memory(_) => self.read(name).map(|file| file.len() as u64),
        }
    }

    /// Writes a new file and reads it back. One that was left unfinished stays as it is, and the
    /// picture gets another name.
    pub fn keep(&self, picture: &[u8]) -> Result<Kept> {
        let digest = ContentDigest::of(picture);
        let kept = |file| Kept { file, digest, size: picture.len() };
        for attempt in 1.. {
            let name = if attempt == 1 {
                format!("{digest}.jpg")
            } else {
                format!("{digest}-{attempt}.jpg")
            };
            let is_there = || self.read(&name).is_some_and(|found| found == picture);
            if is_there() {
                return Ok(kept(name));
            }
            match &self.0 {
                Place::Memory(files) => {
                    let mut files = files.lock().unwrap_or_else(PoisonError::into_inner);
                    drop(files.insert(name.clone(), picture.to_owned()));
                }
                Place::Folder(folder) => {
                    match fs::create_dir(folder) {
                        Err(e) if e.kind() != ErrorKind::AlreadyExists => return Err(failed(e)),
                        _ => {}
                    }
                    let mut file = match File::create_new(folder.join(&name)) {
                        Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
                        file => file.map_err(failed)?,
                    };
                    file.write_all(picture).and_then(|()| file.sync_all()).map_err(failed)?;
                    // So that its name is there as well after a power cut.
                    File::open(folder).and_then(|f| f.sync_all()).map_err(failed)?;
                }
            }
            if is_there() {
                return Ok(kept(name));
            }
            break;
        }
        Err(CatalogError("the picture could not be stored".into()))
    }
}

/// States that need a finished picture: those with a name, and those that the Catalog shows.
const NEEDED: &str = "SELECT v.edit_id AS id FROM versions v WHERE v.name IS NOT NULL
         AND v.id = (SELECT max(w.id) FROM versions w WHERE w.edit_id = v.edit_id)
     UNION SELECT p.edit_id FROM preferences p WHERE p.edit_id IS NOT NULL
         AND p.id = (SELECT max(q.id) FROM preferences q WHERE q.asset_id = p.asset_id)";

/// The states that need a finished picture and have none in the folder. No picture is read for it,
/// because all of them together can be many gigabytes. The latest first.
pub(crate) fn unfinished(db: &Connection, store: &Store) -> Result<Vec<i64>> {
    let pictures: Vec<(i64, Option<String>, Option<u64>)> = db
        .prepare_cached(&format!(
            "SELECT n.id, r.file, r.size FROM ({NEEDED}) n
             LEFT JOIN renditions r ON r.edit_id = n.id ORDER BY n.id DESC"
        ))
        .and_then(|mut s| s.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect())
        .map_err(failed)?;
    let is_there = |(_, file, size): &(i64, Option<String>, Option<u64>)| {
        file.as_deref().is_some_and(|file| store.size(file) == *size)
    };
    Ok(pictures
        .chunk_by(|a, b| a.0 == b.0)
        .filter(|of_one| !of_one.iter().any(is_there))
        .map(|of_one| of_one[0].0)
        .collect())
}

impl SqliteCatalog {
    /// Where finished pictures are kept.
    pub fn finished_pictures(&self) -> Store {
        self.renditions.clone()
    }

    /// Keeps the finished picture of a state for good.
    pub fn keep_rendition(
        &mut self,
        edit: i64,
        release: &str,
        size: (u32, u32),
        picture: &[u8],
    ) -> Result<()> {
        let kept = self.renditions.keep(picture)?;
        self.record_rendition(edit, release, size, &kept)
    }

    /// Writes down whose finished picture a file is. The file comes first and its row after it.
    pub fn record_rendition(
        &mut self,
        edit: i64,
        release: &str,
        (width, height): (u32, u32),
        Kept { file, digest, size }: &Kept,
    ) -> Result<()> {
        let Some(edit) = self.edit(edit)?.map(|edit| edit.version) else {
            return Err(CatalogError("there is no such edit".into()));
        };
        self.run(
            "INSERT INTO renditions (edit_id, release, width, height, sha256, size, file)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![edit, release, width, height, digest.to_string(), size, file],
        )
        .map(drop)?;
        self.damaged.borrow_mut().retain(|damaged| *damaged != edit);
        Ok(())
    }

    /// Whether the folder has the finished picture of a state. The picture itself is not read. One that
    /// was found to be damaged does not count.
    pub fn is_finished(&self, edit: i64) -> Result<bool> {
        if self.damaged.borrow().contains(&self.owner(edit)?) {
            return Ok(false);
        }
        let kept: Vec<(String, u64)> = self
            .db
            .prepare_cached(
                "SELECT file, size FROM renditions
                 WHERE edit_id = coalesce((SELECT same_as FROM edits WHERE id = ?1), ?1)",
            )
            .and_then(|mut s| s.query_map([edit], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
            .map_err(failed)?;
        Ok(kept.iter().any(|(file, size)| self.renditions.size(file) == Some(*size)))
    }

    /// The finished picture of a state, if there is one that is still what it was.
    pub fn rendition(&self, edit: i64) -> Result<Option<Vec<u8>>> {
        let finished = self.finished(edit)?;
        let picture = finished.read();
        if picture.is_none() {
            self.note_damaged(&finished);
        }
        Ok(picture)
    }

    /// Where the finished pictures of a state are. They can be read without the catalog.
    pub fn finished(&self, edit: i64) -> Result<Finished> {
        let files = self
            .db
            .prepare_cached(
                "SELECT file, sha256 FROM renditions
                 WHERE edit_id = coalesce((SELECT same_as FROM edits WHERE id = ?1), ?1)
                 ORDER BY id DESC",
            )
            .and_then(|mut s| s.query_map([edit], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
            .map_err(failed)?;
        Ok(Finished { edit: self.owner(edit)?, files, store: self.renditions.clone() })
    }

    /// The state that a finished picture belongs to: a version may be the same as an earlier state.
    fn owner(&self, edit: i64) -> Result<i64> {
        self.db
            .prepare_cached("SELECT coalesce((SELECT same_as FROM edits WHERE id = ?1), ?1)")
            .and_then(|mut s| s.query_row([edit], |r| r.get(0)))
            .map_err(failed)
    }

    /// None of these pictures could be read, so the state needs a new one.
    pub fn note_damaged(&self, finished: &Finished) {
        if !finished.files.is_empty() {
            self.damaged.borrow_mut().insert(finished.edit);
        }
    }

    /// The states that need a finished picture and have none, or whose picture is gone from its
    /// folder or turned out to be damaged. The latest first.
    pub fn unfinished(&self) -> Result<Vec<Edit>> {
        let mut found = unfinished(&self.db, &self.renditions)?;
        found.retain(|edit| !self.damaged.borrow().contains(edit));
        found.extend(self.damaged.borrow().iter());
        found.sort_by(|a, b| b.cmp(a));
        found.into_iter().filter_map(|edit| self.edit(edit).transpose()).collect()
    }

    /// Keeps two copies of a finished picture that can be made again: a small one for the grid
    /// and one for a whole screen. Or that none can be made of it.
    pub fn store_edit_copies(
        &mut self,
        edit: i64,
        small: Option<&[u8]>,
        large: Option<&[u8]>,
    ) -> Result<()> {
        let before = self.db.total_changes();
        self.run(
            "INSERT INTO thumbnails.edits (edit_id, sha256, jpeg, large)
             SELECT edit_id, sha256, ?2, ?3 FROM renditions WHERE edit_id = ?1
             ORDER BY id DESC LIMIT 1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, jpeg = excluded.jpeg,
                 large = excluded.large",
            params![edit, small, large],
        )?;
        self.thumbnail_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// The small picture of a state. The checksum keeps a restored catalog from showing the
    /// picture of another one.
    pub(crate) fn edit_thumbnail(&self, edit: i64) -> Result<Option<Vec<u8>>> {
        self.edit_copy(edit, "jpeg")
    }

    /// The copy of a finished picture that fits a screen.
    pub(crate) fn edit_preview(&self, edit: i64) -> Result<Option<Vec<u8>>> {
        self.edit_copy(edit, "large")
    }

    fn edit_copy(&self, edit: i64, column: &str) -> Result<Option<Vec<u8>>> {
        self.db
            .prepare_cached(&format!(
                "SELECT t.{column} FROM thumbnails.edits t WHERE t.edit_id = ?1
                 AND t.{column} IS NOT NULL
                 AND t.sha256 = (SELECT sha256 FROM renditions WHERE edit_id = ?1
                                 ORDER BY id DESC LIMIT 1)"
            ))
            .and_then(|mut s| s.query_row([edit], |r| r.get(0)).optional())
            .map_err(failed)
    }

    /// A state whose finished picture has no small one, such as after the file of the small ones
    /// was lost.
    pub fn next_without_copies(&self) -> Result<Option<Finished>> {
        let without: Vec<i64> = self
            .db
            .prepare_cached(&format!(
                "SELECT n.id FROM ({NEEDED}) n WHERE EXISTS (SELECT 1 FROM renditions r
                     WHERE r.edit_id = n.id) AND NOT EXISTS (SELECT 1 FROM thumbnails.edits t
                     WHERE t.edit_id = n.id AND t.sha256 = (SELECT sha256 FROM renditions
                         WHERE edit_id = n.id ORDER BY id DESC LIMIT 1)) ORDER BY n.id DESC"
            ))
            .and_then(|mut s| s.query_map([], |r| r.get(0))?.collect())
            .map_err(failed)?;
        let next = without.into_iter().find(|edit| !self.damaged.borrow().contains(edit));
        next.map(|edit| self.finished(edit)).transpose()
    }
}
