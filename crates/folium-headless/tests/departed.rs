//! Photos that were deleted at their source and that no other place has (ADR 022).
//! They leave every view, and nothing else about them changes.

use folium_catalog::{Departed, Filter, Left, Mark, Outlook, Provider, Set, SqliteCatalog, Unit};
use folium_domain::{CardId, MountId, VolumeId};
use folium_engine::feeds::{FeedId, FeedScope, FeedStore};
use folium_engine::inventory::{ScanEnd, read_rest, scan};
use folium_engine::{Decision, Engine, Step, Waiting};
use folium_testkit::providers::{RemoteFile, SyntheticServices};
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac};

const ARCHIVE: &str = "field";

struct Rig {
    mac: SyntheticMac,
    services: SyntheticServices,
    engine: Engine<SyntheticMac, SyntheticMac, SqliteCatalog, SyntheticServices>,
    mounts: u32,
}

fn feed(name: &str) -> FeedId {
    FeedId(format!("{name}:synthetic"))
}

fn onedrive() -> FeedId {
    feed("onedrive")
}

fn volume() -> VolumeId {
    VolumeId::new(ARCHIVE)
}

impl Rig {
    /// OneDrive and an export are followed. Whatever is copied is damaged on its way, so that
    /// photos are known and not archived.
    fn new() -> Self {
        let (mac, services) = (SyntheticMac::default(), SyntheticServices::default());
        mac.attach_archive(Some(ARCHIVE));
        mac.corrupt_read_back(true);
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        services.open_drive(&onedrive(), 2);
        services.open_drive(&feed("work"), 2);
        services.open_exports(&feed("apple"));
        for (name, provider, scope) in [
            ("onedrive", Provider::OneDrive, FeedScope::Whole),
            ("work", Provider::OneDrive, FeedScope::Whole),
            ("apple", Provider::ApplePhotos, FeedScope::Partial),
        ] {
            catalog.connect_feed(&feed(name), name, provider, scope).unwrap();
        }
        let engine =
            Engine::with_feeds(mac.clone(), services.clone(), mac.clone(), catalog, volume(), 7);
        Self { mac, services, engine, mounts: 0 }
    }

    fn catalog(&mut self) -> &mut SqliteCatalog {
        self.engine.catalog_mut()
    }

    fn check(&mut self) -> Waiting {
        self.catalog().check_feeds().unwrap();
        for _ in 0..10_000 {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                return waiting;
            }
        }
        panic!("the engine never came to rest");
    }

    /// Puts files with these names at OneDrive and reads them.
    fn read(&mut self, names: &[&str]) {
        for name in names {
            self.put(name, name);
        }
        self.check();
    }

    fn put(&self, name: &str, bytes: &str) {
        self.services.put(&onedrive(), RemoteFile::new(name, bytes.as_bytes()));
    }

    fn withdraw(&mut self, name: &str) -> RemoteFile {
        let file = self.services.withdraw(&onedrive(), name).unwrap();
        self.check();
        file
    }

    fn import(&mut self, card: &str, files: &[&str]) {
        self.mounts += 1;
        let (name, card) = (format!("m{}", self.mounts), CardId::new(card));
        let file = |name: &&str| SyntheticFile {
            name: (*name).to_owned(),
            bytes: name.as_bytes().to_vec(),
            captured: Some("2026-12-20T09:30:00".to_owned()),
        };
        self.mac.insert_card(&name, files.iter().map(file).collect());
        self.engine.card_mounted(MountId::new(&*name), card, "X-T5".into()).unwrap();
        self.engine.decide(&MountId::new(&*name), Decision::ImportNew).unwrap();
        self.check();
        self.mac.eject_card(&name);
        self.engine.card_removed(&MountId::new(&*name)).unwrap();
    }

    fn names(&mut self, filter: &Filter) -> Vec<String> {
        let mut names: Vec<_> =
            self.catalog().page(filter, None, 100).unwrap().into_iter().map(|e| e.name).collect();
        names.sort();
        names
    }

    /// What every view shows. All ways to ask have to agree on it.
    fn shown(&mut self) -> Vec<String> {
        let all = Filter::default();
        let names = self.names(&all);
        let catalog = self.catalog();
        let days = catalog.timeline(&all, Unit::Day).unwrap();
        assert_eq!(days.iter().map(|d| d.captures).sum::<u64>(), names.len() as u64);
        assert_eq!(catalog.tally(&volume()).unwrap().photos, names.len() as u64);
        names
    }

    fn departed(&mut self) -> (Vec<String>, u64) {
        let names = self.names(&Filter { departed: true, ..Filter::default() });
        let Departed { photos, unread } = self.catalog().departed().unwrap();
        assert_eq!(photos, names.len() as u64);
        (names, unread)
    }

    fn capture(&mut self, name: &str) -> i64 {
        for departed in [false, true] {
            let filter = Filter { departed, ..Filter::default() };
            let page = self.catalog().page(&filter, None, 100).unwrap();
            if let Some(entry) = page.iter().find(|entry| entry.name == name) {
                return entry.capture;
            }
        }
        panic!("{name} is not in the catalog");
    }

    fn outlook(&mut self) -> Outlook {
        self.catalog().outlook(&volume()).unwrap()
    }
}

#[test]
fn a_photo_that_was_never_archived_leaves_every_view_and_comes_back_whole() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    let photo = rig.capture("a.JPG");
    let album = rig.catalog().create_album("Best", &[photo]).unwrap();
    rig.catalog().mark(&[photo], Mark::Rating(5)).unwrap();
    rig.catalog().set_keyword(&[photo], "lake", true).unwrap();
    let album =
        |rig: &mut Rig| rig.catalog().count(&Set::Collection(album), &volume()).unwrap().captures;
    assert_eq!(album(&mut rig), 1);
    let before = rig.catalog().coverage(&volume()).unwrap();
    assert_eq!((before.files, rig.outlook().attention), (2, 2));

    let file = rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);
    assert_eq!(rig.departed(), (vec!["a.JPG".into()], 0));
    let after = rig.catalog().coverage(&volume()).unwrap();
    assert_eq!((after.files, rig.outlook().attention), (1, 1), "nothing can be done about it");
    assert!(rig.catalog().known_keywords().unwrap().is_empty());
    let search = Filter { name: Some("lake".into()), ..Filter::default() };
    assert!(rig.names(&search).is_empty());
    assert_eq!(album(&mut rig), 0);
    assert_eq!(rig.catalog().evidence(photo).unwrap().len(), 1, "its entry stays");

    rig.services.put(&onedrive(), file);
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    assert_eq!(rig.departed(), (vec![], 0));
    let entry = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    assert_eq!(entry.iter().find(|e| e.capture == photo).unwrap().rating, 5);
    assert_eq!((rig.names(&search), album(&mut rig)), (vec!["a.JPG".into()], 1));
}

#[test]
fn whatever_may_still_have_it_keeps_it_in_view() {
    // The archive, although the copy was lost since.
    let mut rig = Rig::new();
    rig.mac.corrupt_read_back(false);
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG"]);
    let path = rig.mac.contents_of(ARCHIVE).into_keys().next().unwrap();
    rig.mac.hide_on_archive(ARCHIVE, &path);
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG"]);

    // The same if it was lost before it was deleted.
    let mut rig = Rig::new();
    rig.mac.corrupt_read_back(false);
    rig.read(&["a.JPG", "b.JPG"]);
    let path = rig.mac.contents_of(ARCHIVE).into_keys().find(|p| p.ends_with("a.JPG")).unwrap();
    rig.mac.hide_on_archive(ARCHIVE, &path);
    rig.services.withdraw(&onedrive(), "a.JPG").unwrap();
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.outlook().missing, 1);
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);

    // Another source, until that has deleted it as well.
    let mut rig = Rig::new();
    rig.services.put(&feed("work"), RemoteFile::new("copy.JPG", b"a.JPG"));
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown().len(), 1);
    rig.services.withdraw(&feed("work"), "copy.JPG").unwrap();
    rig.check();
    assert!(rig.shown().is_empty());

    // One that Dave disconnected has said nothing since. Neither has one that is away.
    let mut rig = Rig::new();
    rig.services.put(&feed("work"), RemoteFile::new("copy.JPG", b"a.JPG"));
    rig.read(&["a.JPG", "b.JPG"]);
    rig.catalog().disconnect_feed(&feed("work")).unwrap();
    rig.withdraw("a.JPG");
    rig.services.out_of_reach(&onedrive(), Some("no network"));
    rig.services.withdraw(&onedrive(), "b.JPG").unwrap();
    rig.check();
    assert_eq!(rig.shown().len(), 2);

    // A card, until a look at it says otherwise. That it was formatted is no deletion at a source.
    let mut rig = Rig::new();
    rig.import("one", &["a.JPG", "b.JPG", "c.JPG"]);
    rig.read(&["a.JPG", "b.JPG"]);
    rig.withdraw("a.JPG");
    rig.withdraw("b.JPG");
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG", "c.JPG"]);
    rig.import("one", &["b.JPG", "d.JPG"]);
    assert_eq!(rig.shown(), ["b.JPG", "c.JPG", "d.JPG"], "c was never at a source");
    rig.import("two", &["a.JPG"]);
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG", "c.JPG", "d.JPG"]);
}

#[test]
fn a_file_that_nobody_has_read_may_be_the_same_one() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    // OneDrive gives it a new identity, and the drive is away, so it cannot be read.
    rig.mac.attach_archive(None);
    rig.engine.archive_changed();
    rig.services.put(&onedrive(), RemoteFile::new("moved/a.JPG", b"a.JPG"));
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    // It leaves again, unread.
    rig.withdraw("moved/a.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);
    assert_eq!(rig.departed(), (vec!["a.JPG".into()], 1));
    assert_eq!(rig.outlook().attention, 1, "nothing can be done about the one that nobody read");
    // One of the same size appears. It is back until that turns out to be another.
    rig.put("c.JPG", "other");
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.shown(), ["b.JPG", "c.JPG"]);
}

#[test]
fn only_what_a_source_says_counts() {
    // The end of a whole listing speaks by its silence, and not before that end.
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG", "c.JPG", "d.JPG"]);
    rig.services.withdraw(&onedrive(), "a.JPG").unwrap();
    rig.services.expire_cursors(&onedrive());
    rig.services.drop_after(&onedrive(), 2);
    rig.check();
    assert_eq!(rig.shown().len(), 4);
    rig.services.out_of_reach(&onedrive(), None);
    rig.check();
    assert_eq!(rig.shown(), ["b.JPG", "c.JPG", "d.JPG"]);
    // An empty one is not believed.
    for name in ["b.JPG", "c.JPG", "d.JPG"] {
        rig.services.withdraw(&onedrive(), name).unwrap();
    }
    rig.services.expire_cursors(&onedrive());
    rig.check();
    assert_eq!(rig.shown(), ["b.JPG", "c.JPG", "d.JPG"]);

    // An export names what it brings, and nothing else.
    let mut rig = Rig::new();
    let export = |name: &str| vec![RemoteFile::new(name, name.as_bytes())];
    rig.services.deliver(&feed("apple"), None, export("a.JPG"));
    rig.check();
    rig.services.deliver(&feed("apple"), None, export("b.JPG"));
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
}

#[test]
fn one_file_of_a_photo_keeps_it_and_the_other_is_no_gap() {
    let mut rig = Rig::new();
    rig.read(&["A.RAF", "A.JPG", "A.xmp"]);
    let photo = rig.capture("A.RAF");
    let raw = rig.withdraw("A.RAF");
    assert_eq!(rig.shown(), ["A.RAF"], "the photo has the name of its RAW");
    // The other one is archived, and then the photo is.
    rig.mac.corrupt_read_back(false);
    rig.catalog().retry_feed(&onedrive()).unwrap();
    rig.check();
    let gap = Filter { unarchived_on: Some(volume()), ..Filter::default() };
    assert!(rig.names(&gap).is_empty());
    let coverage = rig.catalog().coverage(&volume()).unwrap();
    assert_eq!((coverage.files, coverage.verified), (2, 2));
    let entry = rig.catalog().page(&Filter::default(), None, 9).unwrap().remove(0);
    assert_eq!((entry.capture, entry.archived_on.as_deref()), (photo, Some(ARCHIVE)));
    rig.services.put(&onedrive(), raw);
    rig.check();
    assert_eq!(rig.catalog().coverage(&volume()).unwrap().verified, 3);

    // Settings alone make no photo.
    let mut rig = Rig::new();
    rig.read(&["B.RAF", "B.xmp", "alone.xmp"]);
    rig.withdraw("B.RAF");
    rig.withdraw("alone.xmp");
    assert!(rig.shown().is_empty());
    assert_eq!(rig.departed().0, ["B.RAF"]);
    // An image that joins the RAW later brings the photo back.
    rig.read(&["B.JPG"]);
    assert_eq!(rig.shown(), ["B.RAF"]);
    assert_eq!(rig.departed(), (vec![], 0));
}

#[test]
fn an_older_version_leaves_when_the_new_one_was_read() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG"]);
    let old = rig.capture("a.JPG");
    rig.mac.attach_archive(None);
    rig.engine.archive_changed();
    let mut file = RemoteFile::new("a.JPG", b"brighter");
    file.modified = 2;
    rig.services.put(&onedrive(), file);
    rig.check();
    assert_eq!(rig.shown().len(), 1, "nobody has read the new one");
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.shown().len(), 1);
    let gone = Filter { departed: true, ..Filter::default() };
    assert_eq!(rig.catalog().page(&gone, None, 9).unwrap()[0].capture, old);
}

#[test]
fn it_is_back_when_the_drive_or_a_copy_has_it() {
    // Somebody put it on the drive by hand.
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);
    rig.mac.corrupt_read_back(false);
    rig.mac.place_on_archive(ARCHIVE, "found/a.JPG", b"a.JPG".to_vec());
    let mut mac = rig.mac.clone();
    let ScanEnd::Listed(look) = scan(&mut mac, rig.catalog(), &volume(), || false).unwrap() else {
        panic!("nothing stops it");
    };
    read_rest(&mut mac, rig.catalog(), &volume(), look, || false).unwrap();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
}

/// A file that waits for one that nobody has read does not wait for ever.
#[test]
fn a_new_version_that_nobody_reads_holds_nothing_for_ever() {
    let away = |rig: &mut Rig| {
        rig.mac.attach_archive(None);
        rig.engine.archive_changed();
    };
    let edited = |bytes: &str| {
        let mut file = RemoteFile::new("a.JPG", bytes.as_bytes());
        file.modified = bytes.len() as i64;
        file
    };
    // It was edited and then deleted.
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    away(&mut rig);
    rig.services.put(&onedrive(), edited("brighter"));
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);

    // Another file had its size, and has it no more.
    let mut rig = Rig::new();
    rig.read(&["c.JPG", "b.JPG"]);
    away(&mut rig);
    rig.services.put(&onedrive(), edited("other"));
    rig.withdraw("c.JPG");
    assert_eq!(rig.shown(), ["b.JPG", "c.JPG"]);
    rig.services.put(&onedrive(), edited("brighter"));
    rig.check();
    assert_eq!(rig.shown(), ["b.JPG"]);
}

/// The inspector says what became of a file, and not only that it is not there.
#[test]
fn a_source_says_whether_a_file_was_deleted_replaced_or_renamed() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG", "c.JPG"]);
    let [a, b, c] = ["a.JPG", "b.JPG", "c.JPG"].map(|name| rig.capture(name));
    let left = |rig: &mut Rig, photo: i64| {
        let file = rig.catalog().evidence(photo).unwrap().remove(0);
        let mut left: Vec<_> = file.copies.iter().map(|copy| copy.left).collect();
        left.retain(Option::is_some);
        (left, file.departed.is_some())
    };
    assert_eq!(left(&mut rig, a), (vec![], false));
    rig.withdraw("a.JPG");
    let version = RemoteFile { modified: 2, ..RemoteFile::new("b.JPG", b"brighter") };
    rig.services.put(&onedrive(), version);
    let renamed = RemoteFile { path: "new.JPG".into(), ..RemoteFile::new("c.JPG", b"c.JPG") };
    rig.services.put(&onedrive(), renamed);
    rig.check();
    assert_eq!(left(&mut rig, a), (vec![Some(Left::Deleted)], true));
    assert_eq!(left(&mut rig, b), (vec![Some(Left::Replaced)], true));
    assert_eq!(left(&mut rig, c), (vec![], false));
    // Then the new version is deleted too.
    rig.withdraw("b.JPG");
    assert_eq!(left(&mut rig, b), (vec![Some(Left::Deleted)], true));
}

/// Two files that are no photo together are judged apart.
#[test]
fn a_photo_that_is_parted_leaves_with_its_own_file() {
    let mut rig = Rig::new();
    rig.read(&["A.RAF", "A.JPG"]);
    let photo = rig.capture("A.RAF");
    let pair = rig.catalog().pairings_of(photo).unwrap()[0].pair.id;
    rig.withdraw("A.RAF");
    assert_eq!(rig.shown(), ["A.RAF"]);
    rig.catalog().answer_pairing(pair, false).unwrap();
    assert_eq!(rig.shown(), ["A.JPG"]);
    assert_eq!(rig.departed().0, ["A.RAF"]);
    rig.catalog().answer_pairing(pair, true).unwrap();
    assert_eq!(rig.shown(), ["A.RAF"]);
    assert!(rig.departed().0.is_empty());
}

/// A copy that waits to be read back may be good.
#[test]
fn a_copy_that_was_not_read_back_counts_until_it_proves_bad() {
    let mut rig = Rig::new();
    rig.mac.leave_at_read_back();
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG"]);
    let path = rig.mac.contents_of(ARCHIVE).into_keys().next().unwrap();
    assert!(path.ends_with("a.JPG"));
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert!(rig.shown().is_empty());
}

/// A copy that is under way has it, until that ended badly.
#[test]
fn a_copy_under_way_counts_until_it_fails() {
    let mut rig = Rig::new();
    rig.put("a.JPG", "a.JPG");
    rig.catalog().check_feeds().unwrap();
    while rig.mac.contents_of(ARCHIVE).is_empty() {
        rig.engine.step().unwrap();
    }
    rig.services.withdraw(&onedrive(), "a.JPG").unwrap();
    rig.catalog().check_feeds().unwrap();
    rig.check();
    assert!(rig.shown().is_empty());
    assert_eq!(rig.departed().0, ["a.JPG"]);
}
