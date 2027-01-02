//! A finished edit leaves Folium as a new file, and nothing else happens (ADR 026).

use crate::edits::{FinishedPicture, NewPhotoEdit};
use crate::exports::{ExportOutcome, RefusedFolder, SimulatedFault};
use crate::library::{LibraryFilter, LibraryOrder};
use crate::{ARCHIVE, Folium, Waiting};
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
