//! A photo is read once for editing, and what is done to it reaches no file (ADR 023).

use crate::edits::{EditableAt, EditableContent, FinishedPicture, NewPhotoEdit, PhotoEdit};
use crate::library::{LibraryFilter, LibraryOrder};
use crate::{ARCHIVE, Folium, Waiting};
use std::sync::Arc;

const RAW: &str = "DSCF6002.RAF";

fn library() -> (Arc<Folium>, i64) {
    let folium = Folium::synthetic(None).unwrap();
    folium.simulate_sample_library();
    folium.simulate_archive(Some(ARCHIVE.into()));
    assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
    folium.read_drive().unwrap();
    let photos = folium.library_page_in_order(everything(), LibraryOrder::Newest, 0, 999).unwrap();
    let pair = photos.iter().find(|p| p.name.starts_with("DSCF6002")).unwrap();
    assert!(pair.has_raw && pair.has_image);
    let pair = pair.capture;
    (folium, pair)
}

fn everything() -> LibraryFilter {
    LibraryFilter::default()
}

fn brighter(exposure: i32) -> NewPhotoEdit {
    NewPhotoEdit {
        format: 1,
        adjustments: format!("{{\"exposure\":{exposure}}}"),
        instructions: "{}".into(),
        release: "greycard 0".into(),
        is_plain: exposure == 0,
    }
}

#[test]
fn a_photo_is_edited_from_its_raw_file_and_no_file_is_touched() {
    let (folium, photo) = library();
    let (before, events) = (folium.mac.contents_of(ARCHIVE), folium.mac.trace_json());
    let files = folium.files_to_edit(photo).unwrap();
    assert_eq!(files.len(), 2);
    let raw = files[0].clone();
    assert_eq!((&*raw.name, raw.is_raw, raw.at), (RAW, true, EditableAt::Here));
    let (_, content) = before.iter().find(|(path, _)| path.ends_with(RAW)).unwrap();
    let read = folium.read_to_edit(photo, raw.asset).unwrap();
    assert_eq!(read, EditableContent::Read { photo: content.clone() }, "all of it");

    let first = folium.store_edit(raw.asset, brighter(10)).unwrap().edit.unwrap();
    let second = folium.store_edit(raw.asset, brighter(20)).unwrap();
    assert!(second.can_undo && !second.can_redo);
    assert_eq!(folium.undo_edit(raw.asset).unwrap().edit.unwrap(), first);
    assert_eq!(folium.redo_edit(raw.asset).unwrap(), second);
    let opened = folium.open_edit(raw.asset, first.id).unwrap().edit.unwrap();
    assert_eq!((opened.version, &opened.state), (first.id, &first.state));
    assert_eq!(folium.save_edit_version(raw.asset, "Print".into()).unwrap(), first.id);
    let first = PhotoEdit { name: Some("Print".into()), ..first };
    folium.prefer_edit(raw.asset, Some(first.id)).unwrap();
    assert_eq!(folium.unfinished_edits().unwrap(), folium.edit_versions(raw.asset).unwrap());
    assert_eq!(folium.awaited_edit(photo).unwrap(), Some(first.clone()));
    let picture = FinishedPicture {
        edit: first.id,
        release: "greycard 0".into(),
        width: 3,
        height: 2,
        jpeg: b"finished".to_vec(),
    };
    folium.keep_finished(picture).unwrap();
    assert!(folium.unfinished_edits().unwrap().is_empty());
    assert_eq!(folium.awaited_edit(photo).unwrap(), None);
    assert_eq!(folium.preferred_edit(photo).unwrap(), Some(first.clone()));
    let shown = folium.shown_edit(photo).unwrap().unwrap();
    assert_eq!((shown.edit, shown.jpeg), (first, b"finished".to_vec()));

    assert_eq!(folium.mac.contents_of(ARCHIVE), before);
    assert_eq!(folium.mac.trace_json(), events, "nothing but reading was asked of the drive");
}

#[test]
fn the_file_that_was_worked_on_comes_first() {
    let (folium, photo) = library();
    let jpeg = folium.files_to_edit(photo).unwrap()[1].clone();
    assert!(!jpeg.is_raw && !jpeg.has_edits);
    folium.store_edit(jpeg.asset, brighter(10)).unwrap();
    let first = folium.files_to_edit(photo).unwrap()[0].clone();
    assert_eq!((first.asset, first.has_edits), (jpeg.asset, true));
    // One try that was taken back does not make it the first for ever.
    folium.store_edit(jpeg.asset, brighter(0)).unwrap();
    let first = folium.files_to_edit(photo).unwrap()[0].clone();
    assert!(first.is_raw && !first.has_edits);
}

#[test]
fn a_file_that_is_away_or_not_the_same_is_not_opened() {
    let (folium, photo) = library();
    let raw = folium.files_to_edit(photo).unwrap()[0].clone();
    let path = folium.mac.contents_of(ARCHIVE).into_keys().find(|p| p.ends_with(RAW)).unwrap();
    folium.simulate_archive(None);
    assert_eq!(folium.files_to_edit(photo).unwrap()[0].at, EditableAt::DriveAway);
    assert_eq!(folium.read_to_edit(photo, raw.asset).unwrap(), EditableContent::Away);
    folium.simulate_archive(Some(ARCHIVE.into()));
    // Another program has written into it since Folium has checked it. The length is the same.
    let mut content = folium.mac.contents_of(ARCHIVE)[&path].clone();
    *content.last_mut().unwrap() ^= 1;
    folium.mac.hide_on_archive(ARCHIVE, &path);
    folium.mac.place_on_archive(ARCHIVE, &path, content);
    assert_eq!(folium.read_to_edit(photo, raw.asset).unwrap(), EditableContent::Changed);
}

#[test]
fn a_photo_on_a_card_can_be_edited_while_its_import_runs() {
    let folium = Folium::synthetic(None).unwrap();
    let mount = folium.simulate_trip_card_inserted().unwrap();
    folium.import_new(mount.clone()).unwrap();
    while folium.work(0).unwrap() == Waiting::Nothing && photos(&folium).is_empty() {}
    let photo = photos(&folium)[0];
    let file = folium.files_to_edit(photo).unwrap()[0].clone();
    assert_eq!(file.at, EditableAt::Here);
    let read = folium.read_to_edit(photo, file.asset).unwrap();
    assert!(matches!(read, EditableContent::Read { .. }), "{read:?}");
    folium.simulate_card_removed(mount).unwrap();
    assert_eq!(folium.read_to_edit(photo, file.asset).unwrap(), EditableContent::Away);
}

fn photos(folium: &Folium) -> Vec<i64> {
    let page = folium.library_page_in_order(everything(), LibraryOrder::Newest, 0, 9).unwrap();
    page.into_iter().filter(|p| !p.has_video).map(|p| p.capture).collect()
}
