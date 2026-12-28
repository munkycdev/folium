//! Exports of finished edits (ADR 026). The app says which version and which folder, and this makes
//! the new file.

use crate::library::file_name;
use crate::{Folium, FoliumError, refused};
use folium_catalog::Exportable;
use folium_domain::{ExportName, describe};
use folium_engine::export::{ExportError, export};
use folium_export::{PickedFolder, Refusal};
use folium_testkit::export::{ExportFault, SyntheticFolder};
use std::path::Path;
use std::sync::PoisonError;

/// What an export would make.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ExportPlan {
    /// The state.
    pub edit: i64,
    /// What the version is called.
    pub version: String,
    /// The name of the new file, unless there is one of that name already.
    pub file_name: String,
    /// Whether its picture is finished. Without one there is nothing to export yet.
    pub is_finished: bool,
    /// Pixels across, or nothing before it is finished.
    pub width: u32,
    /// Pixels down.
    pub height: u32,
    /// Bytes.
    pub size: u64,
}

/// Why Folium does not write into a folder.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum RefusedFolder {
    /// There is no such folder.
    NotThere,
    /// It is not on this Mac's own disk.
    OtherDisk,
    /// It is in the Library folder, where OneDrive and iCloud Drive keep their files.
    Library,
    /// It is inside something that belongs to a program, such as a photo library.
    Package,
}

/// How an export ended.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ExportOutcome {
    /// The new file is there. It was read back and compared.
    Done { name: String, folder: String },
    /// Its picture is not finished, or was damaged and has to be finished again.
    NotFinished,
    /// Folium does not write there.
    Refused { folder: RefusedFolder },
    /// The disk has too little room.
    Full,
    /// The folder is not there any more.
    FolderGone,
    /// A file was begun and is not good. Folium leaves it where it is.
    Broken { name: String },
    /// Something else.
    Failed { why: String },
}

/// What goes wrong in a synthetic folder.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SimulatedFault {
    /// It is gone.
    Gone,
    /// The disk is full in the middle of a file.
    Full,
    /// What is read back is something else.
    Changed,
    /// It is on another disk, such as the archive drive.
    OtherDisk,
}

/// A file in a synthetic folder.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SimulatedExport {
    /// Its name.
    pub name: String,
    /// Its content.
    pub content: Vec<u8>,
}

impl Folium {
    fn exportable(&self, edit: i64) -> Result<Exportable, FoliumError> {
        let found = self.engine().catalog().exportable(edit).map_err(refused)?;
        let mut found = found.ok_or_else(|| refused("That version is no longer there."))?;
        found.photo = file_name(&found.photo);
        Ok(found)
    }

    /// The folder, and whether it is on another disk.
    fn synthetic_folder(&self, path: &str) -> Option<(SyntheticFolder, bool)> {
        self.folders.lock().unwrap_or_else(PoisonError::into_inner).get(path).cloned()
    }
}

#[uniffi::export]
impl Folium {
    /// What an export of a state would make.
    pub fn plan_export(&self, edit: i64) -> Result<ExportPlan, FoliumError> {
        let is_finished = self.engine().catalog().is_finished(edit).map_err(refused)?;
        let found = self.exportable(edit)?;
        let ((width, height), size) = found.size.filter(|_| is_finished).unwrap_or_default();
        Ok(ExportPlan {
            edit,
            file_name: ExportName::new(&found.photo, &found.version, 0).to_string(),
            version: found.version,
            is_finished,
            width,
            height,
            size,
        })
    }

    /// Makes a new file with the finished picture of a state, in a folder that the photographer has
    /// just picked. `room` says how many bytes this Mac's disk has left. No file that is there is
    /// touched. The catalog is free meanwhile.
    pub fn export_edit(
        &self,
        edit: i64,
        folder: String,
        room: u64,
    ) -> Result<ExportOutcome, FoliumError> {
        self.only_synthetic()?;
        let found = self.exportable(edit)?;
        let Some(jpeg) = self.read_finished(&found.finished) else {
            return Ok(ExportOutcome::NotFinished);
        };
        let Ok(picture) = describe(&jpeg, &found.described) else {
            return Ok(ExportOutcome::Failed { why: "the finished picture is no JPEG".into() });
        };
        let names = (&*found.photo, &*found.version);
        let (done, folder) =
            if let Some((mut synthetic, is_elsewhere)) = self.synthetic_folder(&folder) {
                if is_elsewhere {
                    return Ok(ExportOutcome::Refused { folder: RefusedFolder::OtherDisk });
                }
                (export(&mut synthetic, room, names, &picture), file_name(&folder))
            } else {
                let home = std::env::home_dir().unwrap_or_default();
                match PickedFolder::pick(Path::new(&folder), &home) {
                    Ok(mut picked) => {
                        let name = picked.name();
                        (export(&mut picked, room, names, &picture), name)
                    }
                    Err(refusal) => {
                        let folder = match refusal {
                            Refusal::NotThere => RefusedFolder::NotThere,
                            Refusal::OtherDisk => RefusedFolder::OtherDisk,
                            Refusal::Library => RefusedFolder::Library,
                            Refusal::Package => RefusedFolder::Package,
                        };
                        return Ok(ExportOutcome::Refused { folder });
                    }
                }
            };
        Ok(match done {
            Ok(name) => ExportOutcome::Done { name: name.to_string(), folder },
            Err(ExportError::Full) => ExportOutcome::Full,
            Err(ExportError::FolderGone) => ExportOutcome::FolderGone,
            Err(ExportError::Broken(name)) => ExportOutcome::Broken { name: name.to_string() },
            Err(ExportError::Failed(why)) => ExportOutcome::Failed { why },
        })
    }

    /// Synthetic: from now on this path is a folder that exists only in memory. It keeps its files
    /// if it is one already.
    pub fn simulate_export_folder(&self, path: String, fault: Option<SimulatedFault>) {
        let mut folders = self.folders.lock().unwrap_or_else(PoisonError::into_inner);
        let (folder, is_elsewhere) = folders.entry(path).or_default();
        *is_elsewhere = matches!(fault, Some(SimulatedFault::OtherDisk));
        folder.fail(match fault {
            Some(SimulatedFault::Gone) => Some(ExportFault::Gone),
            Some(SimulatedFault::Full) => Some(ExportFault::FullAfter(0)),
            Some(SimulatedFault::Changed) => Some(ExportFault::Changed),
            Some(SimulatedFault::OtherDisk) | None => None,
        });
    }

    /// Synthetic: what is in that folder now.
    pub fn simulated_exports(&self, path: String) -> Vec<SimulatedExport> {
        let files =
            self.synthetic_folder(&path).map(|(folder, _)| folder.files()).unwrap_or_default();
        files.into_iter().map(|(name, content)| SimulatedExport { name, content }).collect()
    }
}
