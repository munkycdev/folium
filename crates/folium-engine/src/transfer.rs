//! One file on its way from a card to the archive.

use crate::{Engine, EngineError, Step, ports::*};
use folium_domain::{
    ArchivePath, ContentDigest, ContentHasher, MountId, archive_candidate, read_facts,
};

/// Give up looking for a free name after this many tries.
const NAMES: u32 = 10_000;

pub(crate) struct Transfer<R, F> {
    mount: MountId,
    item: BatchItem,
    size: u64,
    stream: R,
    offset: u64,
    hasher: ContentHasher,
    phase: Phase<F>,
}

enum Phase<F> {
    /// Reading the card to learn what the file is.
    Comparing,
    /// Reading the card again while writing the archive.
    Copying { copy: i64, digest: ContentDigest, path: ArchivePath, file: F },
}

impl<S: CardSource, A: ArchiveVolume, C: Catalog> Engine<S, A, C> {
    pub(crate) fn begin(&mut self, mount: &MountId, item: BatchItem) -> Result<(), EngineError> {
        let pass = self.desk.read(mount, &item.item)?;
        let (entry, stream) = match self.source.open(pass) {
            Ok(opened) => opened,
            Err(error) => return self.source_failed(mount, &item, error),
        };
        if item.revision.is_some_and(|approved| approved != entry.revision) {
            let changed = ItemState::NeedsAttention(Attention::SourceChanged);
            return Ok(self.catalog.set_item(&item, changed)?);
        }
        let mut item = item;
        if item.revision.is_none() {
            self.catalog.pin_revision(item.id, entry.revision)?;
            item.revision = Some(entry.revision);
        }
        item.captured = item.captured.or(entry.captured);
        self.transfer = Some(Transfer {
            mount: mount.clone(),
            size: entry.revision.size,
            item,
            stream,
            offset: 0,
            hasher: ContentHasher::default(),
            phase: Phase::Comparing,
        });
        Ok(())
    }

    fn source_failed(
        &mut self,
        mount: &MountId,
        item: &BatchItem,
        error: SourceError,
    ) -> Result<(), EngineError> {
        let why = match error {
            // The card left before its notification arrived. Ask again later.
            SourceError::Gone => return self.card_removed(mount),
            SourceError::NotFound => Attention::SourceMissing,
            SourceError::Unreadable(_) => Attention::SourceUnreadable,
        };
        Ok(self.catalog.set_item(item, ItemState::NeedsAttention(why))?)
    }

    /// Moves the current transfer on by one chunk or one decision.
    pub(crate) fn advance(&mut self) -> Result<Step, EngineError> {
        let Some(mut t) = self.transfer.take() else { return Ok(Step::Worked) };
        let count = match t.stream.read_at(t.offset, &mut self.buffer) {
            Ok(count) => count,
            Err(error) => {
                let item = t.item.clone();
                let mount = t.mount.clone();
                self.interrupt(t)?;
                self.source_failed(&mount, &item, error)?;
                return Ok(Step::Worked);
            }
        };
        if count == 0 {
            self.end_of_file(t)?;
            return Ok(Step::Worked);
        }
        let bytes = &self.buffer[..count];
        t.hasher.update(bytes);
        t.offset += count as u64;
        if let Phase::Copying { copy, file, .. } = &mut t.phase
            && let Err(error) = file.append(bytes)
        {
            let copy = *copy;
            self.archive_failed(copy, &t.item, error)?;
            return Ok(Step::Worked);
        }
        if matches!(t.phase, Phase::Copying { .. }) && t.offset == t.size {
            // Every byte is written. Needing the card again here could strand a
            // whole file as "interrupted" and lead to a second copy of it.
            self.end_of_file(t)?;
        } else {
            self.transfer = Some(t);
        }
        Ok(Step::Worked)
    }

    fn end_of_file(&mut self, t: Transfer<S::Stream, A::File>) -> Result<(), EngineError> {
        let Transfer { mount, mut item, size, mut stream, offset, hasher, phase } = t;
        let seen = hasher.finish();
        let changed = ItemState::NeedsAttention(Attention::SourceChanged);
        match phase {
            Phase::Comparing if offset != size => Ok(self.catalog.set_item(&item, changed)?),
            Phase::Comparing => {
                let facts = match read_facts(size, |at, buffer| stream.read_at(at, buffer)) {
                    Ok(facts) => facts,
                    Err(error) => return self.source_failed(&mount, &item, error),
                };
                item.captured = item.captured.or(facts.captured);
                let asset = self.catalog.observe(&item, seen, &facts)?;
                if self.catalog.has_verified_copy(&self.designated, &asset)? {
                    return Ok(self.catalog.set_item(&item, ItemState::AlreadyArchived)?);
                }
                if let Some((id, path)) = self.catalog.unread_copy(&self.designated, &asset)? {
                    return self.verify(OpenCopy { id, path, digest: seen, written: true, item });
                }
                let Some((copy, path, file)) = self.create(&item, &asset, size)? else {
                    return Ok(());
                };
                self.transfer = Some(Transfer {
                    mount,
                    item,
                    size,
                    stream,
                    offset: 0,
                    hasher: ContentHasher::default(),
                    phase: Phase::Copying { copy, digest: seen, path, file },
                });
                Ok(())
            }
            Phase::Copying { copy, digest, .. } if seen != digest => {
                // The card gave different bytes the second time.
                Ok(self.catalog.settle(copy, CopyState::Interrupted, &item, changed)?)
            }
            Phase::Copying { copy, digest, path, file } => {
                if let Err(error) = file.finish() {
                    return self.archive_failed(copy, &item, error);
                }
                let waiting = ItemState::AwaitingVerification;
                self.catalog.settle(copy, CopyState::Written, &item, waiting)?;
                self.verify(OpenCopy { id: copy, path, digest, written: true, item })
            }
        }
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
        for attempt in 0..NAMES {
            let Ok(path) = archive_candidate(item.item.as_str(), item.captured, attempt) else {
                break;
            };
            if self.catalog.path_known(&self.designated, &path)? {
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
                    self.archive_failed(copy, item, error)?;
                    return Ok(None);
                }
            }
        }
        let unusable = ItemState::NeedsAttention(Attention::UnusableName);
        self.catalog.set_item(item, unusable)?;
        Ok(None)
    }

    /// Records a failed write. Whatever reached the drive stays there.
    fn archive_failed(
        &mut self,
        copy: i64,
        item: &BatchItem,
        error: ArchiveError,
    ) -> Result<(), EngineError> {
        match error {
            ArchiveError::Full => {
                self.filled_up(item.revision.map_or(0, |r| r.size));
                self.catalog.settle(copy, CopyState::Interrupted, item, ItemState::Pending)?;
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
                self.catalog.settle(copy, CopyState::Interrupted, item, failed)?;
            }
        }
        Ok(())
    }

    /// Stops a transfer between chunks and keeps the partial file.
    fn interrupt(&mut self, t: Transfer<S::Stream, A::File>) -> Result<(), EngineError> {
        if let Phase::Copying { copy, .. } = t.phase {
            self.catalog.settle(copy, CopyState::Interrupted, &t.item, ItemState::Pending)?;
        }
        Ok(())
    }

    pub(crate) fn drop_transfer_without_permission(&mut self) -> Result<(), EngineError> {
        match self.transfer.take() {
            Some(t) if self.desk.read(&t.mount, &t.item.item).is_err() => self.interrupt(t),
            kept => {
                self.transfer = kept;
                Ok(())
            }
        }
    }

    /// Reads a written file back from the drive and records what it holds.
    fn verify(&mut self, open: OpenCopy) -> Result<(), EngineError> {
        let OpenCopy { id, path, digest, written, item } = open;
        let (copy, state) = match self.archive.read_back(&self.designated, &path) {
            Ok(found) if found == digest => (CopyState::Verified, ItemState::Verified),
            Ok(_) if written => {
                (CopyState::Damaged, ItemState::NeedsAttention(Attention::ChecksumMismatch))
            }
            Ok(_) => (CopyState::Interrupted, ItemState::Pending),
            Err(ArchiveError::NotFound) if written => {
                // It was there. Its absence is news, not permission to forget it.
                (CopyState::Damaged, ItemState::NeedsAttention(Attention::ArchiveFailed))
            }
            Err(ArchiveError::NotFound) => (CopyState::NeverCreated, ItemState::Pending),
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
