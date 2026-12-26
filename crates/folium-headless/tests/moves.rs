//! The two moves on the archive drive, and putting back (ADR 020).

use folium_catalog::{DateOrigin, Filter, NotOffered, Order, Set, SqliteCatalog, Within};
use folium_domain::{CardId, Criterion, Day, MountId, Rule, VolumeId};
use folium_engine::inventory::{Question, ScanEnd, read_rest};
use folium_engine::moves::LeftBecause;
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
