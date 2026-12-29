//! A folder that somebody picked (ADR 028). It can be a whole drive, so it is listed one folder
//! after the other, and it goes on changing while Folium looks.

use crate::{Refusal, Top, failed, fill};
use folium_domain::VolumeId;
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::ports::{ArchiveError, Revision};
use rustix::fs::{
    Access, AtFlags, Dir, FileType, Mode, OFlags, Stat, accessat, fstat, openat, statat,
};
use rustix::io::Errno;
use std::fs::File;
use std::os::fd::OwnedFd;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};
use std::vec::IntoIter;

/// Whoever still writes a file changes it more often than this many seconds.
const SETTLED: i64 = 120;

/// Folders that a Mac shows as one thing. What is in them belongs to the program that made them.
const PACKAGES: [&str; 24] = [
    "aplibrary",
    "app",
    "band",
    "bundle",
    "cocatalog",
    "cosessiondb",
    "fcpbundle",
    "framework",
    "imovielibrary",
    "key",
    "logicx",
    "lrcat-data",
    "lrdata",
    "migratedphotolibrary",
    "numbers",
    "pages",
    "photolibrary",
    "photoslibrary",
    "plugin",
    "rtfd",
    "sparsebundle",
    "theater",
    "tvlibrary",
    "xcodeproj",
];
const PACKAGE: &str = "it belongs to another program, left out";
const OWN: &str = "Folium keeps its own files there, left out";
const HIDDEN: &str = "it is hidden, left out";
const LINK: &str = "it only points to something else, left out";
const ELSEWHERE: &str = "it is another disk, left out";
const IN_THE_CLOUD: &str = "it is only in the cloud, and Folium downloads nothing";
const NO_FILE: &str = "it is not an ordinary file";
const NOT_YET: &str = "it changed a moment ago, so Folium waits";
const MOVED: &str = "it was moved while Folium looked";
const CLOSED: &str = "the folder cannot be read";
const UNREAD: &str = "it cannot be read";

/// What Folium asks the Mac about. Checks answer themselves.
#[derive(Clone, Copy)]
pub(crate) struct Asks {
    /// Whether Folium could write in this folder.
    pub(crate) is_writable: fn(&OwnedFd) -> bool,
    /// The time in seconds since 1970.
    pub(crate) now: fn() -> i64,
}

/// A folder that Folium can only read.
pub struct PickedFolder {
    top: Top,
    volume: VolumeId,
    asks: Asks,
    walk: Walk,
}

/// A look at the folder that has not come to its end.
#[derive(Default)]
struct Walk {
    /// The folders from the top down to where it is.
    levels: Vec<Level>,
    /// What it came to last.
    last: Option<String>,
}

struct Level {
    /// The path of the folder, with a slash behind it unless it is the top.
    path: String,
    folder: OwnedFd,
    /// What it still has to look at, in the order of the bytes of the whole path. The name of a
    /// folder has a slash behind it, because its files do.
    names: IntoIter<String>,
}

impl PickedFolder {
    /// Takes the folder, and calls it `volume` from then on.
    pub fn open(path: &Path, volume: VolumeId) -> Result<Self, Refusal> {
        Self::hold(path, volume, Asks { is_writable, now })
    }

    pub(crate) fn hold(path: &Path, volume: VolumeId, asks: Asks) -> Result<Self, Refusal> {
        let folder = Self { top: Top::hold(path)?, volume, asks, walk: Walk::default() };
        if is_on_a_network(&folder.top.folder) {
            Err(Refusal::Network)
        } else if (asks.is_writable)(&folder.top.folder) {
            Err(Refusal::Writable)
        } else {
            Ok(folder)
        }
    }

    /// Whether it is still there, and still only to be read.
    #[must_use]
    pub fn is_there(&self) -> bool {
        // A folder that was removed can still be open, and then it is empty.
        fstat(&*self.top.folder)
            .is_ok_and(|about| about.st_nlink > 0 && has_a_path(&self.top.folder, &about))
            && !(self.asks.is_writable)(&self.top.folder)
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

    fn failed(&self, error: Errno) -> ArchiveError {
        failed(error.kind(), self.is_there())
    }

    fn file(&self, path: &str) -> Result<(File, Revision), ArchiveError> {
        let file = self.top.reach(path).map_err(|e| self.failed(e))?;
        let about = fstat(&file).map_err(|e| self.failed(e))?;
        let revision = self.ordinary(&about).map_err(|why| ArchiveError::Failed(why.into()))?;
        Ok((File::from(file), revision))
    }

    /// What is to be known of a file before it is read, or why it is not.
    fn ordinary(&self, about: &Stat) -> Result<Revision, &'static str> {
        match FileType::from_raw_mode(about.st_mode) {
            FileType::RegularFile => {}
            FileType::Symlink => return Err(LINK),
            _ => return Err(NO_FILE),
        }
        if device(about) != self.top.device {
            return Err(ELSEWHERE);
        }
        if flags::is_in_the_cloud(about) {
            return Err(IN_THE_CLOUD);
        }
        Ok(Revision { size: about.st_size.cast_unsigned(), modified: about.st_mtime })
    }

    fn listed(&self, folder: &OwnedFd, name: &str) -> Result<Revision, &'static str> {
        let about = statat(folder, name, AtFlags::SYMLINK_NOFOLLOW).map_err(why)?;
        let revision = self.ordinary(&about)?;
        // The catalog leaves out what is hidden by its name.
        if flags::is_hidden(&about) {
            return Err(HIDDEN);
        }
        // A date in the future says that a clock was wrong, and nothing about now.
        if (0..SETTLED).contains(&((self.asks.now)() - revision.modified)) {
            return Err(NOT_YET);
        }
        Ok(revision)
    }

    /// Goes into a folder and sees what is in it.
    fn enter(&self, above: &Level, name: &str) -> Result<Level, &'static str> {
        if name.starts_with('.') {
            return Err(HIDDEN);
        }
        let ending = name.rsplit_once('.').map(|(_, ending)| ending.to_ascii_lowercase());
        if ending.is_some_and(|ending| PACKAGES.contains(&ending.as_str())) {
            return Err(PACKAGE);
        }
        let how = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::DIRECTORY | OFlags::CLOEXEC;
        let folder = openat(&above.folder, name, how, Mode::empty()).map_err(why)?;
        let about = fstat(&folder).map_err(why)?;
        if device(&about) != self.top.device {
            return Err(ELSEWHERE);
        }
        if flags::is_hidden(&about) {
            return Err(HIDDEN);
        }
        let level = Level::of(format!("{}{name}/", above.path), folder).map_err(|_| CLOSED)?;
        let has = |name: &str| level.names.as_slice().iter().any(|n| n == name);
        if has("catalog.sqlite") && has("Finished edits/") { Err(OWN) } else { Ok(level) }
    }

    /// The top, from which every look starts.
    fn start(&self) -> Result<Walk, ArchiveError> {
        let folder = self.top.folder.try_clone().map_err(|e| failed(e.kind(), self.is_there()))?;
        let top = Level::of(String::new(), folder).map_err(|e| self.failed(e))?;
        Ok(Walk { levels: vec![top], last: None })
    }

    /// Goes back to where a look was that came as far as `after`.
    fn resume(&self, after: &str) -> Result<Walk, ArchiveError> {
        let mut walk = self.start()?;
        while let Some(level) = walk.levels.last_mut() {
            let rest = after.strip_prefix(&level.path).unwrap_or_default();
            let mut names = level.names.as_slice().to_vec();
            // If it came to a folder last, it did not go in.
            let as_folder = format!("{rest}/");
            let was = if names.contains(&as_folder) { &as_folder } else { rest };
            let is_in = |name: &String| name.ends_with('/') && was != name && was.starts_with(name);
            names.retain(|name| name.as_str() > was || is_in(name));
            let below = names.first().filter(|name| is_in(name)).cloned();
            level.names = names.into_iter();
            let Some(below) = below else { break };
            // If it cannot be opened any more, the look says so when it comes to it.
            let Ok(below) = self.enter(level, below.trim_end_matches('/')) else { break };
            level.names.next();
            walk.levels.push(below);
        }
        Ok(walk)
    }

    fn next(&self, walk: &mut Walk) -> Option<DriveEntry> {
        loop {
            let level = walk.levels.last_mut()?;
            let Some(name) = level.names.next() else {
                walk.levels.pop();
                continue;
            };
            let (name, found) = match name.strip_suffix('/') {
                Some(name) => match self.enter(level, name) {
                    Ok(below) => {
                        walk.levels.push(below);
                        continue;
                    }
                    Err(why) => (name, Err(why)),
                },
                None => (&*name, self.listed(&level.folder, name.as_str())),
            };
            let path = format!("{}{name}", level.path);
            return Some(DriveEntry { path, found: found.map_err(str::to_owned) });
        }
    }
}

impl Level {
    fn of(path: String, folder: OwnedFd) -> Result<Self, Errno> {
        let mut names = Vec::new();
        for entry in Dir::read_from(&folder)? {
            let entry = entry?;
            let mut name = entry.file_name().to_string_lossy().into_owned();
            if name == "." || name == ".." {
                continue;
            }
            let kind = match entry.file_type() {
                // Some disks do not say.
                FileType::Unknown => statat(&folder, &*name, AtFlags::SYMLINK_NOFOLLOW)
                    .map_or(FileType::Unknown, |about| FileType::from_raw_mode(about.st_mode)),
                kind => kind,
            };
            if kind == FileType::Directory {
                name.push('/');
            }
            names.push(name);
        }
        names.sort_unstable();
        Ok(Self { path, folder, names: names.into_iter() })
    }
}

/// Why something in a folder that could be read cannot be looked at.
fn why(error: Errno) -> &'static str {
    match error {
        Errno::NOENT | Errno::NOTDIR => MOVED,
        // What macOS says if the content of a folder is in a cloud and nothing may be fetched.
        Errno::DEADLK => IN_THE_CLOUD,
        _ => UNREAD,
    }
}

#[allow(clippy::unnecessary_cast, reason = "it is another type on a Mac")]
fn device(about: &Stat) -> u64 {
    about.st_dev as u64
}

fn is_writable(folder: &OwnedFd) -> bool {
    // Only a clear no is a no.
    !matches!(
        accessat(folder, ".", Access::WRITE_OK, AtFlags::empty()),
        Err(Errno::ACCESS | Errno::PERM | Errno::ROFS)
    )
}

fn now() -> i64 {
    let since = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    i64::try_from(since.as_secs()).unwrap_or(i64::MAX)
}

/// Whether a path still leads to the folder. A Mac goes on counting links to one that was removed.
#[cfg(target_os = "macos")]
fn has_a_path(folder: &OwnedFd, about: &Stat) -> bool {
    rustix::fs::getpath(folder)
        .and_then(rustix::fs::stat)
        .is_ok_and(|now| (now.st_dev, now.st_ino) == (about.st_dev, about.st_ino))
}

#[cfg(not(target_os = "macos"))]
fn has_a_path(_: &OwnedFd, _: &Stat) -> bool {
    true
}

#[cfg(target_os = "macos")]
fn is_on_a_network(folder: &OwnedFd) -> bool {
    /// The disk is on this computer.
    const MNT_LOCAL: u32 = 0x1000;
    !rustix::fs::fstatfs(folder).is_ok_and(|about| about.f_flags & MNT_LOCAL != 0)
}

#[cfg(not(target_os = "macos"))]
fn is_on_a_network(_: &OwnedFd) -> bool {
    false
}

/// What only macOS notes about a file.
#[cfg(target_os = "macos")]
mod flags {
    use rustix::fs::Stat;

    const UF_HIDDEN: u32 = 0x8000;
    const SF_DATALESS: u32 = 0x4000_0000;

    pub(super) fn is_hidden(about: &Stat) -> bool {
        about.st_flags & UF_HIDDEN != 0
    }

    pub(super) fn is_in_the_cloud(about: &Stat) -> bool {
        about.st_flags & SF_DATALESS != 0
    }
}

#[cfg(not(target_os = "macos"))]
mod flags {
    use rustix::fs::Stat;

    pub(super) fn is_hidden(_: &Stat) -> bool {
        false
    }

    pub(super) fn is_in_the_cloud(_: &Stat) -> bool {
        false
    }
}

impl DriveReader for PickedFolder {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        self.expect(volume)?;
        let mut walk = std::mem::take(&mut self.walk);
        match after {
            None => walk = self.start()?,
            Some(after) if walk.last.as_deref() != Some(after) => walk = self.resume(after)?,
            Some(_) => {}
        }
        let mut page = Vec::new();
        while page.len() < limit
            && let Some(entry) = self.next(&mut walk)
        {
            page.push(entry);
        }
        // It may have left meanwhile, and then the list is not all there was.
        self.expect(volume)?;
        if let Some(entry) = page.last() {
            walk.last = Some(entry.path.clone());
            self.walk = walk;
        }
        Ok(page)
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
        fill(&file, offset, buffer).map_err(|kind| failed(kind, self.is_there()))
    }
}
