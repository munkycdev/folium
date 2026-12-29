//! A first look at real photos: one disk image, for reading only (ADR 024).

use crate::drive::{Drive, Image};
use crate::{ARCHIVE, ARCHIVE_NAME, Folium, FoliumError, Reads, refused};
use folium_catalog::SqliteCatalog;
use folium_domain::VolumeId;
use folium_reader::{ReadOnlyImage, Refusal};
use folium_testkit::synthetic::SyntheticMac;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex};

/// Where the image is mounted, in the folder of a trial.
pub(crate) const IMAGE: &str = "image";
const CATALOG: &str = "catalog.sqlite";
const NAME: &str = "Test image";
/// A file that `tools/first_look.py --synthetic` puts among those that it made itself.
const MARK: &str = ".folium-synthetic";
const ONLY_SYNTHETIC: &str =
    "Folium only reads these photos. It has no cards, no sources and no export for them.";

impl Folium {
    /// What the drive in the place of the archive is called.
    pub(crate) fn drive_name(&self) -> &str {
        match &self.reads {
            Reads::Everything => ARCHIVE_NAME,
            Reads::TestImage => NAME,
            Reads::Folder { name, .. } => name,
        }
    }

    /// Refuses what is not there while Folium only reads. Nothing made up may appear beside real photos.
    pub(crate) fn only_synthetic(&self) -> Result<(), FoliumError> {
        if self.drive.is_image() { Err(refused(ONLY_SYNTHETIC)) } else { Ok(()) }
    }

    pub(crate) fn look_at(
        folder: &Path,
        image: impl Image + 'static,
    ) -> Result<Arc<Self>, FoliumError> {
        // No text of the system, because it could hold a name.
        let unusable = |_| refused("The folder of the trial cannot be used.");
        // The image, its place and what the script noted are there. Anything else is another trial.
        for entry in fs::read_dir(folder).map_err(unusable)? {
            let name = entry.map_err(unusable)?.file_name().to_string_lossy().into_owned();
            // Finder puts the last one everywhere.
            let is_expected = [IMAGE, ".DS_Store"].contains(&name.as_str())
                || name.ends_with(".dmg")
                || name.ends_with(".txt");
            if !is_expected {
                return Err(refused("This trial has been used. Each one starts in a new folder."));
            }
        }
        let catalog = SqliteCatalog::open(&folder.join(CATALOG));
        let catalog = catalog.map_err(|_| refused("The catalog of the trial cannot be made."))?;
        let drive = Drive::Image(Arc::new(Mutex::new(image)));
        let mut folium = Self::around(SyntheticMac::default(), drive, catalog);
        folium.reads = Reads::TestImage;
        folium.drive_replaced();
        Ok(Arc::new(folium))
    }
}

#[uniffi::export]
impl Folium {
    /// Opens the image that is mounted in the folder of a new trial. The catalog goes beside it.
    #[uniffi::constructor]
    pub fn first_look(folder: String) -> Result<Arc<Self>, FoliumError> {
        let folder = Path::new(&folder);
        let image = ReadOnlyImage::open(&folder.join(IMAGE), VolumeId::new(ARCHIVE));
        let image = image.map_err(|refusal| {
            refused(match refusal {
                Refusal::NotThere => "The test image is not there.",
                Refusal::NotAVolume => "The test image is not mounted.",
                Refusal::Writable => "The test image is not read-only, so Folium does not open it.",
                Refusal::TooMany => "The test image holds more than 500 files.",
                Refusal::Network => "The test image is on another computer.",
            })
        })?;
        Self::look_at(folder, image)
    }

    /// Whether this is a first look, and not the synthetic Mac.
    pub fn is_first_look(&self) -> bool {
        matches!(self.reads, Reads::TestImage)
    }

    /// Whether everything that Folium shows was made for a check. Only then may a check take
    /// pictures of the window or print what is in it.
    pub fn is_all_synthetic(&self) -> bool {
        use folium_engine::inventory::DriveReader;
        let volume = VolumeId::new(ARCHIVE);
        !self.drive.is_image() || self.drive.clone().revision(&volume, MARK).is_ok()
    }
}
