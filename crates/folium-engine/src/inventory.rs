//! What the archive drive really holds (ADR 018).
//!
//! A look lists the names, sizes and dates on a drive and reads nothing. Files
//! are read one by one, when a question depends on their content. Neither has a
//! way to write to the drive, and a look concludes that a file is gone only if
//! it saw everything around it.

use crate::ports::{ArchiveError, Asset, CatalogError, Revision};
use alloc::{boxed::Box, string::String, vec, vec::Vec};
use folium_domain::{ContentDigest, ContentHasher, Located, MediaFacts, VolumeId, read_facts};

pub(crate) const PAGE: usize = 1000;
const CHUNK: usize = 1 << 20;
/// Files of one size are told apart by this many bytes, if they differ in them.
const HEAD: u64 = 1 << 20;

/// Something found on the drive.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DriveEntry {
    /// Path from the top of the archive, separated by `/`.
    pub path: String,
    /// The file as it is now, or why this file or folder could not be examined.
    pub found: Result<Revision, String>,
}

/// Read-only access to a drive. Every call names the expected volume, and fails
/// with `WrongVolume` or `Unavailable` if that is not what is mounted.
///
/// Paths start where the paths of `ArchiveVolume` start. A file that `create_new`
/// made is listed under the very path that was asked for, whatever the drive does
/// to capitals and accents.
pub trait DriveReader {
    /// Up to `limit` entries after a path, ordered by the bytes of the path. An
    /// empty answer means that the end was reached, never that something failed.
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError>;
    /// The file as it is now. `NotFound` if there is none.
    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError>;
    /// Fills as much of `buffer` as possible. Zero means the end of the file.
    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError>;
}

/// The digest of a file and of its first part.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Content {
    /// Digest of all bytes.
    pub digest: ContentDigest,
    /// Digest of the first mebibyte, or of all bytes if there are fewer.
    pub head: ContentDigest,
}

/// Digests a file and its first part in one pass.
#[derive(Clone, Default)]
pub(crate) struct ContentReader {
    hasher: ContentHasher,
    offset: u64,
    head: Option<ContentDigest>,
}

impl ContentReader {
    pub(crate) fn offset(&self) -> u64 {
        self.offset
    }

    pub(crate) fn update(&mut self, bytes: &[u8]) {
        let left = usize::try_from(HEAD.saturating_sub(self.offset)).unwrap_or(usize::MAX);
        let (head, rest) = bytes.split_at(left.min(bytes.len()));
        self.hasher.update(head);
        self.offset += head.len() as u64;
        if self.offset == HEAD && self.head.is_none() {
            self.head = Some(self.hasher.clone().finish());
        }
        self.hasher.update(rest);
        self.offset += rest.len() as u64;
    }

    pub(crate) fn finish(self) -> Content {
        let digest = self.hasher.finish();
        Content { digest, head: self.head.unwrap_or(digest) }
    }
}

/// A media file on the drive.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DriveFile {
    /// Path from the top of the archive.
    pub path: String,
    /// The file as it was listed.
    pub revision: Revision,
}

/// Which files to read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wanted {
    /// Known copies that changed, and files that may be a lost copy under another
    /// name.
    Doubtful,
    /// Files that hold this content, or may hold it, and were not read since the
    /// look began.
    Like(Asset, u64, ContentDigest),
}

/// What reading a file showed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Finding {
    /// It was read in full. The facts are what it says about itself.
    Read(Content, Box<MediaFacts>),
    /// Its first part has this digest, which is not the one that was wanted.
    Different(ContentDigest),
    /// It could not be read, for this reason.
    Unreadable(String),
    /// It is not there any more, or not the file that was listed.
    Gone,
}

/// If one look loses more known copies than this, Folium asks before it writes.
pub(crate) const MANY: u64 = 20;

/// Something about the drive that only the photographer can judge. Nothing is
/// written until then.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Question {
    /// The drive shows no file at all, although it should hold some. That is more
    /// likely an empty mount folder than an empty drive, so nothing may be written.
    /// The only answer is to look again.
    LooksEmpty,
    /// The drive is there and cannot be listed. The only answer is to look again.
    CannotList,
    /// This many known copies are lost at once: gone, unreadable, or with other
    /// content. The drive may be damaged.
    ManyGone(u64),
    /// This many files or folders cannot be examined. Photos may be in them.
    Closed(u64),
}

/// Durable memory of what a drive showed. Every method commits before it returns.
pub trait DriveStore {
    /// Starts a look at a drive, from the top.
    fn open_look(&mut self, volume: &VolumeId) -> Result<i64, CatalogError>;
    /// Records what one page of the listing showed.
    fn record_listing(&mut self, look: i64, page: &[DriveEntry]) -> Result<(), CatalogError>;
    /// Ends a look that reached the end. Copies that it should have met and did not
    /// are marked missing, and those that changed no longer count. Nothing is
    /// forgotten. A drive that looks empty concludes nothing and returns `false`.
    fn complete_look(&mut self, look: i64) -> Result<bool, CatalogError>;
    /// How many copies the worst look at this drive lost, not counting those whose
    /// content was found elsewhere on it, or that were let go.
    fn lost_at_once(&self, look: i64) -> Result<u64, CatalogError>;
    /// Records that the photographer knows of these losses and says: go on.
    fn let_go(&mut self, look: i64) -> Result<(), CatalogError>;
    /// How many places the look could not examine.
    fn closed_places(&self, look: i64) -> Result<u64, CatalogError>;
    /// The next file to read among those that the look showed.
    fn next_unread(&self, look: i64, wanted: &Wanted) -> Result<Option<DriveFile>, CatalogError>;
    /// The next media file whose content is not known, after another one. The smallest come
    /// first, so that a long video does not keep the photos waiting.
    fn next_unknown(
        &self,
        look: i64,
        after: Option<&DriveFile>,
    ) -> Result<Option<DriveFile>, CatalogError>;
    /// Records what reading showed, if the file is still the one that was listed.
    /// `proves` says that it was read for a photo that somebody may erase elsewhere.
    fn record_read(
        &mut self,
        look: i64,
        file: &DriveFile,
        finding: &Finding,
        proves: bool,
    ) -> Result<(), CatalogError>;
    /// A copy of an asset that was read for this since the look began, and was right.
    fn proven_copy(&self, look: i64, asset: &Asset) -> Result<Option<DriveFile>, CatalogError>;
}

/// The part of the catalog that knows where files were taken (ADR 025).
pub trait PositionStore {
    /// Some files on the drive that were never read for where they were taken, or only by an
    /// older Folium, after another one.
    fn next_unplaced(
        &self,
        look: i64,
        after: Option<&UnplacedFile>,
    ) -> Result<Vec<UnplacedFile>, CatalogError>;
    /// Records where these files say that they were taken, and nothing else about them.
    fn record_located(&mut self, files: &[(UnplacedFile, Located)]) -> Result<(), CatalogError>;
}

/// A file with a place in the catalog that has yet to be read for where it was taken.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UnplacedFile {
    /// Which asset of the catalog it is.
    pub asset: i64,
    /// The version of the reader that tried last, or 0.
    pub reader: u32,
    /// A copy of it.
    pub file: DriveFile,
}

/// Whether a file is still there, with the size and date it had, and reaches as far as it did.
/// Reads one byte.
pub(crate) fn is_there(
    drive: &mut impl DriveReader,
    volume: &VolumeId,
    file: &DriveFile,
) -> Result<bool, ArchiveError> {
    match drive.revision(volume, &file.path) {
        Ok(now) if now == file.revision => {}
        Err(gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume)) => return Err(gone),
        _ => return Ok(false),
    }
    let last = file.revision.size.saturating_sub(1);
    match drive.read_at(volume, &file.path, last, &mut [0]) {
        Ok(read) => Ok(read > 0 || file.revision.size == 0),
        Err(gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume)) => Err(gone),
        Err(_) => Ok(false),
    }
}

/// A file on its way through the hasher.
pub(crate) struct FileRead {
    pub(crate) file: DriveFile,
    content: ContentReader,
    /// Stop after the first part if it is not this.
    head: Option<ContentDigest>,
}

impl FileRead {
    /// `head` is the digest of the first part that it has to have to be of interest.
    pub(crate) fn new(file: DriveFile, head: Option<ContentDigest>) -> Self {
        Self { file, content: ContentReader::default(), head }
    }

    /// Reads one chunk. `None` means that there is more. An error means that the
    /// drive went away, which says nothing about the file.
    pub(crate) fn step(
        &mut self,
        drive: &mut impl DriveReader,
        volume: &VolumeId,
        buffer: &mut [u8],
    ) -> Result<Option<Finding>, ArchiveError> {
        let DriveFile { path, revision } = &self.file;
        let failed = |error| match error {
            gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume) => Err(gone),
            ArchiveError::Failed(why) => Ok(Some(Finding::Unreadable(why))),
            ArchiveError::NotFound => Ok(Some(Finding::Gone)),
            _ => Ok(Some(Finding::Unreadable("it could not be read".into()))),
        };
        let offset = self.content.offset();
        match drive.read_at(volume, path, offset, buffer) {
            Ok(0) if offset == revision.size => {}
            Ok(read) if read > 0 && offset + read as u64 <= revision.size => {
                self.content.update(&buffer[..read]);
                return Ok(match (self.head, self.content.head) {
                    (Some(wanted), Some(head)) if head != wanted => Some(Finding::Different(head)),
                    _ => None,
                });
            }
            // It is not as long as it was. If the drive still says that it is, it is damaged.
            Ok(_) => {
                return match drive.revision(volume, path) {
                    Ok(now) if now == *revision => {
                        Ok(Some(Finding::Unreadable("the drive did not give all of it".into())))
                    }
                    Ok(_) => Ok(Some(Finding::Gone)),
                    Err(error) => failed(error),
                };
            }
            Err(error) => return failed(error),
        }
        let facts = read_facts(revision.size, |at, part| drive.read_at(volume, path, at, part));
        match (facts, drive.revision(volume, path)) {
            // Reading can take long. Somebody may have written into it meanwhile.
            (_, Ok(now)) if now != *revision => Ok(Some(Finding::Gone)),
            (Err(error), _) | (_, Err(error)) => failed(error),
            (Ok(facts), _) => {
                let content = core::mem::take(&mut self.content).finish();
                Ok(Some(Finding::Read(content, Box::new(facts))))
            }
        }
    }
}

/// How a look at a drive ended, or the reading that follows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ScanEnd {
    /// Everything on the drive was listed, in this look.
    Listed(i64),
    /// Everything the look has shown was read, or says why not.
    Complete,
    /// The drive showed nothing, although it should hold files. That is more
    /// likely an empty mount folder than an empty drive, so nothing is concluded.
    LooksEmpty,
    /// Stopped by the caller. What was read stays known.
    Stopped,
    /// The drive went away or could not be listed. What was read stays known.
    Drive(ArchiveError),
}

/// Lists a drive to its end, and concludes what is known, new or gone. It reads no file. `stop`
/// has to say yes when the drive was unplugged in between, because a look is good for one
/// connection.
pub fn scan(
    drive: &mut impl DriveReader,
    store: &mut impl DriveStore,
    volume: &VolumeId,
    mut stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let mut open = None;
    let mut after: Option<String> = None;
    let look = loop {
        let page = match drive.list(volume, after.as_deref(), PAGE) {
            Ok(page) => page,
            Err(error) => return Ok(ScanEnd::Drive(error)),
        };
        if stop() {
            return Ok(ScanEnd::Stopped);
        }
        // A drive that cannot be listed at all leaves the last look as it is.
        let look = match open {
            Some(look) => look,
            None => *open.insert(store.open_look(volume)?),
        };
        let Some(last) = page.last() else { break look };
        after = Some(last.path.clone());
        store.record_listing(look, &page)?;
    };
    if !store.complete_look(look)? {
        return Ok(ScanEnd::LooksEmpty);
    }
    Ok(ScanEnd::Listed(look))
}

/// Reads every media file that a look has shown and that is not known. `stop` is asked before
/// each piece and before anything is recorded. It may take its time to answer.
pub fn read_rest<S: DriveStore>(
    drive: &mut impl DriveReader,
    store: &mut S,
    volume: &VolumeId,
    look: i64,
    stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let next = |store: &S, last: Option<&DriveFile>| store.next_unknown(look, last);
    read_each(drive, store, volume, (look, false), next, stop)
}

/// Reads these files in full, although it is known what they hold, so that it is known once more.
pub fn read_again<S: DriveStore>(
    drive: &mut impl DriveReader,
    store: &mut S,
    volume: &VolumeId,
    look: i64,
    files: Vec<DriveFile>,
    stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let mut files = files.into_iter();
    read_each(drive, store, volume, (look, true), |_, _| Ok(files.next()), stop)
}

/// Reads from known files where they were taken, for a catalog from before Folium asked. It
/// concludes nothing else, whatever it meets: not even that a copy cannot be read. A file that
/// changed is left to the next look.
pub fn read_positions(
    drive: &mut impl DriveReader,
    store: &mut impl PositionStore,
    volume: &VolumeId,
    look: i64,
    mut stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let mut last = None;
    loop {
        let files = store.next_unplaced(look, last.as_ref())?;
        let Some(end) = files.last() else { return Ok(ScanEnd::Complete) };
        last = Some(end.clone());
        let mut found = Vec::new();
        let mut early = None;
        for file in files {
            if stop() {
                early = Some(ScanEnd::Stopped);
                break;
            }
            match read_position(drive, volume, &file.file) {
                Ok(Some(located)) => found.push((file, located)),
                Ok(None) => {}
                Err(gone) => {
                    early = Some(ScanEnd::Drive(gone));
                    break;
                }
            }
        }
        // They were right when they were read, also if the drive has left since.
        store.record_located(&found)?;
        if let Some(end) = early {
            return Ok(end);
        }
    }
}

/// `None` if the file is not the one that was listed. An error means that the drive went away.
fn read_position(
    drive: &mut impl DriveReader,
    volume: &VolumeId,
    DriveFile { path, revision }: &DriveFile,
) -> Result<Option<Located>, ArchiveError> {
    let is_same = |drive: &mut _| match DriveReader::revision(drive, volume, path) {
        Ok(now) => Ok(now == *revision),
        Err(gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume)) => Err(gone),
        Err(_) => Ok(false),
    };
    if !is_same(drive)? {
        return Ok(None);
    }
    let located = match read_facts(revision.size, |at, part| drive.read_at(volume, path, at, part))
    {
        Ok(facts) => facts.located,
        Err(gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume)) => return Err(gone),
        Err(_) => Located::Unclear,
    };
    Ok(is_same(drive)?.then_some(located))
}

fn read_each<S: DriveStore>(
    drive: &mut impl DriveReader,
    store: &mut S,
    volume: &VolumeId,
    (look, proves): (i64, bool),
    mut next: impl FnMut(&S, Option<&DriveFile>) -> Result<Option<DriveFile>, CatalogError>,
    mut stop: impl FnMut() -> bool,
) -> Result<ScanEnd, CatalogError> {
    let mut buffer = vec![0; CHUNK];
    let mut last = None;
    while let Some(file) = next(store, last.as_ref())? {
        let mut read = FileRead::new(file, None);
        let mut finding = None;
        while finding.is_none() {
            if stop() {
                return Ok(ScanEnd::Stopped);
            }
            finding = match read.step(drive, volume, &mut buffer) {
                Ok(finding) => finding,
                Err(error) => return Ok(ScanEnd::Drive(error)),
            };
        }
        if stop() {
            return Ok(ScanEnd::Stopped);
        }
        if let Some(finding) = finding {
            store.record_read(look, &read.file, &finding, proves)?;
        }
        last = Some(read.file);
    }
    Ok(ScanEnd::Complete)
}
