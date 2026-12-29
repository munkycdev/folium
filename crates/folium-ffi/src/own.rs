//! A folder of somebody's own photos, which Folium only reads (ADR 028). Its catalog is kept for good.

use crate::drive::{Drive, Image, locked};
use crate::{ARCHIVE, Folium, FoliumError, Reads, refused};
use folium_catalog::{Condition, SqliteCatalog, is_damage};
use folium_domain::VolumeId;
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::ports::{ArchiveError, CatalogError, Revision};
use folium_reader::{PickedFolder, Refusal};
use folium_testkit::synthetic::SyntheticMac;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex};

/// What Folium has kept about a folder, in the place that belongs to this folder alone.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum KeptWork {
    /// Folium has never seen this folder.
    Nothing,
    /// Its catalog.
    Catalog,
    /// The catalog is gone or damaged, and this is the newest whole copy of it.
    OnlyCopy {
        /// The file.
        path: String,
        /// Seconds since 1970.
        taken: i64,
    },
    /// The catalog is gone or damaged, and so is every copy that could be read.
    Damaged,
}

/// Where the folder is, or nothing while its disk is away.
pub(crate) struct Seat(Option<Box<dyn Image>>);

impl Seat {
    fn there(&mut self) -> Result<&mut dyn Image, ArchiveError> {
        match &mut self.0 {
            Some(folder) => Ok(&mut **folder),
            None => Err(ArchiveError::Unavailable),
        }
    }
}

impl Image for Seat {
    fn is_there(&self) -> bool {
        self.0.as_ref().is_some_and(|folder| folder.is_there())
    }
}

impl DriveReader for Seat {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        self.there()?.list(volume, after, limit)
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        self.there()?.revision(volume, path)
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        self.there()?.read_at(volume, path, offset, buffer)
    }
}

impl Image for PickedFolder {
    fn is_there(&self) -> bool {
        PickedFolder::is_there(self)
    }
}

/// In words for whoever starts Folium. What the system says could hold a name.
fn unopened(error: &CatalogError) -> FoliumError {
    if is_damage(error) {
        return FoliumError::Damaged("Your catalog is damaged. Nothing was changed.".into());
    }
    refused(if error.0.contains("is newer than") {
        "A newer Folium has changed your catalog, and this one cannot read it. Nothing was changed."
    } else if error.0.contains("locked") {
        "Folium is open already, and only one can keep your work."
    } else {
        "Your catalog cannot be opened. Nothing was changed."
    })
}

fn open(folder: &str) -> Result<PickedFolder, FoliumError> {
    if folder == "/" {
        // What people put on their Mac is on a second volume that only looks like a part of this one.
        return Err(refused("This disk holds macOS. Pick a folder on it, such as Pictures."));
    }
    PickedFolder::open(Path::new(folder), VolumeId::new(ARCHIVE)).map_err(|refusal| {
        refused(match refusal {
            Refusal::NotThere | Refusal::NotAVolume | Refusal::TooMany => {
                "This folder cannot be opened."
            }
            Refusal::Writable => {
                "macOS would let Folium change this folder, so Folium does not open it."
            }
            Refusal::Network => {
                "This folder is on another computer. Folium reads folders on this Mac and on its disks."
            }
        })
    })
}

impl Folium {
    pub(crate) fn is_only_reading(&self) -> bool {
        !matches!(self.reads, Reads::Everything)
    }

    pub(crate) fn own(
        place: &Path,
        name: String,
        folder: Option<Box<dyn Image>>,
    ) -> Result<Arc<Self>, FoliumError> {
        let unusable = |_| refused("Folium cannot use the folder for its own files.");
        fs::create_dir_all(place).map_err(unusable)?;
        let (current, first) = SqliteCatalog::catalog_in(place);
        let path = current.unwrap_or(first);
        let mut catalog = SqliteCatalog::open(&path).map_err(|e| unopened(&e))?;
        catalog.follow_folder(&VolumeId::new(ARCHIVE)).map_err(|e| unopened(&e))?;
        let seat = Arc::new(Mutex::new(Seat(folder)));
        let drive = Drive::Image(seat.clone());
        let mut folium = Self::around(SyntheticMac::default(), drive, catalog);
        folium.reads = Reads::Folder { name, seat: Some(seat) };
        folium.drive_replaced();
        Ok(Arc::new(folium))
    }

    pub(crate) fn sit(&self, folder: Option<Box<dyn Image>>) {
        if let Reads::Folder { seat: Some(seat), .. } = &self.reads {
            seat.lock().unwrap_or_else(std::sync::PoisonError::into_inner).0 = folder;
            self.drive_replaced();
        }
    }
}

/// What Folium has kept in the place for one folder.
#[uniffi::export]
pub fn kept_work(place: String) -> KeptWork {
    let here = Path::new(&place);
    let is_new = match SqliteCatalog::catalog_in(here).0.map(|path| SqliteCatalog::condition(&path))
    {
        Some(Condition::Usable) => return KeptWork::Catalog,
        Some(Condition::Damaged) => false,
        Some(Condition::Blank) | None => {
            SqliteCatalog::recovery_points(here).unwrap_or_default().is_empty()
        }
    };
    if is_new { KeptWork::Nothing } else { kept_copy(place) }
}

/// What is left if the catalog of this place cannot be used.
#[uniffi::export]
pub fn kept_copy(place: String) -> KeptWork {
    let points = SqliteCatalog::recovery_points(Path::new(&place)).unwrap_or_default();
    let whole = points.into_iter().find_map(|p| SqliteCatalog::check_recovery_point(&p.path).ok());
    whole.map_or(KeptWork::Damaged, |point| KeptWork::OnlyCopy {
        path: point.path.display().to_string(),
        taken: point.taken,
    })
}

/// Begins an empty catalog where one was lost. What is left of that stays.
#[uniffi::export]
pub fn begin_anew(place: String) -> Result<(), FoliumError> {
    let place = Path::new(&place);
    fs::create_dir_all(place)
        .map_err(|_| refused("Folium cannot use the folder for its own files."))?;
    SqliteCatalog::open(&SqliteCatalog::catalog_in(place).1).map(drop).map_err(|e| unopened(&e))
}

/// Why Folium does not read the folder at this path, or nothing if it does. Nothing is kept about it.
#[uniffi::export]
pub fn folder_refusal(path: String) -> Option<String> {
    open(&path).err().map(|error| error.to_string())
}

/// Makes a catalog again from such a copy, which stays as it is.
#[uniffi::export]
pub fn restore_work(copy: String, place: String) -> Result<(), FoliumError> {
    SqliteCatalog::restore(Path::new(&copy), &SqliteCatalog::catalog_in(Path::new(&place)).1)
        .map(drop)
        .map_err(|_| refused("The copy of your catalog could not be restored. It is still there."))
}

#[uniffi::export]
impl Folium {
    /// Opens a folder of somebody's own photos, for reading only. `place` belongs to this folder
    /// alone and holds what Folium keeps about it. Without `folder` its disk is away.
    #[uniffi::constructor]
    pub fn own_photos(
        place: String,
        name: String,
        folder: Option<String>,
    ) -> Result<Arc<Self>, FoliumError> {
        // Before anything is made. What is refused leaves no catalog behind.
        let folder = folder.map(|folder| open(&folder)).transpose()?;
        Self::own(Path::new(&place), name, folder.map(|folder| Box::new(folder) as Box<dyn Image>))
    }

    /// The disk with the folder came back, or the folder was found at another path.
    pub fn folder_is_at(&self, path: String) -> Result<(), FoliumError> {
        if self.drive.is_image() {
            self.sit(Some(Box::new(open(&path)?)));
        }
        Ok(())
    }

    /// Lets go of the folder, so that macOS can eject its disk. What is being read stops.
    pub fn let_go_of_folder(&self) {
        self.sit(None);
    }

    /// Whether the folder can be read now.
    pub fn is_folder_here(&self) -> bool {
        match &self.drive {
            Drive::Image(image) => locked(image).is_there(),
            Drive::Synthetic(_) => self.drive.is_here(),
        }
    }

    /// Lists the folder anew with the next `work`, because somebody may have changed it.
    pub fn look_again(&self) {
        if self.is_folder_here() {
            self.drive_replaced();
        }
    }

    /// Makes a copy of the catalog if the last one is too old. Returns whether it did. `free`
    /// is the space on the disk, if known. Call it away from the main thread.
    pub fn save_work(&self, place: String, free: Option<u64>) -> Result<bool, FoliumError> {
        let saved = self.engine().catalog().save_recovery_point_if_due(Path::new(&place), free);
        saved.map(|point| point.is_some()).map_err(refused)
    }

    /// What the folder is called that Folium only reads: one of somebody's own, or the image of a
    /// first look. Nothing where Folium has an archive.
    pub fn folder_name(&self) -> Option<String> {
        self.is_only_reading().then(|| self.drive_name().to_owned())
    }

    /// Synthetic: a drive that plays somebody's own folder.
    #[uniffi::constructor]
    pub fn synthetic_own() -> Result<Arc<Self>, FoliumError> {
        let mut catalog = SqliteCatalog::in_memory().map_err(refused)?;
        catalog.follow_folder(&VolumeId::new(ARCHIVE)).map_err(refused)?;
        let mac = SyntheticMac::default();
        mac.write_protect(true);
        let mut folium = Self::around(mac.clone(), Drive::Synthetic(mac), catalog);
        folium.reads = Reads::Folder { name: "Photos".into(), seat: None };
        Ok(Arc::new(folium))
    }
}
