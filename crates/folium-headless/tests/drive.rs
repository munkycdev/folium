//! What Folium believes about a drive that changes, breaks or shows little (ADR 018).
//! Every case here was once wrong and passed the scenarios.

use folium_catalog::{Provider, SqliteCatalog};
use folium_domain::{ArchivePath, CardId, ContentDigest, MountId, VolumeId};
use folium_engine::feeds::{FeedId, FeedScope, FeedStore};
use folium_engine::inventory::{
    Content, DriveEntry, DriveFile, DriveReader, DriveStore, Finding, Question, ScanEnd, Wanted,
    read_rest,
};
use folium_engine::moves::{DriveMover, Relocation};
use folium_engine::ports::{ArchiveError, ArchiveVolume, Asset, CatalogError, Revision};
use folium_engine::{Decision, Engine, Step, Summary, Waiting};
use folium_testkit::providers::{RemoteFile, SyntheticServices};
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac, SyntheticNewFile};
use std::collections::BTreeSet;
use std::sync::{Arc, Mutex, MutexGuard};

const ARCHIVE: &str = "field-archive";

/// What is wrong with the drive.
#[derive(Default)]
struct Faults {
    closed: Vec<String>,
    unreadable: BTreeSet<String>,
    /// Listed as before, and nothing comes when they are read.
    hollow: BTreeSet<String>,
    failed_lists: usize,
    /// Every date is this much later.
    later: i64,
}

/// A synthetic drive with faults.
#[derive(Clone)]
struct Drive(SyntheticMac, Arc<Mutex<Faults>>);

impl Drive {
    fn faults(&self) -> MutexGuard<'_, Faults> {
        self.1.lock().unwrap()
    }

    fn paths(&self) -> Vec<String> {
        self.0.contents_of(ARCHIVE).into_keys().collect()
    }

    fn find(&self, end: &str) -> String {
        self.paths().into_iter().find(|p| p.ends_with(end)).expect("the file is on the drive")
    }

    fn replace(&self, path: &str, bytes: Vec<u8>) {
        self.0.hide_on_archive(ARCHIVE, path);
        self.0.place_on_archive(ARCHIVE, path, bytes);
    }
}

impl ArchiveVolume for Drive {
    type File = SyntheticNewFile;

    fn mounted(&mut self) -> Option<VolumeId> {
        self.0.mounted()
    }

    fn free_space(&mut self) -> Result<u64, ArchiveError> {
        self.0.free_space()
    }

    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<SyntheticNewFile, ArchiveError> {
        self.0.create_new(volume, path)
    }

    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError> {
        self.0.read_back(volume, path)
    }
}

impl DriveMover for Drive {
    fn can_move(&mut self, volume: &VolumeId) -> Result<bool, ArchiveError> {
        self.0.can_move(volume)
    }

    fn relocate(
        &mut self,
        volume: &VolumeId,
        to: Relocation<'_>,
    ) -> Result<Revision, ArchiveError> {
        self.0.relocate(volume, to)
    }
}

impl DriveReader for Drive {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        let mut faults = self.1.lock().unwrap();
        if faults.failed_lists > 0 {
            faults.failed_lists -= 1;
            return Err(ArchiveError::Failed("a hiccup".into()));
        }
        let mut page = DriveReader::list(&mut self.0, volume, after, limit)?;
        page.retain(|e| !faults.closed.iter().any(|c| e.path.starts_with(&format!("{c}/"))));
        for entry in &mut page {
            entry.found = entry
                .found
                .clone()
                .map(|r| Revision { size: r.size, modified: r.modified + faults.later });
        }
        for path in faults.closed.iter().filter(|c| after.is_none_or(|a| a < c.as_str())) {
            page.push(DriveEntry { path: path.clone(), found: Err("no permission".into()) });
        }
        page.sort_by(|a, b| a.path.cmp(&b.path));
        Ok(page)
    }

    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        let mut now = self.0.revision(volume, path)?;
        now.modified += self.faults().later;
        Ok(now)
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        if self.faults().unreadable.contains(path) {
            return Err(ArchiveError::Failed("a bad sector".into()));
        }
        if self.faults().hollow.contains(path) {
            return Ok(0);
        }
        DriveReader::read_at(&mut self.0, volume, path, offset, buffer)
    }
}

struct Rig {
    drive: Drive,
    services: SyntheticServices,
    engine: Engine<SyntheticMac, Drive, SqliteCatalog, SyntheticServices>,
    mounts: u32,
}

fn volume() -> VolumeId {
    VolumeId::new(ARCHIVE)
}

fn onedrive() -> FeedId {
    FeedId("onedrive:synthetic".into())
}

fn numbered(count: usize) -> Vec<(String, Vec<u8>)> {
    (0..count).map(|n| (format!("{n:02}.JPG"), format!("bytes {n:02}").into_bytes())).collect()
}

fn named(name: &str, bytes: &[u8]) -> Vec<(String, Vec<u8>)> {
    vec![(name.into(), bytes.to_vec())]
}

impl Rig {
    fn new(chunk: usize) -> Self {
        let mac = SyntheticMac::default();
        mac.attach_archive(Some(ARCHIVE));
        let services = SyntheticServices::default();
        services.open_drive(&onedrive(), 5);
        let drive = Drive(mac.clone(), Arc::default());
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        catalog
            .connect_feed(&onedrive(), "OneDrive", Provider::OneDrive, FeedScope::Whole)
            .unwrap();
        let engine =
            Engine::with_feeds(mac, services.clone(), drive.clone(), catalog, volume(), chunk);
        Self { drive, services, engine, mounts: 0 }
    }

    fn run(&mut self) -> Waiting {
        for _ in 0..50_000 {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                return waiting;
            }
        }
        panic!("the engine never comes to rest");
    }

    fn reconnect(&mut self) -> Waiting {
        self.engine.archive_changed();
        self.run()
    }

    fn insert(&mut self, files: Vec<(String, Vec<u8>)>) {
        let files = files.into_iter().map(|(name, bytes)| SyntheticFile {
            name,
            bytes,
            captured: Some("2026-12-20T09:30:00".into()),
        });
        self.insert_files(files.collect());
    }

    fn insert_files(&mut self, files: Vec<SyntheticFile>) {
        self.mounts += 1;
        let mount = format!("mount {}", self.mounts);
        self.drive.0.insert_card(&mount, files);
        let mount = MountId::new(mount);
        self.engine.card_mounted(mount.clone(), CardId::new("card"), "card".into()).unwrap();
        self.engine.decide(&mount, Decision::ImportNew).unwrap();
    }

    fn import(&mut self, files: Vec<(String, Vec<u8>)>) -> (Waiting, Summary) {
        self.insert(files);
        let waiting = self.run();
        (waiting, self.summary())
    }

    fn summary(&self) -> Summary {
        self.engine.summary(&CardId::new("card")).unwrap().unwrap()
    }

    fn put_all(&self, files: &[(String, Vec<u8>)]) {
        for (name, bytes) in files {
            self.services.put(&onedrive(), RemoteFile::new(name, bytes));
        }
    }

    fn verified(&self) -> u64 {
        self.engine.catalog().coverage(&volume()).unwrap().verified
    }

    /// Lists the drive the way *Scan* does, while the drive stays connected.
    fn scan(&mut self) -> i64 {
        let look = self.engine.catalog_mut().open_look(&volume()).unwrap();
        let page = self.drive.list(&volume(), None, 1000).unwrap();
        self.end_scan(look, &page);
        look
    }

    fn end_scan(&mut self, look: i64, page: &[DriveEntry]) {
        let catalog = self.engine.catalog_mut();
        catalog.record_listing(look, page).unwrap();
        let ended = catalog.complete_look(look).unwrap();
        self.engine.drive_was_scanned(ended.then_some(look)).unwrap();
    }
}

#[test]
fn a_file_that_goes_while_the_drive_stays_is_not_called_archived() {
    for scanned in [false, true] {
        let mut rig = Rig::new(64);
        rig.import(numbered(2));
        rig.drive.0.hide_on_archive(ARCHIVE, &rig.drive.find("00.JPG"));
        if scanned {
            rig.scan();
        }
        let (_, summary) = rig.import(numbered(2));
        assert!(summary.complete());
        assert_eq!((summary.created, rig.drive.paths().len()), (1, 2), "scanned: {scanned}");
    }
}

#[test]
fn a_scan_that_misses_a_file_brings_it_back() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(2));
    rig.run();
    rig.drive.0.hide_on_archive(ARCHIVE, &rig.drive.find("00.JPG"));
    rig.scan();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!((rig.drive.paths().len(), rig.verified()), (2, 2));
    let report = rig.engine.catalog().last_scan(&volume()).unwrap().unwrap();
    assert_eq!((report.missing, report.restored), (0, 1), "it says that it did");
}

#[test]
fn a_large_file_that_was_edited_in_place_ends_the_question() {
    let mut rig = Rig::new(1 << 20);
    let whole = vec![7; 3 << 20];
    rig.import(named("A.RAF", &whole));
    let mut edited = whole.clone();
    edited[10] = 9;
    rig.drive.replace(&rig.drive.find("A.RAF"), edited);
    rig.engine.archive_changed();
    let (_, summary) = rig.import(named("A.RAF", &whole));
    assert_eq!((summary.created, summary.complete()), (1, true));
    assert_eq!((rig.drive.paths().len(), rig.verified()), (2, 2), "both are kept and known");
}

#[test]
fn a_page_older_than_a_copy_does_not_take_it_back() {
    let mut rig = Rig::new(4);
    rig.put_all(&named("a.JPG", b"a photograph in one source"));
    while rig.drive.paths().is_empty() {
        rig.engine.step().unwrap();
    }
    rig.engine.step().unwrap();
    let look = rig.engine.catalog_mut().open_look(&volume()).unwrap();
    let half_written = rig.drive.list(&volume(), None, 1000).unwrap();
    rig.run();
    rig.end_scan(look, &half_written);
    rig.run();
    assert_eq!((rig.drive.paths().len(), rig.verified()), (1, 1));
}

#[test]
fn a_file_that_came_after_the_listing_is_remembered() {
    let mut rig = Rig::new(64);
    let path = "2026/2026-12-20/A.RAF";
    for lost_before in [false, true] {
        rig.run();
        if lost_before {
            rig.drive.0.hide_on_archive(ARCHIVE, path);
            rig.drive.0.place_on_archive(ARCHIVE, "other.RAF", b"other".to_vec());
            rig.reconnect();
        }
        rig.drive.0.place_on_archive(ARCHIVE, path, b"bytes a".to_vec());
        for _ in 0..2 {
            let (_, summary) = rig.import(named("A.RAF", b"bytes a"));
            assert_eq!((summary.created, summary.already_archived), (0, 1));
        }
    }
    rig.reconnect();
    assert_eq!(rig.drive.paths(), [path, "other.RAF"]);
}

#[test]
fn nothing_is_created_once_there_is_a_question() {
    let mut rig = Rig::new(4);
    rig.import(numbered(30));
    rig.insert(named("NEW.RAF", b"a brand new photograph"));
    for _ in 0..3 {
        rig.engine.step().unwrap();
    }
    for path in &rig.drive.paths()[1..] {
        rig.drive.0.hide_on_archive(ARCHIVE, path);
    }
    rig.scan();
    assert_eq!(rig.run(), Waiting::Answer(Question::ManyGone(29)));
    assert_eq!(rig.drive.paths().len(), 1);
}

#[test]
fn an_answer_counts_for_the_question_that_was_shown() {
    let mut rig = Rig::new(64);
    rig.import(numbered(30));
    rig.drive.faults().closed = vec!["zz".into()];
    let shown = Question::Closed(1);
    assert_eq!(rig.reconnect(), Waiting::Answer(shown), "it is asked although nothing waits");
    for path in &rig.drive.paths()[1..] {
        rig.drive.0.hide_on_archive(ARCHIVE, path);
    }
    rig.scan();
    rig.engine.answer(shown).unwrap();
    assert_eq!(rig.run(), Waiting::Answer(Question::ManyGone(29)));
    rig.engine.answer(Question::ManyGone(29)).unwrap();
    assert_eq!(rig.run(), Waiting::Answer(shown));
    rig.engine.answer(shown).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    // The next connection asks again, because an answer can be regretted.
    assert_eq!(rig.reconnect(), Waiting::Answer(shown));
}

#[test]
fn an_empty_drive_is_never_written_to() {
    let mut rig = Rig::new(64);
    rig.import(numbered(3));
    let files = rig.drive.0.contents_of(ARCHIVE);
    for path in files.keys() {
        rig.drive.0.hide_on_archive(ARCHIVE, path);
    }
    let empty = Waiting::Answer(Question::LooksEmpty);
    assert_eq!(rig.reconnect(), empty);
    rig.insert(named("NEW.RAF", b"new"));
    for _ in 0..3 {
        rig.engine.answer(Question::LooksEmpty).unwrap();
        assert_eq!(rig.run(), empty);
    }
    assert_eq!((rig.drive.paths().len(), rig.verified()), (0, 3), "as of the last look");
    let report = rig.engine.catalog().last_scan(&volume()).unwrap().unwrap();
    assert!(report.ended.is_some() && report.interrupted, "the date of that look stays");
    for (path, bytes) in files {
        rig.drive.0.place_on_archive(ARCHIVE, &path, bytes);
    }
    rig.engine.answer(Question::LooksEmpty).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!(rig.drive.paths().len(), 4);
}

#[test]
fn a_listing_that_fails_once_can_be_repeated() {
    let mut rig = Rig::new(64);
    rig.drive.faults().failed_lists = 1;
    let (waiting, _) = rig.import(numbered(1));
    assert_eq!(waiting, Waiting::Answer(Question::CannotList));
    rig.engine.answer(Question::CannotList).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!(rig.verified(), 1);
}

#[test]
fn a_copy_that_cannot_be_read_does_not_count_and_is_made_again() {
    let mut rig = Rig::new(64);
    rig.import(numbered(1));
    let first = rig.drive.find("00.JPG");
    rig.drive.faults().unreadable.insert(first);
    rig.engine.archive_changed();
    let (waiting, summary) = rig.import(numbered(1));
    assert_eq!((waiting, summary.created), (Waiting::Nothing, 1));
    assert_eq!((summary.complete(), rig.drive.paths().len()), (true, 2));
    let (_, summary) = rig.import(numbered(1));
    assert_eq!((summary.created, summary.already_archived), (0, 1));
}

/// Which of two photos an unreadable file holds cannot be known. Both get a copy.
#[test]
fn an_unreadable_stranger_of_the_same_size_stops_nobody() {
    let mut rig = Rig::new(64);
    rig.drive.0.place_on_archive(ARCHIVE, "old/x.JPG", b"bytes 01".to_vec());
    rig.drive.faults().unreadable.insert("old/x.JPG".into());
    let (_, summary) = rig.import(numbered(2));
    assert_eq!((summary.copied, summary.attention.len()), (2, 0));
}

#[test]
fn a_folder_that_was_renamed_raises_no_alarm() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    for (path, bytes) in rig.drive.0.contents_of(ARCHIVE) {
        rig.drive.0.hide_on_archive(ARCHIVE, &path);
        rig.drive.0.place_on_archive(ARCHIVE, &format!("Sorted/{path}"), bytes);
    }
    assert_eq!(rig.reconnect(), Waiting::Nothing);
    assert_eq!((rig.drive.paths().len(), rig.verified()), (30, 30));
    let report = rig.engine.catalog().last_scan(&volume()).unwrap().unwrap();
    assert_eq!((report.missing, report.restored), (0, 0));
}

/// Edited in place, or damaged: both mean that the original is not there any more.
#[test]
fn many_files_that_changed_are_asked_about() {
    for damaged in [false, true] {
        let mut rig = Rig::new(64);
        rig.put_all(&numbered(30));
        rig.run();
        for path in rig.drive.paths() {
            if damaged {
                rig.drive.faults().unreadable.insert(path);
            } else {
                rig.drive
                    .replace(&path, b"edited: ".iter().chain(path.as_bytes()).copied().collect());
            }
        }
        rig.drive.faults().later = 1;
        assert_eq!(rig.reconnect(), Waiting::Answer(Question::ManyGone(30)));
        assert_eq!(rig.drive.paths().len(), 30, "nothing was written");
        rig.engine.answer(Question::ManyGone(30)).unwrap();
        assert_eq!(rig.run(), Waiting::Nothing);
        assert_eq!(rig.drive.paths().len(), 60);
    }
}

#[test]
fn a_shifted_clock_means_reading_again_and_no_alarm() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    rig.drive.faults().later = 3600;
    rig.engine.archive_changed();
    while rig.engine.inspection() != Some(folium_engine::Inspection::Checking) {
        rig.engine.step().unwrap();
        let outlook = rig.engine.catalog().outlook(&volume()).unwrap();
        assert_eq!((outlook.missing, outlook.attention), (0, 0));
    }
    assert!(rig.engine.catalog().outlook(&volume()).unwrap().unchecked > 0);
    // What is new at a source is known before all of that is read.
    rig.services.put(&onedrive(), RemoteFile::new("new.JPG", b"new"));
    rig.engine.catalog_mut().check_feeds().unwrap();
    rig.engine.step().unwrap();
    rig.engine.step().unwrap();
    assert_eq!(rig.engine.catalog().outlook(&volume()).unwrap().queued, 1);
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!((rig.drive.paths().len(), rig.verified()), (31, 31));
}

#[test]
fn copies_in_a_closed_folder_are_neither_lost_nor_confirmed() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(25));
    rig.run();
    let folder = rig.drive.paths()[0].split('/').next().unwrap().to_owned();
    rig.drive.faults().closed = vec![folder];
    let question = Question::Closed(1);
    assert_eq!(rig.reconnect(), Waiting::Answer(question));
    let outlook = rig.engine.catalog().outlook(&volume()).unwrap();
    assert_eq!((rig.verified(), outlook.unchecked, outlook.missing), (0, 25, 0));
    rig.engine.answer(question).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!(rig.drive.paths().len(), 25, "a source is not asked for them again");
    rig.drive.faults().closed.clear();
    assert_eq!(rig.reconnect(), Waiting::Nothing);
    assert_eq!(rig.verified(), 25);
}

#[test]
fn a_copy_that_nobody_could_read_never_counts_again_by_itself() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(1));
    rig.run();
    let first = rig.drive.find("00.JPG");
    rig.drive.faults().unreadable.insert(first.clone());
    rig.reconnect();
    rig.import(numbered(1));
    let second = rig.drive.paths().into_iter().find(|p| *p != first).unwrap();
    rig.drive.0.hide_on_archive(ARCHIVE, &second);
    assert_eq!(rig.reconnect(), Waiting::Nothing);
    assert_eq!((rig.drive.paths().len(), rig.verified()), (2, 1), "the source had it");
    rig.drive.0.hide_on_archive(ARCHIVE, &rig.drive.find(&second));
    rig.engine.catalog_mut().disconnect_feed(&onedrive()).unwrap();
    rig.reconnect();
    rig.scan();
    assert_eq!(rig.verified(), 0);
}

/// A card goes before the reading of what changed, but not before the question.
#[test]
fn a_card_does_not_pass_the_question() {
    for (new_size, written) in [(true, 0), (false, 20)] {
        let mut rig = Rig::new(64);
        rig.import(numbered(30));
        for path in rig.drive.paths() {
            let edited = if new_size { b"edited".to_vec() } else { b"BYTES 00".to_vec() };
            rig.drive.replace(&path, edited);
        }
        rig.engine.archive_changed();
        let (waiting, summary) = rig.import(numbered(30));
        assert!(matches!(waiting, Waiting::Answer(Question::ManyGone(21..=30))), "{waiting:?}");
        assert_eq!(summary.created, written, "with the same size and date only reading tells");
        let Waiting::Answer(question) = waiting else { unreachable!() };
        rig.engine.answer(question).unwrap();
        assert_eq!(rig.run(), Waiting::Nothing);
        assert!(rig.summary().complete());
        assert_eq!(rig.reconnect(), Waiting::Nothing, "it was answered");
    }
}

#[test]
fn what_a_scan_reads_can_raise_the_question() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    for path in rig.drive.paths() {
        // Of the same size, so that only reading tells.
        rig.drive.replace(&path, path.as_bytes()[path.len() - 8..].to_vec());
    }
    rig.drive.faults().later = 1;
    let look = rig.scan();
    let mut last = None;
    while let Some(file) = rig.engine.catalog().next_unknown(look, last.as_ref()).unwrap() {
        let digest = ContentDigest::of(&rig.drive.0.contents_of(ARCHIVE)[&file.path]);
        let content = Content { digest, head: digest };
        let finding = Finding::Read(content, Box::default());
        rig.engine.catalog_mut().record_read(look, &file, &finding, false).unwrap();
        rig.engine.drive_was_read().unwrap();
        last = Some(file);
    }
    assert_eq!(rig.run(), Waiting::Answer(Question::ManyGone(30)));
    assert_eq!(rig.drive.paths().len(), 30);
}

#[test]
fn a_move_long_ago_is_not_a_loss_today() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(3));
    rig.run();
    for (path, bytes) in rig.drive.0.contents_of(ARCHIVE) {
        rig.drive.0.hide_on_archive(ARCHIVE, &path);
        rig.drive.0.place_on_archive(ARCHIVE, &format!("Sorted/{path}"), bytes);
    }
    rig.reconnect();
    rig.drive.faults().closed = vec!["Sorted".into()];
    rig.reconnect();
    let outlook = rig.engine.catalog().outlook(&volume()).unwrap();
    assert_eq!((outlook.missing, outlook.unchecked), (0, 3));
}

impl Rig {
    /// Reads the rest of the drive as the app does. `before` sees the path of each file
    /// before anything of it is recorded.
    fn read_rest(&mut self, mut before: impl FnMut(&Drive, usize)) -> bool {
        let Some(look) = self.engine.look_to_read() else { return false };
        let (mut drive, faults) = (self.drive.clone(), self.drive.clone());
        let mut asked = 0;
        let mut store = Reading { engine: &mut self.engine, has_read: false };
        let end = read_rest(&mut drive, &mut store, &volume(), look, || {
            before(&faults, asked);
            asked += 1;
            false
        });
        assert_eq!(end.unwrap(), ScanEnd::Complete);
        store.has_read
    }
}

/// The catalog as the reader sees it, without the locks of the app.
struct Reading<'a> {
    engine: &'a mut Engine<SyntheticMac, Drive, SqliteCatalog, SyntheticServices>,
    has_read: bool,
}

type Kept<T> = Result<T, CatalogError>;

impl DriveStore for Reading<'_> {
    fn open_look(&mut self, _: &VolumeId) -> Kept<i64> {
        unreachable!("it makes no list of its own")
    }
    fn record_listing(&mut self, _: i64, _: &[DriveEntry]) -> Kept<()> {
        unreachable!()
    }
    fn complete_look(&mut self, _: i64) -> Kept<bool> {
        unreachable!()
    }
    fn lost_at_once(&self, _: i64) -> Kept<u64> {
        unreachable!()
    }
    fn let_go(&mut self, _: i64) -> Kept<()> {
        unreachable!()
    }
    fn closed_places(&self, _: i64) -> Kept<u64> {
        unreachable!()
    }
    fn next_unread(&self, _: i64, _: &Wanted) -> Kept<Option<DriveFile>> {
        unreachable!()
    }
    fn next_unknown(&self, look: i64, after: Option<&DriveFile>) -> Kept<Option<DriveFile>> {
        self.engine.catalog().next_unknown(look, after)
    }
    fn record_read(
        &mut self,
        look: i64,
        file: &DriveFile,
        finding: &Finding,
        proves: bool,
    ) -> Kept<()> {
        self.has_read = true;
        if *finding == Finding::Gone && self.engine.went() {
            return Ok(());
        }
        self.engine.catalog_mut().record_read(look, file, finding, proves)?;
        self.engine.drive_was_read().unwrap();
        Ok(())
    }
    fn proven_copy(&self, _: i64, _: &Asset) -> Kept<Option<DriveFile>> {
        unreachable!()
    }
}

#[test]
fn a_reading_of_hours_ago_does_not_prove_a_copy() {
    let mut rig = Rig::new(64);
    rig.drive.0.place_on_archive(ARCHIVE, "Old/00.JPG", b"bytes 00".to_vec());
    rig.run();
    assert!(rig.read_rest(|_, _| ()));
    assert_eq!(rig.verified(), 1);
    // Somebody writes into it, and neither its size nor its date shows it.
    rig.drive.replace("Old/00.JPG", b"scribble".to_vec());
    let (_, summary) = rig.import(numbered(1));
    assert_eq!((summary.created, summary.already_archived), (1, 0), "the card may be erased now");
}

#[test]
fn a_copy_that_is_edited_after_it_was_proven_is_no_copy() {
    let mut rig = Rig::new(64);
    rig.import(numbered(1));
    rig.reconnect();
    let (_, summary) = rig.import(numbered(1));
    assert_eq!(summary.already_archived, 1);
    let path = rig.drive.find("00.JPG");
    rig.drive.replace(&path, b"scribble".to_vec());
    rig.drive.faults().later = 1;
    let (_, summary) = rig.import(numbered(1));
    assert_eq!((summary.created, summary.already_archived), (1, 0));
}

#[test]
fn a_file_that_is_edited_while_it_is_read_does_not_enter_the_catalog() {
    let mut rig = Rig::new(64);
    rig.drive.0.place_on_archive(ARCHIVE, "Old/long.JPG", vec![7; 3 << 20]);
    rig.run();
    assert!(rig.read_rest(|drive, asked| {
        if asked == 2 {
            drive.replace("Old/long.JPG", vec![8; 3 << 20]);
            drive.faults().later = 1;
        }
    }));
    assert_eq!(rig.engine.catalog().coverage(&volume()).unwrap().files, 0, "a mixture of two");
    assert_eq!(rig.engine.look_to_read(), None, "the drive is listed again");
    rig.run();
    assert!(rig.read_rest(|_, _| ()));
    let coverage = rig.engine.catalog().coverage(&volume()).unwrap();
    assert_eq!((coverage.files, coverage.verified), (1, 1));
    assert!(!rig.read_rest(|_, _| ()), "everything is known");
}

#[test]
fn tidying_up_while_folium_reads_is_no_damage() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    let listed = rig.drive.paths();
    // All dates are new, so every copy is read again, and meanwhile all are moved.
    rig.drive.faults().later = 1;
    rig.engine.archive_changed();
    while rig.engine.look_to_read().is_none() {
        rig.engine.step().unwrap();
    }
    for path in &listed {
        let bytes = rig.drive.0.contents_of(ARCHIVE)[path].clone();
        rig.drive.0.hide_on_archive(ARCHIVE, path);
        rig.drive.0.place_on_archive(ARCHIVE, &format!("Sorted/{path}"), bytes);
    }
    assert_eq!(rig.run(), Waiting::Nothing, "no question");
    assert_eq!((rig.verified(), rig.drive.paths().len()), (30, 30), "nothing is copied again");
}

#[test]
fn a_drive_that_may_be_damaged_is_not_read_for_hours() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    rig.drive.0.place_on_archive(ARCHIVE, "Old/one.JPG", b"another photo".to_vec());
    for path in rig.drive.paths().into_iter().filter(|p| !p.starts_with("Old")).take(25) {
        rig.drive.0.hide_on_archive(ARCHIVE, &path);
    }
    assert_eq!(rig.reconnect(), Waiting::Answer(Question::ManyGone(25)));
    assert_eq!(rig.engine.look_to_read(), None);
    rig.engine.answer(Question::ManyGone(25)).unwrap();
    rig.run();
    assert!(rig.read_rest(|_, _| ()));
}

#[test]
fn photos_that_are_moved_one_after_the_other_meanwhile_are_not_copied_again() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(5));
    rig.run();
    // All dates are new, so every copy is read again. By then the first one is somewhere else,
    // and after the new look so are the others.
    rig.drive.faults().later = 1;
    rig.engine.archive_changed();
    for moved in [1, 4] {
        while rig.engine.look_to_read().is_none() {
            rig.engine.step().unwrap();
        }
        let there = rig.drive.paths().into_iter().filter(|path| !path.starts_with("Sorted"));
        for path in there.take(moved) {
            let bytes = rig.drive.0.contents_of(ARCHIVE)[&path].clone();
            rig.drive.0.hide_on_archive(ARCHIVE, &path);
            rig.drive.0.place_on_archive(ARCHIVE, &format!("Sorted/{path}"), bytes);
        }
        rig.engine.step().unwrap();
    }
    assert_eq!(rig.run(), Waiting::Nothing);
    let outlook = rig.engine.catalog().outlook(&volume()).unwrap();
    assert_eq!((outlook.missing, rig.drive.paths().len()), (0, 5), "in doubt, and not lost");
    assert_eq!(rig.verified(), 1, "nothing in doubt counts as a backup");
    rig.reconnect();
    assert_eq!((rig.verified(), rig.drive.paths().len()), (5, 5));
}

#[test]
fn copies_that_are_listed_and_give_nothing_are_lost() {
    let mut rig = Rig::new(64);
    rig.put_all(&numbered(30));
    rig.run();
    rig.drive.faults().hollow = rig.drive.paths().into_iter().take(25).collect();
    rig.drive.faults().later = 1;
    rig.reconnect();
    assert!(matches!(rig.run(), Waiting::Answer(Question::ManyGone(21..))), "the drive is damaged");
    assert!(rig.drive.paths().len() < 35, "nothing more is written to it");
}

#[test]
fn a_companion_lies_beside_its_photo() {
    let mut rig = Rig::new(64);
    // Another camera had the same number that day, so the photo gets another name.
    rig.drive.0.place_on_archive(ARCHIVE, "2026/2026-12-20/A.RAF", b"another camera".to_vec());
    let file = |name: &str, captured: Option<&str>| SyntheticFile {
        name: name.into(),
        bytes: name.as_bytes().to_vec(),
        captured: captured.map(String::from),
    };
    let day = Some("2026-12-20T09:30:00");
    let files = ["1/A.AAE", "1/A.RAF.xmp", "1/A.XMP", "2/A.XMP", "1/ALONE.XMP"];
    let mut files: Vec<_> = files.map(|name| file(name, None)).into();
    files.push(file("1/A.RAF", day));
    rig.insert_files(files);
    rig.run();
    assert!(rig.summary().complete());
    let mut there = rig.drive.paths();
    there.sort();
    let beside = ["A-2.AAE", "A-2.RAF", "A-2.RAF.xmp", "A-2.XMP", "A.RAF"];
    let mut expected: Vec<_> = beside.map(|name| format!("2026/2026-12-20/{name}")).into();
    // In another folder it is not known to belong to that photo.
    expected.extend(["Undated/A.XMP".into(), "Undated/ALONE.XMP".into()]);
    assert_eq!(there, expected);
}

/// Two photos of one day have the same name. Edited settings must never stand under the name of
/// the other one, because every program would apply them there.
#[test]
fn settings_never_land_beside_another_photo() {
    const PHOTO: &[u8] = include_bytes!("../../folium-domain/src/fixtures/camera.jpg");
    let mut rig = Rig::new(64);
    rig.services.put(&onedrive(), RemoteFile::new("X/A.JPG", PHOTO));
    rig.services.put(&onedrive(), RemoteFile::new("Y/A.JPG", &[PHOTO, b"more"].concat()));
    let settings = |revision: i64| RemoteFile {
        captured: None,
        modified: revision,
        ..RemoteFile::new("X/A.XMP", format!("settings {revision}").as_bytes())
    };
    rig.services.put(&onedrive(), settings(1));
    rig.run();
    rig.services.put(&onedrive(), settings(2));
    rig.engine.catalog_mut().check_feeds().unwrap();
    rig.run();
    let mut names: Vec<_> =
        rig.drive.paths().iter().map(|path| path.rsplit('/').next().unwrap().to_owned()).collect();
    names.sort();
    assert_eq!(names, ["A-2.JPG", "A.2.XMP", "A.JPG", "A.XMP"]);

    // The photo is on the drive already, where Folium did not put it, and another one has its
    // name in the folder of its date. That one may not have been read yet.
    for read in [true, false] {
        let mut rig = Rig::new(64);
        rig.drive.0.place_on_archive(ARCHIVE, "Old/A.RAF", b"this one".to_vec());
        rig.drive.0.place_on_archive(ARCHIVE, "2026/2026-12-20/A.RAF", b"another camera".to_vec());
        rig.scan();
        rig.run();
        if read {
            assert!(rig.read_rest(|_, _| ()));
        }
        let file = |name: &str, bytes: &[u8]| SyntheticFile {
            name: name.into(),
            bytes: bytes.to_vec(),
            captured: name.ends_with("RAF").then(|| "2026-12-20T09:30:00".into()),
        };
        rig.insert_files(vec![file("1/A.RAF", b"this one"), file("1/A.XMP", b"settings")]);
        rig.run();
        assert_eq!(rig.drive.paths().len(), 3);
        assert_eq!(rig.drive.find(".XMP"), "2026/2026-12-20/A (other photo).XMP", "{read}");
    }
}

/// The other way round: the settings are there first.
#[test]
fn a_photo_does_not_take_the_name_of_settings_that_are_not_its_own() {
    let file = |name: &str, bytes: &[u8]| SyntheticFile {
        name: name.into(),
        bytes: bytes.to_vec(),
        captured: (!name.starts_with('4') && !name.ends_with("XMP"))
            .then(|| "2026-12-20T09:30:00".into()),
    };
    let mut rig = Rig::new(64);
    rig.drive.0.place_on_archive(ARCHIVE, "Old/A.RAF", b"this one".to_vec());
    rig.scan();
    assert!(rig.read_rest(|_, _| ()));
    rig.insert_files(vec![file("1/A.RAF", b"this one"), file("1/A.XMP", b"settings")]);
    rig.run();
    assert_eq!(rig.drive.find(".XMP"), "2026/2026-12-20/A.XMP");
    let others = [file("2/A.RAF", b"another"), file("2/A.JPG", b"its jpeg"), file("3/B.XMP", b"b")];
    rig.insert_files(others.into());
    rig.run();
    rig.insert_files(vec![file("4/B.PNG", b"undated")]);
    rig.run();
    let mut names = rig.drive.paths();
    names.sort();
    let day = "2026/2026-12-20";
    assert_eq!(
        names,
        [
            &format!("{day}/A-2.JPG"),
            &format!("{day}/A-2.RAF"),
            &format!("{day}/A.XMP"),
            "Old/A.RAF",
            "Undated/B-2.PNG",
            "Undated/B.XMP",
        ]
    );
}

#[test]
fn a_companion_from_a_source_lies_beside_its_photo() {
    const PHOTO: &[u8] = include_bytes!("../../folium-domain/src/fixtures/camera.jpg");
    let mut rig = Rig::new(64);
    // Five files are listed at a time, and each such page is an import of its own.
    for n in 0..8 {
        let name = format!("Trip/{n}.XMP");
        let file = RemoteFile { captured: None, ..RemoteFile::new(&name, name.as_bytes()) };
        rig.services.put(&onedrive(), file);
    }
    rig.services.put(&onedrive(), RemoteFile::new("Trip/0.JPG", PHOTO));
    rig.services.put(&onedrive(), RemoteFile::new("Trip/7.JPG", &[PHOTO, b"more"].concat()));
    rig.run();
    let (beside, undated): (Vec<_>, Vec<_>) =
        rig.drive.paths().into_iter().partition(|path| path.starts_with("20"));
    let names: Vec<_> = beside.iter().map(|path| path.rsplit('/').next().unwrap()).collect();
    assert_eq!(names, ["0.JPG", "0.XMP", "7.JPG", "7.XMP"]);
    assert_eq!(undated.len(), 6);
}
