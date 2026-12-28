//! Which drive plays the archive: a synthetic one, or the disk image of a first look (ADR 024).

use crate::ARCHIVE;
use folium_domain::{ArchivePath, ContentDigest, VolumeId};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::moves::{DriveMover, Relocation};
use folium_engine::ports::{ArchiveError, ArchiveVolume, Revision};
use folium_reader::ReadOnlyImage;
use folium_testkit::synthetic::{SyntheticMac, SyntheticNewFile};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

/// Reads an image, and knows whether it is still there.
pub(crate) trait Image: DriveReader + Send {
    fn is_there(&self) -> bool;
}

impl Image for ReadOnlyImage {
    fn is_there(&self) -> bool {
        ReadOnlyImage::is_there(self)
    }
}

/// The drive in the place of the archive.
#[derive(Clone)]
pub(crate) enum Drive {
    Synthetic(SyntheticMac),
    /// Nothing can be written to it, and nothing here even asks.
    Image(Arc<Mutex<dyn Image>>),
}

fn locked(image: &Mutex<dyn Image>) -> MutexGuard<'_, dyn Image + 'static> {
    image.lock().unwrap_or_else(PoisonError::into_inner)
}

fn read_only<T>() -> Result<T, ArchiveError> {
    Err(ArchiveError::Failed("the test image is only read".into()))
}

impl Drive {
    pub(crate) fn is_image(&self) -> bool {
        matches!(self, Self::Image(_))
    }

    /// Whether the drive in the place of the archive can be read now.
    pub(crate) fn is_here(&self) -> bool {
        match self {
            Self::Synthetic(mac) => mac.is_mounted(ARCHIVE),
            Self::Image(image) => locked(image).is_there(),
        }
    }
}

impl ArchiveVolume for Drive {
    type File = SyntheticNewFile;

    fn mounted(&mut self) -> Option<VolumeId> {
        match self {
            Self::Synthetic(mac) => mac.mounted(),
            Self::Image(_) => self.is_here().then(|| VolumeId::new(ARCHIVE)),
        }
    }

    fn free_space(&mut self) -> Result<u64, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.free_space(),
            Self::Image(_) => Ok(0),
        }
    }

    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<SyntheticNewFile, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.create_new(volume, path),
            Self::Image(_) => read_only(),
        }
    }

    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.read_back(volume, path),
            Self::Image(_) => read_only(),
        }
    }
}

impl DriveReader for Drive {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.list(volume, after, limit),
            Self::Image(image) => locked(image).list(volume, after, limit),
        }
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.revision(volume, path),
            Self::Image(image) => locked(image).revision(volume, path),
        }
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.read_at(volume, path, offset, buffer),
            Self::Image(image) => locked(image).read_at(volume, path, offset, buffer),
        }
    }
}

impl DriveMover for Drive {
    fn can_move(&mut self, volume: &VolumeId) -> Result<bool, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.can_move(volume),
            Self::Image(_) => Ok(false),
        }
    }

    fn relocate(
        &mut self,
        volume: &VolumeId,
        to: Relocation<'_>,
    ) -> Result<Revision, ArchiveError> {
        match self {
            Self::Synthetic(mac) => mac.relocate(volume, to),
            Self::Image(_) => read_only(),
        }
    }
}
