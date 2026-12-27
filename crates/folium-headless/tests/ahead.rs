//! A card is read while nothing can be copied, so that its photos can be seen and
//! rated (ADR 018, part 3). Each test failed before the code it is about.

use folium_catalog::{Filter, SqliteCatalog};
use folium_domain::{CardId, MountId, VolumeId};
use folium_engine::ports::Attention;
use folium_engine::{Decision, Engine, Step, Summary, Waiting};
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac};

const ARCHIVE: &str = "field";
const PAIR: [&str; 2] = ["A.RAF", "A.JPG"];
const THREE: [&str; 3] = ["A.RAF", "A.JPG", "B.MOV"];

struct Rig {
    mac: SyntheticMac,
    engine: Engine<SyntheticMac, SyntheticMac, SqliteCatalog>,
    mounts: u32,
}

fn file(name: &str, bytes: &str) -> SyntheticFile {
    SyntheticFile {
        name: name.to_owned(),
        bytes: bytes.as_bytes().to_vec(),
        captured: Some("2026-12-20T09:30:00".to_owned()),
    }
}

fn files(names: &[&str]) -> Vec<SyntheticFile> {
    names.iter().map(|name| file(name, &format!("bytes of {name}"))).collect()
}

impl Rig {
    /// The drive is known, and away.
    fn new() -> Self {
        let mac = SyntheticMac::default();
        let catalog = SqliteCatalog::in_memory().unwrap();
        let engine = Engine::new(mac.clone(), mac.clone(), catalog, VolumeId::new(ARCHIVE), 4);
        Self { mac, engine, mounts: 0 }
    }

    fn insert(&mut self, card: &str, files: Vec<SyntheticFile>) -> MountId {
        self.mounts += 1;
        let mount = MountId::new(format!("m{}", self.mounts));
        self.mac.insert_card(mount.as_str(), files);
        self.engine.card_mounted(mount.clone(), CardId::new(card), format!("Card {card}")).unwrap();
        mount
    }

    fn eject(&mut self, mount: &MountId) {
        self.mac.eject_card(mount.as_str());
        self.engine.card_removed(mount).unwrap();
    }

    fn import(&mut self, card: &str, files: Vec<SyntheticFile>) -> MountId {
        let mount = self.insert(card, files);
        self.engine.decide(&mount, Decision::ImportNew).unwrap();
        mount
    }

    fn run(&mut self) -> Waiting {
        loop {
            if let Step::Idle(waiting) = self.engine.step().unwrap() {
                return waiting;
            }
        }
    }

    fn connect(&mut self, volume: Option<&str>) -> Waiting {
        self.mac.attach_archive(volume);
        self.engine.archive_changed();
        self.run()
    }

    fn summary(&self, card: &str) -> Summary {
        self.engine.summary(&CardId::new(card)).unwrap().unwrap()
    }

    fn photos(&self) -> usize {
        let catalog = self.engine.catalog();
        catalog.page(&Filter::default(), None, 100).unwrap().len()
    }

    fn reads(&self) -> usize {
        self.mac.count_events("source-read")
    }

    /// "Card a: 3 there", or "gone" if the card was listed without them.
    fn unsaved(&self) -> Vec<String> {
        let cards = self.engine.catalog().unsaved(self.engine.being_copied()).unwrap();
        cards
            .iter()
            .map(|c| {
                let cards = c.cards.join(" or ");
                format!("{cards}: {} {}", c.files, if c.there { "there" } else { "gone" })
            })
            .collect()
    }
}

#[test]
fn photos_can_be_seen_while_the_drive_is_away_or_wrong() {
    for drive in [None, Some("other")] {
        let mut rig = Rig::new();
        rig.connect(drive);
        rig.import("a", files(&THREE));
        let waiting = if drive.is_none() { Waiting::Archive } else { Waiting::WrongVolume };
        assert_eq!(rig.run(), waiting);
        assert_eq!(rig.photos(), 2, "a pair and a video");
        assert_eq!((rig.reads(), rig.mac.count_events("create-exclusive")), (3, 0));
        let summary = rig.summary("a");
        assert_eq!((summary.pending, summary.verified(), summary.created), (3, 0, 0));
        assert_eq!(rig.unsaved(), ["Card a: 3 there"]);
        // Once is enough.
        assert_eq!(rig.run(), waiting);
        assert_eq!(rig.reads(), 3);
        // The drive alone brings the rest, because the card was approved.
        assert_eq!(rig.connect(Some(ARCHIVE)), Waiting::Nothing);
        assert!(rig.summary("a").complete());
        assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (2, 3));
        assert!(rig.unsaved().is_empty());
    }
}

#[test]
fn a_full_drive_gets_nothing_while_photos_are_read_ahead() {
    let mut rig = Rig::new();
    rig.connect(Some(ARCHIVE));
    rig.mac.limit_room(Some(8));
    // The first does not fit. The small one would.
    let mut card = files(&["A.RAF", "C.RAF"]);
    card.insert(1, file("A.JPG", "small"));
    rig.import("a", card);
    assert_eq!(rig.run(), Waiting::Space);
    assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (2, 0));
    rig.mac.limit_room(None);
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!(rig.mac.files_on(ARCHIVE), 3);
}

#[test]
fn both_cards_are_listed_before_either_is_read() {
    let mut rig = Rig::new();
    rig.import("a", files(&THREE));
    let second = rig.import("b", files(&["C.RAF"]));
    // Two lists, and the first bytes of the first file.
    for _ in 0..3 {
        rig.engine.step().unwrap();
    }
    rig.eject(&second);
    rig.run();
    rig.insert("b", files(&["C.RAF", "LATE.RAF"]));
    let prompts = rig.engine.prompts().unwrap();
    assert_eq!(prompts.iter().find(|p| p.card.as_str() == "b").unwrap().resumable, 1);
}

#[test]
fn stop_and_removal_end_the_reading_and_keep_the_photos() {
    for removed in [false, true] {
        let mut rig = Rig::new();
        let mount = rig.import("a", files(&THREE));
        while rig.photos() < 1 {
            rig.engine.step().unwrap();
        }
        if removed {
            rig.eject(&mount)
        } else {
            rig.engine.cancel(&mount).unwrap()
        }
        let reads = rig.reads();
        rig.run();
        assert_eq!((rig.reads(), rig.photos()), (reads, 1));
        assert_eq!(rig.unsaved(), ["Card a: 1 there"]);
        // The drive changes nothing about the permission.
        rig.connect(Some(ARCHIVE));
        assert_eq!((rig.reads(), rig.mac.files_on(ARCHIVE)), (reads, 0));
        let mount = if removed { rig.insert("a", files(&THREE)) } else { mount };
        rig.engine.decide(&mount, Decision::Resume).unwrap();
        assert_eq!(rig.run(), Waiting::Nothing);
        assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (2, 3));
    }
}

#[test]
fn other_content_at_the_copy_stops_it_and_a_new_import_takes_it() {
    let mut rig = Rig::new();
    let mount = rig.import("a", files(&["A.RAF"]));
    rig.run();
    // The same name, size and date.
    let other = || vec![file("A.RAF", "BYTES OF A.RAF")];
    rig.mac.insert_card(mount.as_str(), other());
    rig.connect(Some(ARCHIVE));
    assert_eq!(rig.summary("a").attention[0].1, Attention::SourceChanged);
    assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (1, 0));
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert!(rig.summary("a").complete());
    assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (2, 1));
    assert_eq!(rig.unsaved(), ["Card a: 1 gone"], "the first content is nowhere now");
}

#[test]
fn dates_that_shift_on_a_journey_stop_nothing_that_was_read() {
    let mut rig = Rig::new();
    let mount = rig.import("a", files(&THREE));
    rig.run();
    rig.eject(&mount);
    rig.mac.shift_card_dates(3600);
    let mount = rig.insert("a", files(&THREE));
    rig.connect(Some(ARCHIVE));
    rig.engine.decide(&mount, Decision::Resume).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    assert!(rig.summary("a").complete(), "{:?}", rig.summary("a"));
    assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (2, 3));
}

#[test]
fn the_next_evening_reads_only_what_is_new() {
    let mut rig = Rig::new();
    let mount = rig.import("a", files(&PAIR));
    rig.run();
    rig.eject(&mount);
    rig.import("a", files(&THREE));
    rig.run();
    assert_eq!((rig.reads(), rig.photos()), (3, 2));
    assert_eq!(rig.unsaved(), ["Card a: 3 there"]);
    // The shoot shows all that was approved, and nothing is counted twice.
    let shoot = Filter { batch: Some(rig.summary("a").batch), ..Filter::default() };
    let catalog = rig.engine.catalog();
    assert_eq!(catalog.page(&shoot, None, 100).unwrap().len(), 2);
    let outlook = catalog.outlook(&VolumeId::new(ARCHIVE)).unwrap();
    assert_eq!((outlook.queued, outlook.attention), (3, 0));
    rig.connect(Some(ARCHIVE));
    assert!(rig.summary("a").complete());
}

#[test]
fn a_card_that_lost_photos_is_not_asked_for_them() {
    let mut rig = Rig::new();
    let mount = rig.import("a", files(&THREE));
    rig.run();
    rig.eject(&mount);
    // A card that shows nothing may be damaged. It proves nothing.
    let mount = rig.import("a", vec![]);
    rig.run();
    assert_eq!(rig.unsaved(), ["Card a: 3 there"]);
    rig.eject(&mount);
    let mount = rig.import("a", files(&["B.MOV", "C.RAF"]));
    rig.run();
    assert_eq!(rig.unsaved(), ["Card a: 2 there", "Card a: 2 gone"]);
    let outlook = rig.engine.catalog().outlook(&VolumeId::new(ARCHIVE)).unwrap();
    assert_eq!((outlook.queued, outlook.attention), (2, 2));
    rig.connect(Some(ARCHIVE));
    rig.eject(&mount);
    let mount = rig.insert("a", files(&["B.MOV", "C.RAF"]));
    assert_eq!(rig.engine.prompts().unwrap()[0].resumable, 0, "nothing is left to resume");
    assert_eq!((rig.photos(), rig.mac.files_on(ARCHIVE)), (3, 2));
    // They turn up on another card, and are photos like all others again.
    rig.eject(&mount);
    rig.import("b", files(&PAIR));
    rig.run();
    assert!(rig.unsaved().is_empty());
}

#[test]
fn an_emptied_card_is_no_news_for_photos_that_were_archived() {
    let mut rig = Rig::new();
    rig.connect(Some(ARCHIVE));
    let mount = rig.import("a", files(&PAIR));
    rig.run();
    rig.eject(&mount);
    rig.import("a", files(&["C.RAF"]));
    rig.run();
    // Even if the drive loses them, nobody has to keep the card.
    for name in PAIR {
        rig.mac.hide_on_archive(ARCHIVE, &format!("2026/2026-12-20/{name}"));
    }
    rig.connect(Some(ARCHIVE));
    assert!(rig.unsaved().is_empty(), "{:?}", rig.unsaved());
}

#[test]
fn a_photo_on_two_cards_names_both() {
    let mut rig = Rig::new();
    let mount = rig.import("a", files(&["A.RAF"]));
    rig.run();
    rig.import("b", files(&["A.RAF"]));
    rig.run();
    assert_eq!(rig.photos(), 1);
    // One of them is enough.
    assert_eq!(rig.unsaved(), ["Card a or Card b: 1 there"]);
    rig.eject(&mount);
    rig.import("a", files(&["C.RAF"]));
    rig.run();
    assert_eq!(rig.unsaved(), ["Card a: 1 there", "Card b: 1 there"]);
}

/// Found by a review: only the files of the last evening were taken after the clock changed.
#[test]
fn dates_that_shift_after_several_evenings_stop_nothing() {
    for changed in [false, true] {
        let mut rig = Rig::new();
        let mount = rig.import("a", files(&PAIR));
        rig.run();
        rig.eject(&mount);
        let mount = rig.import("a", files(&THREE));
        rig.run();
        rig.eject(&mount);
        rig.mac.shift_card_dates(3600);
        let mut now = files(&THREE);
        if changed {
            now[0].bytes[0] ^= 1;
        }
        let mount = rig.insert("a", now);
        rig.connect(Some(ARCHIVE));
        rig.engine.decide(&mount, Decision::Resume).unwrap();
        rig.run();
        let summary = rig.summary("a");
        assert_eq!(summary.complete(), !changed, "{summary:?}");
        assert_eq!(rig.mac.files_on(ARCHIVE), if changed { 2 } else { 3 });
        let stopped: Vec<_> = summary.attention.iter().map(|a| (a.0.as_str(), a.1)).collect();
        let expected = [("A.RAF", Attention::SourceChanged)];
        assert_eq!(stopped, expected[..usize::from(changed)], "only other content stops");
    }
}

/// Found by a review: *Import new* does not take such a file, and dropped the earlier choice.
#[test]
fn a_file_chosen_by_name_is_not_forgotten() {
    let mut rig = Rig::new();
    let mount = rig.insert("a", files(&["SPOT.GPX", "A.RAF"]));
    rig.engine.open_picker(&mount).unwrap();
    let chosen = vec![folium_domain::ItemId::new("SPOT.GPX")];
    rig.engine.decide(&mount, Decision::ImportSelected(chosen)).unwrap();
    rig.run();
    rig.engine.cancel(&mount).unwrap();
    rig.engine.decide(&mount, Decision::ImportNew).unwrap();
    rig.run();
    rig.connect(Some(ARCHIVE));
    let summary = rig.summary("a");
    assert!(summary.complete() && summary.files == 2, "{summary:?}");
    assert_eq!((rig.mac.files_on(ARCHIVE), rig.unsaved().len()), (2, 0));
    // One that was never chosen stays on the card, and what was copied is not chosen again.
    rig.eject(&mount);
    rig.import("a", files(&["SPOT.GPX", "A.RAF", "INDEX.DAT"]));
    rig.run();
    assert_eq!(rig.summary("a").unrecognised.len(), 2);
}

/// Found by a review: the sentence about the card came and went with every file.
#[test]
fn an_import_to_the_drive_never_asks_for_the_card() {
    let mut rig = Rig::new();
    rig.connect(Some(ARCHIVE));
    rig.import("a", files(&THREE));
    while rig.engine.step().unwrap() == Step::Worked {
        assert!(rig.unsaved().is_empty(), "{:?}", rig.unsaved());
        assert!(rig.summary("a").shown == 0);
    }
    assert!(rig.summary("a").complete());
}
