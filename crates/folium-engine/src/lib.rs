//! The import engine: one approved card, copied and verified.
//!
//! The engine advances in small steps, so a caller can stop between any two
//! chunks and every step leaves the catalog describing what is on the drive.
#![no_std]
#![forbid(unsafe_code)]

extern crate alloc;

pub mod export;
pub mod feeds;
pub mod inventory;
pub mod moves;
pub mod ports;
mod transfer;

use alloc::collections::{BTreeMap, BTreeSet};
use alloc::{borrow::ToOwned, string::String, vec::Vec};
use core::fmt;
use feeds::{FeedError, FeedSource, FeedState, FeedStore, NoFeeds};
use folium_domain::{
    CardDesk, CardId, Denied, ItemId, MediaFacts, MediaKind, MountId, Rendering, ShootCount,
    Standing, VolumeId, count_shoot, read_facts, rendering_inside,
};
use inventory::{DriveReader, DriveStore, FileRead, Finding, MANY, PAGE, Question, Wanted};
use moves::{DriveMover, MoveStore, Moves};
use ports::*;
use transfer::{Opened, Transfer};

/// Why a command could not be carried out.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum EngineError {
    /// The photographer's permission does not cover it.
    Denied(Denied),
    /// There is no interrupted batch to resume.
    NothingToResume,
    /// The card could not be listed.
    Source(SourceError),
    /// The catalog failed.
    Catalog(CatalogError),
}

impl From<Denied> for EngineError {
    fn from(e: Denied) -> Self {
        Self::Denied(e)
    }
}

impl From<CatalogError> for EngineError {
    fn from(e: CatalogError) -> Self {
        Self::Catalog(e)
    }
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Denied(e) => e.fmt(f),
            Self::NothingToResume => f.write_str("there is no interrupted import to resume"),
            Self::Source(e) => write!(f, "the card could not be read: {e:?}"),
            Self::Catalog(e) => e.fmt(f),
        }
    }
}

impl core::error::Error for EngineError {}

/// The photographer's answer to a card prompt.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Decision {
    /// Not now, Escape or dismissal.
    NotNow,
    /// Everything on the card now.
    ImportNew,
    /// Only these items.
    ImportSelected(Vec<ItemId>),
    /// What is left of this card's interrupted batch.
    Resume,
}

/// What a step did.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Step {
    /// Something moved. Call again.
    Worked,
    /// Nothing can move until something changes.
    Idle(Waiting),
}

/// What idle work is waiting for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Waiting {
    /// No approved work is outstanding.
    Nothing,
    /// The designated archive is not connected.
    Archive,
    /// A different volume is mounted where the archive should be.
    WrongVolume,
    /// The archive has no room for the next file.
    Space,
    /// The photographer has to say whether writing to this drive is right.
    Answer(Question),
}

/// What is known about the drive in this connection.
enum Look {
    /// Nothing yet.
    Needed,
    /// It is being listed. Everything up to and including this path is recorded.
    Listing(i64, Option<String>),
    /// It was listed to its end.
    Done(i64),
}

/// What the drive is being read for, apart from copying.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Inspection {
    /// Its files are being listed. Nothing is copied before that ends.
    Listing,
    /// Files that changed or moved are being read.
    Checking,
}

/// A card prompt, built from mount information and the catalog alone.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardPrompt {
    /// Which mounting this is.
    pub mount: MountId,
    /// Which card it is.
    pub card: CardId,
    /// The card's friendly name.
    pub label: String,
    /// The decision so far.
    pub standing: Standing,
    /// Items an interrupted batch still needs from this card.
    pub resumable: usize,
    /// Whether an import approved during this insertion has read all its files. What an
    /// earlier insertion imported says nothing about what is on the card now.
    pub imported: bool,
}

/// The honest account of a batch.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Summary {
    /// The batch.
    pub batch: i64,
    /// Files approved, excluding unrecognised ones.
    pub files: usize,
    /// Files this batch created on the archive, whatever became of them.
    pub created: u64,
    /// New copies that were read back successfully.
    pub copied: usize,
    /// Files the archive already held.
    pub already_archived: usize,
    /// Not yet copied.
    pub pending: usize,
    /// Those of them that were read, so that their photos can be seen.
    pub shown: usize,
    /// Written or being written, not yet read back.
    pub unverified: usize,
    /// Items that stopped, with the reason.
    pub attention: Vec<(ItemId, Attention)>,
    /// Items left on the card because their type is unknown.
    pub unrecognised: Vec<ItemId>,
    /// Files stored under "Undated".
    pub undated: usize,
    /// What the files appear to be.
    pub shoot: ShootCount,
}

impl Summary {
    /// Files known to be on the archive with matching content.
    pub fn verified(&self) -> usize {
        self.copied + self.already_archived
    }

    /// Whether every approved file is verified.
    pub fn complete(&self) -> bool {
        self.verified() == self.files
    }
}

/// A file on a card, for a look at its picture.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardFile {
    /// The batch that was approved for it.
    pub batch: i64,
    /// Path on the card.
    pub item: ItemId,
    /// The file has to be this one.
    pub revision: Revision,
}

/// What the open picker knows of its card. Never written to the catalog.
struct Picked<T> {
    mount: MountId,
    listed: Vec<SourceEntry>,
    /// The file that was looked into last.
    open: Option<(ItemId, T)>,
}

type Moving<S, A, F> = Transfer<
    Opened<<S as CardSource>::Stream, <F as FeedSource>::Stream>,
    <A as ArchiveVolume>::File,
>;

/// Owns the rules, the consent desk and the current transfer.
pub struct Engine<S: CardSource, A: ArchiveVolume, C, F: FeedSource = NoFeeds> {
    source: S,
    feeds: F,
    archive: A,
    catalog: C,
    desk: CardDesk,
    designated: VolumeId,
    transfer: Option<Moving<S, A, F>>,
    look: Look,
    /// Why nothing may be written although the drive is there.
    question: Option<Question>,
    /// A file on the drive that is being read for its own sake.
    reading: Option<FileRead>,
    /// A file on a card that is being looked at.
    glance: Option<(CardFile, S::Stream)>,
    /// Set whenever copies may be lost that a source could bring back.
    lost_copies: bool,
    /// How many closed places the photographer accepted in this connection.
    accepted: u64,
    /// Whether a file was not where the look saw it, in this connection.
    went: bool,
    picked: Option<Picked<S::Stream>>,
    /// Set whenever attempts may be open that this run is not writing.
    reconcile: bool,
    /// The archive refused a file for lack of room. Try again once this many
    /// bytes are free.
    full: Option<u64>,
    /// The archive refused work it should accept. Wait for it to change rather
    /// than ask again and again.
    lost: bool,
    moves: Moves,
    buffer: Vec<u8>,
}

impl<S, A, C> Engine<S, A, C>
where
    S: CardSource,
    A: ArchiveVolume + DriveReader + DriveMover,
    C: Catalog + FeedStore + DriveStore + MoveStore,
{
    /// Starts with no permission to read anything. `chunk` bounds memory use.
    pub fn new(source: S, archive: A, catalog: C, designated: VolumeId, chunk: usize) -> Self {
        Self::with_feeds(source, NoFeeds, archive, catalog, designated, chunk)
    }
}

impl<S, A, C, F> Engine<S, A, C, F>
where
    S: CardSource,
    A: ArchiveVolume + DriveReader + DriveMover,
    C: Catalog + FeedStore + DriveStore + MoveStore,
    F: FeedSource,
{
    /// Like `new`, with sources that were connected earlier.
    pub fn with_feeds(
        source: S,
        feeds: F,
        archive: A,
        catalog: C,
        designated: VolumeId,
        chunk: usize,
    ) -> Self {
        Self {
            source,
            feeds,
            archive,
            catalog,
            desk: CardDesk::default(),
            designated,
            transfer: None,
            look: Look::Needed,
            question: None,
            reading: None,
            glance: None,
            lost_copies: false,
            accepted: 0,
            went: false,
            picked: None,
            reconcile: true,
            full: None,
            lost: false,
            moves: Moves::default(),
            buffer: alloc::vec![0; chunk.max(1)],
        }
    }

    /// A card appeared. Uses only what the mount notification says.
    pub fn card_mounted(
        &mut self,
        mount: MountId,
        card: CardId,
        label: String,
    ) -> Result<(), EngineError> {
        if self.desk.mounted(mount.clone(), card, label) {
            self.forget_picked(&mount);
            // A card can be swapped without a removal notice.
            self.drop_transfer_without_permission()?;
        }
        Ok(())
    }

    /// A card went away. Its permission ends, and partial files stay.
    pub fn card_removed(&mut self, mount: &MountId) -> Result<(), EngineError> {
        self.desk.removed(mount);
        self.forget_picked(mount);
        self.drop_transfer_without_permission()
    }

    /// The archive path changed. The engine checks what is really mounted.
    pub fn archive_changed(&mut self) {
        self.try_again();
        self.drive_left();
    }

    /// Gives work that stopped at the drive another chance, in the same connection.
    pub fn try_again(&mut self) {
        self.full = None;
        self.lost = false;
        self.reconcile = true;
    }

    /// What is known about the drive is good for one connection. It can change
    /// while it is away.
    fn drive_left(&mut self) {
        self.look_again();
        self.moves_interrupted();
        self.accepted = 0;
        self.went = false;
    }

    fn look_again(&mut self) {
        self.look = Look::Needed;
        self.question = None;
        self.reading = None;
    }

    /// What has to be answered before anything is written.
    pub fn question(&self) -> Option<Question> {
        self.question
    }

    /// What the drive is being read for, apart from copying.
    pub fn inspection(&self) -> Option<Inspection> {
        match (&self.look, &self.reading) {
            (Look::Listing(..), _) => Some(Inspection::Listing),
            (_, Some(_)) => Some(Inspection::Checking),
            _ => None,
        }
    }

    /// The photographer has seen this very question, and says: go on, or look again.
    /// If it is no longer the question, nothing happens.
    pub fn answer(&mut self, shown: Question) -> Result<(), EngineError> {
        if self.question != Some(shown) {
            return Ok(());
        }
        match (shown, &self.look) {
            (Question::ManyGone(_), Look::Done(look)) => self.catalog.let_go(*look)?,
            (Question::Closed(places), _) => self.accepted = places,
            _ => {
                self.look_again();
                return Ok(());
            }
        }
        self.lost_copies = true;
        self.ask()
    }

    /// A scan has looked at the whole drive. What it saw is newer than what this
    /// knows. `None` means that the drive did not show itself, so look again.
    pub fn drive_was_scanned(&mut self, look: Option<i64>) -> Result<(), EngineError> {
        match (look, &self.look) {
            // It comes to its own conclusion.
            (_, Look::Listing(..)) => Ok(()),
            (Some(look), _) => self.looked(look),
            (None, _) => {
                self.look_again();
                Ok(())
            }
        }
    }

    /// A file is not where the look has seen it, or not the same. Then the look is worth
    /// nothing any more, and a new one begins. That happens once in a connection, so that
    /// somebody who tidies up on the drive does not keep Folium listing it. Returns whether
    /// it happened.
    pub fn went(&mut self) -> bool {
        let first = !self.went;
        if first {
            self.went = true;
            self.look_again();
        }
        first
    }

    /// The look whose files may be read while nothing else is to be done. There is none as
    /// long as many copies are missing: the drive may be damaged, and must be spared.
    pub fn look_to_read(&self) -> Option<i64> {
        match (&self.look, self.question) {
            (_, Some(Question::ManyGone(_))) => None,
            (Look::Done(look), _) => Some(*look),
            _ => None,
        }
    }

    /// A scan has read a file, so more is known.
    pub fn drive_was_read(&mut self) -> Result<(), EngineError> {
        self.lost_copies = true;
        self.ask()
    }

    fn looked(&mut self, look: i64) -> Result<(), EngineError> {
        self.look = Look::Done(look);
        self.lost_copies = true;
        self.ask()
    }

    /// Finds out whether something has to be answered before anything is written.
    pub(crate) fn ask(&mut self) -> Result<(), EngineError> {
        let Look::Done(look) = self.look else { return Ok(()) };
        let lost = self.catalog.lost_at_once(look)?;
        self.question = if lost > MANY {
            Some(Question::ManyGone(lost))
        } else {
            let closed = self.catalog.closed_places(look)?;
            (closed > self.accepted).then_some(Question::Closed(closed))
        };
        Ok(())
    }

    /// Lists one page of the drive, or ends the look.
    fn look_on(&mut self) -> Result<(), EngineError> {
        let (open, after) = match &self.look {
            Look::Listing(look, after) => (Some(*look), after.clone()),
            _ => (None, None),
        };
        let page = match self.archive.list(&self.designated, after.as_deref(), PAGE) {
            Ok(page) => page,
            Err(ArchiveError::Unavailable | ArchiveError::WrongVolume) => {
                self.lost = true;
                self.drive_left();
                return Ok(());
            }
            Err(_) => {
                self.look_again();
                self.question = Some(Question::CannotList);
                return Ok(());
            }
        };
        let look = match open {
            Some(look) => look,
            None => self.catalog.open_look(&self.designated)?,
        };
        if let Some(last) = page.last() {
            self.catalog.record_listing(look, &page)?;
            self.look = Look::Listing(look, Some(last.path.clone()));
        } else if self.catalog.complete_look(look)? {
            self.looked(look)?;
        } else {
            self.look_again();
            self.question = Some(Question::LooksEmpty);
        }
        Ok(())
    }

    /// Reads on in a file whose content decides whether something is lost. Returns
    /// whether there was one.
    fn read_doubtful(&mut self, look: i64) -> Result<bool, EngineError> {
        let mut read = match self.reading.take() {
            Some(read) => read,
            None => match self.catalog.next_unread(look, &Wanted::Doubtful)? {
                Some(file) => FileRead::new(file, None),
                None => return Ok(false),
            },
        };
        match read.step(&mut self.archive, &self.designated, &mut self.buffer) {
            Ok(None) => self.reading = Some(read),
            Ok(Some(Finding::Gone)) if self.went() => {}
            Ok(Some(finding)) => {
                self.catalog.record_read(look, &read.file, &finding, true)?;
                // It may have been found, or be one more that is lost.
                self.ask()?;
            }
            Err(_) => {
                self.lost = true;
                self.drive_left();
            }
        }
        Ok(true)
    }

    /// Lists the card for the picker. Nothing is stored or queued. There is one picker, so
    /// that of another card closes.
    pub fn open_picker(&mut self, mount: &MountId) -> Result<&[SourceEntry], EngineError> {
        let pass = self.desk.open_picker(mount)?;
        if let Some(before) = self.picked.take().filter(|p| p.mount != *mount) {
            self.desk.close_picker(&before.mount);
        }
        match self.source.list(pass) {
            Ok(listed) => {
                let picked = Picked { mount: mount.clone(), listed, open: None };
                Ok(&self.picked.insert(picked).listed)
            }
            Err(error) => {
                self.desk.close_picker(mount);
                Err(EngineError::Source(error))
            }
        }
    }

    /// Closes the picker and forgets what it showed.
    pub fn close_picker(&mut self, mount: &MountId) {
        self.desk.close_picker(mount);
        self.forget_picked(mount);
    }

    fn forget_picked(&mut self, mount: &MountId) {
        self.picked.take_if(|picked| picked.mount == *mount);
    }

    /// Reads a part of a file that the open picker shows. The permission is asked for again
    /// each time, so closing the picker takes effect between two parts.
    pub fn look_into(
        &mut self,
        mount: &MountId,
        item: &ItemId,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, SourceError> {
        let pass = self.desk.look(mount, item).map_err(|_| SourceError::Gone)?;
        let picked = self.picked.as_mut().filter(|p| p.mount == *mount).ok_or(SourceError::Gone)?;
        let mut stream = match picked.open.take() {
            Some((open, stream)) if open == *item => stream,
            _ => {
                let listed = picked.listed.iter().find(|e| e.item == *item);
                let revision = listed.ok_or(SourceError::NotFound)?.revision;
                let (entry, stream) = self.source.open(pass)?;
                if entry.revision != revision {
                    return Err(SourceError::NotFound);
                }
                stream
            }
        };
        let count = stream.read_at(offset, buffer)?;
        picked.open = Some((item.clone(), stream));
        Ok(count)
    }

    /// What a file that the open picker shows says about itself. Reads only small parts of it.
    pub fn facts_for_picker(
        &mut self,
        mount: &MountId,
        item: &ItemId,
    ) -> Result<MediaFacts, SourceError> {
        let size = self.picked_size(mount, item)?;
        read_facts(size, |offset, buffer| self.look_into(mount, item, offset, buffer))
    }

    /// Where the picture inside a RAW file in the open picker is. Only what says so is read.
    pub fn rendering_for_picker(
        &mut self,
        mount: &MountId,
        item: &ItemId,
    ) -> Result<Option<Rendering>, SourceError> {
        let size = self.picked_size(mount, item)?;
        rendering_inside(size, |offset, buffer| self.look_into(mount, item, offset, buffer))
    }

    fn picked_size(&self, mount: &MountId, item: &ItemId) -> Result<u64, SourceError> {
        let picked = self.picked.as_ref().filter(|p| p.mount == *mount).ok_or(SourceError::Gone)?;
        let listed = picked.listed.iter().find(|e| e.item == *item);
        Ok(listed.ok_or(SourceError::NotFound)?.revision.size)
    }

    /// Applies the photographer's answer. Repeating an answer changes nothing.
    pub fn decide(&mut self, mount: &MountId, decision: Decision) -> Result<(), EngineError> {
        let (card, label) = self.desk.card(mount)?;
        let (card, label) = (card.clone(), label.to_owned());
        let latest = self.catalog.latest_batch(&card)?;
        self.full = None;
        match decision {
            Decision::NotNow => self.cancel(mount)?,
            Decision::ImportNew => {
                if self.already_running(mount, latest, BatchScope::Everything)? {
                    return Ok(());
                }
                let batch = self.catalog.create_batch(&card, &label, BatchScope::Everything)?;
                self.desk.approve_all(mount, batch)?;
            }
            Decision::ImportSelected(items) => {
                if self.already_running(mount, latest, BatchScope::Selection)? {
                    return Ok(());
                }
                let items = self.describe_selection(mount, items);
                let batch = self.catalog.create_batch(&card, &label, BatchScope::Selection)?;
                self.catalog.set_inventory(batch, &items)?;
                self.desk.approve_items(mount, batch, items.into_iter().map(|i| i.item))?;
            }
            Decision::Resume => {
                let unfinished = self.catalog.unfinished_batch(&card)?;
                let batch = unfinished.ok_or(EngineError::NothingToResume)?;
                if self.already_running(mount, unfinished, batch.scope)? {
                    return Ok(());
                }
                // A batch that was never inventoried has no list to hold the card
                // to, so it is empty here and needs a fresh Import new.
                let left = self.outstanding(batch.id)?;
                self.desk.approve_items(mount, batch.id, left.into_iter().map(|i| i.item))?;
            }
        }
        self.forget_picked(mount);
        Ok(())
    }

    /// Whether this answer repeats the one already being carried out.
    fn already_running(
        &self,
        mount: &MountId,
        same: Option<Batch>,
        scope: BatchScope,
    ) -> Result<bool, EngineError> {
        let running = self.desk.cards().find(|c| c.0 == mount).map(|c| c.3);
        let Some(Standing::Approved(id)) = running else { return Ok(false) };
        match same {
            Some(batch) if batch.id == id && batch.scope == scope => Ok(true),
            _ => Err(Denied::Busy.into()),
        }
    }

    fn describe_selection(&self, mount: &MountId, items: Vec<ItemId>) -> Vec<NewItem> {
        let picked = self.picked.iter().filter(|p| p.mount == *mount);
        let listed: BTreeMap<_, _> =
            picked.flat_map(|p| &p.listed).map(|entry| (&entry.item, entry)).collect();
        let mut seen = BTreeSet::new();
        let mut chosen: Vec<NewItem> = Vec::new();
        for item in items {
            if !seen.insert(item.clone()) {
                continue;
            }
            let entry = listed.get(&item);
            chosen.push(NewItem {
                revision: entry.map(|e| e.revision),
                captured: entry.and_then(|e| e.captured),
                kind: MediaKind::of(item.as_str()),
                // An explicit choice is honoured whatever the extension says.
                state: ItemState::Pending,
                item,
            });
        }
        chosen
    }

    /// Stops this card's import and withdraws permission. Progress is kept.
    pub fn cancel(&mut self, mount: &MountId) -> Result<(), EngineError> {
        self.desk.leave_alone(mount)?;
        self.forget_picked(mount);
        self.drop_transfer_without_permission()
    }

    /// Makes items that failed safe to try again. Existing files stay, and the
    /// new attempt gets a new name.
    pub fn retry(&mut self, mount: &MountId) -> Result<usize, EngineError> {
        let (card, _) = self.desk.card(mount)?;
        // The current approval lists its items. Failed ones are not among them.
        if self.desk.cards().any(|c| c.0 == mount && matches!(c.3, Standing::Approved(_))) {
            return Err(Denied::Busy.into());
        }
        let Some(batch) = self.catalog.latest_batch(card)? else {
            return Err(EngineError::NothingToResume);
        };
        let mut count = 0;
        for item in self.catalog.items(batch.id)? {
            use Attention::*;
            if let ItemState::NeedsAttention(
                ChecksumMismatch | SourceUnreadable | SourceMissing | ArchiveFailed,
            ) = item.state
            {
                self.catalog.set_item(&item, ItemState::Pending)?;
                count += 1;
            }
        }
        self.full = None;
        // A copy that could not be read back may only need another reading.
        self.reconcile = true;
        Ok(count)
    }

    fn outstanding(&self, batch: i64) -> Result<Vec<BatchItem>, CatalogError> {
        let mut items = self.catalog.items(batch)?;
        items.retain(|i| {
            matches!(
                i.state,
                ItemState::Pending | ItemState::Copying | ItemState::AwaitingVerification
            )
        });
        Ok(items)
    }

    /// Whether a file is being compared, copied or read back right now.
    #[must_use]
    pub fn is_copying(&self) -> bool {
        self.transfer.is_some()
    }

    /// Does one bounded piece of work.
    pub fn step(&mut self) -> Result<Step, EngineError> {
        let done = self.try_step();
        if done.is_err() {
            // The record may lag behind the drive. Look at the drive again before
            // writing anything more.
            self.transfer = None;
            self.moves_interrupted();
            self.reconcile = true;
            self.look_again();
        }
        done
    }

    fn try_step(&mut self) -> Result<Step, EngineError> {
        if self.transfer.is_some() {
            return self.advance();
        }
        let mounted = self.archive.mounted();
        let designated = mounted.as_ref() == Some(&self.designated);
        let here = designated && !self.lost;
        if !here {
            self.drive_left();
        } else if self.reconcile {
            return self.reconcile_one();
        } else if self.question.is_none() && !matches!(self.look, Look::Done(_)) {
            self.look_on()?;
            return Ok(Step::Worked);
        }
        let ready = here && self.question.is_none();
        if ready && let Some(step) = self.finish_moves()? {
            return Ok(step);
        }
        let blocked = match (mounted.is_some(), self.question) {
            _ if ready => Waiting::Space,
            (_, Some(question)) => Waiting::Answer(question),
            (true, _) if !designated => Waiting::WrongVolume,
            _ => Waiting::Archive,
        };
        let approved: Vec<(MountId, i64)> = self
            .desk
            .cards()
            .filter_map(|(mount, _, _, standing)| match standing {
                Standing::Approved(batch) => Some((mount.clone(), batch)),
                _ => None,
            })
            .collect();
        // What was approved is fixed first, before any of the cards can leave.
        for (mount, batch) in &approved {
            if let Ok(pass) = self.desk.listing(mount) {
                self.take_inventory(mount, *batch, pass)?;
                return Ok(Step::Worked);
            }
        }
        let mut waiting = Waiting::Nothing;
        for (mount, batch) in &approved {
            let Some(item) = self.catalog.next_pending(*batch)? else {
                // Items may still be waiting for the drive, but not for the card.
                self.desk.close(mount);
                self.looked_at_card();
                return Ok(Step::Worked);
            };
            if ready && self.has_room() {
                self.begin(mount, item, false)?;
                return Ok(Step::Worked);
            }
            waiting = blocked;
        }
        // An approved card goes first, so that a shoot is not kept waiting by a
        // large backlog. Listing a source needs no archive, and it tells the
        // photographer what exists, so it goes before reading and fetching.
        if let Some(feed) = self.catalog.feeds_to_list()?.into_iter().next() {
            self.list_feed(&feed)?;
            return Ok(Step::Worked);
        }
        if waiting != Waiting::Nothing {
            // Nothing can be copied, and the photos can be shown all the same.
            for (mount, batch) in &approved {
                if let Some(item) = self.catalog.next_unseen(*batch)? {
                    self.begin(mount, item, true)?;
                    return Ok(Step::Worked);
                }
            }
        }
        if let (Look::Done(look), true) = (&self.look, self.lost_copies) {
            let look = *look;
            if !self.read_doubtful(look)? {
                self.lost_copies = false;
                self.catalog.queue_lost(&self.designated)?;
            }
            return Ok(Step::Worked);
        }
        if let Some(next) = self.catalog.next_feed_item()? {
            if ready && self.has_room() {
                self.begin_feed(next)?;
                return Ok(Step::Worked);
            }
            waiting = blocked;
        }
        if ready && let Some(step) = self.begin_moves()? {
            return Ok(step);
        }
        if waiting == Waiting::Nothing
            && let Some(question) = self.question
        {
            waiting = Waiting::Answer(question);
        }
        if waiting == Waiting::Nothing && !ready && self.reconcile {
            // A file that was written just before the archive left.
            if !self.catalog.open_copies(&self.designated)?.is_empty() {
                waiting = if mounted.is_some() && !designated {
                    Waiting::WrongVolume
                } else {
                    Waiting::Archive
                };
            }
        }
        Ok(Step::Idle(waiting))
    }

    /// Reads one page of a source's listing.
    fn list_feed(&mut self, state: &FeedState) -> Result<(), EngineError> {
        match self.feeds.page(&state.feed, state.cursor.as_deref()) {
            Ok(page) => {
                self.catalog.record_page(&state.feed, &page)?;
                // This source may have what the drive has lost.
                self.lost_copies |= !page.more;
            }
            // Refusing the top of the listing too is a failure, not a loop.
            Err(FeedError::CursorExpired) if state.cursor.is_some() => {
                self.catalog.restart_feed(&state.feed)?;
            }
            Err(FeedError::CursorExpired) => {
                self.catalog.feed_failed(&state.feed, "its listing could not be started")?;
            }
            Err(FeedError::Unavailable(why)) => self.catalog.feed_failed(&state.feed, &why)?,
        }
        Ok(())
    }

    /// The batches that are approved now, one for each card.
    pub fn approved(&self) -> Vec<i64> {
        self.desk
            .cards()
            .filter_map(|(_, _, _, standing)| match standing {
                Standing::Approved(batch) => Some(batch),
                _ => None,
            })
            .collect()
    }

    /// Reads a part of a file on a card, to show its picture. The import that covers it has to
    /// be approved at this moment, so *Stop* takes effect between two parts.
    pub fn read_card(
        &mut self,
        file: &CardFile,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, SourceError> {
        let glance = self.glance.take();
        let approved = |(mount, _, _, standing): (&MountId, &CardId, &str, Standing)| {
            (standing == Standing::Approved(file.batch)).then(|| mount.clone())
        };
        let mount = self.desk.cards().find_map(approved).ok_or(SourceError::Gone)?;
        let pass = self.desk.read(&mount, &file.item).map_err(|_| SourceError::Gone)?;
        let mut stream = match glance {
            Some((open, stream)) if open == *file => stream,
            _ => {
                let (entry, stream) = self.source.open(pass)?;
                if entry.revision != file.revision {
                    return Err(SourceError::NotFound);
                }
                stream
            }
        };
        let count = stream.read_at(offset, buffer)?;
        self.glance = Some((file.clone(), stream));
        Ok(count)
    }

    /// Nobody is looking at a file on a card any more. An open one would keep the card from
    /// being ejected.
    pub fn looked_at_card(&mut self) {
        self.glance = None;
    }

    /// Whether the archive may take another file, looking again if it was full.
    fn has_room(&mut self) -> bool {
        if let Some(needed) = self.full
            && self.archive.free_space().is_ok_and(|free| free >= needed)
        {
            self.full = None;
        }
        self.full.is_none()
    }

    /// Notes that a file of this size did not fit. Asking again makes sense only
    /// once there is more room than now.
    fn filled_up(&mut self, size: u64) {
        let free = self.archive.free_space().unwrap_or(u64::MAX);
        self.full = Some(size.max(free.saturating_add(1)));
    }

    fn take_inventory(
        &mut self,
        mount: &MountId,
        batch: i64,
        pass: folium_domain::ListingPass,
    ) -> Result<(), EngineError> {
        let listed = match self.source.list(pass) {
            Ok(listed) => listed,
            Err(error) => {
                // Without a complete list there is no batch to work through.
                self.desk.leave_alone(mount)?;
                return Err(EngineError::Source(error));
            }
        };
        let items: Vec<NewItem> = listed
            .into_iter()
            .map(|e| {
                let kind = MediaKind::of(e.item.as_str());
                let state = match kind {
                    MediaKind::Unrecognised => ItemState::Unrecognised,
                    _ => ItemState::Pending,
                };
                NewItem {
                    kind,
                    state,
                    item: e.item,
                    revision: Some(e.revision),
                    captured: e.captured,
                }
            })
            .collect();
        self.catalog.set_inventory(batch, &items)?;
        // The catalog also knows what was chosen by name before.
        let approved = self.catalog.items(batch)?.into_iter();
        let approved = approved.filter(|i| i.state == ItemState::Pending).map(|i| i.item);
        self.desk.inventoried(mount, approved)?;
        Ok(())
    }

    /// The prompts to show.
    pub fn prompts(&self) -> Result<Vec<CardPrompt>, EngineError> {
        self.desk
            .cards()
            .map(|(mount, card, label, standing)| {
                let resumable = match (standing, self.catalog.unfinished_batch(card)?) {
                    (Standing::Asking | Standing::LeftAlone, Some(b)) => {
                        let left = self.outstanding(b.id)?;
                        left.iter().filter(|i| i.state != ItemState::AwaitingVerification).count()
                    }
                    _ => 0,
                };
                Ok(CardPrompt {
                    mount: mount.clone(),
                    card: card.clone(),
                    label: label.to_owned(),
                    standing,
                    resumable,
                    imported: self.desk.imported(mount),
                })
            })
            .collect()
    }

    /// The account of this card's most recent batch.
    pub fn summary(&self, card: &CardId) -> Result<Option<Summary>, EngineError> {
        let Some(batch) = self.catalog.latest_batch(card)? else { return Ok(None) };
        let items = self.catalog.items(batch.id)?;
        let mut summary = Summary {
            batch: batch.id,
            created: self.catalog.files_created(batch.id)?,
            ..Summary::default()
        };
        for item in &items {
            match item.state {
                ItemState::Pending => {
                    summary.pending += 1;
                    let is_here = item.known.is_some() && self.being_copied() != Some(item.id);
                    summary.shown += usize::from(is_here);
                }
                ItemState::Copying | ItemState::AwaitingVerification => summary.unverified += 1,
                ItemState::Verified => summary.copied += 1,
                ItemState::AlreadyArchived => summary.already_archived += 1,
                ItemState::NeedsAttention(why) => summary.attention.push((item.item.clone(), why)),
                ItemState::Superseded => continue,
                ItemState::Unrecognised => {
                    summary.unrecognised.push(item.item.clone());
                    continue;
                }
            }
            summary.files += 1;
            // A companion has no date of its own.
            let is_companion = MediaKind::of(item.item.as_str()) == MediaKind::Sidecar;
            summary.undated += usize::from(item.captured.is_none() && !is_companion);
        }
        summary.shoot = count_shoot(
            items
                .iter()
                .filter(|i| !matches!(i.state, ItemState::Unrecognised | ItemState::Superseded))
                .map(|i| i.item.as_str()),
        );
        Ok(Some(summary))
    }

    /// The catalog, for recording what an inventory of the archive found.
    pub fn catalog_mut(&mut self) -> &mut C {
        &mut self.catalog
    }

    /// The archive drive that this works with, whether it is here or not.
    pub fn designated(&self) -> &VolumeId {
        &self.designated
    }

    /// Read access to the catalog, for queries.
    pub fn catalog(&self) -> &C {
        &self.catalog
    }
}
