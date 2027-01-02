//! Photos that were deleted at their source and that no other place has (ADR 022).
//! They leave every view, and nothing else about them changes.

use folium_catalog::{
    Choice, Departed, Filter, Left, Loss, Mark, NewEdit, Outlook, Provider, Set, SqliteCatalog,
    Unit, Verdict,
};
use folium_domain::{CardId, MountId, VolumeId};
use folium_engine::feeds::{FeedId, FeedScope, FeedStore};
use folium_engine::inventory::{DriveEntry, DriveStore, ScanEnd, read_rest, scan};
use folium_engine::ports::Catalog;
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
    /// OneDrive and an export are followed. The drive has its lock on and takes nothing, so that
    /// photos are known and not archived.
    fn new() -> Self {
        let (mac, services) = (SyntheticMac::default(), SyntheticServices::default());
        mac.attach_archive(Some(ARCHIVE));
        mac.write_protect(true);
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
        let filter = Filter { departed: true, ..Filter::default() };
        let page = self.catalog().page(&filter, None, 100).unwrap();
        let (gone, left): (Vec<_>, Vec<_>) = page
            .into_iter()
            .partition(|entry| matches!(entry.loss, Some(Loss::Gone | Loss::Replaced)));
        let counted = self.catalog().departed().unwrap();
        assert_eq!(counted.in_part, left.len() as u64);
        assert_eq!(counted.photos, (gone.len() + left.len()) as u64);
        (gone.into_iter().map(|entry| entry.name).collect(), counted.unread)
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

    fn list(&mut self) -> i64 {
        let mut mac = self.mac.clone();
        let end = scan(&mut mac, self.catalog(), &volume(), || false).unwrap();
        let ScanEnd::Listed(look) = end else { panic!("{end:?}") };
        look
    }

    fn read_drive(&mut self, look: i64) {
        let mut mac = self.mac.clone();
        read_rest(&mut mac, self.catalog(), &volume(), look, || false).unwrap();
    }

    fn scan(&mut self) {
        let look = self.list();
        self.read_drive(look);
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
    rig.mac.write_protect(false);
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
    rig.mac.write_protect(false);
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
    rig.services.put(&onedrive(), RemoteFile::new("moved/new.JPG", b"a.JPG"));
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    // It leaves again, unread.
    rig.withdraw("moved/new.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);
    assert_eq!(rig.departed(), (vec!["a.JPG".into()], 1));
    assert_eq!(rig.outlook().attention, 1, "nothing can be done about the one that nobody read");
    // One of its size and name appears. It is back until that turns out to be another.
    rig.put("other/a.JPG", "other");
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.shown(), ["b.JPG", "other/a.JPG"]);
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
    rig.mac.write_protect(false);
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
    rig.mac.write_protect(false);
    rig.mac.place_on_archive(ARCHIVE, "found/a.JPG", b"a.JPG".to_vec());
    rig.scan();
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
    assert_eq!(rig.catalog().departed().unwrap().replaced, 1);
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

/// A copy that is under way has it, until it turns out that it broke off.
#[test]
fn a_copy_under_way_counts_until_it_broke_off() {
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.unplug_after(0);
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG"]);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert!(rig.shown().is_empty());
    assert_eq!(rig.departed().0, ["a.JPG"]);

    // One that was whole is read back, although the source has nothing any more.
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.leave_at_read_back();
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.catalog().tally(&volume()).unwrap().archived, 1);
    assert_eq!(rig.outlook().attention, 0);
}

/// The reading may have been wrong, and not the file. So may the name, if somebody has given the
/// copy another one before it was read back.
#[test]
fn a_copy_that_was_read_back_wrong_may_be_good() {
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.corrupt_read_back(true);
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG"]);
    rig.mac.corrupt_read_back(false);
    rig.scan();
    assert_eq!(rig.shown(), ["a.JPG"]);

    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.leave_at_read_back();
    rig.read(&["a.JPG"]);
    let (path, bytes) = rig.mac.contents_of(ARCHIVE).into_iter().next().unwrap();
    rig.mac.hide_on_archive(ARCHIVE, &path);
    rig.mac.place_on_archive(ARCHIVE, "mine/a.JPG", bytes);
    rig.services.withdraw(&onedrive(), "a.JPG").unwrap();
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG"]);
}

/// The drive may have it, although nobody has read that yet. That can take hours.
#[test]
fn an_unread_file_on_the_drive_may_be_the_same_one() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.mac.place_on_archive(ARCHIVE, "mine/a.JPG", b"a.JPG".to_vec());
    let look = rig.list();
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    rig.read_drive(look);
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);

    // Another one of its size turns out to be another photo.
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.withdraw("a.JPG");
    rig.mac.place_on_archive(ARCHIVE, "mine/x.JPG", b"other".to_vec());
    let look = rig.list();
    assert_eq!(rig.shown(), ["b.JPG"], "only its size speaks for it");
    rig.read_drive(look);
    assert_eq!(rig.shown(), ["b.JPG", "mine/x.JPG"]);
    // One that was there and has left the drive says nothing any more.
    rig.mac.place_on_archive(ARCHIVE, "mine/a.JPG", b"third".to_vec());
    rig.list();
    assert_eq!(rig.shown().len(), 3, "with its name as well it is back at once");
    rig.mac.hide_on_archive(ARCHIVE, "mine/a.JPG");
    rig.list();
    assert_eq!(rig.shown(), ["b.JPG", "mine/x.JPG"]);
}

/// A card is listed before it is read, and may leave in between.
#[test]
fn a_card_that_lists_it_again_brings_it_back() {
    let mut rig = Rig::new();
    rig.import("one", &["a.JPG", "b.JPG"]);
    rig.read(&["a.JPG"]);
    rig.withdraw("a.JPG");
    rig.import("one", &["b.JPG"]);
    assert_eq!(rig.shown(), ["b.JPG"]);
    let card = SyntheticFile {
        name: "a.JPG".into(),
        bytes: b"a.JPG".to_vec(),
        captured: Some("2026-12-20T09:30:00".to_owned()),
    };
    rig.mac.insert_card("again", vec![card]);
    let (mount, reads) = (MountId::new("again"), rig.mac.count_events("source-read"));
    rig.engine.card_mounted(mount.clone(), CardId::new("one"), "X-T5".into()).unwrap();
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    while rig.shown().len() == 1 {
        assert_eq!(rig.engine.step().unwrap(), Step::Worked);
    }
    assert_eq!(rig.mac.count_events("source-read"), reads, "it was only listed");
}

/// An export brings what somebody chose. Another photo of the same name is no newer version.
#[test]
fn an_export_never_takes_back_what_it_brought() {
    let mut rig = Rig::new();
    let export = |bytes: &str| vec![RemoteFile::new("IMG_1.JPG", bytes.as_bytes())];
    rig.services.deliver(&feed("apple"), None, export("summer"));
    rig.check();
    rig.services.deliver(&feed("apple"), None, export("and winter"));
    rig.check();
    assert_eq!(rig.shown().len(), 2);
    assert_eq!(rig.departed(), (vec![], 0));
    for entry in rig.catalog().page(&Filter::default(), None, 9).unwrap() {
        let files = rig.catalog().evidence(entry.capture).unwrap();
        assert!(files[0].copies.iter().all(|copy| copy.left.is_none()), "nor a word about it");
    }
}

/// A photo that has lost its RAW is not shown as one that has it.
#[test]
fn a_photo_shows_only_the_kinds_of_file_that_are_left() {
    let mut rig = Rig::new();
    rig.read(&["A.RAF", "A.JPG", "B.RAF", "B.JPG"]);
    let photo = rig.capture("A.RAF");
    let kinds = |rig: &mut Rig| {
        let filter = Filter { name: Some("A".into()), ..Filter::default() };
        let page = rig.catalog().page(&filter, None, 9).unwrap();
        let entry = page.iter().find(|entry| entry.capture == photo).unwrap();
        (entry.has_raw, entry.has_image, entry.image.clone())
    };
    assert_eq!(kinds(&mut rig), (true, true, Some("A.JPG".into())));
    let raw = rig.withdraw("A.RAF");
    assert_eq!(kinds(&mut rig), (false, true, Some("A.JPG".into())));
    assert_eq!(rig.catalog().tally(&volume()).unwrap().raw, 1);
    let one = |rig: &mut Rig| rig.catalog().departed().unwrap();
    assert_eq!(one(&mut rig), Departed { photos: 1, in_part: 1, replaced: 0, unread: 0 });
    assert_eq!(rig.catalog().together(&[photo], &volume()).unwrap().files, 1, "no gap");
    // Parting and joining count anew.
    let pair = rig.catalog().pairings_of(photo).unwrap()[0].pair.id;
    rig.catalog().answer_pairing(pair, false).unwrap();
    rig.catalog().answer_pairing(pair, true).unwrap();
    assert_eq!(kinds(&mut rig), (false, true, Some("A.JPG".into())));
    // Each file has the keywords of the photo.
    rig.catalog().set_keyword(&[photo], "lake", true).unwrap();
    assert_eq!(rig.catalog().known_keywords().unwrap(), ["lake"]);
    let jpeg = rig.withdraw("A.JPG");
    assert!(rig.catalog().known_keywords().unwrap().is_empty());
    assert_eq!(one(&mut rig), Departed { photos: 1, in_part: 0, replaced: 0, unread: 0 });
    let gone = Filter { departed: true, ..Filter::default() };
    let entry = rig.catalog().page(&gone, None, 9).unwrap().remove(0);
    assert!(
        entry.has_raw && entry.has_image && entry.loss == Some(Loss::Gone),
        "it shows what it was"
    );
    rig.services.put(&onedrive(), jpeg);
    rig.check();
    assert_eq!(kinds(&mut rig), (false, true, Some("A.JPG".into())));
    rig.services.put(&onedrive(), raw);
    rig.check();
    assert_eq!(kinds(&mut rig), (true, true, Some("A.JPG".into())));
    rig.withdraw("A.JPG");
    assert_eq!(kinds(&mut rig), (true, false, None));
}

/// What Folium never reads can never turn out to be the same file.
#[test]
fn a_file_of_an_unknown_type_holds_nothing() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.services.put(&onedrive(), RemoteFile::new("letter.pdf", b"a.JPG"));
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["b.JPG"]);
}

/// A file that nobody had read and that has another identity now was not deleted.
#[test]
fn an_unread_file_that_was_moved_is_not_called_deleted() {
    let mut rig = Rig::new();
    rig.mac.attach_archive(None);
    rig.read(&["a.JPG"]);
    let moved = RemoteFile { remote: "new".into(), ..RemoteFile::new("Trip/a.JPG", b"a.JPG") };
    rig.services.put(&onedrive(), moved);
    rig.withdraw("a.JPG");
    assert_eq!(rig.departed().1, 0);
    rig.mac.write_protect(false);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.departed().1, 0);
    assert_eq!(rig.outlook().attention, 0);
}

/// Another file of the same size says that an old one may be there, and not that it has come back.
#[test]
fn a_new_photo_of_the_same_size_brings_back_nothing() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.withdraw("a.JPG");
    rig.withdraw("b.JPG");
    rig.mac.attach_archive(None);
    rig.engine.archive_changed();
    rig.read(&["c.JPG"]);
    assert!(rig.shown().is_empty(), "c is not read yet");
    assert_eq!(rig.departed().0.len(), 2);
}

/// A folder that cannot be opened now may still have what it had.
#[test]
fn an_unread_file_in_a_closed_folder_counts() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    rig.mac.place_on_archive(ARCHIVE, "mine/a.JPG", b"a.JPG".to_vec());
    rig.list();
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    let closed = |path: &str| DriveEntry { path: path.into(), found: Err("not permitted".into()) };
    for (path, shown) in [("mine", 2), ("mine/a.JPG", 2), ("min", 1)] {
        let catalog = rig.catalog();
        let look = catalog.open_look(&volume()).unwrap();
        catalog.record_listing(look, &[closed(path)]).unwrap();
        assert!(catalog.complete_look(look).unwrap());
        assert_eq!(rig.shown().len(), shown, "{path}");
    }
}

/// Folium never reads a damaged copy again. It speaks for its own photo, and for no other.
#[test]
fn a_damaged_copy_holds_no_other_photo() {
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.corrupt_read_back(true);
    rig.read(&["x.JPG"]);
    rig.mac.corrupt_read_back(false);
    rig.mac.write_protect(true);
    rig.read(&["a.JPG"]);
    rig.scan();
    rig.withdraw("x.JPG");
    rig.withdraw("a.JPG");
    assert_eq!(rig.shown(), ["x.JPG"]);
}

/// The drive left in the middle of a copy, and the card was used again. The drive has only a part
/// of the photo, so nothing makes it arrive by itself.
#[test]
fn a_part_of_a_copy_does_not_bring_its_original_back() {
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.mac.unplug_after(0);
    rig.import("one", &["a.JPG"]);
    rig.import("one", &["c.JPG"]);
    let before = rig.outlook();
    assert_eq!(before.attention, 1);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.check();
    assert_eq!(rig.outlook().attention, 1);
    let batch = rig.catalog().unfinished_batch(&CardId::new("one")).unwrap();
    let items = batch.map_or(vec![], |batch| rig.catalog().items(batch.id).unwrap());
    assert!(items.iter().all(|item| item.item.as_str() != "a.JPG"), "{items:?}");
}

/// What the photographer said about a photo that is in view, in one line.
fn words(rig: &mut Rig, photo: i64, album: i64) -> String {
    let view = Filter { departed: false, ..Filter::default() };
    let catalog = rig.catalog();
    let entry = catalog.page(&view, None, 99).unwrap().into_iter().find(|e| e.capture == photo);
    let entry = entry.expect("it is in view");
    let about = catalog.together(&[photo], &volume()).unwrap();
    let inside = catalog.choice(album, photo).unwrap() == Choice::Include;
    let marks = (entry.flagged, entry.rejected, entry.gathered);
    format!("{} {marks:?} {} {inside}", entry.rating, about.keywords.join(","))
}

fn edited(name: &str, bytes: &str, modified: i64) -> RemoteFile {
    RemoteFile { modified, ..RemoteFile::new(name, bytes.as_bytes()) }
}

/// The catalog notes the time of a word in seconds.
fn later() {
    std::thread::sleep(std::time::Duration::from_millis(1100));
}

#[test]
fn an_edited_version_takes_over_what_was_said_about_the_old_one() {
    let mut rig = Rig::new();
    rig.read(&["a.JPG", "b.JPG"]);
    let old = rig.capture("a.JPG");
    let album = rig.catalog().create_album("Best", &[old]).unwrap();
    for mark in [Mark::Rating(5), Mark::Judged(Verdict::Pick), Mark::Gathered(true)] {
        rig.catalog().mark(&[old], mark).unwrap();
    }
    rig.catalog().set_keyword(&[old], "lake", true).unwrap();
    let said = words(&mut rig, old, album);
    assert_eq!(said, "5 (true, false, true) lake true");

    rig.services.put(&onedrive(), edited("a.JPG", "brighter", 2));
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    let new = rig.capture("a.JPG");
    assert_ne!(new, old);
    assert_eq!(words(&mut rig, new, album), said);
    let count = rig.catalog().count(&Set::Collection(album), &volume()).unwrap();
    assert_eq!(count.captures, 1);
    // The old one is listed with its own words.
    let gone = Filter { departed: true, ..Filter::default() };
    let listed = rig.catalog().page(&gone, None, 9).unwrap();
    assert_eq!(listed.iter().map(|e| (e.capture, e.rating)).collect::<Vec<_>>(), [(old, 5)]);

    // A later word stays, however often the source speaks about the file again.
    later();
    rig.catalog().mark(&[new], Mark::Rating(0)).unwrap();
    rig.catalog().set_keyword(&[new], "lake", false).unwrap();
    rig.catalog().choose(album, &[new], Choice::None).unwrap();
    let said = "0 (true, false, true)  false";
    rig.withdraw("a.JPG");
    rig.services.put(&onedrive(), edited("a.JPG", "brighter", 2));
    rig.check();
    assert_eq!(words(&mut rig, new, album), said);
    // The first version is restored, and then the second. Each has the latest words.
    rig.services.put(&onedrive(), edited("a.JPG", "a.JPG", 3));
    rig.check();
    assert_eq!((rig.capture("a.JPG"), words(&mut rig, old, album)), (old, said.into()));
    later();
    rig.catalog().mark(&[old], Mark::Judged(Verdict::Reject)).unwrap();
    rig.services.put(&onedrive(), edited("a.JPG", "brighter", 4));
    rig.check();
    assert_eq!(words(&mut rig, new, album), "0 (false, true, true)  false");
}

#[test]
fn what_was_said_about_both_versions_stays_with_the_later_word() {
    let mut rig = Rig::new();
    rig.import("one", &["a.JPG", "b.JPG"]);
    let mut file = RemoteFile::new("a.JPG", b"a.JPG");
    file.captured = Some("2026-12-20T09:30:00".into());
    rig.services.put(&onedrive(), file.clone());
    rig.check();
    let old = rig.capture("a.JPG");
    let album = rig.catalog().create_album("Best", &[]).unwrap();
    rig.catalog().mark(&[old], Mark::Rating(5)).unwrap();
    rig.catalog().mark(&[old], Mark::Judged(Verdict::Pick)).unwrap();
    rig.catalog().mark(&[old], Mark::Gathered(true)).unwrap();
    // The card still has the old one, so both are photos, and nothing goes over.
    (file.bytes, file.modified) = (b"brighter".to_vec(), 2);
    rig.services.put(&onedrive(), file.clone());
    rig.check();
    let both = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    let new = both.iter().find(|e| e.name == "a.JPG" && e.capture != old).unwrap().capture;
    rig.withdraw("a.JPG");
    rig.services.put(&onedrive(), file.clone());
    rig.check();
    assert_eq!(words(&mut rig, new, album), "0 (false, false, false)  false");
    later();
    rig.catalog().mark(&[new], Mark::Judged(Verdict::Reject)).unwrap();
    // The new one is away when the card loses the old one.
    rig.withdraw("a.JPG");
    rig.import("one", &["b.JPG"]);
    later();
    rig.catalog().set_keyword(&[old], "gone", true).unwrap();
    rig.services.put(&onedrive(), file);
    rig.check();
    assert_eq!(rig.shown(), ["a.JPG", "b.JPG"]);
    assert_eq!(words(&mut rig, new, album), "5 (false, true, true) gone false");
}

#[test]
fn another_photo_that_took_over_the_name_starts_fresh() {
    let mut rig = Rig::new();
    let taken = |day: &str, bytes: &str, modified| RemoteFile {
        captured: Some(format!("2026-12-{day}T09:30:00")),
        ..edited("a.JPG", bytes, modified)
    };
    rig.services.put(&onedrive(), taken("20", "one", 1));
    rig.check();
    let old = rig.capture("a.JPG");
    let album = rig.catalog().create_album("Best", &[old]).unwrap();
    rig.catalog().mark(&[old], Mark::Rating(5)).unwrap();
    rig.services.put(&onedrive(), taken("21", "two", 2));
    rig.check();
    let new = rig.capture("a.JPG");
    assert_eq!(words(&mut rig, new, album), "0 (false, false, false)  false");
    // A program that edits a picture can lose its capture time.
    rig.catalog().mark(&[new], Mark::Rating(3)).unwrap();
    let cropped = RemoteFile { captured: None, ..edited("a.JPG", "two, cropped", 3) };
    rig.services.put(&onedrive(), cropped);
    rig.check();
    let new = rig.capture("a.JPG");
    assert_eq!(words(&mut rig, new, album), "3 (false, false, false)  false");

    // One that is in the archive is no photo of the past, so both are shown (ADR 014).
    let mut rig = Rig::new();
    rig.mac.write_protect(false);
    rig.read(&["a.JPG"]);
    let old = rig.capture("a.JPG");
    rig.catalog().mark(&[old], Mark::Rating(5)).unwrap();
    rig.services.put(&onedrive(), edited("a.JPG", "brighter", 2));
    rig.check();
    let page = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    let mut stars: Vec<_> = page.iter().map(|e| e.rating).collect();
    stars.sort_unstable();
    assert_eq!(stars, [0, 5]);
}

#[test]
fn an_edited_jpeg_stays_with_its_raw() {
    let mut rig = Rig::new();
    let taken = |name: &str, bytes: &str, modified| RemoteFile {
        captured: Some("2026-12-20T09:30:00".into()),
        ..edited(name, bytes, modified)
    };
    rig.services.put(&onedrive(), taken("A.RAF", "raw", 1));
    rig.services.put(&onedrive(), taken("A.JPG", "jpeg", 1));
    rig.check();
    let photo = rig.capture("A.RAF");
    let album = rig.catalog().create_album("Best", &[photo]).unwrap();
    rig.catalog().mark(&[photo], Mark::Rating(4)).unwrap();
    // These are the first files of this catalog.
    rig.catalog().store_thumbnail(1, Some(b"before")).unwrap();
    rig.catalog().store_thumbnail(2, Some(b"before")).unwrap();
    rig.services.put(&onedrive(), taken("A.JPG", "brighter", 2));
    rig.check();
    assert_eq!(rig.shown(), ["A.RAF"], "still one photo");
    let entry = rig.catalog().page(&Filter::default(), None, 9).unwrap().remove(0);
    assert_eq!(entry.loss, Some(Loss::ReplacedInPart), "nothing is lost");
    let one = Departed { photos: 1, in_part: 0, replaced: 1, unread: 0 };
    assert_eq!(rig.catalog().departed().unwrap(), one);
    assert_eq!(rig.catalog().waiting_suggestions().unwrap().0, 0, "and no question");
    assert_eq!(words(&mut rig, photo, album), "4 (false, false, false)  true");
    assert_eq!(rig.catalog().thumbnail(photo).unwrap().unwrap(), b"before");
    rig.catalog().store_thumbnail(3, Some(b"after")).unwrap();
    assert_eq!(rig.catalog().thumbnail(photo).unwrap().unwrap(), b"after");

    // The RAW that comes after the edit joins the version that is left.
    rig.services.put(&onedrive(), taken("B.JPG", "one", 1));
    rig.check();
    rig.services.put(&onedrive(), taken("B.JPG", "two", 2));
    rig.check();
    rig.services.put(&onedrive(), taken("B.RAF", "raw of B", 1));
    rig.check();
    assert_eq!(rig.shown(), ["A.RAF", "B.RAF"]);
    assert_eq!(rig.catalog().waiting_suggestions().unwrap().0, 0);
    // The two are photos of their own once they are parted. What is said about one of them then
    // stays there, however often the source speaks about the other.
    let photo = rig.capture("A.RAF");
    let pairs = rig.catalog().pairings_of(photo).unwrap();
    let edit = pairs.iter().map(|pairing| pairing.pair.id).max().unwrap();
    rig.catalog().answer_pairing(edit, false).unwrap();
    let parted = rig.capture("A.JPG");
    later();
    rig.catalog().mark(&[photo], Mark::Rating(1)).unwrap();
    rig.catalog().set_keyword(&[photo], "lake", true).unwrap();
    rig.catalog().choose(album, &[photo], Choice::None).unwrap();
    rig.withdraw("A.JPG");
    rig.services.put(&onedrive(), taken("A.JPG", "brighter", 2));
    rig.check();
    assert_eq!(words(&mut rig, parted, album), "4 (false, false, false)  true");

    // What the photographer parted, an edit does not join.
    let photo = rig.capture("B.RAF");
    let pairs = rig.catalog().pairings_of(photo).unwrap();
    rig.catalog().answer_pairing(pairs[0].pair.id, false).unwrap();
    rig.services.put(&onedrive(), taken("B.JPG", "three", 3));
    rig.check();
    assert_eq!(rig.shown(), ["A.JPG", "A.RAF", "B.JPG", "B.RAF"]);
}

/// The Catalog shows the edit of a file that was deleted, and not of one that its source replaced.
#[test]
fn an_edit_shows_as_long_as_its_file_is_not_replaced() {
    let mut rig = Rig::new();
    let taken = |name: &str, bytes: &str, modified| RemoteFile {
        captured: Some("2026-12-20T09:30:00".into()),
        ..edited(name, bytes, modified)
    };
    let shows = |rig: &mut Rig, name: &str| {
        let capture = rig.capture(name);
        rig.catalog().preferred(capture).unwrap().map(|edit| edit.adjustments)
    };
    let edit_and_choose = |rig: &mut Rig, name: &str, is_raw: bool| {
        let photo = rig.capture(name);
        let files = rig.catalog().editable_files(&volume(), &[], photo).unwrap();
        let file = files.iter().find(|file| file.is_raw == is_raw).unwrap().asset;
        let adjustments = if is_raw { "of the RAW" } else { "of the JPEG" };
        let new = NewEdit {
            format: 1,
            adjustments,
            instructions: "",
            release: "",
            is_plain: false,
            strokes: &[],
        };
        let edit = rig.catalog().store_edit(file, new).unwrap();
        rig.catalog().prefer(file, Some(edit)).unwrap();
    };
    rig.services.put(&onedrive(), taken("A.RAF", "raw", 1));
    rig.services.put(&onedrive(), taken("A.JPG", "jpeg", 1));
    rig.check();
    edit_and_choose(&mut rig, "A.RAF", true);
    edit_and_choose(&mut rig, "A.RAF", false);
    assert_eq!(shows(&mut rig, "A.RAF").as_deref(), Some("of the JPEG"));
    rig.services.put(&onedrive(), taken("A.JPG", "brighter", 2));
    rig.check();
    assert_eq!(shows(&mut rig, "A.RAF").as_deref(), Some("of the RAW"), "no more the older JPEG");
    edit_and_choose(&mut rig, "A.RAF", true);
    rig.withdraw("A.RAF");
    assert_eq!(rig.shown(), ["A.RAF"]);
    assert_eq!(shows(&mut rig, "A.RAF").as_deref(), Some("of the RAW"), "its picture is kept");

    // Nothing is left of this one but its older version.
    rig.services.put(&onedrive(), taken("B.JPG", "one", 1));
    rig.check();
    edit_and_choose(&mut rig, "B.JPG", false);
    let old = rig.capture("B.JPG");
    rig.services.put(&onedrive(), taken("B.JPG", "two", 2));
    rig.check();
    let new = rig.capture("B.JPG");
    assert_ne!(old, new);
    assert_eq!(rig.catalog().preferred(new).unwrap(), None, "it was edited elsewhere already");
    assert!(rig.catalog().preferred(old).unwrap().is_some());
}

/// The day that somebody typed is not what the file says.
#[test]
fn a_typed_date_makes_no_other_photo_of_a_newer_version() {
    let mut rig = Rig::new();
    let scan = |bytes: &str, modified, captured: Option<&str>| RemoteFile {
        captured: captured.map(Into::into),
        ..edited("scan.JPG", bytes, modified)
    };
    rig.services.put(&onedrive(), scan("one", 1, None));
    rig.check();
    let old = rig.capture("scan.JPG");
    let album = rig.catalog().create_album("Best", &[old]).unwrap();
    rig.catalog().date_photos(&volume(), &[old], "1995-06-01".parse().unwrap(), None).unwrap();
    rig.services.put(&onedrive(), scan("two", 2, Some("1995-06-01T12:00:00")));
    rig.check();
    let new = rig.capture("scan.JPG");
    assert_eq!(words(&mut rig, new, album), "0 (false, false, false)  true");
}

#[test]
fn a_photo_says_what_became_of_it_and_no_copy_that_never_was() {
    let mut rig = Rig::new();
    rig.read(&["Gone.JPG", "Older.JPG", "Half.RAF", "Half.JPG", "Whole.JPG"]);
    for name in ["Gone.JPG", "Half.RAF"] {
        rig.withdraw(name);
    }
    rig.put("Older.JPG", "edited");
    rig.check();
    let gone = Filter { departed: true, ..Filter::default() };
    let mut entries = rig.catalog().page(&gone, None, 9).unwrap();
    entries.sort_by(|a, b| a.name.cmp(&b.name));
    let said: Vec<_> = entries.iter().map(|e| (e.name.as_str(), e.loss)).collect();
    let expected =
        [("Gone.JPG", Loss::Gone), ("Half.RAF", Loss::InPart), ("Older.JPG", Loss::Replaced)];
    assert_eq!(said, expected.map(|(name, loss)| (name, Some(loss))));
    let one = Departed { photos: 3, in_part: 1, replaced: 1, unread: 0 };
    assert_eq!(rig.catalog().departed().unwrap(), one, "each of them is counted once");
    let shown = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    assert_eq!(shown.iter().filter(|e| e.loss.is_some()).count(), 1, "only the one in part");
    // The drive refused every new file, so there is nothing to look for on it.
    assert!(rig.mac.contents_of(ARCHIVE).is_empty());
    for entry in entries {
        for file in rig.catalog().evidence(entry.capture).unwrap() {
            assert!(file.copies.iter().all(|c| c.storage != ARCHIVE), "{:?}", file.copies);
        }
    }
}
