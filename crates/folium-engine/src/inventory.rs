//! A read-only inventory of a drive that already holds media (ADR 006).
//!
//! It learns what is there. It has no way to write to the drive, and it never
//! concludes that a file is gone unless it saw everything around it.

use crate::ports::{ArchiveError, CatalogError, Revision};
use alloc::{boxed::Box, string::String, vec, vec::Vec};
use folium_domain::{ContentDigest, ContentHasher, MediaFacts, MediaKind, VolumeId, read_facts};

const PAGE: usize = 1000;
const CHUNK: usize = 1 << 20;

/// Something found on the drive.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DriveEntry {
    /// Path from the top of the volume, separated by `/`.
    pub path: String,
    /// The file as it is now, or why this file or folder could not be examined.
    pub found: Result<Revision, String>,
}

/// Read-only access to a drive. Every call names the expected volume, and fails
/// with `WrongVolume` or `Unavailable` if that is not what is mounted.
pub trait DriveReader {
    /// Up to `limit` entries after a path, ordered by the bytes of the path. An
    /// empty answer means that the end was reached, never that something failed.
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError>;
    /// Fills as much of `buffer` as possible. Zero means the end of the file.
    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError>;
}

/// A scan that is open in the catalog.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OpenScan {
    /// Catalog identifier.
    pub id: i64,
    /// Everything up to and including this path is already recorded.
    pub after: Option<String>,
}

/// What the catalog knows about a path on the drive.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Known {
    /// Nothing.
    New,
    /// A copy with verified content, and the revision it had when last read.
    Verified(Option<Revision>),
    /// A copy Folium did not finish or could not verify. Never a photo by itself.
    Incomplete,
}

/// What the scan learned about one entry.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Finding {
    /// It looks the same as when it was last read. It was not read again.
    Unchanged,
    /// It was read in full. The facts are what it says about itself.
    Read(Revision, ContentDigest, Box<MediaFacts>),
    /// It is an unfinished or damaged copy that Folium already keeps track of.
    Incomplete,
    /// It is not a type Folium catalogs. It was not read.
    OtherType,
    /// It could not be examined, for this reason.
    Unreadable(String),
}

/// Durable memory for a scan. Every method commits before it returns.
pub trait ScanStore {
    /// Continues the volume's unfinished scan, or starts one.
    fn open_scan(&mut self, volume: &VolumeId) -> Result<OpenScan, CatalogError>;
    /// What is known about a path.
    fn known(&self, volume: &VolumeId, path: &str) -> Result<Known, CatalogError>;
    /// Records one finding and moves the scan past it.
    fn record(&mut self, scan: i64, path: &str, finding: &Finding) -> Result<(), CatalogError>;
    /// Ends a scan that reached the end of the drive. Copies that it should have
    /// met and did not are marked missing. Nothing is forgotten.
    fn complete_scan(&mut self, scan: i64) -> Result<ScanEnd, CatalogError>;
}

/// How a scan ended.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ScanEnd {
    /// Everything the drive showed was examined.
    Complete,
    /// The drive showed nothing, although it should hold files. That is more
    /// likely an empty mount folder than an empty drive, so nothing is concluded.
    LooksEmpty,
    /// Stopped by the caller. The next scan continues.
    Stopped,
    /// The drive went away or could not be listed. The next scan continues.
    Drive(ArchiveError),
}

/// Examines a drive until its end, a failure, or `stop`. Unless `read_all` is
/// set, files that look unchanged are not read again.
pub fn scan(
    drive: &mut impl DriveReader,
    store: &mut impl ScanStore,
    volume: &VolumeId,
    read_all: bool,
    mut stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let OpenScan { id, mut after } = store.open_scan(volume)?;
    let mut buffer = vec![0; CHUNK];
    loop {
        let page = match drive.list(volume, after.as_deref(), PAGE) {
            Ok(page) => page,
            Err(error) => return Ok(ScanEnd::Drive(error)),
        };
        if page.is_empty() {
            return store.complete_scan(id);
        }
        for DriveEntry { path, found } in page {
            let finding = match (found, store.known(volume, &path)?) {
                (Err(reason), _) => Finding::Unreadable(reason),
                (Ok(_), Known::Incomplete) => Finding::Incomplete,
                (Ok(now), Known::Verified(Some(before))) if now == before && !read_all => {
                    Finding::Unchanged
                }
                // A known copy is examined whatever its name says.
                (Ok(_), Known::New) if MediaKind::of(&path) == MediaKind::Unrecognised => {
                    Finding::OtherType
                }
                (Ok(now), _) => {
                    match read_file(drive, volume, &path, now, &mut buffer, &mut stop) {
                        Ok(finding) => finding,
                        Err(end) => return Ok(end),
                    }
                }
            };
            store.record(id, &path, &finding)?;
            after = Some(path);
            if stop() {
                return Ok(ScanEnd::Stopped);
            }
        }
    }
}

/// Reads one file in full. An error ends the scan, and the file is met again by
/// the next one.
fn read_file(
    drive: &mut impl DriveReader,
    volume: &VolumeId,
    path: &str,
    now: Revision,
    buffer: &mut [u8],
    stop: &mut impl FnMut() -> bool,
) -> Result<Finding, ScanEnd> {
    let failed = |error| match error {
        gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume) => Err(ScanEnd::Drive(gone)),
        ArchiveError::Failed(why) => Ok(Finding::Unreadable(why)),
        _ => Ok(Finding::Unreadable("it could not be read".into())),
    };
    let mut hasher = ContentHasher::default();
    let mut offset = 0;
    loop {
        if stop() {
            return Err(ScanEnd::Stopped);
        }
        match drive.read_at(volume, path, offset, buffer) {
            Ok(0) if offset == now.size => break,
            Ok(read) if read > 0 && offset + read as u64 <= now.size => {
                hasher.update(&buffer[..read]);
                offset += read as u64;
            }
            Ok(_) => return Ok(Finding::Unreadable("it changed while read".into())),
            Err(error) => return failed(error),
        }
    }
    match read_facts(now.size, |at, part| drive.read_at(volume, path, at, part)) {
        Ok(facts) => Ok(Finding::Read(now, hasher.finish(), Box::new(facts))),
        Err(error) => failed(error),
    }
}
