//! Defects that an independent review found in the import engine. Each test failed
//! before its fix. The last one closes a gap in the tests, not in the engine.

use folium_catalog::SqliteCatalog;
use folium_domain::{ArchivePath, CardId, ContentDigest, ItemId, MountId, VolumeId};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::moves::{DriveMover, Relocation};
use folium_engine::ports::{ArchiveError, ArchiveVolume, Attention, Revision};
use folium_engine::{Decision, Engine, Step, Waiting};
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac, SyntheticNewFile};
use std::sync::{Arc, Mutex};

const ARCHIVE: &str = "field";

/// The synthetic Mac's drive, with faults at chosen moments.
#[derive(Clone)]
struct Drive {
    mac: SyntheticMac,
    faults: Arc<Mutex<Faults>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Created {
    Really,
    NotAtAll,
}

#[derive(Default)]
struct Faults {
    /// Answers the next readings in place of the drive.
    readings: Vec<ArchiveError>,
    /// The next new file fails, and may be on the drive nevertheless.
    creation: Option<Created>,
    room: Option<u64>,
}

impl ArchiveVolume for Drive {
    type File = SyntheticNewFile;

    fn mounted(&mut self) -> Option<VolumeId> {
        self.mac.mounted()
    }

    fn free_space(&mut self) -> Result<u64, ArchiveError> {
        self.mac.free_space().map(|free| self.faults.lock().unwrap().room.unwrap_or(free))
    }

    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<SyntheticNewFile, ArchiveError> {
        let fault = self.faults.lock().unwrap().creation.take();
        if fault != Some(Created::NotAtAll) {
            let file = self.mac.create_new(volume, path)?;
            if fault.is_none() {
                return Ok(file);
            }
        }
        Err(ArchiveError::Failed("a bad cable".into()))
    }

    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError> {
        let fault = self.faults.lock().unwrap().readings.pop();
        if fault == Some(ArchiveError::Unavailable) {
            self.mac.attach_archive(None);
        }
        fault.map_or_else(|| self.mac.read_back(volume, path), Err)
    }
}

impl DriveMover for Drive {
    fn can_move(&mut self, _: &VolumeId) -> Result<bool, ArchiveError> {
        Ok(false)
    }

    fn relocate(&mut self, _: &VolumeId, _: Relocation<'_>) -> Result<Revision, ArchiveError> {
        unreachable!("an import moves nothing")
    }
}

impl DriveReader for Drive {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        self.mac.clone().list(volume, after, limit)
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        self.mac.revision(volume, path)
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        DriveReader::read_at(&mut self.mac, volume, path, offset, buffer)
    }
}

struct Rig {
    mac: SyntheticMac,
    drive: Drive,
    engine: Engine<SyntheticMac, Drive, SqliteCatalog>,
    mounts: u32,
}

impl Rig {
    fn new() -> Self {
        let mac = SyntheticMac::default();
        mac.attach_archive(Some(ARCHIVE));
        let drive = Drive { mac: mac.clone(), faults: Arc::default() };
        let catalog = SqliteCatalog::in_memory().unwrap();
        let engine = Engine::new(mac.clone(), drive.clone(), catalog, VolumeId::new(ARCHIVE), 4);
        Self { mac, drive, engine, mounts: 0 }
    }

    fn insert(&mut self, names: &[&str]) -> MountId {
        self.mounts += 1;
        let mount = MountId::new(format!("m{}", self.mounts));
        let file = |name: &&str| SyntheticFile {
            name: (*name).to_owned(),
            bytes: format!("bytes of {name}").into_bytes(),
            captured: Some("2026-12-20T09:30:00".to_owned()),
        };
        self.mac.insert_card(mount.as_str(), names.iter().map(file).collect());
        self.engine.card_mounted(mount.clone(), CardId::new("card"), "Card".into()).unwrap();
        mount
    }

    fn run(&mut self) -> Waiting {
        loop {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                return waiting;
            }
        }
    }

    fn reconnect(&mut self) {
        self.mac.attach_archive(Some(ARCHIVE));
        self.engine.archive_changed();
    }

    fn summary(&self) -> folium_engine::Summary {
        self.engine.summary(&CardId::new("card")).unwrap().unwrap()
    }

    fn resumable(&self) -> usize {
        self.engine.prompts().unwrap()[0].resumable
    }

    fn fail_reading(&self, error: ArchiveError) {
        self.drive.faults.lock().unwrap().readings.push(error);
    }
}

#[test]
fn a_new_file_that_failed_is_kept_if_it_is_there_and_looked_for_if_nobody_can_tell() {
    let first = "2026/2026-12-20/A.RAF";
    for (created, leaves) in
        [(Created::Really, false), (Created::NotAtAll, false), (Created::NotAtAll, true)]
    {
        let mut rig = Rig::new();
        rig.run();
        rig.drive.faults.lock().unwrap().creation = Some(created);
        if leaves {
            rig.fail_reading(ArchiveError::Unavailable);
        }
        let mount = rig.insert(&["A.RAF"]);
        rig.engine.decide(&mount, Decision::ImportNew).unwrap();
        rig.run();
        rig.reconnect();
        rig.run();
        if !leaves {
            assert_eq!(rig.summary().attention[0].1, Attention::ArchiveFailed);
            rig.engine.retry(&mount).unwrap();
            rig.engine.decide(&mount, Decision::Resume).unwrap();
            rig.run();
        }
        assert_eq!(rig.summary().verified(), 1, "{created:?} {leaves}");
        let files = rig.mac.contents_of(ARCHIVE);
        if created == Created::Really {
            assert!(files.len() == 2 && files[first].is_empty(), "it stays as it was: {files:?}");
        } else {
            assert!(files.len() == 1 && files.contains_key(first), "one file: {files:?}");
        }
    }
}

#[test]
fn a_file_that_could_not_be_compared_is_compared_later() {
    for error in [ArchiveError::Unavailable, ArchiveError::Failed("a bad cable".into())] {
        let mut rig = Rig::new();
        rig.run();
        // The same photograph. Another program puts it there once the drive was listed.
        let there = "2026/2026-12-20/A.RAF";
        rig.mac.place_on_archive(ARCHIVE, there, b"bytes of A.RAF".to_vec());
        rig.fail_reading(error.clone());
        let mount = rig.insert(&["A.RAF"]);
        rig.engine.decide(&mount, Decision::ImportNew).unwrap();
        rig.run();
        rig.reconnect();
        rig.run();
        if matches!(error, ArchiveError::Failed(_)) {
            assert_eq!(rig.summary().attention[0].1, Attention::ArchiveFailed);
            rig.engine.retry(&mount).unwrap();
            rig.engine.decide(&mount, Decision::Resume).unwrap();
            rig.run();
        }
        assert_eq!(rig.summary().already_archived, 1, "{error:?}");
        assert_eq!(rig.mac.files_on(ARCHIVE), 1, "{error:?}: no second copy");
    }
}

#[test]
fn a_copy_that_could_not_be_read_back_is_read_again_before_another_is_made() {
    // Trying the same file again, or approving the card afresh, both find it.
    for afresh in [false, true] {
        let mut rig = Rig::new();
        rig.fail_reading(ArchiveError::Failed("a bad cable".into()));
        let mount = rig.insert(&["A.MOV"]);
        rig.engine.decide(&mount, Decision::ImportNew).unwrap();
        assert_eq!(rig.run(), Waiting::Nothing);
        assert_eq!(rig.summary().attention[0].1, Attention::ArchiveFailed);
        assert_eq!(rig.summary().verified(), 0);
        if afresh {
            rig.engine.decide(&mount, Decision::ImportNew).unwrap();
        } else {
            rig.engine.retry(&mount).unwrap();
            rig.engine.decide(&mount, Decision::Resume).unwrap();
        }
        rig.run();
        assert!(rig.summary().complete(), "{:?}", rig.summary());
        assert_eq!(rig.mac.files_on(ARCHIVE), 1);
    }
}

#[test]
fn room_that_was_made_is_noticed() {
    let mut rig = Rig::new();
    rig.drive.faults.lock().unwrap().room = Some(3);
    let mount = rig.insert(&["A.RAF"]);
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    assert_eq!(rig.run(), Waiting::Space);
    assert_eq!(rig.run(), Waiting::Space);
    rig.drive.faults.lock().unwrap().room = Some(100);
    assert_eq!(rig.run(), Waiting::Nothing);
    assert!(rig.summary().complete());
}

#[test]
fn a_small_selection_does_not_hide_an_interrupted_import() {
    let mut rig = Rig::new();
    let names = ["A.RAF", "B.RAF", "C.RAF", "D.RAF"];
    let mount = rig.insert(&names);
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    while rig.summary().verified() < 1 {
        rig.engine.step().unwrap();
    }
    rig.engine.cancel(&mount).unwrap();
    assert_eq!(rig.resumable(), 3);
    rig.engine.decide(&mount, Decision::ImportSelected(vec![ItemId::new("C.RAF")])).unwrap();
    rig.run();
    assert!(rig.summary().complete());
    assert_eq!(rig.resumable(), 2, "B and D were approved and never copied");
    rig.engine.decide(&mount, Decision::Resume).unwrap();
    // A second click changes nothing, and another answer has to wait.
    rig.engine.decide(&mount, Decision::Resume).unwrap();
    assert!(rig.engine.decide(&mount, Decision::ImportNew).is_err());
    rig.run();
    assert_eq!((rig.resumable(), rig.mac.files_on(ARCHIVE)), (0, 4));
    assert!(matches!(
        rig.engine.decide(&mount, Decision::Resume),
        Err(folium_engine::EngineError::NothingToResume)
    ));
}

#[test]
fn an_archive_that_left_before_the_last_check_is_asked_for() {
    let mut rig = Rig::new();
    rig.fail_reading(ArchiveError::Unavailable);
    let mount = rig.insert(&["A.RAF"]);
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    assert_eq!(rig.run(), Waiting::Archive);
    assert_eq!(rig.summary().unverified, 1);
    rig.mac.attach_archive(Some("other"));
    assert_eq!(rig.run(), Waiting::WrongVolume);
    rig.reconnect();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert!(rig.summary().complete());
    assert_eq!(rig.mac.files_on(ARCHIVE), 1);
}

/// Takes the card out at every possible point, also in the middle of a file.
#[test]
fn a_card_that_leaves_at_any_moment_loses_and_repeats_nothing() {
    let names = ["A.RAF", "B.RAF", "C.RAF"];
    let mut parts = 0;
    for at in 0.. {
        let mut rig = Rig::new();
        let mount = rig.insert(&names);
        rig.engine.decide(&mount, Decision::ImportNew).unwrap();
        let mut finished = false;
        for _ in 0..at {
            finished = matches!(rig.engine.step().unwrap(), Step::Idle(_));
        }
        rig.mac.eject_card(mount.as_str());
        rig.engine.card_removed(&mount).unwrap();
        rig.run();
        let held = rig.mac.contents_of(ARCHIVE);
        let whole = held.values().filter(|bytes| bytes.len() == "bytes of A.RAF".len()).count();
        parts += held.len() - whole;
        // A part of a file is kept, and never counts as a copy.
        assert!(rig.summary().verified() <= whole, "at {at}");

        let mount = rig.insert(&names);
        // A card that left before it was listed has nothing to resume, and is asked about anew.
        let answer = if rig.resumable() > 0 { Decision::Resume } else { Decision::ImportNew };
        rig.engine.decide(&mount, answer).unwrap();
        assert_eq!(rig.run(), Waiting::Nothing, "at {at}");
        assert!(rig.summary().complete(), "at {at}");
        let drive = rig.mac.contents_of(ARCHIVE);
        assert!(held.iter().all(|(path, bytes)| drive[path] == *bytes), "at {at}");
        for name in names {
            let bytes = format!("bytes of {name}").into_bytes();
            assert_eq!(drive.values().filter(|held| **held == bytes).count(), 1, "{name} at {at}");
        }
        assert_eq!(drive.len(), names.len() + held.len() - whole, "at {at}");
        if finished {
            break;
        }
    }
    assert!(parts > 0, "the sweep met a file halfway");
}
