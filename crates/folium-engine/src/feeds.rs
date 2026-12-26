//! Sources that keep delivering: a cloud drive, export folders, selections.
//!
//! The photographer connects a source once, and its files then join the same
//! queue as a card's (ADR 006). A camera card can never be a feed. It has its own
//! port, and only the consent desk can open that.
//!
//! What a source says is recorded as said. A source that stops, forgets a file or
//! delivers half of something leaves a visible gap. It never removes anything.

use crate::ports::{CatalogError, Revision, SourceError, SourceStream};
use crate::{BatchItem, SourceEntry};
use alloc::{string::String, vec::Vec};
use core::convert::Infallible;
use folium_domain::{CaptureTime, ItemId, VolumeId};

/// Identifies a connected source, such as one account or one export folder.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct FeedId(pub String);

/// How much a source can show, whatever it delivers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FeedScope {
    /// The source lists everything it holds, so a full round says what is gone.
    Whole,
    /// Exports, deliveries and selections. What they leave out stays unknown.
    Partial,
}

/// A file as a source lists it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedEntry {
    /// The source's own name for the file. It survives renames.
    pub remote: String,
    /// Path to show, unique within the source.
    pub path: ItemId,
    /// Size and modification time.
    pub revision: Revision,
    /// Local capture time, if the source states one.
    pub captured: Option<CaptureTime>,
    /// The path of a file that belongs with this one by the source's own record,
    /// such as the motion of a Live Photo.
    pub companion: Option<ItemId>,
    /// Anything else worth keeping about where it came from, such as the text of
    /// an export's sidecar. Stored, never interpreted.
    pub provenance: Option<String>,
}

/// One change in a source.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FeedChange {
    /// A file is there, new or changed or as before.
    Present(FeedEntry),
    /// A file is there, but the source gives only a reduced version of it. The
    /// original is a gap, and the version is not fetched in its place.
    Withheld(FeedEntry, String),
    /// The source no longer has a file.
    Gone(String),
}

/// A numbered part of a larger delivery.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeliveryPart {
    /// Name shared by all its parts.
    pub delivery: String,
    /// This part, from one.
    pub part: u32,
    /// How many there are.
    pub of: u32,
}

/// One page of a source's listing.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FeedPage {
    /// What changed.
    pub changes: Vec<FeedChange>,
    /// The delivery parts that this page came from.
    pub parts: Vec<DeliveryPart>,
    /// Where to continue. It is stored together with the changes.
    pub cursor: String,
    /// Whether another page is waiting. Otherwise the source is up to date.
    pub more: bool,
}

/// Why a source could not be listed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FeedError {
    /// It cannot be reached, asks to wait, or access was withdrawn.
    Unavailable(String),
    /// The cursor is no longer accepted. The listing starts again from the top.
    CursorExpired,
}

/// Read-only access to connected sources.
pub trait FeedSource {
    /// An open file.
    type Stream: SourceStream;
    /// The page after a cursor, or the first page of a full listing.
    fn page(&mut self, feed: &FeedId, cursor: Option<&str>) -> Result<FeedPage, FeedError>;
    /// Opens one file by the source's own name. The entry describes the file that
    /// was actually opened.
    fn open(
        &mut self,
        feed: &FeedId,
        remote: &str,
    ) -> Result<(SourceEntry, Self::Stream), SourceError>;
}

/// For an engine without connected sources.
#[derive(Clone, Copy, Debug, Default)]
pub struct NoFeeds;

impl SourceStream for Infallible {
    fn read_at(&mut self, _: u64, _: &mut [u8]) -> Result<usize, SourceError> {
        match *self {}
    }
}

impl FeedSource for NoFeeds {
    type Stream = Infallible;

    fn page(&mut self, _: &FeedId, _: Option<&str>) -> Result<FeedPage, FeedError> {
        Err(FeedError::Unavailable("no sources are connected".into()))
    }

    fn open(&mut self, _: &FeedId, _: &str) -> Result<(SourceEntry, Infallible), SourceError> {
        Err(SourceError::Gone)
    }
}

/// What is stored about a connected source's listing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedState {
    /// Which source.
    pub feed: FeedId,
    /// Where its listing continues, or `None` for the top.
    pub cursor: Option<String>,
}

/// A file waiting to be fetched from a source.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedItem {
    /// Which source.
    pub feed: FeedId,
    /// The source's own name for it.
    pub remote: String,
    /// Its place in the queue.
    pub item: BatchItem,
}

/// Durable memory for connected sources. Every method commits before it returns.
pub trait FeedStore {
    /// Connected sources whose listing should be continued now.
    fn feeds_to_list(&self) -> Result<Vec<FeedState>, CatalogError>;
    /// Stores one page: the queue entries for new and changed files, what is gone,
    /// and the cursor. All of it or none of it.
    fn record_page(&mut self, feed: &FeedId, page: &FeedPage) -> Result<(), CatalogError>;
    /// Sets a source aside until it is checked again. Its files keep waiting.
    fn feed_failed(&mut self, feed: &FeedId, why: &str) -> Result<(), CatalogError>;
    /// Starts a source's listing again from the top, keeping all it said before.
    fn restart_feed(&mut self, feed: &FeedId) -> Result<(), CatalogError>;
    /// Asks every connected source for news, and clears earlier failures.
    fn check_feeds(&mut self) -> Result<(), CatalogError>;
    /// The next file to fetch from a source that is not set aside.
    fn next_feed_item(&self) -> Result<Option<FeedItem>, CatalogError>;
    /// Queues files again whose copy on the archive no longer counts, if a connected
    /// source has them. Each version of a file gets one attempt for each loss.
    fn queue_lost(&mut self, archive: &VolumeId) -> Result<usize, CatalogError>;
}
