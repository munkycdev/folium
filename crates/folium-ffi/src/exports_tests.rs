//! A finished edit leaves Folium as a new file, and nothing else happens (ADR 026).

use crate::edits::{FinishedPicture, NewPhotoEdit};
use crate::exports::{
    ExportOutcome, RefusedFolder, SaveStart, SaveStep, SaveVerdict, SimulatedFault,
};
use crate::library::{LibraryFilter, LibraryOrder};
use crate::{ARCHIVE, Folium, Waiting};
use folium_domain::ContentDigest;
use std::sync::Arc;

const FOLDER: &str = "/Users/you/Prints";
const ROOM: u64 = 1 << 40;
/// The least that is a JPEG of 3 by 2 pixels, with a remark in it.
const JPEG: &[u8] =
    b"\xFF\xD8\xFF\xFE\0\x07where\xFF\xC0\0\x08\x08\0\x02\0\x03\x03\xFF\xDA\0\x04xxscan\xFF\xD9";

struct Bench {
    folium: Arc<Folium>,
    edit: i64,
}

impl Bench {
    /// A version called `name` of a photo that says how it was taken.
    fn new(name: &str) -> Self {
        let folium = Folium::synthetic(None).unwrap();
        folium.simulate_sample_library();
        folium.simulate_archive(Some(ARCHIVE.into()));
        assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
        folium.read_drive().unwrap();
        let all = LibraryFilter::default();
        let photos = folium.library_page_in_order(all, LibraryOrder::Newest, 0, 999).unwrap();
        let photo = photos.iter().find(|p| p.name.starts_with("DSCF6002")).unwrap().capture;
        let asset = folium.files_to_edit(photo).unwrap()[0].asset;
        let state = NewPhotoEdit {
            format: 1,
            adjustments: "{\"exposure\":10}".into(),
            instructions: "{}".into(),
            release: "greycard 0".into(),
            is_plain: false,
        };
        folium.store_edit(asset, state, vec![]).unwrap();
        let edit = folium.save_edit_version(asset, name.into()).unwrap();
        folium.simulate_export_folder(FOLDER.into(), None);
        Self { folium, edit }
    }

    fn finish(self) -> Self {
        let picture = FinishedPicture {
            edit: self.edit,
            release: "greycard 0".into(),
            width: 3,
            height: 2,
            jpeg: JPEG.into(),
        };
        self.folium.keep_finished(picture).unwrap();
        self
    }

    fn export(&self) -> ExportOutcome {
        self.folium.export_edit(self.edit, FOLDER.into(), ROOM).unwrap()
    }

    fn files(&self) -> Vec<(String, Vec<u8>)> {
        let files = self.folium.simulated_exports(FOLDER.into());
        files.into_iter().map(|file| (file.name, file.content)).collect()
    }
}

fn done(name: &str) -> ExportOutcome {
    ExportOutcome::Done { name: name.into(), folder: "Prints".into() }
}

fn holds(file: &[u8], text: &[u8]) -> bool {
    file.windows(text.len()).any(|part| part == text)
}

#[test]
fn a_version_becomes_a_new_file_and_nothing_else_changes() {
    let bench = Bench::new("Warm").finish();
    let before = (bench.folium.mac.contents_of(ARCHIVE), bench.folium.library_revision());
    let events = bench.folium.mac.trace_json();
    let plan = bench.folium.plan_export(bench.edit).unwrap();
    assert_eq!((&*plan.file_name, &*plan.version), ("DSCF6002 Warm.jpg", "Warm"));
    assert_eq!((plan.is_finished, plan.width, plan.height), (true, 3, 2));
    assert_eq!(bench.export(), done("DSCF6002 Warm.jpg"));
    assert_eq!(bench.export(), done("DSCF6002 Warm 2.jpg"));
    let files = bench.files();
    assert_eq!(files.len(), 2);
    assert_eq!(files[0].1, files[1].1);
    let file = &files[0].1;
    // The picture is that of the version, from its first table to its end.
    let from = JPEG.windows(2).position(|pair| pair == b"\xFF\xC0").unwrap();
    assert!(file.ends_with(&JPEG[from..]));
    assert!(holds(file, b"X-T5") && !holds(file, b"where"));
    let after = (bench.folium.mac.contents_of(ARCHIVE), bench.folium.library_revision());
    assert_eq!(after, before);
    assert_eq!(bench.folium.mac.trace_json(), events, "nothing was asked of the drive");
}

#[test]
fn a_version_without_a_picture_waits() {
    let bench = Bench::new("Warm");
    let plan = bench.folium.plan_export(bench.edit).unwrap();
    assert_eq!((plan.is_finished, plan.width, plan.size), (false, 0, 0));
    assert_eq!(bench.export(), ExportOutcome::NotFinished);
    assert!(bench.files().is_empty());
}

#[test]
fn a_name_stays_in_its_folder() {
    let bench = Bench::new("../../Library/x").finish();
    assert_eq!(bench.export(), done("DSCF6002 -..-Library-x.jpg"));
}

#[test]
fn what_goes_wrong_is_said() {
    let bench = Bench::new("Warm").finish();
    let try_with = |fault| {
        bench.folium.simulate_export_folder(FOLDER.into(), Some(fault));
        bench.export()
    };
    assert_eq!(try_with(SimulatedFault::Gone), ExportOutcome::FolderGone);
    assert!(bench.files().is_empty());
    let broken = |name: &str| ExportOutcome::Broken { name: name.into() };
    assert_eq!(try_with(SimulatedFault::Full), broken("DSCF6002 Warm.jpg"));
    assert_eq!(try_with(SimulatedFault::Changed), broken("DSCF6002 Warm 2.jpg"));
    let small = bench.folium.export_edit(bench.edit, FOLDER.into(), 1000).unwrap();
    assert_eq!(small, ExportOutcome::Full);
    let to = |folder: &str| bench.folium.export_edit(bench.edit, folder.into(), ROOM).unwrap();
    let refused = |folder| ExportOutcome::Refused { folder };
    assert_eq!(try_with(SimulatedFault::OtherDisk), refused(RefusedFolder::OtherDisk));
    assert_eq!(bench.files().len(), 2);
    assert_eq!(to("/nothing/of/the/kind"), refused(RefusedFolder::NotThere));
    assert_eq!(to(""), refused(RefusedFolder::NotThere));
    assert!(bench.folium.export_edit(999, FOLDER.into(), ROOM).is_err());
}

/// Where an export waits (ADR 039).
impl Bench {
    fn order(&self) {
        assert_eq!(self.folium.order_export(self.edit, FOLDER.into()).unwrap(), None);
    }

    fn carry_out(&self, asked: bool) -> ExportOutcome {
        self.folium.carry_out_export(self.edit, ROOM, asked).unwrap()
    }

    fn waiting(&self) -> Vec<(String, String, bool)> {
        let all = self.folium.waiting_exports().unwrap();
        all.into_iter()
            .map(|one| (one.file_name, one.folder.unwrap_or_default(), one.is_paused))
            .collect()
    }
}

fn waits(is_paused: bool) -> Vec<(String, String, bool)> {
    vec![("DSCF6002 Warm.jpg".into(), "Prints".into(), is_paused)]
}

#[test]
fn an_export_waits_for_its_picture_and_is_made_once() {
    let bench = Bench::new("Warm");
    bench.order();
    assert!(bench.folium.order_export(bench.edit, FOLDER.into()).is_err(), "it waits already");
    assert_eq!(bench.waiting(), waits(false));
    assert_eq!(bench.carry_out(false), ExportOutcome::NotFinished);
    assert!(bench.files().is_empty());
    let bench = bench.finish();
    assert_eq!(bench.carry_out(false), done("DSCF6002 Warm.jpg"));
    assert!(bench.waiting().is_empty());
    assert!(bench.folium.carry_out_export(bench.edit, ROOM, true).is_err(), "nothing waits");
    assert_eq!(bench.files().len(), 1);
}

#[test]
fn a_waiting_export_says_at_once_where_folium_does_not_write() {
    let bench = Bench::new("Warm");
    bench.folium.simulate_export_folder(FOLDER.into(), Some(SimulatedFault::OtherDisk));
    let refusal = bench.folium.order_export(bench.edit, FOLDER.into()).unwrap();
    assert_eq!(refusal, Some(RefusedFolder::OtherDisk));
    assert!(bench.waiting().is_empty());
}

#[test]
fn an_export_that_cannot_be_made_goes_on_waiting() {
    let bench = Bench::new("Warm").finish();
    bench.order();
    let fault = |fault| bench.folium.simulate_export_folder(FOLDER.into(), fault);
    fault(Some(SimulatedFault::Gone));
    assert_eq!(bench.carry_out(false), ExportOutcome::FolderGone);
    fault(None);
    assert_eq!(bench.folium.carry_out_export(bench.edit, 1, false).unwrap(), ExportOutcome::Full);
    assert_eq!(bench.waiting(), waits(false));
    fault(Some(SimulatedFault::Changed));
    let broken = ExportOutcome::Broken { name: "DSCF6002 Warm.jpg".into() };
    assert_eq!(bench.carry_out(false), broken);
    fault(None);
    assert_eq!(bench.waiting(), waits(true));
    assert!(bench.folium.carry_out_export(bench.edit, ROOM, false).is_err(), "only if asked");
    assert_eq!(bench.files().len(), 1);
}

#[test]
fn a_file_that_was_made_before_a_crash_is_not_made_again() {
    let bench = Bench::new("Warm").finish();
    bench.order();
    // As if Folium had ended after the file and before the note that it is there.
    let order = bench.folium.engine().catalog().export_order(bench.edit).unwrap().unwrap();
    assert_eq!(bench.export(), done("DSCF6002 Warm.jpg"));
    let (name, content) = bench.files().remove(0);
    let name = folium_domain::ExportName::known(&name).unwrap();
    let digest = folium_domain::ContentDigest::of(&content);
    let writing = folium_catalog::OrderStep::Writing(&name, digest);
    bench.folium.engine().catalog_mut().note_export(order.id, writing).unwrap();
    assert_eq!(bench.carry_out(false), done("DSCF6002 Warm.jpg"));
    assert_eq!(bench.files().len(), 1);
    assert!(bench.waiting().is_empty());
}

#[test]
fn two_at_once_make_one_file() {
    let bench = Bench::new("Warm").finish();
    for round in 1..=20 {
        bench.order();
        let made = std::thread::scope(|scope| {
            let go = || bench.folium.carry_out_export(bench.edit, ROOM, true).is_ok();
            [scope.spawn(go), scope.spawn(go)].map(|one| one.join().unwrap())
        });
        assert_eq!((made.iter().filter(|ok| **ok).count(), bench.files().len()), (1, round));
    }
}

#[test]
fn a_part_of_a_file_stays_and_the_whole_one_gets_a_number() {
    let bench = Bench::new("Warm").finish();
    bench.order();
    bench.folium.simulate_export_folder(FOLDER.into(), Some(SimulatedFault::Full));
    assert!(matches!(bench.carry_out(false), ExportOutcome::Broken { .. }));
    let part = bench.files();
    bench.folium.simulate_export_folder(FOLDER.into(), None);
    assert_eq!(bench.carry_out(true), done("DSCF6002 Warm 2.jpg"));
    assert!(bench.files().contains(&part[0]), "it stays as it was");
}

#[test]
fn another_folder_of_that_name_gets_nothing() {
    let home = std::env::home_dir().unwrap();
    let inside = tempfile::tempdir_in(home).unwrap();
    let bench = Bench::new("Warm").finish();
    let nowhere = inside.path().join("Prints").to_str().unwrap().to_owned();
    let refusal = bench.folium.order_export(bench.edit, nowhere).unwrap();
    assert_eq!(refusal, Some(RefusedFolder::NotThere));
    // The folder that was picked had another number.
    let number = u64::MAX;
    let here = inside.path().to_str().unwrap().to_owned();
    bench.folium.engine().catalog_mut().order_export(bench.edit, &here, number).unwrap();
    assert_eq!(bench.carry_out(false), ExportOutcome::FolderGone);
    bench.folium.withdraw_export(bench.edit).unwrap();
    assert!(bench.waiting().is_empty());
}

// The installed app, where a service makes the file (ADR 039, part two).

#[test]
fn the_installed_app_hands_over_what_an_export_would_be() {
    let bench = Bench::new("Warm");
    assert_eq!(bench.folium.start_save(bench.edit, ROOM).unwrap(), SaveStart::NotFinished);
    let bench = bench.finish();
    let SaveStart::Ready { picture, checksum, file_name } =
        bench.folium.start_save(bench.edit, ROOM).unwrap()
    else {
        panic!("it is finished");
    };
    assert!(matches!(bench.export(), ExportOutcome::Done { .. }));
    let made = bench.folium.simulated_exports(FOLDER.into()).remove(0);
    assert_eq!((made.name, made.content), (file_name, picture.clone()));
    assert_eq!(checksum, ContentDigest::of(&picture).to_string());
    assert_eq!(bench.folium.start_save(bench.edit, 1_000_000_000).unwrap(), SaveStart::Full);
}

#[test]
fn a_place_is_judged_with_the_home_that_macos_says() {
    let bench = Bench::new("Warm");
    let home = tempfile::tempdir().unwrap();
    let inside = |folder: &std::path::Path, name: &str| {
        tempfile::Builder::new().prefix(name).rand_bytes(0).tempdir_in(folder).unwrap()
    };
    let (_prints, photos) = (inside(home.path(), "Prints"), inside(home.path(), "Photos"));
    let (_trip, library) = (inside(photos.path(), "Trip"), inside(home.path(), "Library"));
    let _cloud = inside(library.path(), "CloudStorage");
    let at = |path: &str| home.path().join(path).to_string_lossy().into_owned();
    let judge = |path: &str, name: &str| {
        bench.folium.judge_save(at(path), name.into(), at(""), vec![at("Photos")])
    };
    let SaveVerdict::Fine { folder, disk, number } = judge("Prints", "My own name.jpg") else {
        panic!("it is a good place");
    };
    assert!(folder == "Prints" && disk != 0 && number != 0);
    let refused = |folder| SaveVerdict::Refused { folder };
    assert_eq!(judge("Photos/Trip", "a.jpg"), refused(RefusedFolder::Photos));
    assert_eq!(judge("Library/CloudStorage", "a.jpg"), refused(RefusedFolder::Library));
    assert_eq!(judge("Nowhere", "a.jpg"), refused(RefusedFolder::NotThere));
    for name in ["a.jpeg", "A.JPG"] {
        assert!(matches!(judge("Prints", name), SaveVerdict::Fine { .. }), "{name}");
    }
    for name in ["a.png", "a", ".jpg", "a:b.jpg", "../a.jpg", " a.jpg", "a .jpg"] {
        assert_eq!(judge("Prints", name), SaveVerdict::WrongName, "{name}");
    }
}

#[test]
fn an_export_that_waits_for_a_place_is_never_made_by_itself() {
    let bench = Bench::new("Warm").finish();
    let waiting = || bench.folium.waiting_exports().unwrap();
    bench.folium.order_save(bench.edit).unwrap();
    assert!(waiting()[0].folder.is_none() && waiting()[0].begun.is_none());
    for asked in [false, true] {
        assert!(bench.folium.carry_out_export(bench.edit, ROOM, asked).is_err());
    }
    let note = |step| bench.folium.note_save(bench.edit, step);
    let begin = || SaveStep::Writing {
        file_name: "Mine.jpg".into(),
        checksum: ContentDigest::of(b"x").to_string(),
    };
    note(begin()).unwrap();
    assert_eq!(waiting()[0].begun.as_deref(), Some("Mine.jpg"), "it may be there after a crash");
    note(SaveStep::Nothing).unwrap();
    assert!(waiting()[0].begun.is_none() && !waiting()[0].is_paused);
    note(begin()).unwrap();
    note(SaveStep::Broken).unwrap();
    assert_eq!(waiting()[0].begun.as_deref(), Some("Mine.jpg"));
    note(begin()).unwrap();
    note(SaveStep::Done).unwrap();
    assert!(waiting().is_empty());
    assert!(note(SaveStep::Done).is_err(), "it is over");
}
