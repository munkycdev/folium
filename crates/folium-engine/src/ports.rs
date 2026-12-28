//! What the engine needs from the outside world.
//!
//! No port can delete, replace or truncate a file, and the source port cannot write. One, in
//! `moves`, can give a file on the archive drive another place, for the two moves of ADR 020. An adapter that needs more than this does not fit.

use alloc::{string::String, vec::Vec};
use core::fmt;
use folium_domain::{
    ArchivePath, CaptureTime, CardId, ContentDigest, ExportName, ItemId, ListingPass, MediaFacts,
    MediaKind, ReadPass, VolumeId,
};

/// A file as its source describes it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SourceEntry {
    /// Path on the card.
    pub item: ItemId,
    /// Size and modification time, used to notice that a file changed.
    pub revision: Revision,
    /// Capture time, if the source could establish one.
    pub captured: Option<CaptureTime>,
}

/// Cheap evidence that a file is still the one that was approved. It can show
/// that a file changed. It never shows that two files are the same.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Revision {
    /// Length in bytes.
    pub size: u64,
    /// Modification time in the source's own units.
    pub modified: i64,
}

/// Why a card could not be read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SourceError {
    /// The card is no longer connected.
    Gone,
    /// The card is there, but not this file.
    NotFound,
    /// The card or file could not be read.
    Unreadable(String),
}

/// Read-only access to camera cards. Every access consumes a pass that only the
/// photographer's decision can produce.
pub trait CardSource {
    /// An open file.
    type Stream: SourceStream;
    /// Lists the files on the card.
    fn list(&mut self, pass: ListingPass) -> Result<Vec<SourceEntry>, SourceError>;
    /// Opens one file. The entry describes the file that was actually opened.
    fn open(&mut self, pass: ReadPass) -> Result<(SourceEntry, Self::Stream), SourceError>;
}

/// An open source file. It can be read twice, so one open covers both the
/// comparison and the copy.
pub trait SourceStream {
    /// Fills as much of `buffer` as possible. Zero means the end of the file.
    fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize, SourceError>;
}

/// Why the archive could not do something.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ArchiveError {
    /// No volume is mounted, or it went away.
    Unavailable,
    /// A volume is mounted, but it is not the designated one.
    WrongVolume,
    /// A file already has that name. It was not touched.
    Exists,
    /// There is no room left.
    Full,
    /// There is no such file.
    NotFound,
    /// Anything else.
    Failed(String),
}

/// The archive writer. It can create new files and read them back.
pub trait ArchiveVolume {
    /// A file being created.
    type File: NewFile;
    /// The identity of the volume mounted right now.
    fn mounted(&mut self) -> Option<VolumeId>;
    /// Bytes available.
    fn free_space(&mut self) -> Result<u64, ArchiveError>;
    /// Creates a file that must not exist. The adapter checks `volume` against
    /// the mounted volume as part of the same operation.
    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<Self::File, ArchiveError>;
    /// Reads a stored file from the device and returns the digest of its bytes.
    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError>;
}

/// A folder that the photographer picked for an export. New files can be made in it, and they can be
/// read back. There is no way to open, change, rename or remove one.
pub trait ExportFolder {
    /// A file being created.
    type File: NewFile;
    /// Creates a file that must not exist. The adapter makes sure, as part of the same operation,
    /// that the folder is still the one that was picked.
    fn create_new(&mut self, name: &ExportName) -> Result<Self::File, ArchiveError>;
    /// Reads a file that was just made and returns the digest of its bytes.
    fn read_back(&mut self, name: &ExportName) -> Result<ContentDigest, ArchiveError>;
}

/// A file this process has just created. Dropping it keeps whatever was written.
pub trait NewFile {
    /// Adds bytes at the end.
    fn append(&mut self, bytes: &[u8]) -> Result<(), ArchiveError>;
    /// Makes the bytes durable and closes the file. Returns it as a listing shows it.
    fn finish(self) -> Result<Revision, ArchiveError>;
}

/// The catalog could not be read or saved. Work stops rather than continue
/// without a durable record.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CatalogError(pub String);

impl fmt::Display for CatalogError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "catalog: {}", self.0)
    }
}

impl core::error::Error for CatalogError {}

/// What the photographer approved.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BatchScope {
    /// Everything on the card when the batch was inventoried.
    Everything,
    /// Named items.
    Selection,
}

/// A stored batch.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Batch {
    /// Catalog identifier.
    pub id: i64,
    /// What was approved.
    pub scope: BatchScope,
}

/// Why an item needs the photographer. The stored bytes are always kept.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Attention {
    /// The archive returned different bytes from those on the card.
    ChecksumMismatch,
    /// The file on the card is not the one that was approved.
    SourceChanged,
    /// The file is no longer on the card.
    SourceMissing,
    /// The card could not be read.
    SourceUnreadable,
    /// The archive reported an error other than being full or absent.
    ArchiveFailed,
    /// The file's name cannot be stored on the archive.
    UnusableName,
}

/// How far an item has come.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ItemState {
    /// Not started, or started and safe to start again.
    Pending,
    /// Bytes are being written.
    Copying,
    /// Written, not yet read back.
    AwaitingVerification,
    /// A new copy was written and read back.
    Verified,
    /// The archive already held a verified copy of the same bytes.
    AlreadyArchived,
    /// Stopped for a reason.
    NeedsAttention(Attention),
    /// Listed, but not a type Folium imports.
    Unrecognised,
    /// A newer entry stands for this file: the same path, or a newer revision.
    Superseded,
}

/// An item to put into a batch.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewItem {
    /// Path on the card.
    pub item: ItemId,
    /// The revision that was approved, when known.
    pub revision: Option<Revision>,
    /// Capture time, when known.
    pub captured: Option<CaptureTime>,
    /// Kind by extension.
    pub kind: MediaKind,
    /// `Pending`, or `Unrecognised` for a file to report and leave alone.
    pub state: ItemState,
}

/// A stored batch item.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BatchItem {
    /// Catalog identifier.
    pub id: i64,
    /// Path on the card.
    pub item: ItemId,
    /// The approved revision, when known.
    pub revision: Option<Revision>,
    /// Capture time, when known.
    pub captured: Option<CaptureTime>,
    /// Progress.
    pub state: ItemState,
    /// What it held when this batch first read it.
    pub seen: Option<ContentDigest>,
    /// What this batch or an earlier one read there, so that there is a photo to show.
    pub known: Option<ContentDigest>,
}

/// A distinct file, by content (ADR 002).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Asset {
    /// Catalog identifier.
    pub id: i64,
    /// Digest of the original bytes.
    pub digest: ContentDigest,
}

/// What happened to one attempt at creating an archive file.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CopyState {
    /// Recorded before the file is created, so a crash leaves a trace.
    Planned,
    /// The file exists and is being written.
    Copying,
    /// Every byte was written.
    Written,
    /// Read back and identical to the source.
    Verified,
    /// Stopped early. The partial file is kept.
    Interrupted,
    /// Read back and different. The file is kept.
    Damaged,
    /// The name was taken by a file with other content.
    NameTaken,
    /// The name was taken by an identical file, which now counts as the copy.
    FoundIdentical,
    /// The file never came to exist.
    NeverCreated,
}

/// An attempt that a restart or a disconnection left open.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OpenCopy {
    /// Catalog identifier.
    pub id: i64,
    /// Where the file is, if it exists.
    pub path: ArchivePath,
    /// The expected content.
    pub digest: ContentDigest,
    /// Whether all bytes were known to be written.
    pub written: bool,
    /// The batch item it belongs to.
    pub item: BatchItem,
}

/// A photo with a companion.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Beside {
    /// The photo itself, if its content is known.
    pub asset: Option<i64>,
    /// How it is called where both came from.
    pub name: String,
    /// When it was taken, if known.
    pub captured: Option<CaptureTime>,
    /// Where Folium put it on the drive.
    pub place: Option<ArchivePath>,
}

/// Durable memory. Every method commits before it returns.
pub trait Catalog {
    /// Creates a batch for a card. The items may follow later.
    fn create_batch(
        &mut self,
        card: &CardId,
        label: &str,
        scope: BatchScope,
    ) -> Result<i64, CatalogError>;
    /// Stores the final list of items, all or nothing. Items of earlier batches
    /// from this card that never started are superseded where the path is listed
    /// again.
    fn set_inventory(&mut self, batch: i64, items: &[NewItem]) -> Result<(), CatalogError>;
    /// The most recent batch for a card.
    fn latest_batch(&self, card: &CardId) -> Result<Option<Batch>, CatalogError>;
    /// The most recent batch for a card with approved items still outstanding.
    fn unfinished_batch(&self, card: &CardId) -> Result<Option<Batch>, CatalogError>;
    /// Every item in a batch, in card order.
    fn items(&self, batch: i64) -> Result<Vec<BatchItem>, CatalogError>;
    /// The next pending item. Companions come last, so that they can lie beside their photo.
    fn next_pending(&self, batch: i64) -> Result<Option<BatchItem>, CatalogError>;
    /// The next pending item whose content nobody knows yet, neither from this batch nor
    /// from an earlier one that read the same path, size and date.
    fn next_unseen(&self, batch: i64) -> Result<Option<BatchItem>, CatalogError>;
    /// Records which revision an item turned out to have. One that was read may get
    /// another date, because its content can be compared.
    fn pin_revision(&mut self, item: i64, revision: Revision) -> Result<(), CatalogError>;
    /// Records the content seen at a card path, with what the file says about
    /// itself, and returns its asset. Seeing the same revision again adds nothing.
    fn observe(
        &mut self,
        item: &BatchItem,
        digest: ContentDigest,
        facts: &MediaFacts,
    ) -> Result<Asset, CatalogError>;
    /// The photo or video that a companion belongs to by its name: from the same import, or
    /// from the same folder of the source it came from. `None` if there is none.
    fn photo_of(&self, item: &BatchItem, volume: &VolumeId)
    -> Result<Option<Beside>, CatalogError>;
    /// Whether a name on the drive says that it belongs to a photo there other than this one.
    fn is_beside_another(
        &self,
        volume: &VolumeId,
        path: &ArchivePath,
        photo: Option<i64>,
    ) -> Result<bool, CatalogError>;
    /// Whether settings lie on the drive that would look as if they belonged to a photo of this
    /// name, while there is no such photo.
    fn has_other_companions(
        &self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<bool, CatalogError>;
    /// A copy of an asset that was written in full and never read back.
    fn unread_copy(
        &self,
        volume: &VolumeId,
        asset: &Asset,
    ) -> Result<Option<(i64, ArchivePath)>, CatalogError>;
    /// Whether a file is known to be at this path. The name of a lost copy is free.
    fn path_known(&self, volume: &VolumeId, path: &ArchivePath) -> Result<bool, CatalogError>;
    /// Records the intention to create a file, before creating it.
    fn plan_copy(
        &mut self,
        item: &BatchItem,
        asset: &Asset,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<i64, CatalogError>;
    /// Every byte of a copy is on the drive, which describes the file like this. It
    /// still has to be read back.
    fn written(
        &mut self,
        copy: i64,
        item: &BatchItem,
        revision: Revision,
    ) -> Result<(), CatalogError>;
    /// Moves an attempt and its item on together.
    fn settle(
        &mut self,
        copy: i64,
        copy_state: CopyState,
        item: &BatchItem,
        item_state: ItemState,
    ) -> Result<(), CatalogError>;
    /// Moves an item on when no attempt is involved.
    fn set_item(&mut self, item: &BatchItem, state: ItemState) -> Result<(), CatalogError>;
    /// Attempts on a volume that are neither finished nor given up, except those
    /// whose item waits for the photographer.
    fn open_copies(&self, volume: &VolumeId) -> Result<Vec<OpenCopy>, CatalogError>;
    /// How many files a batch created on the archive, whatever became of them.
    fn files_created(&self, batch: i64) -> Result<u64, CatalogError>;
}
