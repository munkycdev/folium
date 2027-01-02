//! The typed interface between the Mac app and the engine.
//!
//! The app sends commands and reads state. It never sees the catalog, a file
//! handle or a pass. One constructor builds a synthetic Mac. The others open the
//! disk image of a first look (ADR 024) and a folder that somebody picked
//! (ADR 028), both for reading only.

mod atlas;
#[cfg(test)]
mod background_tests;
mod collections;
mod colours;
mod drive;
mod edits;
#[cfg(test)]
mod edits_tests;
mod exports;
#[cfg(test)]
mod exports_tests;
mod first_look;
#[cfg(test)]
mod first_look_tests;
mod library;
mod marks;
mod moves;
mod own;
#[cfg(test)]
mod own_tests;
mod people;
mod places;
#[cfg(test)]
mod places_tests;
mod shared;
#[cfg(test)]
mod shared_tests;
mod sources;
mod tags;

use drive::Drive;
use folium_catalog::{KnownCopy, SqliteCatalog};
use folium_domain::{
    ArchivePath, CardId, ContentDigest, ItemId, MediaKind, MountId, Rendering, VolumeId,
    say_orientation,
};
use folium_engine::inventory::Question;
use folium_engine::ports::{Attention, SourceError};
use folium_engine::{Decision, Engine, Step};
use folium_testkit::export::SyntheticFolder;
use folium_testkit::library::{
    RAMP, STAMP, live_photo, mixed_card, photo_after_the_trip, raw_pair, trip_card,
};
use folium_testkit::providers::SyntheticServices;
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac, contract_shoot};
use library::{CARD_PART, FileKind, Movie, MovieCard, read_whole};
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError};
use std::{thread, time::Duration};

uniffi::setup_scaffolding!();

const ARCHIVE: &str = "field";
const ARCHIVE_NAME: &str = "Field SSD";
/// A made up RAW file with a small picture inside.
const SOFT_RAW: &str = "2026/2026-12-21/DSCF6074.DNG";
const CARD: &str = "x-t5-a";
const FOLDER: &str = "2026/2026-12-20/";
const NO_CARD: &str = "That card is no longer there.";

/// A command that could not be carried out, in words for the photographer.
#[derive(Debug, uniffi::Error)]
#[uniffi(flat_error)]
pub enum FoliumError {
    /// See the message.
    Refused(String),
    /// The catalog is damaged. An older copy may be whole.
    Damaged(String),
}

impl std::fmt::Display for FoliumError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let (Self::Refused(why) | Self::Damaged(why)) = self;
        f.write_str(why)
    }
}

fn refused(error: impl ToString) -> FoliumError {
    FoliumError::Refused(error.to_string())
}

/// Where the photographer's decision stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Standing {
    /// The prompt is open.
    Asking,
    /// Not now, cancelled, or finished.
    LeftAlone,
    /// An import is approved.
    Approved,
}

/// What the engine is waiting for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Waiting {
    /// Nothing is outstanding.
    Nothing,
    /// The designated archive is not connected.
    Archive,
    /// A different drive is connected.
    WrongDrive,
    /// The archive is full.
    Space,
    /// The drive shows no file, although it held some. `answer_drive` looks again.
    LooksEmpty,
    /// The drive is there and cannot be listed. `answer_drive` looks again.
    CannotList,
    /// This many known files are lost at once. `answer_drive` goes on.
    ManyGone {
        /// How many.
        files: u64,
    },
    /// This many places on the drive cannot be opened. `answer_drive` goes on.
    Closed {
        /// How many.
        places: u64,
    },
}

/// What the drive is read for, apart from copying.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Inspection {
    /// Nothing.
    Nothing,
    /// Its files are being listed. Nothing is copied before that ends.
    Listing,
    /// Files that changed or moved are being read.
    Checking,
}

/// Why a file stopped.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Problem {
    /// The archive returned different bytes.
    ChecksumMismatch,
    /// The card holds a different file now.
    SourceChanged,
    /// The card no longer holds the file.
    SourceMissing,
    /// The card could not be read.
    SourceUnreadable,
    /// The archive reported an error.
    ArchiveFailed,
    /// The name cannot be stored.
    UnusableName,
}

impl From<Attention> for Problem {
    fn from(why: Attention) -> Self {
        match why {
            Attention::ChecksumMismatch => Self::ChecksumMismatch,
            Attention::SourceChanged => Self::SourceChanged,
            Attention::SourceMissing => Self::SourceMissing,
            Attention::SourceUnreadable => Self::SourceUnreadable,
            Attention::ArchiveFailed => Self::ArchiveFailed,
            Attention::UnusableName => Self::UnusableName,
        }
    }
}

/// A file that needs the photographer.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ProblemFile {
    /// Path on the card.
    pub name: String,
    /// Why it stopped.
    pub problem: Problem,
}

/// The account of a card's most recent import.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ImportSummary {
    /// Identifies this import, to look at its photos.
    pub id: i64,
    /// What the card is called.
    pub card: String,
    /// Files approved.
    pub files: u32,
    /// New files that were copied and read back.
    pub copied: u32,
    /// Files the archive already held.
    pub already_archived: u32,
    /// Files whose content is confirmed on the archive.
    pub verified: u32,
    /// Files not copied yet.
    pub pending: u32,
    /// Those of them whose photos can be seen already.
    pub shown: u32,
    /// Files written and not yet read back.
    pub unverified: u32,
    /// Files that stopped.
    pub problems: Vec<ProblemFile>,
    /// Files left on the card because their type is unknown.
    pub unrecognised: Vec<String>,
    /// Files with no known capture date.
    pub undated: u32,
    /// RAW and image files that share a name.
    pub pairs: u32,
    /// Photos without a partner.
    pub single_photos: u32,
    /// Videos.
    pub videos: u32,
    /// Whether every approved file is verified.
    pub complete: bool,
}

impl ImportSummary {
    fn new(card: String, s: folium_engine::Summary) -> Self {
        Self {
            id: s.batch,
            card,
            files: count(s.files),
            copied: count(s.copied),
            already_archived: count(s.already_archived),
            verified: count(s.verified()),
            pending: count(s.pending),
            shown: count(s.shown),
            unverified: count(s.unverified),
            complete: s.complete(),
            undated: count(s.undated),
            pairs: count(s.shoot.raw_image_pairs),
            single_photos: count(s.shoot.single_photos),
            videos: count(s.shoot.videos),
            unrecognised: s.unrecognised.iter().map(ItemId::to_string).collect(),
            problems: s
                .attention
                .into_iter()
                .map(|(name, why)| ProblemFile { name: name.to_string(), problem: why.into() })
                .collect(),
        }
    }
}

/// A connected card.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CardState {
    /// Identifies this insertion.
    pub mount: String,
    /// The card's friendly name.
    pub label: String,
    /// The decision so far.
    pub standing: Standing,
    /// Files an interrupted import still needs.
    pub resumable: u32,
    /// Whether an import approved during this insertion has read all its files.
    pub imported: bool,
    /// The most recent import from this card, if any.
    pub summary: Option<ImportSummary>,
}

/// Something the picker can show.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PickerItem {
    /// Path on the card.
    pub name: String,
    /// Size in bytes.
    pub size: u64,
    /// What its name says that it is.
    pub kind: FileKind,
    /// When it was taken, if the card's list says so. `picker_date` looks into the file.
    pub captured: Option<String>,
}

/// What a picture of something on the card can be made from.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PickerImage {
    /// An encoded image.
    Image { image: Vec<u8> },
    /// A video, which is read in parts instead.
    Video { movie: Movie },
    /// Nothing that Folium can show.
    Nothing,
}

/// Which photos these are.
pub(crate) enum Reads {
    /// Those of a synthetic Mac, with all that Folium can do.
    Everything,
    /// The copies of a first look.
    TestImage,
    /// Somebody's own. A folder that is made up for a check has no seat.
    Folder { name: String, seat: Option<Arc<Mutex<own::Seat>>> },
}

type SyntheticEngine = Engine<SyntheticMac, Drive, SqliteCatalog, SyntheticServices>;

/// One engine and the synthetic Mac around it.
#[derive(uniffi::Object)]
pub struct Folium {
    engine: Mutex<SyntheticEngine>,
    mac: SyntheticMac,
    /// What plays the archive. Everything that reads it asks here.
    drive: Drive,
    reads: Reads,
    services: SyntheticServices,
    /// Commands waiting for the engine. The worker steps aside for them, so that
    /// Stop takes effect between two chunks.
    callers: AtomicU32,
    mounts: AtomicU32,
    /// Counts every time the drive comes or goes. A scan is good for one connection.
    connections: AtomicU32,
    /// Whether *Scan* runs.
    scanning: AtomicBool,
    /// Whether the rest of the drive is being read.
    reading: AtomicBool,
    /// Whether the files that make those in the folder for duplicates superfluous are to be read.
    checks_identical: AtomicBool,
    /// How many others read or write now. The reader of the rest waits for them.
    busy: AtomicU32,
    /// Synthetic folders for exports, by their paths.
    folders: Mutex<HashMap<String, (SyntheticFolder, bool)>>,
    /// Held while an export that waited is made or taken back. Another one would take its file for a part
    /// that a crash has left.
    exporting: Mutex<()>,
    /// Shared albums, where Folium has them.
    sharing: OnceLock<shared::Sharing>,
}

/// Holds back the reader of the rest of the drive as long as it lives.
struct Busy<'a>(&'a AtomicU32);

impl Drop for Busy<'_> {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

impl Folium {
    fn engine(&self) -> MutexGuard<'_, SyntheticEngine> {
        self.callers.fetch_add(1, Ordering::SeqCst);
        let engine = self.engine.lock().unwrap_or_else(PoisonError::into_inner);
        self.callers.fetch_sub(1, Ordering::SeqCst);
        engine
    }

    fn busy(&self) -> Busy<'_> {
        self.busy.fetch_add(1, Ordering::SeqCst);
        Busy(&self.busy)
    }

    /// Lets waiting commands go first.
    fn give_way(&self) {
        while self.callers.load(Ordering::SeqCst) > 0 {
            thread::yield_now();
        }
    }

    /// The synthetic drive holds something else now, as if it had been away.
    pub(crate) fn drive_replaced(&self) {
        self.connections.fetch_add(1, Ordering::SeqCst);
        let mut engine = self.engine();
        engine.archive_changed();
        // Nothing depends on it but pictures.
        let _ = engine.catalog_mut().try_set_aside_again();
    }

    fn insert(
        &self,
        card: &str,
        label: &str,
        files: Vec<SyntheticFile>,
    ) -> Result<String, FoliumError> {
        self.only_synthetic()?;
        let mount = format!("m{}", self.mounts.fetch_add(1, Ordering::SeqCst) + 1);
        self.mac.insert_card(&mount, files);
        let (id, card) = (MountId::new(&*mount), CardId::new(card));
        let mut engine = self.engine();
        engine.card_mounted(id, card, label.to_owned()).map_err(refused)?;
        engine.catalog_mut().try_set_aside_again().map_err(refused)?;
        Ok(mount)
    }

    fn around(mac: SyntheticMac, drive: Drive, catalog: SqliteCatalog) -> Self {
        let services = SyntheticServices::default();
        let engine = Engine::with_feeds(
            mac.clone(),
            services.clone(),
            drive.clone(),
            catalog,
            VolumeId::new(ARCHIVE),
            1 << 20,
        );
        Self {
            engine: Mutex::new(engine),
            mac,
            drive,
            reads: Reads::Everything,
            services,
            callers: AtomicU32::new(0),
            mounts: AtomicU32::new(0),
            connections: AtomicU32::new(0),
            scanning: AtomicBool::new(false),
            reading: AtomicBool::new(false),
            checks_identical: AtomicBool::new(false),
            busy: AtomicU32::new(0),
            folders: Mutex::default(),
            exporting: Mutex::default(),
            sharing: OnceLock::new(),
        }
    }

    fn decide(&self, mount: &str, decision: Decision) -> Result<(), FoliumError> {
        self.engine().decide(&MountId::new(mount), decision).map_err(refused)
    }
}

#[uniffi::export]
impl Folium {
    /// Opens a synthetic Mac. With a path, the catalog outlives this object.
    #[uniffi::constructor]
    pub fn synthetic(catalog_path: Option<String>) -> Result<Arc<Self>, FoliumError> {
        let mut catalog = match catalog_path {
            Some(path) => SqliteCatalog::open(Path::new(&path)),
            None => SqliteCatalog::in_memory(),
        }
        .map_err(refused)?;
        let mac = SyntheticMac::default();
        let recorder = mac.clone();
        catalog.on_verified(move |item| recorder.record(&["verified", item.as_str()]));
        let drive = Drive::Synthetic(mac.clone());
        let mut folium = Self::around(mac, drive, catalog);
        folium.sharing = shared::Sharing::pretended()?.into();
        Ok(Arc::new(folium))
    }

    /// Every connected card with its decision and progress.
    pub fn cards(&self) -> Result<Vec<CardState>, FoliumError> {
        let engine = self.engine();
        let prompts = engine.prompts().map_err(refused)?;
        prompts
            .into_iter()
            .map(|p| {
                let summary = engine.summary(&p.card).map_err(refused)?;
                let summary = summary.map(|s| ImportSummary::new(p.label.clone(), s));
                Ok(CardState {
                    mount: p.mount.to_string(),
                    label: p.label,
                    standing: match p.standing {
                        folium_domain::Standing::Asking => Standing::Asking,
                        folium_domain::Standing::LeftAlone => Standing::LeftAlone,
                        folium_domain::Standing::Approved(_) => Standing::Approved,
                    },
                    resumable: count(p.resumable),
                    imported: p.imported,
                    summary,
                })
            })
            .collect()
    }

    /// The most recent import from any card, whether or not it is connected.
    pub fn last_import(&self) -> Result<Option<ImportSummary>, FoliumError> {
        let engine = self.engine();
        let card = engine.catalog().last_card().map_err(refused)?;
        let Some(card) = card else { return Ok(None) };
        let name = engine.catalog().card_name(&card).map_err(refused)?;
        let summary = engine.summary(&card).map_err(refused)?;
        Ok(summary.map(|s| ImportSummary::new(name, s)))
    }

    /// Import new.
    pub fn import_new(&self, mount: String) -> Result<(), FoliumError> {
        self.decide(&mount, Decision::ImportNew)
    }

    /// Import selected.
    pub fn import_selected(&self, mount: String, names: Vec<String>) -> Result<(), FoliumError> {
        let items = names.into_iter().map(ItemId::new).collect();
        self.decide(&mount, Decision::ImportSelected(items))
    }

    /// Resume import.
    pub fn resume_import(&self, mount: String) -> Result<(), FoliumError> {
        self.decide(&mount, Decision::Resume)
    }

    /// Not now, Escape, dismissal or Stop.
    pub fn leave_alone(&self, mount: String) -> Result<(), FoliumError> {
        self.decide(&mount, Decision::NotNow)
    }

    /// Lets failed files be tried again. Follow with `resume_import`.
    pub fn retry(&self, mount: String) -> Result<u32, FoliumError> {
        self.engine().retry(&MountId::new(mount)).map(count).map_err(refused)
    }

    /// Lists the card for the picker, without storing anything.
    pub fn open_picker(&self, mount: String) -> Result<Vec<PickerItem>, FoliumError> {
        let mut engine = self.engine();
        let listed = engine.open_picker(&MountId::new(mount)).map_err(refused)?;
        Ok(listed
            .iter()
            .map(|e| PickerItem {
                name: e.item.to_string(),
                size: e.revision.size,
                kind: MediaKind::of(e.item.as_str()).into(),
                captured: e.captured.map(|time| time.to_string()),
            })
            .collect())
    }

    /// When something that the open picker shows was taken, by its own account. An error means
    /// that the card is gone or the picker closed.
    pub fn picker_date(&self, mount: String, name: String) -> Result<Option<String>, FoliumError> {
        let _busy = self.busy();
        match self.engine().facts_for_picker(&MountId::new(mount), &ItemId::new(name)) {
            Ok(facts) => Ok(facts.captured.map(|time| time.to_string())),
            Err(SourceError::Gone) => Err(refused(NO_CARD)),
            // The other files can still be chosen, and so can this one.
            Err(_) => Ok(None),
        }
    }

    /// What to make the picture of something in the open picker from. Nothing of it is kept.
    pub fn picker_image(
        &self,
        mount: String,
        item: PickerItem,
    ) -> Result<PickerImage, FoliumError> {
        let _busy = self.busy();
        let (mount_id, name) = (MountId::new(&*mount), ItemId::new(&*item.name));
        let found = match item.kind {
            FileKind::Image => Ok(Some(Rendering { at: 0..item.size, orientation: 1 })),
            FileKind::Raw => self.engine().rendering_for_picker(&mount_id, &name),
            FileKind::Video => {
                let card = Some(MovieCard::Picker { mount });
                let movie = Movie { path: item.name, size: item.size, card };
                return Ok(PickerImage::Video { movie });
            }
            _ => Ok(None),
        };
        let read = match found {
            Ok(Some(part)) => {
                let image = read_whole(&part.at, |at, buffer| {
                    let end = buffer.len().min(CARD_PART);
                    self.engine().look_into(&mount_id, &name, at, &mut buffer[..end])
                });
                image.map(|image| {
                    image.map(|mut image| {
                        say_orientation(&mut image, part.orientation);
                        image
                    })
                })
            }
            Ok(None) => return Ok(PickerImage::Nothing),
            Err(error) => Err(error),
        };
        match read {
            Ok(Some(image)) => Ok(PickerImage::Image { image }),
            Err(SourceError::Gone) => Err(refused(NO_CARD)),
            Ok(None) | Err(_) => Ok(PickerImage::Nothing),
        }
    }

    /// Closes the picker without importing.
    pub fn close_picker(&self, mount: String) {
        self.engine().close_picker(&MountId::new(mount));
    }

    /// Works until nothing can move. Call it away from the main thread.
    /// `pace_ms` slows a synthetic import enough to watch.
    pub fn work(&self, pace_ms: u32) -> Result<Waiting, FoliumError> {
        let _busy = self.busy();
        loop {
            self.give_way();
            let step = self.engine.lock().unwrap_or_else(PoisonError::into_inner).step();
            match step.map_err(refused)? {
                Step::Worked if pace_ms > 0 => {
                    thread::sleep(Duration::from_millis(pace_ms.into()));
                }
                Step::Worked => {}
                Step::Idle(waiting) => {
                    return Ok(match waiting {
                        folium_engine::Waiting::Nothing => Waiting::Nothing,
                        folium_engine::Waiting::Archive => Waiting::Archive,
                        folium_engine::Waiting::WrongVolume => Waiting::WrongDrive,
                        folium_engine::Waiting::Space => Waiting::Space,
                        folium_engine::Waiting::Answer(question) => match question {
                            Question::LooksEmpty => Waiting::LooksEmpty,
                            Question::CannotList => Waiting::CannotList,
                            Question::ManyGone(files) => Waiting::ManyGone { files },
                            Question::Closed(places) => Waiting::Closed { places },
                        },
                    });
                }
            }
        }
    }

    /// The photographer has read this about the drive, and says: go on, or look again.
    /// Nothing happens if it is no longer what stands in the way.
    pub fn answer_drive(&self, shown: Waiting) -> Result<(), FoliumError> {
        let shown = match shown {
            Waiting::LooksEmpty => Question::LooksEmpty,
            Waiting::CannotList => Question::CannotList,
            Waiting::ManyGone { files } => Question::ManyGone(files),
            Waiting::Closed { places } => Question::Closed(places),
            Waiting::Nothing | Waiting::Archive | Waiting::WrongDrive | Waiting::Space => {
                return Ok(());
            }
        };
        self.engine().answer(shown).map_err(refused)
    }

    /// What the drive is being read for at this moment, apart from copying.
    pub fn inspection(&self) -> Inspection {
        match self.engine().inspection() {
            None => Inspection::Nothing,
            Some(folium_engine::Inspection::Listing) => Inspection::Listing,
            Some(folium_engine::Inspection::Checking) => Inspection::Checking,
        }
    }

    /// Synthetic: inserts the sample card and returns its mount.
    pub fn simulate_card_inserted(&self) -> Result<String, FoliumError> {
        self.insert(CARD, "X-T5 card A", contract_shoot())
    }

    /// Synthetic: inserts another card, with a few of the same files and one of its own.
    pub fn simulate_other_card_inserted(&self) -> Result<String, FoliumError> {
        let mut files: Vec<_> = contract_shoot().into_iter().take(4).collect();
        if let Some(first) = files.first_mut() {
            first.bytes = b"synthetic: another photo".to_vec();
            first.name = "DSCF9001.RAF".into();
        }
        self.insert("x-t5-b", "X-T5 card B", files)
    }

    /// Synthetic: inserts a card with real pictures from two days.
    pub fn simulate_trip_card_inserted(&self) -> Result<String, FoliumError> {
        let file = |(name, bytes)| SyntheticFile { name, bytes, captured: None };
        let files = trip_card().into_iter().map(file).collect();
        self.insert("x-t5-c", "X-T5 card C", files)
    }

    /// Synthetic: inserts the card of the trip with a photo that has no date, and settings that
    /// belong to a photo.
    pub fn simulate_mixed_card_inserted(&self) -> Result<String, FoliumError> {
        let file = |(name, bytes)| SyntheticFile { name, bytes, captured: None };
        self.insert("x-t5-d", "X-T5 card D", mixed_card().into_iter().map(file).collect())
    }

    /// Synthetic: each file takes this long to open for the picker.
    pub fn simulate_slow_card(&self, milliseconds: u32) {
        self.mac.slow_card_down(Duration::from_millis(milliseconds.into()));
    }

    /// Synthetic: the files that the picker has opened, in order.
    pub fn simulated_looked_at(&self) -> Vec<String> {
        self.mac.looked_at()
    }

    /// Synthetic: inserts the same card after a camera has emptied it and taken one photo.
    pub fn simulate_emptied_card_inserted(&self) -> Result<String, FoliumError> {
        let (name, bytes) = photo_after_the_trip();
        self.insert("x-t5-c", "X-T5 card C", vec![SyntheticFile { name, bytes, captured: None }])
    }

    /// Synthetic: pulls the card.
    pub fn simulate_card_removed(&self, mount: String) -> Result<(), FoliumError> {
        self.mac.eject_card(&mount);
        self.engine().card_removed(&MountId::new(mount)).map_err(refused)
    }

    /// Synthetic: takes a card out as soon as the file at hand is copied, so that a screen
    /// looks the same each time. A card that goes in the middle of a file leaves a part of it.
    pub fn simulate_card_removed_between_files(&self, mount: String) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        while engine.is_copying() {
            engine.step().map_err(refused)?;
        }
        self.mac.eject_card(&mount);
        engine.card_removed(&MountId::new(mount)).map_err(refused)
    }

    /// Synthetic: connects a drive by identity, or disconnects with `None`.
    pub fn simulate_archive(&self, volume: Option<String>) {
        self.mac.attach_archive(volume.as_deref());
        self.drive_replaced();
    }

    /// Synthetic: places these sample files on the archive, already verified.
    pub fn simulate_already_archived(&self, names: Vec<String>) -> Result<(), FoliumError> {
        self.only_synthetic()?;
        let mut known = Vec::new();
        for file in contract_shoot().into_iter().filter(|f| names.contains(&f.name)) {
            let path = format!("{FOLDER}{}", file.name);
            known.push(KnownCopy {
                path: ArchivePath::new(&*path).map_err(refused)?,
                size: file.bytes.len() as u64,
                digest: ContentDigest::of(&file.bytes),
            });
            self.mac.place_on_archive(ARCHIVE, &path, file.bytes);
        }
        let archive = VolumeId::new(ARCHIVE);
        self.engine().catalog_mut().record_verified(&archive, &known).map_err(refused)?;
        self.drive_replaced();
        Ok(())
    }

    /// Synthetic: makes the archive return wrong bytes on read-back.
    pub fn simulate_corrupt_read_back(&self, corrupt: bool) {
        self.mac.corrupt_read_back(corrupt);
    }

    /// Synthetic: makes the drive take this long to check each copy.
    pub fn simulate_slow_drive(&self, milliseconds: u32) {
        self.mac.slow_down(std::time::Duration::from_millis(milliseconds.into()));
    }

    /// Synthetic: makes each reading of a part of a file on the drive take this long.
    pub fn simulate_slow_drive_reads(&self, milliseconds: u32) {
        self.mac.slow_drive_reads(Duration::from_millis(milliseconds.into()));
    }

    /// Synthetic: another program puts a file on the archive, and nobody tells Folium.
    pub fn simulate_file_on_archive(&self, path: String, bytes: Vec<u8>) {
        self.mac.place_on_archive(ARCHIVE, &path, bytes);
    }

    /// Synthetic: puts a RAW file on the archive that can really be developed.
    pub fn simulate_raw_photo(&self) {
        self.mac.place_on_archive(ARCHIVE, "2026/2026-12-21/DSCF6072.DNG", RAMP.to_vec());
    }

    /// Synthetic: puts such a file on the archive with the small picture of its camera inside.
    pub fn simulate_soft_raw(&self) {
        let bytes = [RAMP, STAMP].concat();
        self.mac.place_on_archive(ARCHIVE, SOFT_RAW, bytes);
    }

    /// Synthetic: as if macOS could show nothing of that file but the small picture. Asked for once
    /// Folium knows the file.
    pub fn simulate_only_inside(&self) -> Result<(), FoliumError> {
        self.only_synthetic()?;
        let (at, size) = (RAMP.len() as u64, STAMP.len() as u64);
        self.engine().catalog_mut().show_only_inside(SOFT_RAW, at, size).map_err(refused)
    }

    /// Synthetic: puts such a file and a JPEG of the same photo on the archive.
    pub fn simulate_raw_pair(&self) {
        for (path, bytes) in raw_pair() {
            self.mac.place_on_archive(ARCHIVE, &path, bytes);
        }
    }

    /// Synthetic: puts a Live Photo on the archive, a picture and two seconds with sound.
    pub fn simulate_live_photo(&self) {
        for (name, bytes) in live_photo() {
            self.mac.place_on_archive(ARCHIVE, &name, bytes);
        }
    }

    /// Synthetic: the catalog stores nothing, as on a full disk, or works again.
    pub fn simulate_full_disk(&self, is_full: bool) -> Result<(), FoliumError> {
        self.engine().catalog().refuse_changes(is_full).map_err(refused)
    }

    /// Synthetic: pulls the archive when the next finished copy is checked.
    pub fn simulate_archive_leaves_before_check(&self) {
        self.mac.leave_at_read_back();
    }

    /// Synthetic: how many files a drive holds.
    pub fn simulated_files_on(&self, volume: String) -> u32 {
        count(self.mac.files_on(&volume))
    }

    /// Synthetic: the recorded effects as contract events, in JSON.
    pub fn simulated_trace(&self) -> String {
        self.mac.trace_json()
    }
}
