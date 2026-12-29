//! The only place where Folium opens real photos (ADR 024 and 028).
//!
//! It lists and reads the files of one disk image that macOS keeps read-only, or of one folder that
//! somebody picked and that macOS lets Folium only read. It has no way to make, change, move or
//! remove a file, and the guard keeps it that way.
#![forbid(unsafe_code)]

mod folder;
#[cfg(test)]
mod folder_tests;
#[cfg(test)]
mod tests;

pub use folder::PickedFolder;

use folium_domain::VolumeId;
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::ports::{ArchiveError, Revision};
use rustix::fs::{Dir, Mode, OFlags, StatVfsMountFlags, fstatvfs, openat};
use rustix::io::Errno;
use std::fs::File;
use std::io::ErrorKind;
use std::os::fd::OwnedFd;
use std::os::unix::fs::{FileExt, MetadataExt};
use std::path::Path;
use std::sync::Arc;

/// More files than a trial has. A whole library would be a mistake.
const MOST: usize = 500;

/// Why Folium does not read what is at a path.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// There is no such folder, or it cannot be read.
    NotThere,
    /// It is a folder and not the top of a volume.
    NotAVolume,
    /// macOS would let somebody write to it.
    Writable,
    /// It holds more files than a trial has.
    TooMany,
    /// It is on another computer, which could be asked for a million files.
    Network,
}

/// What Folium reads in, which is kept open, so that nothing else can take its place.
#[derive(Clone)]
struct Top {
    folder: Arc<OwnedFd>,
    device: u64,
}

impl Top {
    fn hold(path: &Path) -> Result<Self, Refusal> {
        let top = File::open(path).map_err(|_| Refusal::NotThere)?;
        let about = top.metadata().map_err(|_| Refusal::NotThere)?;
        if !about.is_dir() {
            return Err(Refusal::NotThere);
        }
        Ok(Self { folder: Arc::new(OwnedFd::from(top)), device: about.dev() })
    }

    /// Opens what a path leads to from the top, and follows no link on the way.
    fn reach(&self, path: &str) -> Result<OwnedFd, Errno> {
        let mut parts = path.split('/').peekable();
        let mut folder: Option<OwnedFd> = None;
        while let Some(part) = parts.next() {
            if matches!(part, "" | "." | "..") {
                return Err(Errno::NOENT);
            }
            // Something that only looks like a file could keep Folium waiting for ever.
            let mut how = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK;
            if parts.peek().is_some() {
                how |= OFlags::DIRECTORY;
            }
            let from = folder.as_ref().unwrap_or(&self.folder);
            folder = Some(openat(from, part, how, Mode::empty())?);
        }
        folder.ok_or(Errno::NOENT)
    }
}

/// After a failure it matters most whether everything is still there. A file on a drive that is
/// gone is not a file that is gone.
fn failed(kind: ErrorKind, is_there: bool) -> ArchiveError {
    match kind {
        _ if !is_there => ArchiveError::Unavailable,
        ErrorKind::NotFound => ArchiveError::NotFound,
        kind => ArchiveError::Failed(kind.to_string()),
    }
}

/// Fills the buffer from a place in a file, as far as the file goes.
fn fill(file: &File, offset: u64, buffer: &mut [u8]) -> Result<usize, ErrorKind> {
    let mut filled = 0;
    while filled < buffer.len() {
        match file.read_at(&mut buffer[filled..], offset + filled as u64) {
            Ok(0) => break,
            Ok(count) => filled += count,
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(e) => return Err(e.kind()),
        }
    }
    Ok(filled)
}

/// A mounted disk image that nobody can write to.
#[derive(Clone)]
pub struct ReadOnlyImage {
    top: Top,
    volume: VolumeId,
    is_locked: fn(&OwnedFd) -> bool,
}

impl ReadOnlyImage {
    /// Takes the image that is mounted at a path, and calls it `volume` from then on.
    pub fn open(path: &Path, volume: VolumeId) -> Result<Self, Refusal> {
        let there = |_| Refusal::NotThere;
        let above = path.canonicalize().map_err(there)?;
        let above = above.parent().ok_or(Refusal::NotAVolume)?.metadata().map_err(there)?;
        let image = Self::hold(path, volume, is_locked)?;
        // Asked before anything is listed, because the folder of a large disk has no end.
        if above.dev() == image.top.device { Err(Refusal::NotAVolume) } else { image.counted() }
    }

    fn hold(
        path: &Path,
        volume: VolumeId,
        is_locked: fn(&OwnedFd) -> bool,
    ) -> Result<Self, Refusal> {
        let image = Self { top: Top::hold(path)?, volume, is_locked };
        if !image.is_there() {
            return Err(Refusal::Writable);
        }
        Ok(image)
    }

    fn counted(self) -> Result<Self, Refusal> {
        let is_visible = |entry: &&DriveEntry| !entry.path.split('/').any(|p| p.starts_with('.'));
        if self.walk().iter().filter(is_visible).count() > MOST {
            return Err(Refusal::TooMany);
        }
        Ok(self)
    }

    /// Whether the image is still mounted and still read-only.
    #[must_use]
    pub fn is_there(&self) -> bool {
        (self.is_locked)(&self.top.folder)
    }

    fn expect(&self, volume: &VolumeId) -> Result<(), ArchiveError> {
        if !self.is_there() {
            Err(ArchiveError::Unavailable)
        } else if *volume != self.volume {
            Err(ArchiveError::WrongVolume)
        } else {
            Ok(())
        }
    }

    fn file(&self, path: &str) -> Result<(File, Revision), ArchiveError> {
        let file = File::from(self.top.reach(path).map_err(|e| self.failed(e.kind()))?);
        let about = file.metadata().map_err(|e| self.failed(e.kind()))?;
        if !about.is_file() || about.dev() != self.top.device {
            return Err(ArchiveError::Failed("it is not an ordinary file of this image".into()));
        }
        Ok((file, Revision { size: about.len(), modified: about.mtime() }))
    }

    fn failed(&self, kind: ErrorKind) -> ArchiveError {
        failed(kind, self.is_there())
    }

    /// Everything on the image that is no folder, ordered by path.
    fn walk(&self) -> Vec<DriveEntry> {
        let mut found = Vec::new();
        let mut folders = vec![String::new()];
        while let Some(folder) = folders.pop() {
            let Ok(names) = self.names(&folder) else {
                let found_nothing = Err("the folder cannot be read".into());
                found.push(DriveEntry { path: folder, found: found_nothing });
                continue;
            };
            for name in names {
                let path = if folder.is_empty() { name } else { format!("{folder}/{name}") };
                if self.is_folder(&path) {
                    folders.push(path);
                } else {
                    let revision = self.file(&path).map(|(_, revision)| revision);
                    let found_file = revision.map_err(|_| "it cannot be read as a file".into());
                    found.push(DriveEntry { path, found: found_file });
                }
            }
        }
        found.sort_by(|a, b| a.path.cmp(&b.path));
        found
    }

    fn is_folder(&self, path: &str) -> bool {
        let about = self.top.reach(path).map(File::from).ok().and_then(|f| f.metadata().ok());
        about.is_some_and(|about| about.is_dir() && about.dev() == self.top.device)
    }

    fn names(&self, folder: &str) -> Result<Vec<String>, Errno> {
        let entries = match folder {
            "" => Dir::read_from(&self.top.folder)?,
            _ => Dir::read_from(self.top.reach(folder)?)?,
        };
        let mut names = Vec::new();
        for entry in entries {
            let name = entry?.file_name().to_string_lossy().into_owned();
            if name != "." && name != ".." {
                names.push(name);
            }
        }
        Ok(names)
    }
}

fn is_locked(top: &OwnedFd) -> bool {
    fstatvfs(top).is_ok_and(|about| about.f_flag.contains(StatVfsMountFlags::RDONLY))
}

impl DriveReader for ReadOnlyImage {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        self.expect(volume)?;
        let mut entries = self.walk();
        // It may have left meanwhile, and then the list is not all there was.
        self.expect(volume)?;
        entries.retain(|entry| after.is_none_or(|after| entry.path.as_str() > after));
        entries.truncate(limit);
        Ok(entries)
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        self.expect(volume)?;
        self.file(path).map(|(_, revision)| revision)
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        self.expect(volume)?;
        let (file, _) = self.file(path)?;
        fill(&file, offset, buffer).map_err(|kind| self.failed(kind))
    }
}
