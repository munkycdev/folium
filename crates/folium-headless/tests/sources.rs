//! Four synthetic sources, one queue, one archive (ADR 006, first tests 1 to 5).
//! The real engine and catalog run against adapters that record what is asked.

use folium_catalog::{FeedReport, FileEvidence, Filter, MissingParts, Provider, SqliteCatalog};
use folium_domain::{CardId, MountId, VolumeId};
use folium_engine::feeds::{FeedId, FeedScope, FeedStore};
use folium_engine::inventory::{ScanEnd, read_rest, scan};
use folium_engine::ports::{Attention, BatchScope, Catalog};
use folium_engine::{Decision, Engine, Step, Waiting};
use folium_testkit::providers::{RemoteFile, SyntheticServices};
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac, contract_shoot};
use std::collections::{BTreeMap, BTreeSet};
use std::ops::{Deref, DerefMut};

const ARCHIVE: &str = "field-archive";

type SourcesEngine = Engine<SyntheticMac, SyntheticMac, SqliteCatalog, SyntheticServices>;

struct Rig {
    mac: SyntheticMac,
    services: SyntheticServices,
    folder: tempfile::TempDir,
    engine: Option<SourcesEngine>,
}

impl Deref for Rig {
    type Target = SourcesEngine;
    fn deref(&self) -> &SourcesEngine {
        self.engine.as_ref().unwrap()
    }
}

impl DerefMut for Rig {
    fn deref_mut(&mut self) -> &mut SourcesEngine {
        self.engine.as_mut().unwrap()
    }
}

fn onedrive() -> FeedId {
    FeedId("onedrive:synthetic".into())
}

fn apple() -> FeedId {
    FeedId("apple:synthetic".into())
}

fn google() -> FeedId {
    FeedId("google:synthetic".into())
}

impl Rig {
    fn new() -> Self {
        let mut rig = Self {
            mac: SyntheticMac::default(),
            services: SyntheticServices::default(),
            folder: tempfile::tempdir().unwrap(),
            engine: None,
        };
        rig.mac.attach_archive(Some(ARCHIVE));
        rig.restart();
        rig.services.open_drive(&onedrive(), 2);
        rig.services.open_exports(&apple());
        rig.services.open_exports(&google());
        for (feed, label, provider, scope) in [
            (onedrive(), "OneDrive", Provider::OneDrive, FeedScope::Whole),
            (apple(), "Apple Photos", Provider::ApplePhotos, FeedScope::Partial),
            (google(), "Google Photos", Provider::GoogleTakeout, FeedScope::Partial),
        ] {
            rig.catalog_mut().connect_feed(&feed, label, provider, scope).unwrap();
        }
        rig
    }

    /// Quits and opens the app again. Only the catalog file is carried over.
    fn restart(&mut self) {
        self.engine = None;
        let catalog = SqliteCatalog::open(&self.folder.path().join("catalog.db")).unwrap();
        self.engine = Some(Engine::with_feeds(
            self.mac.clone(),
            self.services.clone(),
            self.mac.clone(),
            catalog,
            VolumeId::new(ARCHIVE),
            7,
        ));
    }

    /// Works until nothing can move, and says what it waits for.
    fn run(&mut self) -> Waiting {
        for _ in 0..200_000 {
            if let Step::Idle(waiting) = self.step().unwrap() {
                return waiting;
            }
        }
        panic!("the engine never came to rest");
    }

    /// Asks the sources for news, then works.
    fn check(&mut self) -> Waiting {
        self.catalog_mut().check_feeds().unwrap();
        self.run()
    }

    fn drive(&self) -> BTreeMap<String, Vec<u8>> {
        self.mac.contents_of(ARCHIVE)
    }

    fn report(&self, feed: &FeedId) -> FeedReport {
        let all = self.catalog().feed_reports(&VolumeId::new(ARCHIVE)).unwrap();
        all.into_iter().find(|report| report.feed == *feed).unwrap()
    }

    fn files(&self) -> Vec<FileEvidence> {
        let page = self.catalog().page(&Filter::default(), None, 1000).unwrap();
        page.iter().flat_map(|shown| self.catalog().evidence(shown.capture).unwrap()).collect()
    }

    /// The file with this content. Content is what identifies a file here.
    fn file(&self, bytes: &[u8]) -> FileEvidence {
        let digest = folium_domain::ContentDigest::of(bytes).to_string();
        self.files().into_iter().find(|file| file.sha256 == digest).expect("in the catalog")
    }

    fn verified(&self, bytes: &[u8]) -> usize {
        let copies = self.file(bytes).copies;
        copies.iter().filter(|c| ["verified", "found-identical"].contains(&&*c.state)).count()
    }

    /// The state of a file in each source, by the source's label.
    fn places(&self, bytes: &[u8]) -> Vec<(String, String)> {
        let copies = self.file(bytes).copies;
        let mut places: Vec<_> = copies
            .into_iter()
            .filter(|c| ["seen", "gone"].contains(&&*c.state))
            .map(|c| (c.storage, c.state))
            .collect();
        places.sort();
        places
    }
}

/// Checks that every verified claim is true and that no content is there twice.
fn check_claims(rig: &Rig) {
    let drive = rig.drive();
    let mut claimed = BTreeSet::new();
    for file in rig.files() {
        for copy in file.copies.iter().filter(|c| c.state == "verified") {
            let stored = folium_domain::ContentDigest::of(&drive[&copy.path]).to_string();
            assert_eq!(stored, file.sha256, "{} is not what the catalog says", copy.path);
            assert!(claimed.insert(file.sha256.clone()), "{} was stored twice", file.name);
        }
    }
}

fn card_file(name: &str, bytes: &[u8]) -> SyntheticFile {
    let captured = Some("2026-12-20T09:30:00".to_owned());
    SyntheticFile { name: name.to_owned(), bytes: bytes.to_vec(), captured }
}

#[test]
fn a_card_and_onedrive_bring_the_same_shoot_at_once() {
    let mut rig = Rig::new();
    let shoot = contract_shoot();
    for file in &shoot[..12] {
        let path = format!("2026/2026-12-20/{}", file.name);
        rig.mac.place_on_archive(ARCHIVE, &path, file.bytes.clone());
    }
    rig.services.open_drive(&onedrive(), 50);
    for file in &shoot {
        rig.services
            .put(&onedrive(), RemoteFile::new(&format!("Camera/{}", file.name), &file.bytes));
    }
    let (mount, card) = (MountId::new("first"), CardId::new("x-t5"));
    rig.mac.insert_card("first", shoot.clone());
    rig.card_mounted(mount.clone(), card.clone(), "X-T5".into()).unwrap();
    rig.decide(&mount, Decision::ImportNew).unwrap();
    for _ in 0..900 {
        rig.step().unwrap();
    }
    rig.restart();
    rig.card_mounted(MountId::new("again"), card.clone(), "X-T5".into()).unwrap();
    rig.mac.insert_card("again", shoot.clone());
    rig.decide(&MountId::new("again"), Decision::Resume).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);

    let summary = rig.summary(&card).unwrap().unwrap();
    assert!(summary.complete(), "{summary:?}");
    assert_eq!((summary.files, summary.shoot.raw_image_pairs, summary.shoot.videos), (271, 134, 3));
    let stored = rig.drive();
    let contents: BTreeSet<_> = stored.values().collect();
    assert!(shoot.iter().all(|file| contents.contains(&file.bytes)));
    // The restart may leave one partial file behind. Nothing else is extra.
    assert!((271..=272).contains(&stored.len()), "{} files", stored.len());
    check_claims(&rig);
    assert_eq!(
        rig.places(&shoot[20].bytes),
        [("OneDrive".into(), "seen".into()), ("X-T5".into(), "seen".into())]
    );

    rig.mac.insert_card("third", shoot);
    rig.card_mounted(MountId::new("third"), card, "X-T5".into()).unwrap();
    rig.decide(&MountId::new("third"), Decision::ImportNew).unwrap();
    rig.check();
    assert_eq!(rig.drive(), stored, "a second pass writes nothing");
}

#[test]
fn an_approved_card_goes_before_the_backlog() {
    let mut rig = Rig::new();
    for n in 0..20 {
        rig.services.put(&onedrive(), RemoteFile::new(&format!("{n:02}.JPG"), &[n, 1]));
    }
    while rig.drive().is_empty() {
        rig.step().unwrap();
    }
    let mount = MountId::new("m");
    rig.mac.insert_card("m", vec![card_file("A.RAF", b"first"), card_file("B.RAF", b"second")]);
    rig.card_mounted(mount.clone(), CardId::new("c"), "Card".into()).unwrap();
    rig.decide(&mount, Decision::ImportNew).unwrap();
    while !rig.summary(&CardId::new("c")).unwrap().is_some_and(|s| s.files == 2 && s.complete()) {
        rig.step().unwrap();
    }
    assert!(rig.drive().len() <= 4, "the backlog waited, except for the file under way");
    rig.run();
    assert_eq!(rig.drive().len(), 22);
}

#[test]
fn sources_never_open_a_card_that_was_not_approved() {
    let mut rig = Rig::new();
    rig.mac.insert_card("m", vec![card_file("A.RAF", b"private")]);
    rig.card_mounted(MountId::new("m"), CardId::new("c"), "Card".into()).unwrap();
    rig.services.put(&onedrive(), RemoteFile::new("A.RAF", b"from the drive"));
    rig.run();
    rig.restart();
    rig.check();
    assert_eq!(rig.mac.count_events("source-read"), 0);
    assert_eq!(rig.files().len(), 1);
    // Not even by name: a card can neither be followed nor pass for a source.
    rig.catalog_mut().create_batch(&CardId::new("c"), "Card", BatchScope::Everything).unwrap();
    let as_source = FeedId("c".into());
    let catalog = rig.catalog_mut();
    assert!(catalog.connect_feed(&as_source, "?", Provider::OneDrive, FeedScope::Whole).is_err());
    let as_card = CardId::new(&*onedrive().0);
    assert!(catalog.create_batch(&as_card, "?", BatchScope::Everything).is_err());
}

#[test]
fn the_archive_becomes_the_union_of_all_sources() {
    let mut rig = Rig::new();
    let volume = VolumeId::new(ARCHIVE);
    rig.mac.place_on_archive(ARCHIVE, "Old/DSCF9.RAF", b"only on the drive".to_vec());
    let mut mac = rig.mac.clone();
    let end = scan(&mut mac, rig.catalog_mut(), &volume, || false).unwrap();
    let ScanEnd::Listed(look) = end else { panic!("{end:?}") };
    let end = read_rest(&mut mac, rig.catalog_mut(), &volume, look, || false).unwrap();
    assert_eq!(end, ScanEnd::Complete);
    let live = vec![
        RemoteFile::new("IMG_1.HEIC", b"still").with_motion("IMG_1.MOV"),
        RemoteFile::new("IMG_1.MOV", b"motion"),
        RemoteFile::new("IMG_7.JPG", b"everywhere"),
    ];
    rig.services.deliver(&apple(), None, live);
    let mut described = RemoteFile::new("Takeout/IMG_0007.jpg", b"everywhere");
    described.sidecar = Some(r#"{"title":"IMG_0007.jpg"}"#.into());
    let google_files = vec![RemoteFile::new("Takeout/PXL_2.mp4", b"google video"), described];
    rig.services.deliver(&google(), Some(("takeout-1", 1, 1)), google_files);
    rig.services.put(&onedrive(), RemoteFile::new("Pictures/copy of 7.jpg", b"everywhere"));
    assert_eq!(rig.run(), Waiting::Nothing);

    let all: [&[u8]; 5] =
        [b"only on the drive", b"still", b"motion", b"google video", b"everywhere"];
    for bytes in all {
        assert_eq!(rig.verified(bytes), 1);
    }
    assert_eq!(rig.drive().len(), all.len(), "identical content is stored once");
    let sources = ["Apple Photos", "Google Photos", "OneDrive"];
    assert_eq!(rig.places(b"everywhere"), sources.map(|s| (s.into(), "seen".into())));
    // The still and the motion are one photo in the grid and two verified files.
    let shown = rig.catalog().page(&Filter::default(), None, 10).unwrap();
    let live = shown.iter().find(|c| c.has_image && c.has_video).expect("a live photo");
    assert_eq!(rig.catalog().evidence(live.capture).unwrap().len(), 2);
    assert_eq!(shown.len(), 4);
    check_claims(&rig);
}

#[test]
fn gaps_stay_visible_until_they_are_filled() {
    let mut rig = Rig::new();
    // Takeout skips part two, Apple delivers a still without its motion, and
    // OneDrive goes away while it is being listed.
    rig.services.deliver(&google(), Some(("t", 1, 3)), vec![RemoteFile::new("a.jpg", b"g1")]);
    rig.services.deliver(&google(), Some(("t", 3, 3)), vec![RemoteFile::new("c.jpg", b"g3")]);
    let still = RemoteFile::new("IMG_1.HEIC", b"still").with_motion("IMG_1.MOV");
    rig.services.deliver(&apple(), None, vec![still]);
    for n in 0..5 {
        rig.services.put(&onedrive(), RemoteFile::new(&format!("{n}.jpg"), &[n]));
    }
    rig.services.drop_after(&onedrive(), 2);
    assert_eq!(rig.run(), Waiting::Nothing);

    let missing = |parts: &[u32]| MissingParts { delivery: "t".into(), parts: parts.into(), of: 3 };
    let check_gaps = |rig: &Rig| {
        assert_eq!(rig.report(&google()).parts_missing, [missing(&[2])]);
        assert_eq!(rig.report(&apple()).motions_missing, ["IMG_1.HEIC"]);
        let drive = rig.report(&onedrive());
        assert!(drive.listing && drive.checked_at.is_none(), "never listed to the end");
        assert_eq!((drive.failure.as_deref(), drive.files), (Some("the connection was lost"), 4));
    };
    check_gaps(&rig);
    for bytes in [&b"g1"[..], b"g3", b"still"] {
        assert_eq!(rig.verified(bytes), 1, "every file known here is verified, and yet");
    }
    rig.restart();
    rig.run();
    check_gaps(&rig);

    rig.services.deliver(&google(), Some(("t", 2, 3)), vec![RemoteFile::new("b.jpg", b"g2")]);
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("IMG_1.MOV", b"motion")]);
    rig.services.out_of_reach(&onedrive(), None);
    assert_eq!(rig.check(), Waiting::Nothing);
    for feed in [google(), apple(), onedrive()] {
        let report = rig.report(&feed);
        assert!(!report.listing && report.checked_at.is_some() && report.failure.is_none());
        assert!(report.parts_missing.is_empty() && report.motions_missing.is_empty());
        assert_eq!((report.waiting, report.verified), (0, report.files));
        // Even so, an export never turns into proof of the whole library.
        assert_eq!(report.scope == FeedScope::Whole, feed == onedrive());
    }
    assert_eq!(rig.drive().len(), 3 + 2 + 5);
    let shown = rig.catalog().page(&Filter::default(), None, 100).unwrap();
    assert_eq!(shown.iter().filter(|c| c.has_image && c.has_video).count(), 1, "joined late");
    check_claims(&rig);
}

#[test]
fn a_still_knows_that_its_motion_is_missing() {
    // Nothing but the identifiers inside the files connects these two.
    let still = include_bytes!("../../folium-domain/src/fixtures/live.jpg");
    let motion = include_bytes!("../../folium-domain/src/fixtures/live.mov");
    let mut rig = Rig::new();
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("IMG_1.JPG", still)]);
    rig.run();
    assert_eq!(rig.report(&apple()).motions_missing, ["IMG_1.JPG"]);
    let shown = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    assert!(rig.catalog().lacks_motion(shown[0].capture).unwrap());
    rig.services.put(&onedrive(), RemoteFile::new("elsewhere/renamed.mov", motion));
    rig.check();
    assert!(rig.report(&apple()).motions_missing.is_empty());
    let shown = rig.catalog().page(&Filter::default(), None, 9).unwrap();
    assert_eq!(shown.len(), 1, "one photo");
    assert!(shown[0].has_image && shown[0].has_video);
    assert!(!rig.catalog().lacks_motion(shown[0].capture).unwrap());
    assert_eq!((rig.verified(still), rig.verified(motion)), (1, 1));
}

#[test]
fn a_removal_only_marks_that_copy_unavailable() {
    let mut rig = Rig::new();
    rig.services.put(&onedrive(), RemoteFile::new("a.jpg", b"kept"));
    rig.services.put(&onedrive(), RemoteFile::new("b.jpg", b"also kept"));
    rig.run();
    let stored = rig.drive();
    let back = rig.services.withdraw(&onedrive(), "a.jpg").unwrap();
    rig.check();
    assert_eq!(rig.places(b"kept"), [("OneDrive".into(), "gone".into())]);
    assert_eq!(rig.verified(b"kept"), 1);
    assert_eq!((rig.report(&onedrive()).files, rig.report(&onedrive()).gone), (1, 1));
    assert_eq!(rig.drive(), stored);

    rig.services.put(&onedrive(), back);
    rig.check();
    assert_eq!(rig.places(b"kept"), [("OneDrive".into(), "seen".into())]);
    assert_eq!(rig.drive(), stored);
}

#[test]
fn a_file_that_leaves_before_it_was_fetched_is_reported() {
    let mut rig = Rig::new();
    rig.mac.attach_archive(None);
    rig.services.put(&onedrive(), RemoteFile::new("a.jpg", b"never read"));
    assert_eq!(rig.run(), Waiting::Archive, "listing needs no drive, and fetching does");
    assert_eq!((rig.report(&onedrive()).waiting, rig.report(&onedrive()).verified), (1, 0));
    let back = rig.services.withdraw(&onedrive(), "a.jpg").unwrap();
    rig.check();
    let missing = [("a.jpg".to_owned(), Attention::SourceMissing)];
    assert_eq!(rig.report(&onedrive()).attention, missing);
    rig.services.put(&onedrive(), back);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.archive_changed();
    rig.check();
    assert!(rig.report(&onedrive()).attention.is_empty());
    assert_eq!(rig.verified(b"never read"), 1);
}

#[test]
fn a_changed_file_is_a_new_file_beside_the_old_one() {
    let mut rig = Rig::new();
    let mut file = RemoteFile::new("a.jpg", b"original");
    rig.services.put(&onedrive(), file.clone());
    rig.run();
    file.bytes = b"edited elsewhere".to_vec();
    file.modified = 2;
    rig.services.put(&onedrive(), file.clone());
    rig.check();
    assert_eq!((rig.verified(b"original"), rig.verified(b"edited elsewhere")), (1, 1));
    assert_eq!(rig.places(b"original"), [("OneDrive".into(), "gone".into())]);
    assert_eq!(rig.drive().len(), 2);

    // A change between the listing and the fetch waits for the next listing.
    rig.mac.attach_archive(None);
    file.bytes = b"third".to_vec();
    file.modified = 3;
    rig.services.put(&onedrive(), file.clone());
    rig.check();
    assert_eq!(rig.report(&onedrive()).waiting, 1);
    file.bytes = b"fourth".to_vec();
    file.modified = 4;
    rig.services.put(&onedrive(), file);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.archive_changed();
    rig.run();
    assert_eq!(rig.report(&onedrive()).attention, [("a.jpg".into(), Attention::SourceChanged)]);
    rig.check();
    assert!(rig.report(&onedrive()).attention.is_empty());
    assert_eq!(rig.verified(b"fourth"), 1);
    assert_eq!(rig.drive().len(), 3);
    check_claims(&rig);
}

#[test]
fn only_the_latest_revision_waits_in_the_queue() {
    let mut rig = Rig::new();
    rig.mac.attach_archive(None);
    let mut file = RemoteFile::new("a.jpg", b"draft");
    for modified in 1..=3 {
        file.modified = modified;
        rig.services.put(&onedrive(), file.clone());
        rig.check();
    }
    assert_eq!(rig.report(&onedrive()).waiting, 1);
    rig.mac.attach_archive(Some(ARCHIVE));
    rig.archive_changed();
    rig.run();
    let report = rig.report(&onedrive());
    assert_eq!((report.waiting, report.attention.len(), rig.verified(b"draft")), (0, 0, 1));
}

#[test]
fn a_renamed_file_is_not_fetched_again() {
    let mut rig = Rig::new();
    let mut file = RemoteFile::new("a.jpg", b"same bytes");
    rig.services.put(&onedrive(), file.clone());
    rig.run();
    let before = rig.services.requests(&onedrive());
    file.path = "Trips/b.jpg".into();
    rig.services.put(&onedrive(), file);
    rig.check();
    assert_eq!(rig.services.requests(&onedrive()), before + 1, "one listing and no reading");
    let states: BTreeSet<_> = rig
        .file(b"same bytes")
        .copies
        .into_iter()
        .filter(|c| c.storage == "OneDrive")
        .map(|c| (c.path, c.state))
        .collect();
    let expected = [("a.jpg", "gone"), ("Trips/b.jpg", "seen")];
    assert_eq!(states, expected.map(|(p, s)| (p.to_owned(), s.to_owned())).into());
}

#[test]
fn a_file_is_fetched_once_its_name_allows_it() {
    let unusable = format!("{}.jpg", "n".repeat(300));
    for (first, attention) in [("scan.unknown", false), (unusable.as_str(), true)] {
        let mut rig = Rig::new();
        let mut file = RemoteFile::new(first, b"a photo after all");
        rig.services.put(&onedrive(), file.clone());
        rig.run();
        let report = rig.report(&onedrive());
        assert_eq!(
            (report.unrecognised.len(), report.attention.len()),
            match attention {
                true => (0, 1),
                false => (1, 0),
            }
        );
        assert!(rig.drive().is_empty());
        // The same bytes and the same date, with only the name corrected.
        file.path = "scan.jpg".into();
        rig.services.put(&onedrive(), file);
        assert_eq!(rig.check(), Waiting::Nothing);
        let report = rig.report(&onedrive());
        assert_eq!((report.files, report.verified, report.waiting), (1, 1, 0), "{first}");
        assert!(report.unrecognised.is_empty() && report.attention.is_empty(), "{first}");
        assert_eq!(rig.drive().len(), 1);
    }
}

#[test]
fn files_of_an_unknown_type_are_a_visible_gap() {
    let mut rig = Rig::new();
    for name in ["a.jpg", "print.pdf", "notes.docx"] {
        rig.services.put(&onedrive(), RemoteFile::new(name, name.as_bytes()));
    }
    rig.run();
    let report = rig.report(&onedrive());
    assert_eq!((report.files, report.verified), (3, 1));
    assert_eq!(report.unrecognised, ["notes.docx", "print.pdf"]);
    rig.services.withdraw(&onedrive(), "print.pdf");
    rig.check();
    assert_eq!(rig.report(&onedrive()).unrecognised, ["notes.docx"], "only what is there now");
}

#[test]
fn a_reduced_version_is_never_taken_for_the_original() {
    let mut rig = Rig::new();
    let mut file = RemoteFile::new("video.mov", b"small preview");
    file.reduced = Some("only a preview is on this Mac".into());
    rig.services.deliver(&apple(), None, vec![file.clone()]);
    rig.run();
    let report = rig.report(&apple());
    assert_eq!(
        report.withheld,
        [("video.mov".to_owned(), "only a preview is on this Mac".to_owned())]
    );
    assert!(rig.drive().is_empty() && rig.files().is_empty());
    // The original arrives with the size and date that were announced for it.
    file.reduced = None;
    rig.services.deliver(&apple(), None, vec![file]);
    rig.check();
    assert!(rig.report(&apple()).withheld.is_empty());
    assert_eq!(rig.drive().len(), 1);
}

#[test]
fn an_expired_cursor_lists_again_and_notices_what_is_gone() {
    let mut rig = Rig::new();
    for n in 0..5 {
        rig.services.put(&onedrive(), RemoteFile::new(&format!("{n}.jpg"), &[n]));
    }
    rig.run();
    let stored = rig.drive();
    rig.services.withdraw(&onedrive(), "3.jpg").unwrap();
    rig.services.expire_cursors(&onedrive());
    // Until the new listing ends, a file it has not mentioned proves nothing.
    rig.catalog_mut().check_feeds().unwrap();
    for _ in 0..2 {
        rig.step().unwrap();
    }
    assert_eq!(rig.report(&onedrive()).gone, 0);
    rig.run();
    assert_eq!((rig.report(&onedrive()).files, rig.report(&onedrive()).gone), (4, 1));
    assert_eq!(rig.places(&[3]), [("OneDrive".into(), "gone".into())]);
    assert_eq!(rig.drive(), stored);

    // An empty answer from a drive that held files is not believed.
    for n in [0, 1, 2, 4] {
        rig.services.withdraw(&onedrive(), &format!("{n}.jpg")).unwrap();
    }
    rig.services.expire_cursors(&onedrive());
    rig.check();
    let report = rig.report(&onedrive());
    assert_eq!((report.files, report.gone), (4, 1));
    assert!(report.failure.unwrap().contains("looks empty"));
}

#[test]
fn a_partial_source_says_nothing_about_what_it_leaves_out() {
    let mut rig = Rig::new();
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("a.jpg", b"first export")]);
    rig.run();
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("b.jpg", b"second export")]);
    rig.check();
    assert_eq!((rig.report(&apple()).files, rig.report(&apple()).gone), (2, 0));

    // A new selection starts from the top and does not mention the earlier one.
    let picker = FeedId("picker:synthetic".into());
    rig.services.open_drive(&picker, 9);
    let catalog = rig.catalog_mut();
    catalog.connect_feed(&picker, "Picked", Provider::GooglePicker, FeedScope::Partial).unwrap();
    rig.services.put(&picker, RemoteFile::new("c.jpg", b"picked"));
    rig.run();
    rig.services.withdraw(&picker, "c.jpg").unwrap();
    rig.services.put(&picker, RemoteFile::new("d.jpg", b"picked later"));
    rig.services.expire_cursors(&picker);
    rig.check();
    assert_eq!((rig.report(&picker).files, rig.report(&picker).gone), (2, 0));
}

#[test]
fn a_collision_a_full_drive_and_a_bad_copy_keep_every_byte() {
    let mut rig = Rig::new();
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("IMG_1.JPG", b"from apple")]);
    rig.services.put(&onedrive(), RemoteFile::new("IMG_1.JPG", b"from onedrive"));
    rig.mac.limit_room(Some(3));
    assert_eq!(rig.run(), Waiting::Space);
    assert!(rig.drive().is_empty());
    rig.mac.limit_room(None);
    rig.mac.corrupt_read_back(true);
    rig.archive_changed();
    rig.run();
    let failed = [("IMG_1.JPG".to_owned(), Attention::ChecksumMismatch)];
    assert_eq!(rig.report(&apple()).attention, failed);
    assert_eq!(rig.verified(b"from apple") + rig.verified(b"from onedrive"), 0);
    let bad = rig.drive();
    assert_eq!(bad.len(), 2, "two files with one name");

    rig.mac.corrupt_read_back(false);
    for feed in [apple(), onedrive()] {
        assert_eq!(rig.catalog_mut().retry_feed(&feed).unwrap(), 1);
    }
    rig.run();
    assert_eq!((rig.verified(b"from apple"), rig.verified(b"from onedrive")), (1, 1));
    let drive = rig.drive();
    assert!(bad.iter().all(|(path, bytes)| drive[path] == *bytes), "what was there is untouched");
}

#[test]
fn a_disconnected_source_keeps_its_history() {
    let mut rig = Rig::new();
    rig.services.put(&onedrive(), RemoteFile::new("a.jpg", b"one"));
    rig.run();
    rig.catalog_mut().disconnect_feed(&onedrive()).unwrap();
    rig.services.put(&onedrive(), RemoteFile::new("b.jpg", b"two"));
    rig.check();
    // Not even when it was about to be listed.
    let before = rig.services.requests(&apple());
    rig.catalog_mut().check_feeds().unwrap();
    rig.catalog_mut().disconnect_feed(&apple()).unwrap();
    rig.run();
    assert_eq!(rig.services.requests(&apple()), before);
    let report = rig.report(&onedrive());
    assert!(!report.connected);
    assert_eq!((report.files, rig.drive().len()), (1, 1));
    rig.catalog_mut()
        .connect_feed(&onedrive(), "OneDrive", Provider::OneDrive, FeedScope::Whole)
        .unwrap();
    rig.run();
    assert_eq!(rig.drive().len(), 2);
}

/// ADR 018: what the drive has lost comes back if a source has it, once for each loss.
#[test]
fn a_lost_copy_is_fetched_again() {
    let mut rig = Rig::new();
    rig.services.put(&onedrive(), RemoteFile::new("a.JPG", b"in one source"));
    rig.services.put(&onedrive(), RemoteFile::new("b.JPG", b"in both"));
    rig.services.put(&onedrive(), RemoteFile::new("d.JPG", b"stays"));
    rig.services.deliver(&apple(), None, vec![RemoteFile::new("b.JPG", b"in both")]);
    rig.mac.insert_card("m1", vec![card_file("c.JPG", b"on a card")]);
    rig.card_mounted(MountId::new("m1"), CardId::new("x"), "X-T5".into()).unwrap();
    rig.decide(&MountId::new("m1"), Decision::ImportNew).unwrap();
    assert_eq!(rig.run(), Waiting::Nothing);
    let whole = rig.drive();
    assert_eq!(whole.len(), 4);
    let lose = |rig: &mut Rig, gone: &[&str]| {
        rig.mac.attach_archive(None);
        rig.archive_changed();
        assert!(matches!(rig.run(), Waiting::Nothing | Waiting::Archive));
        for path in whole.keys().filter(|p| gone.iter().any(|g| p.ends_with(g))) {
            rig.mac.hide_on_archive(ARCHIVE, path);
        }
        rig.mac.attach_archive(Some(ARCHIVE));
        rig.archive_changed();
        rig.run()
    };
    // Both come back under their own names. The card is not read without a decision.
    let reads = rig.mac.count_events("source-read");
    assert_eq!(lose(&mut rig, &["a.JPG", "c.JPG"]), Waiting::Nothing);
    let mut expected = whole.clone();
    expected.retain(|path, _| !path.ends_with("c.JPG"));
    assert_eq!(rig.drive(), expected);
    assert_eq!((rig.verified(b"in one source"), rig.verified(b"on a card")), (1, 0));
    assert_eq!(rig.mac.count_events("source-read"), reads);

    // A source that is away at the time brings it when it returns.
    rig.services.out_of_reach(&onedrive(), Some("no network"));
    rig.check();
    lose(&mut rig, &["a.JPG", "b.JPG"]);
    assert_eq!((rig.verified(b"in one source"), rig.verified(b"in both")), (0, 1), "Apple has it");
    rig.services.out_of_reach(&onedrive(), None);
    assert_eq!(rig.check(), Waiting::Nothing);
    assert_eq!(rig.drive(), expected);

    // A copy that comes back wrong every time is not tried without end.
    rig.mac.corrupt_read_back(true);
    assert_eq!(lose(&mut rig, &["a.JPG"]), Waiting::Nothing);
    let after = rig.drive().len();
    assert_eq!(rig.check(), Waiting::Nothing);
    assert_eq!(rig.drive().len(), after);
}

/// A lost copy that is only under another name is found before anything is fetched.
#[test]
fn a_moved_copy_is_found_and_not_fetched() {
    let mut rig = Rig::new();
    rig.services.put(&onedrive(), RemoteFile::new("a.JPG", b"moved about"));
    rig.run();
    let (path, bytes) = rig.drive().into_iter().next().unwrap();
    rig.mac.hide_on_archive(ARCHIVE, &path);
    rig.mac.place_on_archive(ARCHIVE, "Sorted/by hand.JPG", bytes);
    rig.archive_changed();
    let opened = rig.services.requests(&onedrive());
    assert_eq!(rig.run(), Waiting::Nothing);
    assert_eq!((rig.verified(b"moved about"), rig.drive().len()), (1, 1));
    assert_eq!(rig.services.requests(&onedrive()), opened);
}

#[derive(Clone, Copy, Debug)]
enum Trouble {
    Quit,
    Unplug,
    WrongDrive,
    SourceLost,
}

#[test]
fn quitting_at_any_point_recovers_without_loss_or_repetition() {
    interrupt_everywhere(Trouble::Quit);
}

#[test]
fn unplugging_at_any_point_recovers_without_loss_or_repetition() {
    interrupt_everywhere(Trouble::Unplug);
}

#[test]
fn another_drive_at_any_point_recovers_without_loss_or_repetition() {
    interrupt_everywhere(Trouble::WrongDrive);
}

#[test]
fn a_source_lost_at_any_point_recovers_without_loss_or_repetition() {
    interrupt_everywhere(Trouble::SourceLost);
}

/// Stops the work at every possible point and lets it recover.
fn interrupt_everywhere(trouble: Trouble) {
    let contents: [&[u8]; 4] = [b"shared by both", b"the still", b"the motion", b"changed twice"];
    for at in 0.. {
        let mut rig = Rig::new();
        let still = RemoteFile::new("IMG_1.HEIC", contents[1]).with_motion("IMG_1.MOV");
        let files = vec![
            still,
            RemoteFile::new("IMG_1.MOV", contents[2]),
            RemoteFile::new("s.jpg", contents[0]),
        ];
        rig.services.deliver(&apple(), None, files);
        rig.services.put(&onedrive(), RemoteFile::new("x/s.jpg", contents[0]));
        rig.services.put(&onedrive(), RemoteFile::new("y.jpg", contents[3]));
        let mut finished = false;
        for _ in 0..at {
            finished = rig.step().unwrap() == Step::Idle(Waiting::Nothing);
        }
        match trouble {
            Trouble::Quit => rig.restart(),
            Trouble::Unplug => rig.mac.attach_archive(None),
            Trouble::WrongDrive => rig.mac.attach_archive(Some("another drive")),
            Trouble::SourceLost => rig.services.out_of_reach(&apple(), Some("signed out")),
        }
        rig.run();
        let held = rig.drive();
        rig.services.out_of_reach(&apple(), None);
        rig.mac.attach_archive(Some(ARCHIVE));
        rig.archive_changed();
        assert_eq!(rig.check(), Waiting::Nothing, "{trouble:?} at {at}");
        check_claims(&rig);
        for bytes in contents {
            assert_eq!(rig.verified(bytes), 1, "{trouble:?} at {at}");
        }
        let drive = rig.drive();
        assert!(held.iter().all(|(path, bytes)| drive[path] == *bytes), "{trouble:?} at {at}");
        assert!(drive.len() <= contents.len() + 1, "{trouble:?} at {at}: {}", drive.len());
        assert_eq!(rig.mac.files_on("another drive"), 0);
        if finished {
            assert!(at > 20, "the sweep covered the work");
            break;
        }
    }
}
