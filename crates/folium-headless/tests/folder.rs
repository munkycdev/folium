//! A folder that somebody picked and goes on working in (ADR 028). Folium reads it and does nothing
//! else, so whatever happens there is no loss that Folium has to stop for.

use folium_catalog::{Filter, Loss, Mark, SqliteCatalog};
use folium_domain::{ContentDigest, VolumeId};
use folium_engine::inventory::{
    Content, DriveEntry, DriveFile, DriveStore, Finding, Question, ScanEnd, read_rest,
};
use folium_engine::ports::Revision;
use folium_engine::{Engine, Step, Waiting};
use folium_testkit::library::raw_pair;
use folium_testkit::providers::SyntheticServices;
use folium_testkit::synthetic::SyntheticMac;
use std::time::Instant;

const FOLDER: &str = "folder";

struct Rig {
    mac: SyntheticMac,
    engine: Engine<SyntheticMac, SyntheticMac, SqliteCatalog, SyntheticServices>,
    clock: i64,
}

fn volume() -> VolumeId {
    VolumeId::new(FOLDER)
}

impl Rig {
    fn new() -> Self {
        let mac = SyntheticMac::default();
        mac.attach_archive(Some(FOLDER));
        mac.write_protect(true);
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        catalog.follow_folder(&volume()).unwrap();
        catalog.follow_folder(&volume()).unwrap();
        let services = SyntheticServices::default();
        let engine = Engine::with_feeds(mac.clone(), services, mac.clone(), catalog, volume(), 64);
        Self { mac, engine, clock: 1_700_000_000 }
    }

    /// A folder with these files, each with its name for its content.
    fn with(names: &[&str]) -> Self {
        let mut rig = Self::new();
        names.iter().for_each(|name| rig.put(name, name.as_bytes()));
        rig.look();
        rig
    }

    fn put(&mut self, path: &str, bytes: &[u8]) {
        self.clock += 1;
        self.remove(path);
        self.mac.place_dated(FOLDER, path, bytes.to_vec(), self.clock);
    }

    fn remove(&self, path: &str) {
        self.mac.hide_on_archive(FOLDER, path);
    }

    fn list(&mut self) -> i64 {
        self.engine.archive_changed();
        for _ in 0..10_000 {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                assert_eq!(waiting, Waiting::Nothing);
                return self.engine.look_to_read().expect("the rest may be read");
            }
        }
        panic!("the engine never comes to rest");
    }

    fn read(&mut self, look: i64) {
        let mut mac = self.mac.clone();
        let end = read_rest(&mut mac, self.engine.catalog_mut(), &volume(), look, || false);
        assert_eq!(end.unwrap(), ScanEnd::Complete);
        self.engine.drive_was_read().unwrap();
        assert_eq!(self.engine.question(), None);
    }

    fn look(&mut self) {
        let look = self.list();
        self.read(look);
    }

    /// A look in which something could not be opened.
    fn look_with(&mut self, files: &[&str], closed: &[(&str, &str)]) {
        let catalog = self.engine.catalog_mut();
        let look = catalog.open_look(&volume()).unwrap();
        let mut page: Vec<_> = closed
            .iter()
            .map(|(path, why)| DriveEntry { path: (*path).into(), found: Err((*why).into()) })
            .collect();
        let mut mac = self.mac.clone();
        for path in files {
            use folium_engine::inventory::DriveReader;
            let found = Ok(mac.revision(&volume(), path).unwrap());
            page.push(DriveEntry { path: (*path).into(), found });
        }
        catalog.record_listing(look, &page).unwrap();
        assert!(catalog.complete_look(look).unwrap());
    }

    fn catalog(&mut self) -> &mut SqliteCatalog {
        self.engine.catalog_mut()
    }

    fn names(&self, departed: bool) -> Vec<String> {
        let filter = Filter { departed, ..Filter::default() };
        let page = self.engine.catalog().page(&filter, None, 1000).unwrap();
        let mut names: Vec<_> = page.into_iter().map(|entry| entry.name).collect();
        names.sort();
        names
    }

    fn shown(&self) -> Vec<String> {
        self.names(false)
    }

    fn stars(&self, name: &str) -> Vec<u8> {
        let page = self.engine.catalog().page(&Filter::default(), None, 1000).unwrap();
        page.into_iter().filter(|entry| entry.name == name).map(|entry| entry.rating).collect()
    }

    fn capture(&self, name: &str) -> i64 {
        let page = self.engine.catalog().page(&Filter::default(), None, 1000).unwrap();
        page.into_iter().find(|entry| entry.name == name).expect(name).capture
    }

    fn rate(&mut self, name: &str) {
        let capture = self.capture(name);
        self.catalog().mark(&[capture], Mark::Rating(5)).unwrap();
    }
}

#[test]
fn a_photo_that_is_deleted_in_the_folder_leaves_the_view_and_comes_back_with_its_stars() {
    let mut rig = Rig::with(&["2026/a.JPG", "2026/b.JPG"]);
    rig.rate("2026/a.JPG");
    rig.remove("2026/a.JPG");
    rig.look();
    assert_eq!(rig.shown(), ["2026/b.JPG"]);
    assert_eq!(rig.names(true), ["2026/a.JPG"], "its entry stays");
    // It comes back somewhere else, and nobody has touched its content.
    rig.put("2027/again.JPG", b"2026/a.JPG");
    rig.look();
    assert_eq!(rig.shown(), ["2026/a.JPG", "2026/b.JPG"]);
    assert_eq!(rig.stars("2026/a.JPG"), [5]);
    assert_eq!(rig.names(true), [""; 0]);
}

#[test]
fn a_photo_that_moves_in_the_folder_never_leaves_the_view() {
    let mut rig = Rig::with(&["2026/a.JPG", "2026/b.JPG"]);
    rig.remove("2026/a.JPG");
    rig.put("best/a.JPG", b"2026/a.JPG");
    let look = rig.list();
    assert_eq!(rig.shown().len(), 2, "a file of its size waits to be read");
    rig.read(look);
    assert_eq!(rig.shown().len(), 2);
    assert_eq!(rig.names(true), [""; 0]);
}

/// The archive stops at 21 lost files, because it may be damaged. This would stop for good when
/// somebody sorts out a shoot.
#[test]
fn many_deleted_and_many_changed_files_stop_nothing() {
    let names: Vec<_> = (0..90).map(|n| format!("2026/{n:02}.JPG")).collect();
    let mut rig = Rig::with(&names.iter().map(String::as_str).collect::<Vec<_>>());
    names[..30].iter().for_each(|name| rig.remove(name));
    for name in &names[30..60] {
        rig.put(name, format!("{name} with a keyword").as_bytes());
    }
    rig.put("2026/new.JPG", b"new");
    rig.look();
    assert_eq!(rig.shown().len(), 61);
    assert_eq!(rig.names(true).len(), 60);
    let gone = Filter { departed: true, ..Filter::default() };
    let page = rig.catalog().page(&gone, None, 1000).unwrap();
    let count = |loss| page.iter().filter(|entry| entry.loss == Some(loss)).count();
    assert_eq!((count(Loss::Gone), count(Loss::Replaced)), (30, 30));
    let departed = rig.catalog().departed().unwrap();
    assert_eq!((departed.photos, departed.replaced), (60, 30));
}

#[test]
fn what_cannot_be_opened_is_not_gone() {
    let mut rig = Rig::with(&["a/1.JPG", "b/2.JPG", "c.JPG"]);
    rig.rate("a/1.JPG");
    let all = rig.shown();
    for closed in [
        ("a", "the folder cannot be read"),
        ("a/1.JPG", "it is only in the cloud, and Folium downloads nothing"),
        ("a", "it is hidden, left out"),
        ("", "the folder cannot be read"),
    ] {
        rig.look_with(&["b/2.JPG", "c.JPG"], &[closed]);
        assert_eq!(rig.shown(), all, "{closed:?}");
        assert_eq!(rig.engine.catalog().lost_at_once(1).unwrap(), 0);
        let report = rig.catalog().last_scan(&volume()).unwrap().unwrap();
        assert_eq!(report.unreadable, [(closed.0.to_owned(), closed.1.to_owned())]);
        rig.look();
        let report = rig.catalog().last_scan(&volume()).unwrap().unwrap();
        assert!(report.unreadable.is_empty(), "it was open this time");
        assert_eq!((rig.shown(), rig.stars("a/1.JPG")), (all.clone(), vec![5]));
    }
    // Then it is really gone.
    rig.remove("a/1.JPG");
    rig.look();
    assert_eq!(rig.shown(), ["b/2.JPG", "c.JPG"]);
}

/// It looks many times a day, and nothing in the catalog is ever removed.
#[test]
fn looking_again_and_again_does_not_fill_the_catalog() {
    let mut rig = Rig::with(&["a.JPG"]);
    let links: Vec<_> = (0..50).map(|n| format!("link {n}")).collect();
    let closed: Vec<_> = links.iter().map(|link| (link.as_str(), "it only points")).collect();
    for _ in 0..4 {
        rig.look_with(&["a.JPG"], &closed);
        let report = rig.catalog().last_scan(&volume()).unwrap().unwrap();
        assert_eq!(report.unreadable.len(), 50);
    }
    assert_eq!(rig.catalog().problems_kept().unwrap(), 50);
}

/// A folder that the drive of ADR 018 leaves for duplicates is an ordinary one here.
#[test]
fn a_folder_named_duplicates_holds_photos_like_any_other() {
    let mut rig = Rig::with(&["Duplicates/a.JPG", "b.JPG"]);
    assert_eq!(rig.shown(), ["Duplicates/a.JPG", "b.JPG"]);
    assert_eq!(rig.catalog().coverage(&volume()).unwrap().verified, 2);
    rig.remove("Duplicates/a.JPG");
    rig.look();
    assert_eq!(rig.shown(), ["b.JPG"]);
}

fn retouched(jpeg: &[u8]) -> Vec<u8> {
    [jpeg, b"retouched"].concat()
}

#[test]
fn a_pair_stays_a_pair_when_its_jpeg_is_changed() {
    let mut rig = Rig::new();
    let [(raw, raw_bytes), (jpeg, jpeg_bytes)] = raw_pair();
    rig.put(&raw, &raw_bytes);
    rig.put(&jpeg, &jpeg_bytes);
    rig.put("z.JPG", b"another");
    rig.look();
    assert_eq!(rig.shown(), [&*raw, "z.JPG"]);
    rig.rate(&raw);
    for round in 1..4 {
        let bytes = (0..round).fold(jpeg_bytes.clone(), |bytes, _| retouched(&bytes));
        rig.put(&jpeg, &bytes);
        rig.look();
        assert_eq!(rig.shown(), [&*raw, "z.JPG"], "one photo, in round {round}");
        assert_eq!(rig.stars(&raw), [5]);
    }
    rig.remove(&raw);
    rig.look();
    assert_eq!(rig.shown().len(), 2, "the JPEG is still there");
    rig.remove(&jpeg);
    rig.look();
    assert_eq!(rig.shown(), ["z.JPG"]);
}

/// A disk that shows nothing may be broken, so this is a question here too.
#[test]
fn a_folder_that_shows_nothing_at_all_loses_nothing() {
    let mut rig = Rig::with(&["a.JPG", "b.JPG"]);
    rig.remove("a.JPG");
    rig.remove("b.JPG");
    rig.engine.archive_changed();
    while !matches!(rig.engine.step().unwrap(), Step::Idle(_)) {}
    assert_eq!(rig.engine.question(), Some(Question::LooksEmpty));
    assert_eq!(rig.engine.look_to_read(), None);
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
}

/// `cargo test --release -p folium-headless --test folder -- --ignored --nocapture`
#[test]
#[ignore = "it takes half a minute"]
fn how_long_looking_again_at_a_large_folder_takes() {
    const FILES: u64 = 200_000;
    let home = tempfile::tempdir().unwrap();
    let mut catalog = SqliteCatalog::open(&home.path().join("catalog.sqlite")).unwrap();
    catalog.follow_folder(&volume()).unwrap();
    let path = |n: u64| format!("20{:02}/{:03}/DSCF{n:06}.JPG", n / 10_000, n / 500);
    let entry = |n| DriveEntry { path: path(n), found: Ok(Revision { size: n + 9, modified: 7 }) };
    let look = |catalog: &mut SqliteCatalog, gone: u64, closed: u64| {
        let begun = Instant::now();
        let look = catalog.open_look(&volume()).unwrap();
        // As when macOS has moved the contents of many photos to iCloud.
        let elsewhere =
            |n| DriveEntry { path: path(n), found: Err("it is only in the cloud".into()) };
        catalog.record_listing(look, &(0..closed).map(elsewhere).collect::<Vec<_>>()).unwrap();
        for page in (gone.max(closed)..FILES).step_by(1000) {
            let page: Vec<_> = (page..FILES.min(page + 1000)).map(entry).collect();
            catalog.record_listing(look, &page).unwrap();
        }
        let links = (0..1000).map(|n| DriveEntry {
            path: format!("links/{n}"),
            found: Err("it only points to something else, left out".into()),
        });
        catalog.record_listing(look, &links.collect::<Vec<_>>()).unwrap();
        let listed = begun.elapsed();
        assert!(catalog.complete_look(look).unwrap());
        println!(
            "a look with {gone} gone and {closed} in the cloud: {listed:?} to list, {:?} in all",
            begun.elapsed()
        );
        look
    };
    let first = look(&mut catalog, 0, 0);
    for part in 0..4 {
        let begun = Instant::now();
        for n in part * 1000..part * 1000 + 1000 {
            let file = DriveFile { path: path(n), revision: Revision { size: n + 9, modified: 7 } };
            let digest = ContentDigest::of(&n.to_le_bytes());
            let found = Finding::Read(Content { digest, head: digest }, Box::default());
            catalog.record_read(first, &file, &found, false).unwrap();
        }
        println!("1000 more files read: {:?}", begun.elapsed());
    }
    look(&mut catalog, 0, 0);
    look(&mut catalog, 5000, 0);
    look(&mut catalog, 0, 4000);
    look(&mut catalog, 0, 0);
}
