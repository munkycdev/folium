use super::*;
use crate::drive::Image;
use crate::edits::{EditableAt, EditableContent, NewPhotoEdit};
use crate::library::{LibraryFilter, LibraryOrder, Original, PlaceState, ScanOutcome};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::moves::{DriveMover, MoveKind, Relocation};
use folium_engine::ports::{ArchiveError, ArchiveVolume, Revision};
use folium_testkit::library::sample_library;
use std::collections::BTreeMap;
use std::sync::atomic::AtomicBool;

/// Stands in for the image of a trial. The real one is tried on a Mac by `tools/first_look.py`.
#[derive(Clone)]
struct Files {
    files: Arc<BTreeMap<String, Vec<u8>>>,
    is_there: Arc<AtomicBool>,
}

impl Image for Files {
    fn is_there(&self) -> bool {
        self.is_there.load(Ordering::SeqCst)
    }
}

impl Files {
    fn new(files: impl IntoIterator<Item = (String, Vec<u8>)>) -> Self {
        let is_there = Arc::new(AtomicBool::new(true));
        Self { files: Arc::new(files.into_iter().collect()), is_there }
    }

    fn file(&self, path: &str) -> Result<&Vec<u8>, ArchiveError> {
        if !self.is_there() {
            return Err(ArchiveError::Unavailable);
        }
        self.files.get(path).ok_or(ArchiveError::NotFound)
    }
}

impl DriveReader for Files {
    fn list(
        &mut self,
        _: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        if !self.is_there() {
            return Err(ArchiveError::Unavailable);
        }
        let entries = self.files.iter().filter(|(path, _)| after.is_none_or(|a| path.as_str() > a));
        let entry = |(path, bytes): (&String, &Vec<u8>)| DriveEntry {
            path: path.clone(),
            found: Ok(Revision { size: bytes.len() as u64, modified: 1_700_000_000 }),
        };
        Ok(entries.take(limit).map(entry).collect())
    }

    fn revision(&mut self, _: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        self.file(path).map(|f| Revision { size: f.len() as u64, modified: 1_700_000_000 })
    }

    fn read_at(
        &mut self,
        _: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        let rest = self.file(path)?.get(offset as usize..).unwrap_or_default();
        let count = rest.len().min(buffer.len());
        buffer[..count].copy_from_slice(&rest[..count]);
        Ok(count)
    }
}

fn samples() -> Files {
    Files::new(sample_library())
}

/// A new trial, listed and read.
fn trial(files: &Files) -> (tempfile::TempDir, Arc<Folium>) {
    let folder = tempfile::tempdir().unwrap();
    let folium = Folium::look_at(folder.path(), files.clone()).unwrap();
    assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
    folium.read_drive().unwrap();
    (folder, folium)
}

fn photos(folium: &Folium) -> Vec<crate::library::GridPhoto> {
    let everything = LibraryFilter::default();
    folium.library_page_in_order(everything, LibraryOrder::Newest, 0, 999).unwrap()
}

#[test]
fn a_first_look_shows_photos_and_never_says_that_they_are_safe() {
    let (_folder, folium) = trial(&samples());
    assert!(folium.is_first_look() && !folium.is_all_synthetic());
    let photos = photos(&folium);
    assert!(photos.len() > 20);
    for photo in &photos {
        assert!(!photo.archived, "{} says that it is archived", photo.name);
        assert_eq!(photo.source, "Test image");
        let details = folium.library_details(photo.capture).unwrap();
        assert!(!details.companions_on_archive);
        for file in &details.files {
            assert!(!file.archived && !file.only_copy && !file.needs_its_card);
            for place in &file.places {
                assert_eq!((&*place.storage, place.on_archive), ("Test image", false));
                assert_eq!((place.state, place.lasting), (PlaceState::Seen, false));
            }
        }
    }
    assert_eq!(folium.archive_report().unwrap().name, "Test image");
}

#[test]
fn a_first_look_reads_pictures_and_edits_them_in_its_own_catalog() {
    let (folder, folium) = trial(&samples());
    let photos = photos(&folium);
    let pair = photos.iter().find(|p| p.has_raw && p.has_image).unwrap();
    assert!(folium.next_thumbnail(vec![pair.capture]).unwrap().is_some());
    assert!(folium.request_preview(pair.capture).unwrap().is_some());
    assert!(matches!(folium.read_original(pair.capture).unwrap(), Original::Read { .. }));
    let files = folium.files_to_edit(pair.capture).unwrap();
    assert!(files.iter().all(|file| file.at == EditableAt::Here));
    let read = folium.read_to_edit(pair.capture, files[0].asset).unwrap();
    assert!(matches!(read, EditableContent::Read { .. }));
    let state = NewPhotoEdit {
        format: 1,
        adjustments: "{}".into(),
        instructions: "{}".into(),
        release: "greycard 0".into(),
        is_plain: false,
    };
    let edit = folium.store_edit(files[0].asset, state, vec![]).unwrap().edit.unwrap();
    // No file leaves the trial, not even one that Folium made.
    let home = tempfile::tempdir().unwrap();
    assert!(folium.export_edit(edit.id, home.path().display().to_string(), u64::MAX).is_err());
    assert_eq!(std::fs::read_dir(home.path()).unwrap().count(), 0);
    assert!(folder.path().join("catalog.sqlite").exists());
}

#[test]
fn a_first_look_asks_for_no_change_of_the_image() {
    let files = samples();
    let (_folder, folium) = trial(&files);
    let path = ArchivePath::new("2026/new.JPG").unwrap();
    let old = ArchivePath::new(files.files.keys().next().unwrap()).unwrap();
    let volume = VolumeId::new(ARCHIVE);
    let mut drive = folium.drive.clone();
    assert!(drive.create_new(&volume, &path).is_err());
    let to = Relocation { kind: MoveKind::Dated, from: &old, to: &path, stays: None };
    assert!(drive.relocate(&volume, to).is_err());
    assert_eq!(drive.can_move(&volume), Ok(false));
    assert_eq!(folium.moves_state().can_move, Some(false));
    // Nothing that somebody made up gets in beside real photos.
    assert!(folium.simulate_card_inserted().is_err());
    assert!(folium.simulate_sources().is_err());
    assert!(folium.simulate_deleted_at_source().is_err());
    folium.simulate_sample_library();
    folium.simulate_archive(Some("other".into()));
    assert_eq!(folium.scan_archive().unwrap(), ScanOutcome::Finished);
    assert_eq!(folium.mac.trace_json(), "[]");
}

#[test]
fn an_image_that_leaves_takes_no_photo_with_it() {
    let files = samples();
    let (_folder, folium) = trial(&files);
    let before = photos(&folium);
    files.is_there.store(false, Ordering::SeqCst);
    assert_eq!(folium.scan_archive().unwrap(), ScanOutcome::NoArchive);
    assert_eq!(photos(&folium), before);
    let pair = before.iter().find(|p| p.has_raw && p.has_image).unwrap();
    assert_eq!(folium.read_original(pair.capture).unwrap(), Original::NoDrive);
    assert!(!folium.archive_report().unwrap().connected);
}

#[test]
fn each_first_look_has_a_new_folder_and_a_real_image() {
    let (folder, folium) = trial(&samples());
    drop(folium);
    let again = Folium::look_at(folder.path(), samples());
    assert!(again.is_err_and(|why| why.to_string().contains("has been used")));
    // A folder is not an image that macOS keeps read-only.
    let new = tempfile::tempdir().unwrap();
    std::fs::create_dir(new.path().join("image")).unwrap();
    let refused = Folium::first_look(new.path().display().to_string());
    assert!(refused.is_err_and(|why| why.to_string().contains("not read-only")));
    assert!(!new.path().join("catalog.sqlite").exists());
}

#[test]
fn only_a_marked_image_may_be_looked_at_by_a_check() {
    let mut files = (*samples().files).clone();
    files.insert(".folium-synthetic".into(), Vec::new());
    let (_folder, folium) = trial(&Files::new(files));
    assert!(folium.is_first_look() && folium.is_all_synthetic());
    assert!(Folium::synthetic(None).unwrap().is_all_synthetic());
}
