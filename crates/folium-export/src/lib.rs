//! The only place where Folium makes a file outside its own folder (ADR 026).
//!
//! It makes new files in one folder of this Mac that the photographer picked, and reads them back.
//! It has no way to open, change, rename or remove a file, and the guard keeps it that way.
#![forbid(unsafe_code)]

#[cfg(test)]
mod tests;

use folium_domain::{ContentDigest, ContentHasher, ExportName};
use folium_engine::ports::{ArchiveError, ExportFolder, NewFile, Revision};
use std::fs::{self, File};
use std::io::{ErrorKind, Read, Write};
use std::os::unix::fs::MetadataExt;
use std::path::{Component, Path, PathBuf};

/// Why Folium does not write into a folder.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// There is no such folder.
    NotThere,
    /// It is not on the Mac's own disk. The archive drive is one of those.
    OtherDisk,
    /// It is in the Library folder, where OneDrive, iCloud Drive and programs keep their files.
    Library,
    /// It is inside something that shows as one file, such as a photo library.
    Package,
}

/// Folders that show as one file and belong to a program.
const PACKAGES: [&str; 14] = [
    "app",
    "aplibrary",
    "bundle",
    "fcpbundle",
    "imovielibrary",
    "lrdata",
    "lrlibrary",
    "migratedphotolibrary",
    "musiclibrary",
    "photolibrary",
    "photoslibrary",
    "plugin",
    "rtfd",
    "tvlibrary",
];

/// A folder that was picked. It stays the same one, also if another gets its name.
#[derive(Clone, Debug)]
pub struct PickedFolder {
    path: PathBuf,
    /// The disk and the number of the folder on it.
    identity: (u64, u64),
}

impl PickedFolder {
    /// Takes a folder if Folium may write into it. `home` is the folder of the person.
    pub fn pick(path: &Path, home: &Path) -> Result<Self, Refusal> {
        // Links are followed first, because `~/OneDrive` is one that leads into the Library folder.
        let real = |path: &Path| fs::canonicalize(path).map_err(|_| Refusal::NotThere);
        let (path, home) = (real(path)?, real(home)?);
        let identity = identity(&path).ok_or(Refusal::NotThere)?;
        if identity.0 != self::identity(&home).ok_or(Refusal::NotThere)?.0 {
            return Err(Refusal::OtherDisk);
        }
        // The folders themselves are compared, because one of them can be reached by several paths.
        let libraries =
            [home.join("Library"), PathBuf::from("/Library")].map(|path| self::identity(&path));
        if path.ancestors().any(|part| libraries.contains(&self::identity(part)) && part.is_dir()) {
            return Err(Refusal::Library);
        }
        let is_package = |part: Component<'_>| {
            let ending = Path::new(part.as_os_str()).extension().and_then(|e| e.to_str());
            ending.is_some_and(|e| PACKAGES.contains(&&*e.to_lowercase()))
        };
        if path.components().any(is_package) {
            return Err(Refusal::Package);
        }
        Ok(Self { path, identity })
    }

    /// What it is called.
    #[must_use]
    pub fn name(&self) -> String {
        self.path.file_name().unwrap_or(self.path.as_os_str()).to_string_lossy().into_owned()
    }

    /// The number of the folder on its disk. It stays the same after a restart.
    #[must_use]
    pub fn number(&self) -> u64 {
        self.identity.1
    }

    /// The number of its disk.
    #[must_use]
    pub fn disk(&self) -> u64 {
        self.identity.0
    }

    /// Whether it is one of these folders or inside one. A folder that cannot be looked at counts as one
    /// that it is in, and one that is gone does not.
    #[must_use]
    pub fn is_in(&self, folders: &[PathBuf]) -> bool {
        folders.iter().any(|folder| {
            let found = fs::canonicalize(folder).and_then(fs::symlink_metadata);
            match found.map(|found| (found.dev(), found.ino())) {
                Ok(it) => self.path.ancestors().any(|part| identity(part) == Some(it)),
                Err(error) => error.kind() != ErrorKind::NotFound,
            }
        })
    }

    fn is_same(&self) -> bool {
        identity(&self.path) == Some(self.identity)
    }
}

/// Nothing if it is no folder, or a link to one.
fn identity(path: &Path) -> Option<(u64, u64)> {
    let found = fs::symlink_metadata(path).ok()?;
    found.is_dir().then(|| (found.dev(), found.ino()))
}

fn failed(error: &std::io::Error) -> ArchiveError {
    match error.kind() {
        ErrorKind::AlreadyExists => ArchiveError::Exists,
        ErrorKind::StorageFull | ErrorKind::QuotaExceeded => ArchiveError::Full,
        ErrorKind::NotFound => ArchiveError::NotFound,
        ErrorKind::PermissionDenied => {
            ArchiveError::Failed("macOS does not let Folium write there".into())
        }
        _ => ArchiveError::Failed(error.to_string()),
    }
}

/// A file that was just made.
pub struct NewExport {
    file: File,
    folder: PathBuf,
}

impl ExportFolder for PickedFolder {
    type File = NewExport;

    fn create_new(&mut self, name: &ExportName) -> Result<NewExport, ArchiveError> {
        if !self.is_same() {
            return Err(ArchiveError::Unavailable);
        }
        let file = File::create_new(self.path.join(name.as_str())).map_err(|e| failed(&e))?;
        let is_here = file.metadata().is_ok_and(|made| made.dev() == self.identity.0);
        // Somebody put another folder in its place at this very moment. The file is empty.
        if !is_here || !self.is_same() {
            return Err(ArchiveError::Unavailable);
        }
        Ok(NewExport { file, folder: self.path.clone() })
    }

    fn read_back(&mut self, name: &ExportName) -> Result<ContentDigest, ArchiveError> {
        if !self.is_same() {
            return Err(ArchiveError::Unavailable);
        }
        let mut file = File::open(self.path.join(name.as_str())).map_err(|e| failed(&e))?;
        let (mut hasher, mut part) = (ContentHasher::default(), vec![0; 1 << 20]);
        loop {
            match file.read(&mut part) {
                Ok(0) => return Ok(hasher.finish()),
                Ok(count) => hasher.update(&part[..count]),
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(e) => return Err(failed(&e)),
            }
        }
    }
}

impl NewFile for NewExport {
    fn append(&mut self, bytes: &[u8]) -> Result<(), ArchiveError> {
        self.file.write_all(bytes).map_err(|e| failed(&e))
    }

    fn finish(self) -> Result<Revision, ArchiveError> {
        self.file.sync_all().map_err(|e| failed(&e))?;
        // So that its name is there as well after a power cut.
        File::open(&self.folder).and_then(|f| f.sync_all()).map_err(|e| failed(&e))?;
        let made = self.file.metadata().map_err(|e| failed(&e))?;
        Ok(Revision { size: made.len(), modified: made.mtime() })
    }
}
