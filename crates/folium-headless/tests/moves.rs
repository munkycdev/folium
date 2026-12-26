//! The two moves on the archive drive, and putting back (ADR 020).

use folium_catalog::{DateOrigin, Filter, NotOffered, Order, Set, SqliteCatalog, Within};
use folium_domain::{CardId, Criterion, Day, MountId, Rule, VolumeId};
use folium_engine::inventory::{
    DriveFile, DriveReader, DriveStore, Finding, Question, ScanEnd, read_rest,
};
use folium_engine::moves::LeftBecause;
use folium_engine::ports::Revision;
use folium_engine::{Decision, Engine, Step, Waiting};
use folium_testkit::synthetic::{MoveFault, SyntheticFile, SyntheticMac};
use std::collections::BTreeMap;

const ARCHIVE: &str = "field-archive";

fn volume() -> VolumeId {
    VolumeId::new(ARCHIVE)
}

fn day(text: &str) -> Day {
    text.parse().unwrap()
}

type Files = BTreeMap<String, Vec<u8>>;

struct Rig {
    mac: SyntheticMac,
    engine: Engine<SyntheticMac, SyntheticMac, SqliteCatalog>,
    mounts: u32,
}

impl Rig {
    /// A drive that Folium has listed and read. Each file has a path, content and date.
    fn new(files: &[(&str, &str, i64)]) -> Self {
        let mac = SyntheticMac::default();
        for (path, bytes, modified) in files {
            mac.place_dated(ARCHIVE, path, bytes.as_bytes().to_vec(), *modified);
        }
        let engine = engine(&mac, SqliteCatalog::in_memory().unwrap());
        let mut rig = Self { mac, engine, mounts: 0 };
        rig.plug();
        rig
    }

    fn plug(&mut self) {
        self.mac.attach_archive(Some(ARCHIVE));
        self.engine.archive_changed();
        self.settle();
    }

    fn unplug(&mut self) {
        self.mac.attach_archive(None);
        self.engine.archive_changed();
        self.work();
    }

    /// Folium starts again with the same catalog.
    fn restart(&mut self) {
        let empty = SqliteCatalog::in_memory().unwrap();
        let catalog = std::mem::replace(self.engine.catalog_mut(), empty);
        self.engine = engine(&self.mac, catalog);
    }

    fn work(&mut self) -> Waiting {
        for _ in 0..10_000 {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                return waiting;
            }
        }
        panic!("the engine never comes to rest");
    }

    /// Works, reads what nobody has read, and works again, like the app does.
    fn settle(&mut self) -> Waiting {
        for _ in 0..5 {
            self.work();
            let Some(look) = self.engine.look_to_read() else { break };
            let mut mac = self.mac.clone();
            let end = read_rest(&mut mac, self.engine.catalog_mut(), &volume(), look, || false);
            assert_eq!(end.unwrap(), ScanEnd::Complete);
            self.engine.drive_was_read().unwrap();
        }
        self.work()
    }

    fn catalog(&mut self) -> &mut SqliteCatalog {
        self.engine.catalog_mut()
    }

    fn files(&self) -> Files {
        self.mac.contents_of(ARCHIVE)
    }

    fn paths(&self) -> Vec<String> {
        self.files().into_keys().collect()
    }

    fn there(&self, path: &str) -> bool {
        self.files().contains_key(path)
    }

    /// Presses *Move to Duplicates* for everything that is offered.
    fn approve_aside(&mut self) {
        let offered = self.catalog().duplicates(&volume()).unwrap();
        let copies: Vec<_> =
            offered.groups.iter().flat_map(|g| g.others.iter().map(|o| o.copy)).collect();
        let units = self.catalog().aside_units(&volume(), &copies).unwrap();
        self.engine.approve_moves(units);
    }

    fn put_back_all(&mut self) {
        let made: Vec<_> =
            self.catalog().made_moves(&volume()).unwrap().iter().map(|made| made.id).collect();
        let units = self.catalog().back_units(&volume(), &made).unwrap();
        self.engine.approve_moves(units);
    }

    fn offered(&mut self) -> Vec<(String, Vec<String>)> {
        let found = self.catalog().duplicates(&volume()).unwrap();
        found
            .groups
            .into_iter()
            .map(|g| (g.stays.path, g.others.into_iter().map(|o| o.path).collect()))
            .collect()
    }

    fn not_offered(&mut self) -> Vec<(String, NotOffered)> {
        self.catalog().duplicates(&volume()).unwrap().not_offered
    }

    fn moved(&self) -> u64 {
        self.engine.moves().1.moved
    }

    fn verified(&mut self) -> u64 {
        self.catalog().coverage(&volume()).unwrap().verified
    }

    fn missing(&mut self) -> u64 {
        self.catalog().outlook(&volume()).unwrap().missing
    }

    /// The photo that has a file under this name.
    fn photo(&mut self, name: &str) -> i64 {
        let undated = self.catalog().undated(&volume()).unwrap();
        let found = undated.iter().find(|photo| photo.paths.iter().any(|path| path == name));
        found.unwrap_or_else(|| panic!("{name} is not undated: {undated:?}")).capture
    }

    fn date(&mut self, name: &str, text: &str) {
        let photo = self.photo(name);
        self.catalog().date_photos(&volume(), &[photo], day(text), None).unwrap();
        self.engine.asked_for_moves();
    }

    fn insert(&mut self, files: &[(&str, &str)]) {
        self.mounts += 1;
        let mount = format!("m{}", self.mounts);
        let file = |(name, bytes): &(&str, &str)| SyntheticFile {
            name: (*name).to_owned(),
            bytes: bytes.as_bytes().to_vec(),
            captured: None,
        };
        self.mac.insert_card(&mount, files.iter().map(file).collect());
        let mount = MountId::new(mount);
        self.engine.card_mounted(mount.clone(), CardId::new("card"), "Card".into()).unwrap();
        self.engine.decide(&mount, Decision::ImportNew).unwrap();
    }
}

fn engine(
    mac: &SyntheticMac,
    catalog: SqliteCatalog,
) -> Engine<SyntheticMac, SyntheticMac, SqliteCatalog> {
    Engine::new(mac.clone(), mac.clone(), catalog, volume(), 4)
}

/// Every content is there as often as before, whatever its name.
fn same_contents(before: &Files, after: &Files) {
    let sorted = |files: &Files| {
        let mut contents: Vec<_> = files.values().cloned().collect();
        contents.sort();
        contents
    };
    assert_eq!(sorted(before), sorted(after), "a move changed what is on the drive");
}

const TRIP: (&str, &str, i64) = ("Trips/Rome/A.JPG", "rome", 10);
const DATED: (&str, &str, i64) = ("2019/2019-07-04/A.JPG", "rome", 20);

#[test]
fn the_oldest_stays_and_the_others_go_aside_under_their_old_paths() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Trips/Rome/A 2.JPG", "rome", 30), ("B.JPG", "two", 1)]);
    let before = rig.files();
    assert_eq!(
        rig.offered(),
        [(TRIP.0.into(), vec![DATED.0.into(), String::from("Trips/Rome/A 2.JPG")])]
    );
    rig.work();
    assert_eq!(rig.files(), before, "nothing moves before Move is pressed");

    rig.approve_aside();
    assert_eq!(rig.work(), Waiting::Nothing);
    assert_eq!(
        rig.paths(),
        [
            "B.JPG",
            "Duplicates/2019/2019-07-04/A.JPG",
            "Duplicates/Trips/Rome/A 2.JPG",
            "Trips/Rome/A.JPG"
        ]
    );
    same_contents(&before, &rig.files());
    assert_eq!((rig.moved(), rig.verified(), rig.missing()), (2, 2, 0));
    assert_eq!(rig.offered(), []);
    // The one that stays is read once more for each that moves, and each at both places.
    assert_eq!(rig.mac.count_events("readback"), 6);
}

#[test]
fn equal_dates_are_decided_by_the_folder_of_the_day_and_then_by_the_path() {
    let mut rig = Rig::new(&[("Undated/A.JPG", "rome", 5), ("Copies/deep/A.JPG", "rome", 5)]);
    assert_eq!(rig.offered()[0].0, "Undated/A.JPG", "the shortest path");
    let photo = rig.photo("Undated/A.JPG");
    rig.catalog().date_photos(&volume(), &[photo], day("2019-07-04"), None).unwrap();
    rig.work();
    assert_eq!(rig.offered()[0].0, "2019/2019-07-04/A.JPG", "although its path is longer");
}

#[test]
fn what_would_be_torn_apart_is_not_offered() {
    let mut rig = Rig::new(&[
        ("Old/L.HEIC", "still", 1),
        ("New/L.HEIC", "still", 2),
        ("New/L.MOV", "motion", 2),
        ("Old/S.JPG", "settings beside", 1),
        ("New/S.JPG", "settings beside", 2),
        ("New/S.JPG.xmp", "<x>", 2),
        ("Old/P.JPG", "half a pair", 1),
        ("New/P.JPG", "half a pair", 2),
        ("New/P.RAF", "the other half", 2),
        ("Old/V.MOV", "a video", 1),
        ("New/V.MOV", "a video", 2),
        ("Old/T.photoslibrary/T.JPG", "library", 1),
        ("New/T.JPG", "library", 2),
    ]);
    assert_eq!(rig.offered(), []);
    let why: Vec<_> = rig.not_offered();
    assert_eq!(
        why,
        [
            ("New/L.HEIC".into(), NotOffered::LivePhoto),
            ("New/P.JPG".into(), NotOffered::Apart),
            ("New/S.JPG".into(), NotOffered::Companions),
        ]
    );
    let before = rig.files();
    rig.approve_aside();
    rig.work();
    assert_eq!(rig.files(), before);
}

#[test]
fn a_raw_and_its_jpeg_go_aside_together_and_get_one_number() {
    let mut rig = Rig::new(&[
        ("Old/P.JPG", "jpeg", 1),
        ("Old/P.RAF", "raw", 1),
        ("New/P.JPG", "jpeg", 2),
        ("New/P.RAF", "raw", 2),
        ("Duplicates/New/P.RAF", "something of Dave's", 1),
    ]);
    rig.approve_aside();
    rig.work();
    assert!(rig.there("Duplicates/New/P-2.JPG") && rig.there("Duplicates/New/P-2.RAF"));
    assert_eq!(rig.files()["Duplicates/New/P.RAF"], b"something of Dave's");
    rig.put_back_all();
    rig.work();
    assert!(rig.there("New/P.JPG") && rig.there("New/P.RAF"));
    assert_eq!(rig.offered().len(), 2, "they are what they were before");
}

#[test]
fn only_what_was_on_the_list_moves_and_no_half_of_a_photo() {
    let pair = [("Old/P.JPG", "jpeg", 1), ("Old/P.RAF", "raw", 1)];
    let copies = [("New/P.JPG", "jpeg", 2), ("New/P.RAF", "raw", 2)];
    let mut rig = Rig::new(&[pair[0], pair[1], copies[0], copies[1], TRIP, DATED]);
    let groups = rig.catalog().duplicates(&volume()).unwrap().groups;
    let copy = |path: &str| {
        groups.iter().flat_map(|group| &group.others).find(|file| file.path == path).unwrap().copy
    };
    let asked = [copy(DATED.0), copy("New/P.RAF")];
    let units = rig.catalog().aside_units(&volume(), &asked).unwrap();
    rig.engine.approve_moves(units);
    rig.work();
    assert!(!rig.there(DATED.0));
    assert!(rig.there("New/P.JPG") && rig.there("New/P.RAF"));
}

#[test]
fn a_group_that_stays_as_it_is_is_remembered() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    let asset = rig.catalog().duplicates(&volume()).unwrap().groups[0].asset;
    rig.catalog().keep_all(asset, true).unwrap();
    assert!(rig.catalog().duplicates(&volume()).unwrap().groups[0].keep_all);
    rig.approve_aside();
    rig.work();
    assert!(rig.there(DATED.0));
}

#[test]
fn a_file_that_changed_since_the_list_stays_where_it_is() {
    for changed in [TRIP.0, DATED.0] {
        let mut rig = Rig::new(&[TRIP, DATED]);
        rig.approve_aside();
        // The same length and date, so that only reading it can tell.
        rig.mac.hide_on_archive(ARCHIVE, changed);
        rig.mac.place_on_archive(ARCHIVE, changed, b"r0me".to_vec());
        rig.work();
        assert!(rig.there(TRIP.0) && rig.there(DATED.0), "{changed}");
        assert_eq!(rig.engine.moves().1.left[0].1, LeftBecause::Changed);
        assert_eq!(rig.mac.count_events("archive-move"), 0);
    }
}

#[test]
fn two_names_of_one_file_are_no_duplicates() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    rig.mac.link(TRIP.0, DATED.0);
    rig.approve_aside();
    rig.work();
    assert!(rig.there(TRIP.0) && rig.there(DATED.0));
    assert!(matches!(rig.engine.moves().1.left[0].1, LeftBecause::Drive(_)));
    assert_eq!(rig.missing(), 0);
}

#[test]
fn a_file_among_the_duplicates_is_never_a_copy() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Duplicates/Only.JPG", "only here", 1)]);
    rig.approve_aside();
    rig.work();
    assert_eq!(rig.verified(), 1, "what is only among the duplicates is not archived");
    let report = rig.catalog().aside_report(&volume()).unwrap();
    assert_eq!((report.files, report.proven), (2, 1));
    assert_eq!(report.only[0].path, "Duplicates/Only.JPG");
    assert_eq!(report.only[0].moved, None);

    // A card with that photo is no "already archived".
    rig.insert(&[("Only.JPG", "only here")]);
    rig.settle();
    let summary = rig.engine.summary(&CardId::new("card")).unwrap().unwrap();
    assert_eq!((summary.copied, summary.already_archived), (1, 0));
    assert!(rig.there("Undated/Only.JPG"));

    // It does not answer for the one outside either.
    rig.unplug();
    rig.mac.hide_on_archive(ARCHIVE, TRIP.0);
    rig.plug();
    assert_eq!(rig.missing(), 1);
    let only = rig.catalog().aside_report(&volume()).unwrap().only;
    assert_eq!(only.len(), 1);
    assert_eq!(only[0].path, "Duplicates/2019/2019-07-04/A.JPG");
    let moved = only[0].moved.expect("Folium moved it there");
    let units = rig.catalog().back_units(&volume(), &[moved]).unwrap();
    rig.engine.approve_moves(units);
    rig.settle();
    assert!(rig.there(DATED.0));
    assert_eq!(rig.missing(), 0);
}

#[test]
fn cleaning_the_duplicates_asks_nothing_and_loses_nothing() {
    let files: Vec<_> =
        (0..30).map(|n| (format!("Old/{n}.JPG"), format!("New/{n}.JPG"), n)).collect();
    let mut place: Vec<(&str, String, i64)> = Vec::new();
    for (old, new, n) in &files {
        place.push((old, format!("photo {n}"), 1));
        place.push((new, format!("photo {n}"), 2));
    }
    let place: Vec<_> = place.iter().map(|(p, b, m)| (*p, b.as_str(), *m)).collect();
    let mut rig = Rig::new(&place);
    rig.approve_aside();
    rig.work();
    assert_eq!(rig.moved(), 30);
    rig.unplug();
    for (_, new, _) in &files {
        rig.mac.hide_on_archive(ARCHIVE, &format!("Duplicates/{new}"));
    }
    rig.plug();
    assert_eq!(rig.engine.question(), None);
    assert_eq!((rig.verified(), rig.missing()), (30, 0));
    assert_eq!(rig.catalog().aside_report(&volume()).unwrap().files, 0);

    // The same outside is a question.
    rig.unplug();
    for (old, ..) in &files {
        rig.mac.hide_on_archive(ARCHIVE, old);
    }
    rig.mac.place_on_archive(ARCHIVE, "Other.JPG", b"other".to_vec());
    rig.plug();
    assert_eq!(rig.engine.question(), Some(Question::ManyGone(30)));
}

#[test]
fn whatever_interrupts_a_move_it_is_found_and_finished() {
    for fault in [MoveFault::LeaveBefore, MoveFault::LeaveAfter] {
        for restart in [false, true] {
            let mut rig = Rig::new(&[
                ("Old/P.JPG", "jpeg", 1),
                ("Old/P.RAF", "raw", 1),
                ("New/P.JPG", "jpeg", 2),
                ("New/P.RAF", "raw", 2),
            ]);
            let before = rig.files();
            rig.approve_aside();
            rig.mac.disturb_move(fault);
            assert_eq!(rig.work(), Waiting::Nothing);
            same_contents(&before, &rig.files());
            if restart {
                rig.restart();
            }
            rig.plug();
            assert_eq!(
                rig.paths(),
                ["Duplicates/New/P.JPG", "Duplicates/New/P.RAF", "Old/P.JPG", "Old/P.RAF"],
                "{fault:?} {restart}"
            );
            assert_eq!((rig.engine.question(), rig.missing(), rig.verified()), (None, 0, 2));
            same_contents(&before, &rig.files());
        }
    }
}

#[test]
fn what_was_not_begun_is_asked_again_after_a_restart() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    rig.approve_aside();
    rig.restart();
    rig.plug();
    assert!(rig.there(DATED.0));
    assert_eq!(rig.offered().len(), 1);
}

#[test]
fn moves_stop_when_a_file_is_not_what_it_was() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Old/B.JPG", "two", 1), ("New/B.JPG", "two", 2)]);
    rig.approve_aside();
    rig.mac.disturb_move(MoveFault::Overwritten);
    rig.work();
    let damaged = rig.engine.moves().1.damaged.clone().expect("it is named");
    assert_eq!(damaged, "Duplicates/2019/2019-07-04/A.JPG");
    assert_eq!(rig.mac.count_events("archive-move"), 1, "nothing else moves");
    let made = rig.catalog().made_moves(&volume()).unwrap();
    assert!(made[0].damaged);
    assert_eq!(rig.catalog().back_units(&volume(), &[made[0].id]).unwrap(), []);
    rig.settle();
    let only = rig.catalog().aside_report(&volume()).unwrap().only;
    assert_eq!(only[0].path, damaged, "it is no duplicate any more");
    assert_eq!(rig.missing(), 0);
}

#[test]
fn a_move_that_the_drive_forgot_is_no_loss() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    rig.approve_aside();
    rig.work();
    rig.unplug();
    let aside = "Duplicates/2019/2019-07-04/A.JPG";
    rig.mac.hide_on_archive(ARCHIVE, aside);
    rig.mac.place_dated(ARCHIVE, DATED.0, DATED.1.into(), DATED.2);
    rig.plug();
    assert_eq!((rig.missing(), rig.offered().len()), (0, 1));
    assert_eq!(rig.catalog().made_moves(&volume()).unwrap(), []);
}

#[test]
fn putting_back_needs_a_free_name() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    rig.approve_aside();
    rig.work();
    rig.mac.place_on_archive(ARCHIVE, DATED.0, b"new here".to_vec());
    rig.put_back_all();
    rig.work();
    assert_eq!(rig.files()[DATED.0], b"new here");
    assert_eq!(rig.engine.moves().1.left[0].1, LeftBecause::NameTaken);
    assert!(rig.there("Duplicates/2019/2019-07-04/A.JPG"));
}

#[test]
fn a_drive_that_cannot_move_safely_is_left_alone() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Undated/B.JPG", "two", 1)]);
    rig.mac.refuse_moves(true);
    rig.unplug();
    rig.plug();
    assert_eq!(rig.engine.can_move(), Some(false));
    rig.approve_aside();
    rig.date("Undated/B.JPG", "2019-07-04");
    rig.work();
    assert_eq!(rig.mac.count_events("archive-move"), 0);
}

#[test]
fn an_import_goes_first_and_nothing_moves_while_something_is_asked() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    rig.approve_aside();
    rig.insert(&[("C.JPG", "card")]);
    rig.work();
    let trace: Vec<Vec<String>> = serde_json::from_str(&rig.mac.trace_json()).unwrap();
    let at = |kind: &str| trace.iter().position(|event| event[0] == kind).unwrap();
    assert!(at("create-exclusive") < at("archive-move"));
}

// Out of Undated.

#[test]
fn a_typed_date_moves_a_photo_at_once_with_everything_that_belongs_to_it() {
    let mut rig = Rig::new(&[
        ("Undated/A.JPG", "photo", 1),
        ("Undated/A.JPG.xmp", "<x>", 1),
        ("Undated/B.JPG", "another", 1),
        ("2019/2019-07-04/A.JPG", "other content", 1),
    ]);
    let before = rig.files();
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.work();
    assert_eq!(
        rig.paths(),
        [
            "2019/2019-07-04/A-2.JPG",
            "2019/2019-07-04/A-2.JPG.xmp",
            "2019/2019-07-04/A.JPG",
            "Undated/B.JPG"
        ]
    );
    same_contents(&before, &rig.files());
    assert_eq!((rig.missing(), rig.verified()), (0, 4));
    let undated = rig.catalog().undated(&volume()).unwrap();
    assert_eq!(undated.len(), 1);
}

#[test]
fn a_dated_photo_gets_no_settings_of_a_photo_that_was_there() {
    let mut rig = Rig::new(&[
        ("Undated/A.JPG", "photo", 1),
        ("2019/2019-07-04/A.JPG.xmp", "<x> of a photo that is gone", 1),
    ]);
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.work();
    assert_eq!(rig.paths(), ["2019/2019-07-04/A-2.JPG", "2019/2019-07-04/A.JPG.xmp"]);
}

#[test]
fn a_typed_date_waits_for_the_drive_and_a_put_back_photo_stays() {
    let mut rig = Rig::new(&[("Undated/IMG_20190704_153012.jpg", "photo", 1)]);
    let photo = rig.photo("Undated/IMG_20190704_153012.jpg");
    rig.unplug();
    rig.catalog().date_photos(&volume(), &[photo], day("2018-01-02"), None).unwrap();
    rig.work();
    rig.restart();
    rig.plug();
    assert_eq!(rig.paths(), ["2018/2018-01-02/IMG_20190704_153012.jpg"]);

    rig.put_back_all();
    rig.work();
    rig.unplug();
    rig.plug();
    assert_eq!(rig.paths(), ["Undated/IMG_20190704_153012.jpg"], "whatever its date");
    let undated = &rig.catalog().undated(&volume()).unwrap()[0];
    assert_eq!(undated.found, Some((day("2018-01-02"), DateOrigin::Typed)));
    assert!(!undated.waits);
    // Another date is another request.
    rig.date("Undated/IMG_20190704_153012.jpg", "2017-01-02");
    rig.work();
    assert_eq!(rig.paths(), ["2017/2017-01-02/IMG_20190704_153012.jpg"]);
}

#[test]
fn a_day_without_a_time_is_no_time() {
    let mut rig = Rig::new(&[("Undated/A.JPG", "photo", 1)]);
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.work();
    let matching = |rig: &mut Rig, undecided| {
        let set = Set::Rule(Rule::Is(Criterion::TimeOfDay { from: 21, to: 5 }));
        let within = vec![Within { set, undecided, archive: volume() }];
        let filter = Filter { within, ..Filter::default() };
        rig.catalog().page_in_order(&filter, Order::Newest, 0, 9).unwrap()
    };
    assert_eq!(matching(&mut rig, false), [], "nobody knows that it was at night");
    let [photo] = &matching(&mut rig, true)[..] else { panic!("it is undecided") };
    assert_eq!(photo.captured.as_deref(), Some("2019-07-04"));
}

#[test]
fn a_date_that_folium_found_waits_for_move() {
    let mut rig = Rig::new(&[
        ("Undated/IMG_20190704_153012.jpg", "phone", 1),
        ("Undated/DSCF1.JPG", "camera", 1),
        ("Undated/IMG_30190704_153012.jpg", "the future", 1),
    ]);
    rig.work();
    assert_eq!(rig.mac.count_events("archive-move"), 0);
    let undated = rig.catalog().undated(&volume()).unwrap();
    assert!(undated.iter().all(|photo| !photo.waits));
    let found: Vec<_> =
        undated.iter().filter_map(|photo| Some((photo.capture, photo.found?))).collect();
    let [(capture, (when, DateOrigin::Name))] = found[..] else { panic!("{found:?}") };
    assert_eq!(when, day("2019-07-04"));
    // Not another day than the list shows.
    assert_eq!(rig.catalog().dated_units(&volume(), &[(capture, day("2019-07-05"))]).unwrap(), []);
    let units = rig.catalog().dated_units(&volume(), &[(capture, when)]).unwrap();
    rig.engine.approve_moves(units);
    rig.work();
    assert!(rig.there("2019/2019-07-04/IMG_20190704_153012.jpg"));
    assert_eq!(rig.catalog().undated(&volume()).unwrap().len(), 2);
}

#[test]
fn a_raw_and_its_jpeg_from_one_card_leave_undated_together() {
    let mut rig = Rig::new(&[]);
    rig.insert(&[("DCIM/P.RAF", "raw"), ("DCIM/P.JPG", "jpeg"), ("DCIM/P.XMP", "<x>")]);
    rig.settle();
    assert_eq!(rig.paths(), ["Undated/P.JPG", "Undated/P.RAF", "Undated/P.XMP"]);
    rig.date("Undated/P.JPG", "2019-07-04");
    rig.work();
    assert_eq!(
        rig.paths(),
        ["2019/2019-07-04/P.JPG", "2019/2019-07-04/P.RAF", "2019/2019-07-04/P.XMP"]
    );
}

#[test]
fn settings_that_two_photos_share_keep_both_where_they_are() {
    let mut rig = Rig::new(&[
        ("Undated/P.RAF", "one camera", 1),
        ("Undated/P.JPG", "another camera", 1),
        ("Undated/P.XMP", "<x>", 1),
    ]);
    rig.date("Undated/P.JPG", "2019-07-04");
    rig.work();
    assert_eq!(rig.mac.count_events("archive-move"), 0);
    assert!(rig.catalog().undated(&volume()).unwrap()[0].shares_settings);
    // With a date for both of them nothing stays behind.
    rig.date("Undated/P.RAF", "2019-07-04");
    rig.work();
    assert_eq!(rig.mac.count_events("archive-move"), 3);
}

// What two separate reviews of this found.

#[test]
fn nothing_vouches_for_what_nobody_has_read_in_duplicates() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Duplicates/Broken.JPG", "only copy", 1)]);
    rig.approve_aside();
    rig.work();
    let look = rig.engine.look_to_read().unwrap();
    let revision = Revision { size: 9, modified: 1 };
    let file = DriveFile { path: "Duplicates/Broken.JPG".into(), revision };
    let broken = Finding::Unreadable("a bad sector".into());
    rig.catalog().record_read(look, &file, &broken, false).unwrap();
    rig.mac.place_on_archive(ARCHIVE, "Duplicates/ByHand.JPG", b"never read".to_vec());
    rig.unplug();
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.work();
    let report = rig.catalog().aside_report(&volume()).unwrap();
    assert_eq!((report.files, report.proven), (1, 1));
    let unread: Vec<_> = report.unread.iter().map(|(path, _)| path.as_str()).collect();
    assert_eq!(unread, ["Duplicates/Broken.JPG", "Duplicates/ByHand.JPG"]);
    rig.settle();
    let report = rig.catalog().aside_report(&volume()).unwrap();
    assert_eq!((report.unread.len(), report.only.len()), (0, 2), "it is read by now");
}

#[test]
fn what_stays_is_read_again_if_the_drive_left_in_between() {
    for changed in [false, true] {
        let mut rig = Rig::new(&[TRIP, DATED]);
        rig.approve_aside();
        rig.mac.disturb_move(MoveFault::LeaveAfter);
        rig.work();
        if changed {
            // The same length and date, so that only reading it can tell.
            rig.mac.hide_on_archive(ARCHIVE, TRIP.0);
            rig.mac.place_on_archive(ARCHIVE, TRIP.0, b"r0me".to_vec());
        }
        let before = rig.mac.count_events("readback");
        rig.plug();
        assert!(rig.mac.count_events("readback") >= before + 2, "both of them are read");
        let report = rig.catalog().aside_report(&volume()).unwrap();
        assert_eq!((report.proven, report.only.len()), if changed { (0, 1) } else { (1, 0) });
    }
}

#[test]
fn nothing_moves_while_the_drive_is_listed_and_nothing_is_listed_while_files_move() {
    let files: Vec<_> =
        (0..25).map(|n| (format!("Undated/{n}.JPG"), format!("photo {n}"))).collect();
    let files: Vec<_> = files.iter().map(|(path, bytes)| (&**path, &**bytes, 1)).collect();
    let mut rig = Rig::new(&files);
    assert!(rig.engine.scan_begins().unwrap());
    let look = rig.catalog().open_look(&volume()).unwrap();
    let page = rig.mac.clone().list(&volume(), None, 10_000).unwrap();
    rig.catalog().record_listing(look, &page).unwrap();
    let undated = rig.catalog().undated(&volume()).unwrap();
    let all: Vec<_> = undated.iter().map(|photo| photo.capture).collect();
    rig.catalog().date_photos(&volume(), &all, day("2019-07-04"), None).unwrap();
    rig.work();
    assert_eq!(rig.moved(), 0, "the list would miss them");
    assert!(rig.catalog().complete_look(look).unwrap());
    rig.engine.drive_was_scanned(Some(look)).unwrap();
    rig.engine.scan_ended();
    while rig.mac.count_events("archive-move") == 0 {
        rig.engine.step().unwrap();
    }
    assert!(!rig.engine.scan_begins().unwrap());
    rig.settle();
    assert_eq!((rig.moved(), rig.verified(), rig.missing()), (25, 25, 0));
    assert_eq!(rig.engine.question(), None);
    assert_eq!(rig.catalog().made_moves(&volume()).unwrap().len(), 25);
}

#[test]
fn a_camera_that_uses_a_name_again_takes_another_photo() {
    let mut rig = Rig::new(&[]);
    rig.insert(&[("DCIM/P.RAF", "a raw of 2018")]);
    rig.settle();
    rig.mac.eject_card("m1");
    rig.engine.card_removed(&MountId::new("m1")).unwrap();
    rig.insert(&[("DCIM/P.JPG", "a jpeg of 2020")]);
    rig.settle();
    rig.date("Undated/P.JPG", "2020-07-04");
    rig.work();
    assert_eq!(rig.paths(), ["2020/2020-07-04/P.JPG", "Undated/P.RAF"]);
}

#[test]
fn it_is_known_before_which_files_a_date_moves() {
    let mut rig = Rig::new(&[
        ("Undated/S.RAF", "one", 1),
        ("Undated/S.JPG", "two", 1),
        ("Undated/S.XMP", "<x>", 1),
    ]);
    rig.insert(&[("DCIM/P.RAF", "raw"), ("DCIM/P.JPG", "jpeg")]);
    rig.settle();
    let effect = |rig: &mut Rig, photos: &[i64]| {
        let (files, some_stay) = rig.catalog().files_to_date(&volume(), photos).unwrap();
        (files.into_iter().collect::<Vec<_>>(), some_stay)
    };
    let photo = |rig: &mut Rig, name: &str| {
        let entries = rig.catalog().page_in_order(&Filter::default(), Order::Name, 0, 9).unwrap();
        let named = |id: &i64| {
            let details = rig.catalog().evidence(*id).unwrap();
            details.iter().any(|file| file.name.ends_with(name))
        };
        entries.iter().map(|entry| entry.capture).find(named).unwrap()
    };
    let (raw, jpeg) = (photo(&mut rig, "P.RAF"), photo(&mut rig, "P.JPG"));
    assert_ne!(raw, jpeg);
    for either in [raw, jpeg] {
        let both = vec!["Undated/P.JPG".to_owned(), "Undated/P.RAF".into()];
        assert_eq!(effect(&mut rig, &[either]), (both, false));
    }
    let (raw, jpeg) = (photo(&mut rig, "S.RAF"), photo(&mut rig, "S.JPG"));
    assert_eq!(effect(&mut rig, &[raw]), (vec![], true));
    assert_eq!(effect(&mut rig, &[raw, jpeg]).0.len(), 3);
    assert!(!effect(&mut rig, &[raw, jpeg]).1);
}

#[test]
fn stop_also_stops_what_was_typed_and_each_request_is_counted_alone() {
    let mut rig = Rig::new(&[
        TRIP,
        DATED,
        ("Undated/A.JPG", "a", 1),
        ("Undated/B.JPG", "b", 1),
        ("Undated/C.JPG", "c", 1),
    ]);
    rig.approve_aside();
    rig.work();
    let undated = rig.catalog().undated(&volume()).unwrap();
    let all: Vec<_> = undated.iter().map(|photo| photo.capture).collect();
    rig.catalog().date_photos(&volume(), &all, day("2019-07-04"), None).unwrap();
    rig.engine.asked_for_moves();
    assert_eq!(rig.moved(), 0, "the duplicate was asked for before");
    while rig.moved() == 0 {
        rig.engine.step().unwrap();
    }
    rig.engine.stop_moves().unwrap();
    rig.work();
    assert_eq!(rig.moved(), 1);
    let left = rig.catalog().undated(&volume()).unwrap();
    assert_eq!(left.len(), 2);
    // They are offered with their date, and nothing moves before somebody asks again.
    assert!(left.iter().all(|photo| photo.found.is_some() && !photo.waits && !photo.left_out));
    rig.restart();
    rig.plug();
    assert_eq!(rig.catalog().undated(&volume()).unwrap().len(), 2);
}

#[test]
fn a_file_is_queued_once() {
    let mut files: Vec<_> =
        (0..25).map(|n| (format!("Old/{n}.JPG"), format!("photo {n}"), 1)).collect();
    for (path, bytes, modified) in [TRIP, DATED] {
        files.push((path.into(), bytes.into(), modified));
    }
    let files: Vec<_> = files.iter().map(|(p, b, m)| (&**p, &**b, *m)).collect();
    let mut rig = Rig::new(&files);
    rig.unplug();
    for n in 0..25 {
        rig.mac.hide_on_archive(ARCHIVE, &format!("Old/{n}.JPG"));
    }
    rig.plug();
    let question = rig.engine.question().expect("25 files are missing");
    for _ in 0..2 {
        rig.approve_aside();
        rig.work();
        assert_eq!(rig.engine.moves().0, 1, "it waits for the answer, once");
    }
    rig.engine.answer(question).unwrap();
    rig.work();
    assert_eq!((rig.moved(), rig.engine.moves().1.left.len()), (1, 0));
}

#[test]
fn an_old_day_is_a_day() {
    let mut rig =
        Rig::new(&[("Undated/Scan.TIF", "a", 1), ("Undated/IMG_19740705_101010.jpg", "b", 1)]);
    let photo = rig.photo("Undated/Scan.TIF");
    rig.unplug();
    rig.catalog().date_photos(&volume(), &[photo], day("1974-07-05"), None).unwrap();
    let shown = |rig: &mut Rig| -> Vec<_> {
        let undated = rig.catalog().undated(&volume()).unwrap();
        undated.iter().map(|photo| (photo.found, photo.waits)).collect()
    };
    let typed = Some((day("1974-07-05"), DateOrigin::Typed));
    assert_eq!(shown(&mut rig), [(None, false), (typed, true)], "a name is no proof of that");
    rig.plug();
    rig.put_back_all();
    rig.work();
    assert_eq!(shown(&mut rig), [(None, false), (typed, false)], "it is offered again");
}

#[test]
fn capitals_do_not_part_what_belongs_together() {
    let mut rig = Rig::new(&[
        ("Old/IMG_1.HEIC", "still", 1),
        ("New/IMG_1.HEIC", "still", 2),
        ("New/img_1.mov", "motion", 2),
        ("Old/S.JPG", "settings beside", 1),
        ("New/S.JPG", "settings beside", 2),
        ("New/s.xmp", "<x>", 2),
        ("Undated/U.JPG", "undated", 1),
        ("Undated/u.jpg.xmp", "<u>", 1),
    ]);
    assert_eq!(rig.offered(), []);
    assert_eq!(rig.not_offered().len(), 2);
    rig.date("Undated/U.JPG", "2019-07-04");
    rig.work();
    assert!(rig.there("2019/2019-07-04/U.JPG") && rig.there("2019/2019-07-04/U.JPG.xmp"));
}

#[test]
fn what_stays_is_read_before_every_single_move() {
    let mut rig =
        Rig::new(&[("Old/P.JPG", "same", 1), ("New/P.JPG", "same", 2), ("New/P.jpeg", "same", 3)]);
    rig.approve_aside();
    rig.work();
    assert_eq!(rig.moved(), 2);
    let trace: Vec<Vec<serde_json::Value>> = serde_json::from_str(&rig.mac.trace_json()).unwrap();
    let moves: Vec<_> = (0..trace.len()).filter(|&n| trace[n][0] == "archive-move").collect();
    let between = &trace[moves[0]..moves[1]];
    let read = between.iter().filter(|event| event[0] == "readback").count();
    assert_eq!(read, 2, "the first at its new place, and again the one that stays: {between:?}");
}

#[test]
fn a_file_that_changed_is_not_offered_again_as_it_was() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Old/B.JPG", "two", 1), ("New/B.JPG", "two", 2)]);
    for (path, bytes) in [(DATED.0, "rome, edited"), ("New/B.JPG", "two, edited")] {
        rig.mac.hide_on_archive(ARCHIVE, path);
        rig.mac.place_on_archive(ARCHIVE, path, bytes.as_bytes().to_vec());
        let groups = rig.catalog().duplicates(&volume()).unwrap().groups;
        let mut others = groups.iter().flat_map(|group| &group.others);
        let copy = others.find(|other| other.path == path).unwrap().copy;
        let units = rig.catalog().aside_units(&volume(), &[copy]).unwrap();
        rig.engine.approve_moves(units);
        rig.settle();
        assert_eq!(rig.engine.moves().1.left, [(path.into(), LeftBecause::Changed)]);
        assert!(rig.offered().iter().all(|(_, others)| !others.iter().any(|other| other == path)));
    }
}

#[test]
fn a_typed_day_goes_on_after_something_went_wrong() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Undated/A.JPG", "a", 1)]);
    rig.approve_aside();
    rig.mac.disturb_move(MoveFault::Overwritten);
    rig.settle();
    assert!(rig.engine.moves().1.damaged.is_some());
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.settle();
    assert!(rig.there("2019/2019-07-04/A.JPG"));
}

#[test]
fn a_photo_that_was_parted_says_so() {
    let mut rig = Rig::new(&[("Undated/P.JPG", "jpeg", 1), ("Undated/P.JPG.xmp", "<x>", 1)]);
    rig.date("Undated/P.JPG", "2019-07-04");
    while rig.mac.count_events("archive-move") == 0 {
        rig.engine.step().unwrap();
    }
    rig.mac.place_on_archive(ARCHIVE, "2019/2019-07-04/P.JPG.xmp", b"other".to_vec());
    rig.settle();
    let left = ("Undated/P.JPG.xmp".to_owned(), LeftBecause::Parted);
    assert_eq!(rig.engine.moves().1.left, [left]);
    assert_eq!(rig.catalog().made_moves(&volume()).unwrap().len(), 1, "it can be put back");
}

#[test]
fn what_was_asked_for_at_once_has_one_number() {
    let mut rig = Rig::new(&[TRIP, DATED, ("Old/B.JPG", "two", 1), ("New/B.JPG", "two", 2)]);
    rig.approve_aside();
    rig.work();
    rig.mac.place_dated(ARCHIVE, "Later/B.JPG", b"two".to_vec(), 9);
    rig.unplug();
    rig.plug();
    rig.approve_aside();
    rig.work();
    let made = rig.catalog().made_moves(&volume()).unwrap();
    let requests: Vec<_> = made.iter().map(|made| made.request).collect();
    assert!(requests[0] > requests[1] && requests[1] == requests[2], "{requests:?}");
}

#[test]
fn a_date_can_be_taken_back() {
    let mut rig = Rig::new(&[("Undated/A.JPG", "a", 1)]);
    let photo = rig.photo("Undated/A.JPG");
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.work();
    assert_eq!(rig.catalog().without_date(&[photo]).unwrap(), [0_i64; 0]);
    rig.catalog().take_dates_back(&volume(), &[photo]).unwrap();
    assert_eq!(rig.catalog().without_date(&[photo]).unwrap(), [photo]);
    assert_eq!(rig.catalog().can_be_dated(&[photo]).unwrap(), [photo]);
    rig.settle();
    assert_eq!(rig.paths(), ["2019/2019-07-04/A.JPG"], "its file stays where it is");
    rig.put_back_all();
    rig.work();
    assert_eq!(rig.catalog().undated(&volume()).unwrap()[0].found, None);
}

// What the one look at the repairs found.

/// The move of the photos in `Undated` to the days that the list shows.
fn approve_found(rig: &mut Rig) -> usize {
    let undated = rig.catalog().undated(&volume()).unwrap();
    let asked: Vec<_> =
        undated.iter().filter_map(|photo| Some((photo.capture, photo.found?.0))).collect();
    let units = rig.catalog().dated_units(&volume(), &asked).unwrap();
    let count = units.len();
    rig.engine.approve_moves(units);
    count
}

#[test]
fn a_date_that_was_changed_or_taken_back_moves_nothing_to_the_old_day() {
    const FOUND: &str = "Undated/IMG_20190704_101010.jpg";
    for (away, change) in [(true, "typed"), (true, "removed"), (false, "removed"), (true, "no")] {
        let mut rig = Rig::new(&[(FOUND, "b", 1)]);
        let photo = rig.photo(FOUND);
        assert_eq!(approve_found(&mut rig), 1);
        if away {
            rig.unplug();
        } else {
            // It is being read already.
            rig.engine.step().unwrap();
            rig.engine.step().unwrap();
        }
        let catalog = rig.catalog();
        match change {
            "typed" => {
                catalog.date_photos(&volume(), &[photo], day("2020-01-01"), None).unwrap();
            }
            "removed" => catalog.take_dates_back(&volume(), &[photo]).unwrap(),
            _ => catalog.keep_undated(photo, true).unwrap(),
        }
        rig.engine.dates_changed().unwrap();
        assert_eq!(rig.engine.moves().0, usize::from(!away), "{change}");
        rig.plug();
        let there =
            if change == "typed" { "2020/2020-01-01/IMG_20190704_101010.jpg" } else { FOUND };
        assert_eq!(rig.paths(), [there], "{change}");
    }
}

#[test]
fn a_file_of_an_unknown_type_among_the_duplicates_is_named() {
    let mut rig = Rig::new(&[
        TRIP,
        DATED,
        ("Duplicates/IMG_1.JPG.bak", "the only one", 1),
        ("Duplicates/.DS_Store", "x", 1),
        ("Duplicates/Old.photoslibrary/a.jpg", "x", 1),
        ("Papers/Letter.pdf", "x", 1),
    ]);
    let report = rig.catalog().aside_report(&volume()).unwrap();
    let unread: Vec<_> = report.unread.iter().map(|(path, _)| path.as_str()).collect();
    assert_eq!(unread, ["Duplicates/IMG_1.JPG.bak", "Duplicates/Old.photoslibrary"]);
    let look = rig.catalog().last_scan(&volume()).unwrap().unwrap();
    assert_eq!((look.unreadable, look.other), (vec![], 3), "nothing went wrong with it");
}

#[test]
fn a_drive_that_fails_after_the_new_name_is_asked_where_the_file_is() {
    for fault in [MoveFault::FailAfter, MoveFault::FailAfterAndLeave] {
        let mut rig = Rig::new(&[("Undated/A.JPG", "a", 1)]);
        rig.date("Undated/A.JPG", "2019-07-04");
        rig.mac.disturb_move(fault);
        rig.work();
        assert_eq!(rig.engine.moves().1.left, [], "{fault:?}");
        rig.plug();
        assert_eq!(rig.catalog().made_moves(&volume()).unwrap().len(), 1, "{fault:?}");
        assert_eq!((rig.moved(), rig.missing(), rig.verified()), (1, 0, 1), "{fault:?}");
    }
}

#[test]
fn capitals_do_not_part_what_is_put_back() {
    let files = [
        ("Undated/U.JPG", "undated", 1),
        ("Undated/V.JPG", "v", 1),
        ("Undated/u.jpg.xmp", "<u>", 1),
        ("Undated/v.xmp", "<v>", 1),
    ];
    let mut rig = Rig::new(&files);
    rig.date("Undated/U.JPG", "2019-07-04");
    rig.date("Undated/V.JPG", "2019-07-04");
    rig.work();
    assert_eq!(rig.moved(), 4);
    let made = rig.catalog().made_moves(&volume()).unwrap();
    let photos: Vec<_> = made.iter().filter(|m| m.from.ends_with(".JPG")).map(|m| m.id).collect();
    let units = rig.catalog().back_units(&volume(), &photos).unwrap();
    rig.engine.approve_moves(units);
    rig.work();
    assert_eq!(rig.paths(), files.map(|(path, ..)| path));
}

#[test]
fn settings_belong_to_the_photo_that_is_there_whatever_its_capitals() {
    let there = "2019/2019-07-04";
    let photo = ("Undated/P.JPG", "jpeg", 1);
    // With its own photo there the settings are not up for grabs. Alone they are nobody's, so
    // the photo that comes gets another name.
    for (raw, place) in [(true, "P.JPG"), (false, "P-2.JPG")] {
        let (own, settings) = (format!("{there}/p.RAF"), format!("{there}/p.xmp"));
        let mut files = vec![photo, (&settings, "<x>", 1)];
        files.extend(raw.then_some((own.as_str(), "raw", 1)));
        let mut rig = Rig::new(&files);
        rig.date(photo.0, "2019-07-04");
        rig.work();
        assert!(rig.there(&format!("{there}/{place}")), "{raw} {:?}", rig.paths());
    }
}

#[test]
fn what_was_typed_does_not_hang_after_something_went_wrong() {
    let mut rig = Rig::new(&[("Undated/A.JPG", "a", 1), ("Undated/B.JPG", "b", 1)]);
    let photos = [rig.photo("Undated/A.JPG"), rig.photo("Undated/B.JPG")];
    rig.mac.disturb_move(MoveFault::Overwritten);
    rig.catalog().date_photos(&volume(), &photos, day("2019-07-04"), None).unwrap();
    rig.engine.asked_for_moves();
    rig.settle();
    let undated = rig.catalog().undated(&volume()).unwrap();
    assert_eq!(undated.len(), 1);
    assert!(undated[0].found.is_some() && !undated[0].waits, "it is offered instead");
    approve_found(&mut rig);
    rig.settle();
    assert!(rig.there("2019/2019-07-04/B.JPG"));
}

#[test]
fn stop_holds_while_a_file_is_read() {
    for typed in [false, true] {
        let mut rig = Rig::new(&[TRIP, DATED, ("Undated/A.JPG", "a", 1)]);
        let before = rig.paths();
        if typed {
            rig.date("Undated/A.JPG", "2019-07-04");
        } else {
            rig.approve_aside();
        }
        rig.engine.step().unwrap();
        assert_eq!(rig.engine.moves().0, 1);
        rig.engine.stop_moves().unwrap();
        assert_eq!(rig.engine.moves().0, 0);
        rig.unplug();
        rig.plug();
        assert_eq!(rig.paths(), before);
    }
}

#[test]
fn a_photo_that_was_parted_while_the_drive_was_away_says_so() {
    let mut rig = Rig::new(&[("Undated/P.JPG", "jpeg", 1), ("Undated/P.JPG.xmp", "<x>", 1)]);
    rig.date("Undated/P.JPG", "2019-07-04");
    rig.mac.disturb_move(MoveFault::LeaveAfter);
    rig.work();
    rig.mac.place_on_archive(ARCHIVE, "2019/2019-07-04/P.JPG.xmp", b"other".to_vec());
    rig.plug();
    let left = ("Undated/P.JPG.xmp".to_owned(), LeftBecause::Parted);
    assert_eq!(rig.engine.moves().1.left, [left]);
}

#[test]
fn a_date_that_was_taken_back_is_no_date() {
    let mut rig = Rig::new(&[("Undated/A.JPG", "a", 1)]);
    let photo = rig.photo("Undated/A.JPG");
    rig.date("Undated/A.JPG", "2019-07-04");
    rig.catalog().take_dates_back(&volume(), &[photo]).unwrap();
    rig.settle();
    // Now a card has the same file, and there it says when it was taken.
    let file = SyntheticFile {
        name: "DCIM/A.JPG".into(),
        bytes: b"a".to_vec(),
        captured: Some("2018-01-01T10:00:00".into()),
    };
    rig.mac.insert_card("card", vec![file]);
    let mount = MountId::new("card");
    rig.engine.card_mounted(mount.clone(), CardId::new("card-9"), "Card".into()).unwrap();
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    rig.settle();
    let found = |rig: &mut Rig| rig.catalog().undated(&volume()).unwrap()[0].found;
    let from_file = Some((day("2018-01-01"), DateOrigin::File));
    assert_eq!(found(&mut rig), from_file);
    assert_eq!(rig.catalog().can_be_dated(&[photo]).unwrap(), [0_i64; 0]);
    rig.catalog().date_photos(&volume(), &[photo], day("2019-07-04"), None).unwrap();
    rig.catalog().take_dates_back(&volume(), &[photo]).unwrap();
    assert_eq!(found(&mut rig), from_file, "what the file says cannot be taken back");
}

#[test]
fn two_photos_with_the_same_settings_and_day_are_one_move() {
    let mut rig = Rig::new(&[
        ("Undated/S.JPG", "one", 1),
        ("Undated/S.RAF", "two", 1),
        ("Undated/S.XMP", "<x>", 1),
    ]);
    let photos = [rig.photo("Undated/S.JPG"), rig.photo("Undated/S.RAF")];
    rig.unplug();
    rig.catalog().date_photos(&volume(), &photos, day("2019-07-04"), None).unwrap();
    rig.engine.stop_moves().unwrap();
    rig.plug();
    assert_eq!(approve_found(&mut rig), 1);
    assert_eq!(rig.engine.moves().0, 3);
    rig.work();
    assert_eq!((rig.moved(), rig.paths().len()), (3, 3));
    assert!(rig.there("2019/2019-07-04/S.XMP"));
}

#[test]
fn a_duplicate_whose_other_copy_is_not_what_it_was_is_not_offered_again() {
    let mut rig = Rig::new(&[TRIP, DATED]);
    // Size and date are the same, so no listing can see it.
    rig.mac.hide_on_archive(ARCHIVE, TRIP.0);
    rig.mac.place_dated(ARCHIVE, TRIP.0, b"ruin".to_vec(), TRIP.2);
    rig.approve_aside();
    rig.settle();
    assert_eq!(rig.engine.moves().1.left, [(DATED.0.to_owned(), LeftBecause::Changed)]);
    assert_eq!(rig.offered(), []);
}

#[test]
fn an_interrupted_move_and_a_listing_keep_out_of_each_others_way() {
    let mut files: Vec<_> =
        (0..25).map(|n| (format!("Old/{n}.JPG"), format!("photo {n}"), 1)).collect();
    for (path, bytes, modified) in [TRIP, DATED] {
        files.push((path.into(), bytes.into(), modified));
    }
    let files: Vec<_> = files.iter().map(|(p, b, m)| (&**p, &**b, *m)).collect();
    let mut rig = Rig::new(&files);
    rig.approve_aside();
    rig.mac.disturb_move(MoveFault::LeaveAfter);
    rig.work();
    assert!(!rig.engine.scan_begins().unwrap(), "its end is not known yet");
    for n in 0..25 {
        rig.mac.hide_on_archive(ARCHIVE, &format!("Old/{n}.JPG"));
    }
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.engine.archive_changed();
    rig.work();
    let question = rig.engine.question().expect("25 files are missing");
    assert!(rig.engine.scan_begins().unwrap(), "a listing can answer the question");
    rig.engine.answer(question).unwrap();
    rig.work();
    assert_eq!(rig.moved(), 0, "nothing is settled while the drive is listed");
    rig.engine.scan_ended();
    rig.work();
    assert_eq!(rig.moved(), 1);
}
