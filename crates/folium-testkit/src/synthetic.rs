//! An in-process Mac with synthetic cards and drives, for the app's preview.
//!
//! It records effects in the contract's vocabulary, like the guard's host. The
//! recorder shares a process with the engine here, so the guard's own runs stay
//! the independent evidence.

use folium_domain::{ArchivePath, ContentDigest, ItemId, ListingPass, ReadPass, VolumeId};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::moves::{DriveMover, MoveKind, Relocation};
use folium_engine::ports::*;
use std::collections::BTreeMap;
use std::ops::Bound;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

/// Every synthetic file has this modification time, unless a test says otherwise.
pub const MODIFIED: i64 = 1_797_759_000;

/// One synthetic file.
#[derive(Clone, Debug)]
pub struct SyntheticFile {
    /// Path on the card.
    pub name: String,
    /// Content.
    pub bytes: Vec<u8>,
    /// Capture time as the camera would record it.
    pub captured: Option<String>,
}

/// The files of the contract's shoot: 134 RAF and JPEG pairs and three videos.
pub fn contract_shoot() -> Vec<SyntheticFile> {
    let pairs = (1..=134).flat_map(|n| ["RAF", "JPG"].map(|e| format!("DSCF{n:04}.{e}")));
    let videos = (1..=3).map(|n| format!("CLIP{n:04}.MOV"));
    pairs
        .chain(videos)
        .map(|name| SyntheticFile {
            bytes: format!("folium/v1/{name}").into_bytes(),
            captured: Some("2026-12-20T09:30:00".to_owned()),
            name,
        })
        .collect()
}

#[derive(Default)]
struct World {
    cards: BTreeMap<String, Vec<SyntheticFile>>,
    volumes: BTreeMap<String, BTreeMap<String, Vec<u8>>>,
    hidden: Vec<(String, Vec<u8>)>,
    mounted: Option<String>,
    corrupt_read_back: bool,
    write_protected: bool,
    room: Option<u64>,
    unplug_after: Option<usize>,
    leave_at_read_back: bool,
    read_back_takes: Duration,
    card_clock: i64,
    events: Vec<Vec<String>>,
    looked_at: Vec<String>,
    look_takes: Duration,
    drive_read_takes: Duration,
    /// Drive and path of files that have another date.
    dates: BTreeMap<(String, String), i64>,
    /// Two names for one file.
    linked: Vec<(String, String)>,
    no_moves: bool,
    leave_at_move: Option<MoveFault>,
}

/// What goes wrong with the next move.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoveFault {
    /// The drive leaves just before the file gets its new name.
    LeaveBefore,
    /// The drive leaves just after that.
    LeaveAfter,
    /// The drive gives the file its new name, and then says that it could not.
    FailAfter,
    /// The same, and then it leaves.
    FailAfterAndLeave,
    /// Another program writes something else into the file right after that.
    Overwritten,
}

/// A shared handle to the synthetic Mac. It is every port at once.
#[derive(Clone, Default)]
pub struct SyntheticMac(Arc<Mutex<World>>);

impl SyntheticMac {
    fn world(&self) -> MutexGuard<'_, World> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Puts a card in the reader.
    pub fn insert_card(&self, mount: &str, files: Vec<SyntheticFile>) {
        self.world().cards.insert(mount.to_owned(), files);
    }

    /// Takes a card out of the reader. Its files are not Folium's to keep.
    pub fn eject_card(&self, mount: &str) {
        self.world().cards.remove(mount);
    }

    /// Shifts the dates of all files on cards, as a journey does to a card that stores
    /// local times.
    pub fn shift_card_dates(&self, seconds: i64) {
        self.world().card_clock += seconds;
    }

    /// Attaches a drive. A drive keeps its files between visits.
    pub fn attach_archive(&self, volume: Option<&str>) {
        let mut world = self.world();
        if let Some(volume) = volume {
            world.volumes.entry(volume.to_owned()).or_default();
        }
        world.mounted = volume.map(str::to_owned);
    }

    /// Places a file on a drive as if it had been there all along.
    pub fn place_on_archive(&self, volume: &str, path: &str, bytes: Vec<u8>) {
        let mut world = self.world();
        world.volumes.entry(volume.to_owned()).or_default().entry(path.to_owned()).or_insert(bytes);
    }

    /// Places a file with a date of its own, in seconds since 1970.
    pub fn place_dated(&self, volume: &str, path: &str, bytes: Vec<u8>, modified: i64) {
        self.place_on_archive(volume, path, bytes);
        self.world().dates.insert((volume.to_owned(), path.to_owned()), modified);
    }

    /// Makes two paths two names of one file.
    pub fn link(&self, one: &str, other: &str) {
        self.world().linked.push((one.to_owned(), other.to_owned()));
    }

    /// Formats the drives so that they cannot move files safely, or as usual.
    pub fn refuse_moves(&self, refuse: bool) {
        self.world().no_moves = refuse;
    }

    /// Lets the next move go wrong.
    pub fn disturb_move(&self, fault: MoveFault) {
        self.world().leave_at_move = Some(fault);
    }

    /// Whether this drive is the one attached now.
    pub fn is_mounted(&self, volume: &str) -> bool {
        self.world().mounted.as_deref() == Some(volume)
    }

    /// Moves a file out of sight, as another program might. It is kept aside.
    pub fn hide_on_archive(&self, volume: &str, path: &str) {
        let mut world = self.world();
        if let Some(bytes) = world.volumes.get_mut(volume).and_then(|files| files.remove(path)) {
            world.hidden.push((path.to_owned(), bytes));
        }
    }

    /// Lets the drive refuse every new file, as one with its lock on does.
    pub fn write_protect(&self, protect: bool) {
        self.world().write_protected = protect;
    }

    /// Makes read-back return a digest that cannot be right.
    pub fn corrupt_read_back(&self, corrupt: bool) {
        self.world().corrupt_read_back = corrupt;
    }

    /// Makes each read-back take this long, so that somebody can interrupt an import.
    pub fn slow_down(&self, read_back: Duration) {
        self.world().read_back_takes = read_back;
    }

    /// Makes each reading of a part of a file on the drive take this long.
    pub fn slow_drive_reads(&self, part: Duration) {
        self.world().drive_read_takes = part;
    }

    /// Limits the free space that drives report, or lifts the limit.
    pub fn limit_room(&self, room: Option<u64>) {
        self.world().room = room;
    }

    /// Unplugs the drive in place of the write after this many more.
    pub fn unplug_after(&self, writes: usize) {
        self.world().unplug_after = Some(writes);
    }

    /// The files of a drive with their content, for checking.
    pub fn contents_of(&self, volume: &str) -> BTreeMap<String, Vec<u8>> {
        self.world().volumes.get(volume).cloned().unwrap_or_default()
    }

    /// How often an event of this kind was recorded.
    pub fn count_events(&self, kind: &str) -> usize {
        self.world().events.iter().filter(|event| event[0] == kind).count()
    }

    /// Pulls the drive at the next read-back, once.
    pub fn leave_at_read_back(&self) {
        self.world().leave_at_read_back = true;
    }

    /// Records an event, such as a verification reported by the catalog.
    pub fn record(&self, event: &[&str]) {
        self.world().events.push(event.iter().map(|&s| s.to_owned()).collect());
    }

    /// Lets each file take this long to open for the picker.
    pub fn slow_card_down(&self, look: Duration) {
        self.world().look_takes = look;
    }

    /// The files on cards that were opened for the picker, in order.
    pub fn looked_at(&self) -> Vec<String> {
        self.world().looked_at.clone()
    }

    /// The recorded events, as the JSON the contract checker reads.
    pub fn trace_json(&self) -> String {
        serde_json::json!(self.world().events).to_string()
    }

    /// How many files a drive holds.
    pub fn files_on(&self, volume: &str) -> usize {
        self.world().volumes.get(volume).map_or(0, BTreeMap::len)
    }
}

fn file_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

fn describe(file: &SyntheticFile, clock: i64) -> SourceEntry {
    let modified = MODIFIED + clock;
    SourceEntry {
        item: ItemId::new(&*file.name),
        revision: Revision { size: file.bytes.len() as u64, modified },
        captured: file.captured.as_deref().and_then(|t| t.parse().ok()),
    }
}

/// An open synthetic source file.
pub struct SyntheticStream {
    mac: SyntheticMac,
    mount: String,
    bytes: Vec<u8>,
}

impl CardSource for SyntheticMac {
    type Stream = SyntheticStream;

    fn list(&mut self, pass: ListingPass) -> Result<Vec<SourceEntry>, SourceError> {
        let world = self.world();
        let files = world.cards.get(pass.mount().as_str()).ok_or(SourceError::Gone)?;
        Ok(files.iter().map(|file| describe(file, world.card_clock)).collect())
    }

    fn open(&mut self, pass: ReadPass) -> Result<(SourceEntry, SyntheticStream), SourceError> {
        let (mount, item) = (pass.mount().as_str(), pass.item().as_str());
        // The guard's host keeps what a picker looks at apart from the contract too.
        if pass.is_for_picker() {
            let takes = self.world().look_takes;
            std::thread::sleep(takes);
            self.world().looked_at.push(item.to_owned());
        } else {
            self.record(&["source-read", item]);
        }
        let world = self.world();
        let files = world.cards.get(mount).ok_or(SourceError::Gone)?;
        let file = files.iter().find(|f| f.name == item).ok_or(SourceError::NotFound)?;
        let stream = SyntheticStream {
            mac: self.clone(),
            mount: mount.to_owned(),
            bytes: file.bytes.clone(),
        };
        Ok((describe(file, world.card_clock), stream))
    }
}

impl SourceStream for SyntheticStream {
    fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize, SourceError> {
        if !self.mac.world().cards.contains_key(&self.mount) {
            return Err(SourceError::Gone);
        }
        Ok(copy_part(&self.bytes, offset, buffer))
    }
}

/// A synthetic archive file being written.
pub struct SyntheticNewFile {
    mac: SyntheticMac,
    volume: String,
    path: String,
}

impl World {
    fn revision_of(&self, volume: &str, path: &str) -> Option<Revision> {
        let size = self.volumes.get(volume)?.get(path)?.len() as u64;
        let date = self.dates.get(&(volume.to_owned(), path.to_owned()));
        Some(Revision { size, modified: date.copied().unwrap_or(MODIFIED) })
    }

    fn designated(&self, volume: &VolumeId) -> Result<&str, ArchiveError> {
        match self.mounted.as_deref() {
            None => Err(ArchiveError::Unavailable),
            Some(v) if v == volume.as_str() => Ok(v),
            Some(_) => Err(ArchiveError::WrongVolume),
        }
    }
}

impl ArchiveVolume for SyntheticMac {
    type File = SyntheticNewFile;

    fn mounted(&mut self) -> Option<VolumeId> {
        self.world().mounted.as_deref().map(VolumeId::new)
    }

    fn free_space(&mut self) -> Result<u64, ArchiveError> {
        let world = self.world();
        let room = world.room.unwrap_or(1 << 40);
        world.mounted.as_ref().map(|_| room).ok_or(ArchiveError::Unavailable)
    }

    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<SyntheticNewFile, ArchiveError> {
        if let Some(actual) = self.mounted() {
            self.record(&["create-exclusive", file_name(path.as_str()), actual.as_str()]);
        }
        let mut world = self.world();
        let volume = world.designated(volume)?.to_owned();
        if world.write_protected {
            return Err(ArchiveError::Failed("the drive is write-protected".into()));
        }
        let files = world.volumes.entry(volume.clone()).or_default();
        if files.contains_key(path.as_str()) {
            return Err(ArchiveError::Exists);
        }
        files.insert(path.as_str().to_owned(), Vec::new());
        Ok(SyntheticNewFile { mac: self.clone(), volume, path: path.as_str().to_owned() })
    }

    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError> {
        let takes = self.world().read_back_takes;
        std::thread::sleep(takes);
        let digest = {
            let mut world = self.world();
            if std::mem::take(&mut world.leave_at_read_back) {
                world.mounted = None;
            }
            let volume = world.designated(volume)?;
            let files = world.volumes.get(volume).ok_or(ArchiveError::NotFound)?;
            let bytes = files.get(path.as_str()).ok_or(ArchiveError::NotFound)?;
            if world.corrupt_read_back {
                "0".repeat(64).parse().expect("64 zeroes are a digest")
            } else {
                ContentDigest::of(bytes)
            }
        };
        self.record(&["readback", file_name(path.as_str()), &digest.to_string()]);
        Ok(digest)
    }
}

impl NewFile for SyntheticNewFile {
    fn append(&mut self, bytes: &[u8]) -> Result<(), ArchiveError> {
        let mut world = self.mac.world();
        match world.unplug_after {
            Some(0) => (world.unplug_after, world.mounted) = (None, None),
            Some(writes) => world.unplug_after = Some(writes - 1),
            None => {}
        }
        if world.mounted.as_deref() != Some(&self.volume) {
            return Err(ArchiveError::Unavailable);
        }
        let file = world.volumes.get_mut(&self.volume).and_then(|v| v.get_mut(&self.path));
        file.ok_or(ArchiveError::NotFound)?.extend_from_slice(bytes);
        Ok(())
    }

    fn finish(self) -> Result<Revision, ArchiveError> {
        let world = self.mac.world();
        if world.mounted.as_deref() != Some(&self.volume) {
            return Err(ArchiveError::Unavailable);
        }
        let file = world.volumes.get(&self.volume).and_then(|v| v.get(&self.path));
        let size = file.ok_or(ArchiveError::NotFound)?.len() as u64;
        Ok(Revision { size, modified: MODIFIED })
    }
}

impl DriveReader for SyntheticMac {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        let world = self.world();
        let files = world.volumes.get(world.designated(volume)?).ok_or(ArchiveError::NotFound)?;
        let after = after.map_or(Bound::Unbounded, Bound::Excluded);
        let entries = files.range::<str, _>((after, Bound::Unbounded)).take(limit);
        Ok(entries
            .filter_map(|(path, _)| {
                let found = Ok(world.revision_of(volume.as_str(), path)?);
                Some(DriveEntry { path: path.clone(), found })
            })
            .collect())
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        let world = self.world();
        world.revision_of(world.designated(volume)?, path).ok_or(ArchiveError::NotFound)
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        let takes = self.world().drive_read_takes;
        std::thread::sleep(takes);
        let world = self.world();
        let files = world.volumes.get(world.designated(volume)?).ok_or(ArchiveError::NotFound)?;
        Ok(copy_part(files.get(path).ok_or(ArchiveError::NotFound)?, offset, buffer))
    }
}

impl DriveMover for SyntheticMac {
    fn can_move(&mut self, volume: &VolumeId) -> Result<bool, ArchiveError> {
        let world = self.world();
        world.designated(volume).map(|_| !world.no_moves)
    }

    fn relocate(
        &mut self,
        volume: &VolumeId,
        Relocation { kind, from, to, stays }: Relocation<'_>,
    ) -> Result<Revision, ArchiveError> {
        self.record(&["archive-move", file_name(from.as_str())]);
        let (from, to) = (from.as_str(), to.as_str());
        let mut world = self.world();
        let volume = world.designated(volume)?.to_owned();
        if world.leave_at_move == Some(MoveFault::LeaveBefore) {
            (world.leave_at_move, world.mounted) = (None, None);
            return Err(ArchiveError::Unavailable);
        }
        if kind == MoveKind::Aside {
            let stays = stays.map(ArchivePath::as_str).unwrap_or_default();
            let one =
                |(a, b): &(String, String)| (a == from && b == stays) || (a == stays && b == from);
            if stays == from || world.linked.iter().any(one) {
                return Err(ArchiveError::Failed("both names lead to one file".into()));
            }
        }
        let files = world.volumes.entry(volume.clone()).or_default();
        if !files.contains_key(from) {
            return Err(ArchiveError::NotFound);
        }
        if files.keys().any(|path| path.eq_ignore_ascii_case(to)) {
            return Err(ArchiveError::Exists);
        }
        let bytes = files.get(from).cloned().unwrap_or_default();
        files.remove(from);
        files.insert(to.to_owned(), bytes);
        if let Some(date) = world.dates.get(&(volume.clone(), from.to_owned())).copied() {
            world.dates.insert((volume.clone(), to.to_owned()), date);
        }
        match world.leave_at_move.take() {
            Some(MoveFault::LeaveAfter) => {
                world.mounted = None;
                return Err(ArchiveError::Unavailable);
            }
            Some(fault @ (MoveFault::FailAfter | MoveFault::FailAfterAndLeave)) => {
                if fault == MoveFault::FailAfterAndLeave {
                    world.mounted = None;
                }
                return Err(ArchiveError::Failed("the drive did not answer".into()));
            }
            Some(MoveFault::Overwritten) => {
                let file = world.volumes.get_mut(&volume).and_then(|files| files.get_mut(to));
                if let Some(first) = file.and_then(|bytes| bytes.first_mut()) {
                    *first ^= 1;
                }
            }
            _ => {}
        }
        world.revision_of(&volume, to).ok_or(ArchiveError::NotFound)
    }
}

pub(crate) fn copy_part(bytes: &[u8], offset: u64, buffer: &mut [u8]) -> usize {
    let start = usize::try_from(offset).unwrap_or(usize::MAX).min(bytes.len());
    let count = buffer.len().min(bytes.len() - start);
    buffer[..count].copy_from_slice(&bytes[start..start + count]);
    count
}
