//! One file on its way from a card or a connected source to the archive.

use crate::feeds::{FeedId, FeedItem, FeedSource, FeedStore};
use crate::inventory::{
    Content, ContentReader, DriveReader, DriveStore, FileRead, Finding, Wanted, is_there,
};
use crate::moves::{DriveMover, MoveStore};
use crate::{Engine, EngineError, Look, Moving, Step, ports::*};
use alloc::boxed::Box;
use folium_domain::{
    ArchivePath, ContentDigest, MediaKind, MountId, archive_candidate, beside, beside_none,
    read_facts,
};

/// Give up looking for a free name after this many tries.
const NAMES: u32 = 10_000;

/// Where a file comes from, which decides what its failure means.
#[derive(Clone)]
pub(crate) enum Origin {
    Card(MountId),
    Feed(FeedId),
}

/// An open file from either kind of source.
pub(crate) enum Opened<S, F> {
    Card(S),
    Feed(F),
}

impl<S: SourceStream, F: SourceStream> SourceStream for Opened<S, F> {
    fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize, SourceError> {
        match self {
            Self::Card(stream) => stream.read_at(offset, buffer),
            Self::Feed(stream) => stream.read_at(offset, buffer),
        }
    }
}

pub(crate) struct Transfer<R, F> {
    origin: Origin,
    item: BatchItem,
    size: u64,
    stream: R,
    content: ContentReader,
    /// Whether it only learns what the file is, because nothing can be copied now.
    ahead: bool,
    phase: Phase<F>,
}

enum Phase<F> {
    /// Reading the card to learn what the file is.
    Comparing,
    /// Reading files on the drive that may be this one.
    Looking { content: Content, asset: Asset, read: Option<Box<FileRead>> },
    /// Reading the card again while writing the archive.
    Copying { copy: i64, digest: ContentDigest, path: ArchivePath, file: F },
}

impl<S, A, C, F> Engine<S, A, C, F>
where
    S: CardSource,
    A: ArchiveVolume + DriveReader + DriveMover,
    C: Catalog + FeedStore + DriveStore + MoveStore,
    F: FeedSource,
{
    pub(crate) fn begin(
        &mut self,
        mount: &MountId,
        item: BatchItem,
        ahead: bool,
    ) -> Result<(), EngineError> {
        let pass = self.desk.read(mount, &item.item)?;
        let origin = Origin::Card(mount.clone());
        match self.source.open(pass) {
            Ok((entry, stream)) => self.examine(origin, item, entry, Opened::Card(stream), ahead),
            Err(error) => self.source_failed(&origin, &item, error),
        }
    }

    pub(crate) fn begin_feed(&mut self, next: FeedItem) -> Result<(), EngineError> {
        let origin = Origin::Feed(next.feed.clone());
        match self.feeds.open(&next.feed, &next.remote) {
            Ok((entry, stream)) => {
                self.examine(origin, next.item, entry, Opened::Feed(stream), false)
            }
            Err(error) => self.source_failed(&origin, &next.item, error),
        }
    }

    fn examine(
        &mut self,
        origin: Origin,
        item: BatchItem,
        entry: SourceEntry,
        stream: Opened<S::Stream, F::Stream>,
        ahead: bool,
    ) -> Result<(), EngineError> {
        // A date alone proves nothing once there is content to compare. A card that stores
        // local times shifts them all on a journey, also those that an earlier import read.
        let comparable = matches!(origin, Origin::Card(_)) && item.known.is_some();
        let same = |approved: Revision| {
            approved == entry.revision || (comparable && approved.size == entry.revision.size)
        };
        if !item.revision.is_none_or(same) {
            let changed = ItemState::NeedsAttention(Attention::SourceChanged);
            return Ok(self.catalog.set_item(&item, changed)?);
        }
        let mut item = item;
        if item.revision != Some(entry.revision) {
            self.catalog.pin_revision(item.id, entry.revision)?;
            if item.revision.is_some() {
                // From now on only that content is the file that was approved.
                item.seen = item.seen.or(item.known);
            }
            item.revision = Some(entry.revision);
        }
        item.captured = item.captured.or(entry.captured);
        self.transfer = Some(Transfer {
            origin,
            size: entry.revision.size,
            item,
            stream,
            content: ContentReader::default(),
            ahead,
            phase: Phase::Comparing,
        });
        Ok(())
    }

    fn source_failed(
        &mut self,
        origin: &Origin,
        item: &BatchItem,
        error: SourceError,
    ) -> Result<(), EngineError> {
        let why = match (error, origin) {
            // The card left before its notification arrived. Ask again later.
            (SourceError::Gone, Origin::Card(mount)) => return self.card_removed(mount),
            // The file keeps its place in the queue until the source is back.
            (SourceError::Gone, Origin::Feed(feed)) => {
                return Ok(self.catalog.feed_failed(feed, "it cannot be reached")?);
            }
            (SourceError::NotFound, _) => Attention::SourceMissing,
            (SourceError::Unreadable(_), _) => Attention::SourceUnreadable,
        };
        Ok(self.catalog.set_item(item, ItemState::NeedsAttention(why))?)
    }

    /// Moves the current transfer on by one chunk or one decision.
    pub(crate) fn advance(&mut self) -> Result<Step, EngineError> {
        let Some(mut t) = self.transfer.take() else { return Ok(Step::Worked) };
        if matches!(t.phase, Phase::Looking { .. }) {
            self.look_for_copy(t)?;
            return Ok(Step::Worked);
        }
        let count = match t.stream.read_at(t.content.offset(), &mut self.buffer) {
            Ok(count) => count,
            Err(error) => {
                let item = t.item.clone();
                let origin = t.origin.clone();
                self.interrupt(t)?;
                self.source_failed(&origin, &item, error)?;
                return Ok(Step::Worked);
            }
        };
        if count == 0 {
            self.end_of_file(t)?;
            return Ok(Step::Worked);
        }
        let bytes = &self.buffer[..count];
        t.content.update(bytes);
        if let Phase::Copying { copy, file, .. } = &mut t.phase
            && let Err(error) = file.append(bytes)
        {
            let copy = *copy;
            self.archive_failed(copy, CopyState::Interrupted, &t.item, error)?;
            return Ok(Step::Worked);
        }
        if matches!(t.phase, Phase::Copying { .. }) && t.content.offset() == t.size {
            // Every byte is written. Needing the card again here could strand a
            // whole file as "interrupted" and lead to a second copy of it.
            self.end_of_file(t)?;
        } else {
            self.transfer = Some(t);
        }
        Ok(Step::Worked)
    }

    fn end_of_file(&mut self, t: Moving<S, A, F>) -> Result<(), EngineError> {
        let Transfer { origin, mut item, size, mut stream, content, ahead, phase } = t;
        let offset = content.offset();
        let content = content.finish();
        let seen = content.digest;
        let changed = ItemState::NeedsAttention(Attention::SourceChanged);
        // A card that gives other content now adds no second photo by itself. A source that
        // Folium follows does, because it is asked for its latest revision.
        let is_card = matches!(origin, Origin::Card(_));
        let differs = is_card && item.seen.is_some_and(|first| first != seen);
        match phase {
            Phase::Comparing if offset != size || differs => {
                Ok(self.catalog.set_item(&item, changed)?)
            }
            Phase::Comparing => {
                let facts = match read_facts(size, |at, buffer| stream.read_at(at, buffer)) {
                    Ok(facts) => facts,
                    Err(error) => return self.source_failed(&origin, &item, error),
                };
                item.captured = item.captured.or(facts.captured);
                let asset = self.catalog.observe(&item, seen, &facts)?;
                if ahead {
                    return Ok(());
                }
                item.seen = Some(seen);
                self.transfer = Some(Transfer {
                    origin,
                    item,
                    size,
                    stream,
                    content: ContentReader::default(),
                    ahead,
                    phase: Phase::Looking { content, asset, read: None },
                });
                Ok(())
            }
            Phase::Looking { .. } => Ok(()),
            Phase::Copying { copy, digest, .. } if seen != digest => {
                // The card gave different bytes the second time.
                Ok(self.catalog.settle(copy, CopyState::Interrupted, &item, changed)?)
            }
            Phase::Copying { copy, digest, path, file } => {
                let revision = match file.finish() {
                    Ok(revision) => revision,
                    Err(error) => {
                        return self.archive_failed(copy, CopyState::Interrupted, &item, error);
                    }
                };
                self.catalog.written(copy, &item, revision)?;
                self.verify(OpenCopy { id: copy, path, digest, written: true, item })
            }
        }
    }

    /// Reads on in the files on the drive that may hold the same content. Only one
    /// that was read since the drive arrived counts, because the photographer may
    /// erase the card when Folium says that a file is already archived.
    fn look_for_copy(&mut self, mut t: Moving<S, A, F>) -> Result<(), EngineError> {
        let (Phase::Looking { content, asset, read }, Look::Done(look)) =
            (&mut t.phase, &self.look)
        else {
            // The drive left. The file is still pending.
            return Ok(());
        };
        let (look, asset, digest) = (*look, *asset, content.digest);
        let wanted = Wanted::Like(asset, t.size, content.head);
        if let Some(mut reading) = read.take() {
            match reading.step(&mut self.archive, &self.designated, &mut self.buffer) {
                Ok(None) => *read = Some(reading),
                Ok(Some(Finding::Gone)) if self.went() => return Ok(()),
                // What cannot be read is no copy, even if it was one once.
                Ok(Some(finding)) => {
                    self.catalog.record_read(look, &reading.file, &finding, true)?;
                    if !matches!(&finding, Finding::Read(found, _) if found.digest == digest) {
                        self.lost_copies = true;
                        self.ask()?;
                    }
                }
                Err(_) => {
                    self.lost = true;
                    return Ok(());
                }
            }
            self.transfer = Some(t);
            return Ok(());
        }
        if let Some(copy) = self.catalog.proven_copy(look, &asset)? {
            match is_there(&mut self.archive, &self.designated, &copy) {
                Ok(true) => self.catalog.set_item(&t.item, ItemState::AlreadyArchived)?,
                // The drive changed while it was connected, so the look is worth
                // nothing any more. The file is still pending.
                Ok(false) => self.look_again(),
                Err(_) => self.lost = true,
            }
            return Ok(());
        }
        if let Some((id, path)) = self.catalog.unread_copy(&self.designated, &asset)? {
            return self.verify(OpenCopy { id, path, digest, written: true, item: t.item });
        }
        if let Some(file) = self.catalog.next_unread(look, &wanted)? {
            *read = Some(Box::new(FileRead::new(file, Some(content.head))));
            self.transfer = Some(t);
            return Ok(());
        }
        if self.question.is_some() {
            // A scan found something odd in the meantime. The file is still pending.
            return Ok(());
        }
        let Some((copy, path, file)) = self.create(&t.item, &asset, t.size)? else {
            return Ok(());
        };
        t.phase = Phase::Copying { copy, digest, path, file };
        self.transfer = Some(t);
        Ok(())
    }

    /// Creates a new file under a free name. `None` means the item was settled
    /// another way, or the archive is not ready.
    #[allow(clippy::type_complexity, reason = "a named struct would be used once")]
    fn create(
        &mut self,
        item: &BatchItem,
        asset: &Asset,
        size: u64,
    ) -> Result<Option<(i64, ArchivePath, A::File)>, EngineError> {
        match self.archive.free_space() {
            Ok(free) if free < size => {
                self.filled_up(size);
                return Ok(None);
            }
            Ok(_) => {}
            Err(_) => {
                self.lost = true;
                return Ok(None);
            }
        }
        let name = item.item.as_str();
        let photo = match MediaKind::of(name) {
            MediaKind::Sidecar => self.catalog.photo_of(item, &self.designated)?,
            _ => None,
        };
        let captured = item.captured.or(photo.as_ref().and_then(|photo| photo.captured));
        // What has no place beside its photo must not look as if it belonged to another one.
        let mut name = alloc::string::String::from(name);
        if MediaKind::of(&name) == MediaKind::Sidecar
            && photo.as_ref().is_none_or(|photo| photo.place.is_none())
            && let Ok(plain) = archive_candidate(&name, captured, 0)
            && self.catalog.is_beside_another(
                &self.designated,
                &plain,
                photo.as_ref().and_then(|photo| photo.asset),
            )?
        {
            name = beside_none(&name);
        }
        for attempt in 0..NAMES {
            let path = photo
                .as_ref()
                .and_then(|photo| beside(&name, &photo.name, photo.place.as_ref()?, attempt));
            let Some(path) = path.or_else(|| archive_candidate(&name, captured, attempt).ok())
            else {
                break;
            };
            if self.catalog.path_known(&self.designated, &path)?
                || MediaKind::of(&name) != MediaKind::Sidecar
                    && self.catalog.has_other_companions(&self.designated, &path)?
            {
                continue;
            }
            let copy = self.catalog.plan_copy(item, asset, &self.designated, &path)?;
            match self.archive.create_new(&self.designated, &path) {
                Ok(file) => {
                    self.catalog.settle(copy, CopyState::Copying, item, ItemState::Copying)?;
                    return Ok(Some((copy, path, file)));
                }
                Err(ArchiveError::Exists) => {
                    // Often the same photograph, archived before this catalog
                    // existed. Compare before writing it again.
                    match self.archive.read_back(&self.designated, &path) {
                        Ok(found) if found == asset.digest => {
                            let done = ItemState::AlreadyArchived;
                            self.catalog.settle(copy, CopyState::FoundIdentical, item, done)?;
                            return Ok(None);
                        }
                        Ok(_) => {
                            let next = ItemState::Pending;
                            self.catalog.settle(copy, CopyState::NameTaken, item, next)?;
                        }
                        Err(error) => {
                            // Unread, so it may well be the same photograph. This
                            // attempt made no file, and the next one asks again.
                            let away = matches!(
                                error,
                                ArchiveError::Unavailable | ArchiveError::WrongVolume
                            );
                            let next = if away {
                                ItemState::Pending
                            } else {
                                ItemState::NeedsAttention(Attention::ArchiveFailed)
                            };
                            self.lost |= away;
                            self.catalog.settle(copy, CopyState::NeverCreated, item, next)?;
                            return Ok(None);
                        }
                    }
                }
                Err(error) => {
                    // A drive that refused before there was a file has nothing to keep. If it left
                    // before it could say so, it is asked when it is back.
                    let found = match error {
                        ArchiveError::Full | ArchiveError::Failed(_) => {
                            self.archive.read_back(&self.designated, &path)
                        }
                        _ => Err(error.clone()),
                    };
                    let (left, error) = match found {
                        Err(ArchiveError::NotFound) => (CopyState::NeverCreated, error),
                        Err(gone @ (ArchiveError::Unavailable | ArchiveError::WrongVolume)) => {
                            (CopyState::Interrupted, gone)
                        }
                        _ => (CopyState::Interrupted, error),
                    };
                    self.archive_failed(copy, left, item, error)?;
                    return Ok(None);
                }
            }
        }
        let unusable = ItemState::NeedsAttention(Attention::UnusableName);
        self.catalog.set_item(item, unusable)?;
        Ok(None)
    }

    /// Records a failed write. Whatever reached the drive stays there, and `left` says what.
    fn archive_failed(
        &mut self,
        copy: i64,
        left: CopyState,
        item: &BatchItem,
        error: ArchiveError,
    ) -> Result<(), EngineError> {
        match error {
            ArchiveError::Full => {
                self.filled_up(item.revision.map_or(0, |r| r.size));
                self.catalog.settle(copy, left, item, ItemState::Pending)?;
            }
            ArchiveError::Unavailable | ArchiveError::WrongVolume => {
                // The attempt stays open. What the drive really holds is checked
                // when it returns, before anything is written again.
                self.reconcile = true;
                self.lost = true;
                self.catalog.set_item(item, ItemState::Pending)?;
            }
            ArchiveError::Exists | ArchiveError::NotFound | ArchiveError::Failed(_) => {
                let failed = ItemState::NeedsAttention(Attention::ArchiveFailed);
                self.catalog.settle(copy, left, item, failed)?;
            }
        }
        Ok(())
    }

    /// Stops a transfer between chunks and keeps the partial file.
    fn interrupt(&mut self, t: Moving<S, A, F>) -> Result<(), EngineError> {
        if let Phase::Copying { copy, .. } = t.phase {
            self.catalog.settle(copy, CopyState::Interrupted, &t.item, ItemState::Pending)?;
        }
        Ok(())
    }

    /// The item that is on its way to the archive. For a moment it was read and is not copied,
    /// and that is nothing to tell anybody.
    pub fn being_copied(&self) -> Option<i64> {
        self.transfer.as_ref().filter(|t| !t.ahead).map(|t| t.item.id)
    }

    pub(crate) fn drop_transfer_without_permission(&mut self) -> Result<(), EngineError> {
        self.glance = None;
        match self.transfer.take() {
            Some(t)
                if matches!(&t.origin, Origin::Card(mount)
                    if self.desk.read(mount, &t.item.item).is_err()) =>
            {
                self.interrupt(t)
            }
            kept => {
                self.transfer = kept;
                Ok(())
            }
        }
    }

    /// Reads a written file back from the drive and records what it holds.
    fn verify(&mut self, open: OpenCopy) -> Result<(), EngineError> {
        let OpenCopy { id, path, digest, written, item } = open;
        // Without its original it cannot be copied again.
        let missing = ItemState::NeedsAttention(Attention::SourceMissing);
        let again = if item.state == missing { missing } else { ItemState::Pending };
        let (copy, state) = match self.archive.read_back(&self.designated, &path) {
            Ok(found) if found == digest => (CopyState::Verified, ItemState::Verified),
            Ok(_) if written => {
                (CopyState::Damaged, ItemState::NeedsAttention(Attention::ChecksumMismatch))
            }
            Ok(_) => (CopyState::Interrupted, again),
            Err(ArchiveError::NotFound) if written => {
                // It was there. Its absence is news, not permission to forget it.
                (CopyState::Damaged, ItemState::NeedsAttention(Attention::ArchiveFailed))
            }
            Err(ArchiveError::NotFound) => (CopyState::NeverCreated, again),
            Err(ArchiveError::Unavailable | ArchiveError::WrongVolume) => {
                self.reconcile = true;
                self.lost = true;
                return Ok(());
            }
            Err(_) => {
                // Nothing wrong was seen, so the copy stays open. Trying again
                // reads it before anything new is written.
                let unread = ItemState::NeedsAttention(Attention::ArchiveFailed);
                return Ok(self.catalog.set_item(&item, unread)?);
            }
        };
        Ok(self.catalog.settle(id, copy, &item, state)?)
    }

    /// Checks one attempt left open by a restart or a disconnection. This needs
    /// the archive only, so it never touches the card.
    pub(crate) fn reconcile_one(&mut self) -> Result<Step, EngineError> {
        self.reconcile = false;
        let mut open = self.catalog.open_copies(&self.designated)?.into_iter();
        if let Some(copy) = open.next() {
            self.verify(copy)?;
            self.reconcile = true;
        }
        Ok(Step::Worked)
    }
}
