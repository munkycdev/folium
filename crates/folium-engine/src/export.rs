//! One finished picture goes out as a new file (ADR 026).

use crate::ports::{ArchiveError, ExportFolder, NewFile};
use alloc::string::String;
use folium_domain::{ContentDigest, ExportName};

/// What stays free on the disk. The Mac itself needs it.
pub const RESERVE: u64 = 1_000_000_000;
/// Whoever has as many files of one name has something else in mind.
const NAMES: u32 = 1000;
const CHUNK: usize = 1 << 20;

/// Why there is no good new file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ExportError {
    /// The disk has too little room. Nothing was written.
    Full,
    /// The folder is not there any more, or it is another one now. Nothing was written.
    FolderGone,
    /// A file was begun and is not good. It stays where it is.
    Broken(ExportName),
    /// Anything else. Nothing was written.
    Failed(String),
}

/// Writes `picture` into a folder that the photographer picked, reads it back and compares it. No
/// file that is there is touched: the new one gets a number instead. `room` says how many bytes the
/// disk has left. `note` keeps the name before a file gets it, so that a crash leaves a trace.
pub fn export<F: ExportFolder>(
    folder: &mut F,
    room: u64,
    (photo, version): (&str, &str),
    picture: &[u8],
    mut note: impl FnMut(&ExportName) -> Result<(), String>,
) -> Result<ExportName, ExportError> {
    if room < RESERVE.saturating_add(picture.len() as u64) {
        return Err(ExportError::Full);
    }
    for attempt in 0..NAMES {
        let name = ExportName::new(photo, version, attempt);
        note(&name).map_err(ExportError::Failed)?;
        let file = match folder.create_new(&name) {
            Ok(file) => file,
            Err(ArchiveError::Exists) => continue,
            Err(ArchiveError::Full) => return Err(ExportError::Full),
            Err(ArchiveError::Unavailable | ArchiveError::WrongVolume | ArchiveError::NotFound) => {
                return Err(ExportError::FolderGone);
            }
            Err(ArchiveError::Failed(why)) => return Err(ExportError::Failed(why)),
        };
        let is_good = write(file, picture)
            .and_then(|()| folder.read_back(&name))
            .is_ok_and(|found| found == ContentDigest::of(picture));
        return if is_good { Ok(name) } else { Err(ExportError::Broken(name)) };
    }
    Err(ExportError::Failed("there are too many files of that name".into()))
}

/// Whether a file that was begun before a crash is there and holds all of `picture`. It is only read.
/// What cannot be read is no such file, and the next one gets another name.
pub fn is_made<F: ExportFolder>(
    folder: &mut F,
    name: &ExportName,
    picture: ContentDigest,
) -> Result<bool, ExportError> {
    match folder.read_back(name) {
        Ok(found) => Ok(found == picture),
        Err(ArchiveError::NotFound | ArchiveError::Exists | ArchiveError::Failed(_)) => Ok(false),
        Err(ArchiveError::Full) => Err(ExportError::Full),
        Err(ArchiveError::Unavailable | ArchiveError::WrongVolume) => Err(ExportError::FolderGone),
    }
}

fn write(mut file: impl NewFile, picture: &[u8]) -> Result<(), ArchiveError> {
    picture.chunks(CHUNK).try_for_each(|part| file.append(part))?;
    file.finish().map(drop)
}
