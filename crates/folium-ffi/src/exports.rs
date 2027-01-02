//! Exports of finished edits (ADR 026). The app says which version and which folder, and this makes
//! the new file.

use crate::edits::{PhotoEdit, photo_edit};
use crate::library::file_name;
use crate::{Folium, FoliumError, refused};
use folium_catalog::{ExportOrder, Exportable, OrderStep};
use folium_domain::{ContentDigest, ExportName, describe};
use folium_engine::export::{ExportError, RESERVE, export, is_made};
use folium_engine::ports::ExportFolder;
use folium_export::{PickedFolder, Refusal};
use folium_testkit::export::{ExportFault, SyntheticFolder};
use std::path::{Path, PathBuf};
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
    /// It is in a folder with photos that Folium shows.
    Photos,
}

/// What the installed app hands to its service for saving (ADR 039, part two).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SaveStart {
    /// The whole new file, its checksum, and the name that Folium proposes.
    Ready { picture: Vec<u8>, checksum: String, file_name: String },
    /// Its picture is not finished, or was damaged and has to be finished again.
    NotFinished,
    /// The disk has too little room.
    Full,
    /// Something else.
    Failed { why: String },
}

/// Whether a new file may go to a place that was picked.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SaveVerdict {
    /// It may. The folder is known by the number of its disk and its own number there.
    Fine { folder: String, disk: u64, number: u64 },
    /// Folium does not write there.
    Refused { folder: RefusedFolder },
    /// The name has signs that other systems do not take, or another ending.
    WrongName,
}

/// What happened to an export that waited while the service made its file.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SaveStep {
    /// A file of this name is made next.
    Writing { file_name: String, checksum: String },
    /// Nothing was made, for sure. It waits as before.
    Nothing,
    /// It is not good, or nobody knows.
    Broken,
    /// It is there.
    Done,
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

/// An export that waits for its original (ADR 039).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WaitingExport {
    /// The version.
    pub edit: PhotoEdit,
    /// What the new file will be called, unless there is one of that name already.
    pub file_name: String,
    /// What the folder is called. Nothing if somebody picks the place once the picture is ready.
    pub folder: Option<String>,
    /// Whether it goes on only when somebody asks.
    pub is_paused: bool,
    /// A file of this name was begun for it, and nobody knows how that ended.
    pub begun: Option<String>,
}

/// Stands for the folder of an export whose place is picked at the end. No folder has it, because that
/// of a folder is a whole path.
const ASKS: &str = "ask";

/// A folder that Folium may write into.
enum Target {
    Synthetic(SyntheticFolder, String),
    Picked(PickedFolder),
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

    fn waiting_order(&self, edit: i64) -> Result<ExportOrder, FoliumError> {
        let order = self.engine().catalog().export_order(edit).map_err(refused)?;
        order.ok_or_else(|| refused("This version does not wait for an export."))
    }

    /// The folder, and whether it is on another disk.
    fn synthetic_folder(&self, path: &str) -> Option<(SyntheticFolder, bool)> {
        self.folders.lock().unwrap_or_else(PoisonError::into_inner).get(path).cloned()
    }

    /// Takes a folder if Folium may write into it.
    fn target(&self, path: &str) -> Result<Target, RefusedFolder> {
        self.target_of(path, &std::env::home_dir().unwrap_or_default())
    }

    fn target_of(&self, path: &str, home: &Path) -> Result<Target, RefusedFolder> {
        if let Some((folder, is_elsewhere)) = self.synthetic_folder(path) {
            return if is_elsewhere {
                Err(RefusedFolder::OtherDisk)
            } else {
                Ok(Target::Synthetic(folder, file_name(path)))
            };
        }
        PickedFolder::pick(Path::new(path), home).map(Target::Picked).map_err(|refusal| {
            match refusal {
                Refusal::NotThere => RefusedFolder::NotThere,
                Refusal::OtherDisk => RefusedFolder::OtherDisk,
                Refusal::Library => RefusedFolder::Library,
                Refusal::Package => RefusedFolder::Package,
            }
        })
    }

    /// Makes the file of a state in `target`. For an order that waits, its name is kept first.
    fn export_into(
        &self,
        edit: i64,
        target: Target,
        room: u64,
        order: Option<&ExportOrder>,
    ) -> Result<ExportOutcome, FoliumError> {
        let found = self.exportable(edit)?;
        let Some(jpeg) = self.read_finished(&found.finished) else {
            return Ok(ExportOutcome::NotFinished);
        };
        let Ok(picture) = describe(&jpeg, &found.described) else {
            return Ok(ExportOutcome::Failed { why: "the finished picture is no JPEG".into() });
        };
        let names = (&*found.photo, &*found.version);
        let (made, folder) = match target {
            Target::Synthetic(mut folder, name) => {
                (self.make(&mut folder, room, names, &picture, order), name)
            }
            Target::Picked(mut folder) => {
                let name = folder.name();
                (self.make(&mut folder, room, names, &picture, order), name)
            }
        };
        if let Some(order) = order {
            let step = match made {
                Ok(_) => Some(OrderStep::Done),
                Err(ExportError::Broken(_)) => Some(OrderStep::Broken),
                Err(_) => None,
            };
            if let Some(step) = step {
                self.engine().catalog_mut().note_export(order.id, step).map_err(refused)?;
            }
        }
        Ok(match made {
            Ok(name) => ExportOutcome::Done { name: name.to_string(), folder },
            Err(ExportError::Full) => ExportOutcome::Full,
            Err(ExportError::FolderGone) => ExportOutcome::FolderGone,
            Err(ExportError::Broken(name)) => ExportOutcome::Broken { name: name.to_string() },
            Err(ExportError::Failed(why)) => ExportOutcome::Failed { why },
        })
    }

    fn make<F: ExportFolder>(
        &self,
        folder: &mut F,
        room: u64,
        names: (&str, &str),
        picture: &[u8],
        order: Option<&ExportOrder>,
    ) -> Result<ExportName, ExportError> {
        let Some(order) = order else { return export(folder, room, names, picture, |_| Ok(())) };
        // It was there before a crash, and only the note of it is missing.
        if let Some((name, digest)) = &order.begun
            && is_made(folder, name, *digest)?
        {
            return Ok(name.clone());
        }
        let digest = ContentDigest::of(picture);
        export(folder, room, names, picture, |name| {
            let step = OrderStep::Writing(name, digest);
            self.engine().catalog_mut().note_export(order.id, step).map_err(|e| e.to_string())
        })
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
        // There has to be such a state, wherever it should go.
        self.exportable(edit)?;
        match self.target(&folder) {
            Ok(target) => self.export_into(edit, target, room, None),
            Err(folder) => Ok(ExportOutcome::Refused { folder }),
        }
    }

    /// Keeps the wish to export a version into a folder that was just picked, as soon as its picture
    /// can be finished. Says why if Folium does not write there.
    pub fn order_export(
        &self,
        edit: i64,
        folder: String,
    ) -> Result<Option<RefusedFolder>, FoliumError> {
        self.only_synthetic()?;
        let number = match self.target(&folder) {
            Ok(Target::Synthetic(..)) => 0,
            Ok(Target::Picked(picked)) => picked.number(),
            Err(why) => return Ok(Some(why)),
        };
        self.engine().catalog_mut().order_export(edit, &folder, number).map_err(refused)?;
        Ok(None)
    }

    /// Keeps the wish to export a version as soon as its picture can be finished. Somebody picks the
    /// place then, because macOS lets nobody keep one for a file that does not exist yet.
    pub fn order_save(&self, edit: i64) -> Result<(), FoliumError> {
        self.engine().catalog_mut().order_export(edit, ASKS, 0).map_err(refused)
    }

    /// The new file of a version, which the service of the installed app makes at the place that
    /// somebody picks. Nothing is written here.
    pub fn start_save(&self, edit: i64, room: u64) -> Result<SaveStart, FoliumError> {
        let found = self.exportable(edit)?;
        let Some(jpeg) = self.read_finished(&found.finished) else {
            return Ok(SaveStart::NotFinished);
        };
        let Ok(picture) = describe(&jpeg, &found.described) else {
            return Ok(SaveStart::Failed { why: "the finished picture is no JPEG".into() });
        };
        if room < RESERVE.saturating_add(picture.len() as u64) {
            return Ok(SaveStart::Full);
        }
        Ok(SaveStart::Ready {
            checksum: ContentDigest::of(&picture).to_string(),
            file_name: ExportName::new(&found.photo, &found.version, 0).to_string(),
            picture,
        })
    }

    /// Says whether a new file of this name may go into this folder. `home` is the folder of the person,
    /// which the installed app has to ask macOS for, and `photos` are those with photos that Folium
    /// was ever given.
    pub fn judge_save(
        &self,
        folder: String,
        name: String,
        home: String,
        photos: Vec<String>,
    ) -> SaveVerdict {
        if ExportName::known(&name).is_none() {
            return SaveVerdict::WrongName;
        }
        let photos: Vec<_> = photos.into_iter().map(PathBuf::from).collect();
        match self.target_of(&folder, Path::new(&home)) {
            Ok(Target::Synthetic(_, folder)) => SaveVerdict::Fine { folder, disk: 0, number: 0 },
            Ok(Target::Picked(picked)) if picked.is_in(&photos) => {
                SaveVerdict::Refused { folder: RefusedFolder::Photos }
            }
            Ok(Target::Picked(picked)) => SaveVerdict::Fine {
                folder: picked.name(),
                disk: picked.disk(),
                number: picked.number(),
            },
            Err(folder) => SaveVerdict::Refused { folder },
        }
    }

    /// Keeps what happens to an export that waited, so that a crash leaves a trace.
    pub fn note_save(&self, edit: i64, step: SaveStep) -> Result<(), FoliumError> {
        let _alone = self.exporting.lock().unwrap_or_else(PoisonError::into_inner);
        let order = self.waiting_order(edit)?;
        let name;
        let step = match step {
            SaveStep::Writing { file_name, checksum } => {
                name = ExportName::known(&file_name).ok_or_else(|| refused("That is no name."))?;
                let checksum = checksum.parse().map_err(|_| refused("That is no checksum."))?;
                OrderStep::Writing(&name, checksum)
            }
            SaveStep::Nothing => OrderStep::Again,
            SaveStep::Broken => OrderStep::Broken,
            SaveStep::Done => OrderStep::Done,
        };
        self.engine().catalog_mut().note_export(order.id, step).map_err(refused)
    }

    /// The exports that wait, the oldest first.
    pub fn waiting_exports(&self) -> Result<Vec<WaitingExport>, FoliumError> {
        let orders = self.engine().catalog().export_orders().map_err(refused)?;
        let mut waiting = Vec::new();
        for order in orders {
            let found = self.engine().catalog().edit(order.edit).map_err(refused)?;
            let Some(edit) = found else { continue };
            let about = self.exportable(order.edit)?;
            waiting.push(WaitingExport {
                edit: photo_edit(edit),
                file_name: ExportName::new(&about.photo, &about.version, 0).to_string(),
                folder: (order.folder != ASKS).then(|| file_name(&order.folder)),
                begun: order.begun.filter(|_| order.is_unsure).map(|(name, _)| name.to_string()),
                is_paused: order.is_paused,
            });
        }
        Ok(waiting)
    }

    /// Takes the waiting export of a version back. Nothing is written later.
    pub fn withdraw_export(&self, edit: i64) -> Result<(), FoliumError> {
        let _alone = self.exporting.lock().unwrap_or_else(PoisonError::into_inner);
        let order = self.waiting_order(edit)?;
        self.engine().catalog_mut().note_export(order.id, OrderStep::Withdrawn).map_err(refused)
    }

    /// Makes the file of an export that waited. One that is paused goes on only if somebody `asked`.
    pub fn carry_out_export(
        &self,
        edit: i64,
        room: u64,
        asked: bool,
    ) -> Result<ExportOutcome, FoliumError> {
        self.only_synthetic()?;
        let _alone = self.exporting.lock().unwrap_or_else(PoisonError::into_inner);
        let order = self.waiting_order(edit)?;
        if order.folder == ASKS {
            return Err(refused("Somebody has to pick a place for this export."));
        }
        if order.is_paused {
            if !asked {
                return Err(refused("This export waits for somebody to ask."));
            }
            self.engine().catalog_mut().note_export(order.id, OrderStep::Again).map_err(refused)?;
        }
        match self.target(&order.folder) {
            Ok(Target::Picked(picked)) if picked.number() != order.number => {
                Ok(ExportOutcome::FolderGone)
            }
            Ok(target) => self.export_into(edit, target, room, Some(&order)),
            Err(folder) => Ok(ExportOutcome::Refused { folder }),
        }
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
