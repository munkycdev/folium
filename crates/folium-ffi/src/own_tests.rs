use super::*;
use crate::drive::Image;
use crate::edits::{EditableContent, NewPhotoEdit};
use crate::library::{GridPhoto, LibraryFilter, LibraryOrder, Original, PhotoLoss, PlaceState};
use crate::own::{KeptWork, begin_anew, kept_copy, kept_work, restore_work};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::ports::{ArchiveError, Revision};
use folium_testkit::library::sample_library;
use std::collections::BTreeMap;
use std::io::Write;

/// Copies the files whose names end like this into another folder.
pub(crate) fn copy_all(from: &Path, to: &Path, ending: &str) {
    for file in std::fs::read_dir(from).unwrap().map(|file| file.unwrap()) {
        if file.file_name().to_string_lossy().ends_with(ending) {
            let mut copy = std::fs::File::create_new(to.join(file.file_name())).unwrap();
            copy.write_all(&std::fs::read(file.path()).unwrap()).unwrap();
        }
    }
}

/// A folder in which somebody goes on working. The real one is tried in the app itself.
#[derive(Clone, Default)]
struct Files(Arc<Mutex<Inside>>);

#[derive(Default)]
struct Inside {
    files: BTreeMap<String, (Vec<u8>, i64)>,
    is_away: bool,
}

impl Files {
    fn samples() -> Self {
        let new = Self::default();
        sample_library().into_iter().for_each(|(path, bytes)| new.put(&path, bytes));
        new
    }

    fn inside(&self) -> MutexGuard<'_, Inside> {
        self.0.lock().unwrap()
    }

    fn put(&self, path: &str, bytes: Vec<u8>) {
        let mut inside = self.inside();
        let modified = 1_700_000_000 + inside.files.len() as i64;
        inside.files.insert(path.into(), (bytes, modified));
    }
}

impl Image for Files {
    fn is_there(&self) -> bool {
        !self.inside().is_away
    }
}

impl DriveReader for Files {
    fn list(
        &mut self,
        _: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        let inside = self.inside();
        if inside.is_away {
            return Err(ArchiveError::Unavailable);
        }
        let entries =
            inside.files.iter().filter(|(path, _)| after.is_none_or(|a| path.as_str() > a));
        let entry = |(path, (bytes, modified)): (&String, &(Vec<u8>, i64))| DriveEntry {
            path: path.clone(),
            found: Ok(Revision { size: bytes.len() as u64, modified: *modified }),
        };
        Ok(entries.take(limit).map(entry).collect())
    }

    fn revision(&mut self, _: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        let inside = self.inside();
        match inside.files.get(path) {
            _ if inside.is_away => Err(ArchiveError::Unavailable),
            None => Err(ArchiveError::NotFound),
            Some((bytes, modified)) => {
                Ok(Revision { size: bytes.len() as u64, modified: *modified })
            }
        }
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        self.revision(volume, path)?;
        let inside = self.inside();
        let rest = inside.files[path].0.get(offset as usize..).unwrap_or_default();
        let count = rest.len().min(buffer.len());
        buffer[..count].copy_from_slice(&rest[..count]);
        Ok(count)
    }
}

fn start(place: &Path, files: Option<&Files>) -> Arc<Folium> {
    let folder = files.map(|files| Box::new(files.clone()) as Box<dyn Image>);
    let folium = Folium::own(place, "Holidays".into(), folder).unwrap();
    read(&folium);
    folium
}

fn read(folium: &Folium) {
    folium.work(0).unwrap();
    folium.read_drive().unwrap();
}

fn photos(folium: &Folium) -> Vec<GridPhoto> {
    folium.library_page_in_order(LibraryFilter::default(), LibraryOrder::Newest, 0, 999).unwrap()
}

#[test]
fn it_shows_the_folder_and_never_says_that_a_photo_is_safe() {
    let home = tempfile::tempdir().unwrap();
    let folium = start(&home.path().join("deep/place"), Some(&Files::samples()));
    assert!(folium.is_only_reading() && !folium.is_first_look() && !folium.is_all_synthetic());
    let photos = photos(&folium);
    assert!(photos.len() > 20);
    for photo in &photos {
        assert_eq!((photo.archived, &*photo.source), (false, "Holidays"));
        for file in &folium.library_details(photo.capture).unwrap().files {
            assert!(!file.archived && !file.only_copy && !file.needs_its_card);
            for place in &file.places {
                assert_eq!((&*place.storage, place.state), ("Holidays", PlaceState::Seen));
                assert!(!place.on_archive && !place.lasting);
            }
        }
    }
    let report = folium.archive_report().unwrap();
    assert_eq!((&*report.name, report.connected), ("Holidays", true));
    // Nothing made up gets in beside them, and nothing goes out.
    assert!(folium.simulate_card_inserted().is_err());
    assert!(folium.simulate_sources().is_err());
    assert_eq!(folium.moves_state().can_move, Some(false));
    assert_eq!(folium.mac.trace_json(), "[]");
}

#[test]
fn stars_albums_and_edits_are_there_after_a_restart_and_without_the_disk() {
    let home = tempfile::tempdir().unwrap();
    let files = Files::samples();
    let folium = start(home.path(), Some(&files));
    let photo = photos(&folium).into_iter().find(|p| p.has_image && !p.has_raw).unwrap();
    folium.mark_photos(vec![photo.capture], crate::marks::PhotoMark::Rating { stars: 4 }).unwrap();
    let album = folium.create_album("Wall".into(), vec![photo.capture]).unwrap();
    let file = folium.files_to_edit(photo.capture).unwrap()[0].asset;
    let read_to_edit = folium.read_to_edit(photo.capture, file).unwrap();
    assert!(matches!(read_to_edit, EditableContent::Read { .. }));
    let state = NewPhotoEdit {
        format: 1,
        adjustments: "{}".into(),
        instructions: "{}".into(),
        release: "greycard 0".into(),
        is_plain: false,
    };
    folium.store_edit(file, state, vec![]).unwrap();
    let request = folium.next_thumbnail(vec![photo.capture]).unwrap().unwrap();
    folium.store_thumbnail(request.asset, Some(request.image)).unwrap();
    drop(folium);

    let folium = start(home.path(), None);
    assert!(!folium.is_folder_here() && !folium.archive_report().unwrap().connected);
    let same = |folium: &Folium| {
        let again = photos(folium).into_iter().find(|p| p.capture == photo.capture).unwrap();
        assert_eq!((again.rating, again.edited), (4, true));
        assert!(folium.thumbnail(photo.capture).unwrap().is_some());
        let filter = LibraryFilter { album: Some(album), ..LibraryFilter::default() };
        let page = folium.library_page_in_order(filter, LibraryOrder::Newest, 0, 9).unwrap();
        assert_eq!(page.len(), 1);
    };
    same(&folium);
    assert_eq!(folium.read_original(photo.capture).unwrap(), Original::NoDrive);
    // The disk comes back.
    folium.sit(Some(Box::new(files.clone())));
    read(&folium);
    same(&folium);
    assert!(matches!(folium.read_original(photo.capture).unwrap(), Original::Read { .. }));
    // And goes in the middle of everything.
    files.inside().is_away = true;
    folium.look_again();
    read(&folium);
    same(&folium);
}

#[test]
fn it_sees_what_happened_in_the_folder_when_it_looks_again() {
    let home = tempfile::tempdir().unwrap();
    let files = Files::samples();
    let folium = start(home.path(), Some(&files));
    let before = photos(&folium);
    let gone = before.iter().find(|p| p.has_image && !p.has_raw).unwrap();
    let path = folium.library_details(gone.capture).unwrap().files[0].places[0].path.clone();
    let (bytes, _) = files.inside().files.remove(&path).unwrap();
    files.put("new/one.JPG", b"not yet known".to_vec());
    assert_eq!(photos(&folium), before, "nobody has looked");
    folium.look_again();
    read(&folium);
    let after = photos(&folium);
    assert_eq!(after.len(), before.len());
    assert!(after.iter().all(|photo| photo.capture != gone.capture));
    let departed = LibraryFilter { departed: true, ..LibraryFilter::default() };
    let page = folium.library_page_in_order(departed, LibraryOrder::Newest, 0, 9).unwrap();
    assert_eq!((page.len(), page[0].loss), (1, Some(PhotoLoss::Gone)));
    files.put(&path, bytes);
    folium.look_again();
    read(&folium);
    assert_eq!(photos(&folium).len(), before.len() + 1);
}

#[test]
fn a_catalog_that_is_gone_is_not_begun_anew() {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().display().to_string();
    assert_eq!(kept_work(home.path().join("never").display().to_string()), KeptWork::Nothing);
    assert_eq!(kept_work(place.clone()), KeptWork::Nothing);
    let folium = start(home.path(), Some(&Files::samples()));
    let photo = photos(&folium)[0].capture;
    folium.mark_photos(vec![photo], crate::marks::PhotoMark::Rating { stars: 3 }).unwrap();
    assert!(folium.save_work(place.clone(), None).unwrap());
    assert!(!folium.save_work(place.clone(), None).unwrap(), "one a day");
    assert_eq!(kept_work(place.clone()), KeptWork::Catalog);
    // Only one can keep the work.
    let second = Folium::own(home.path(), "Holidays".into(), None).err().unwrap().to_string();
    assert!(second.contains("open already"), "{second}");
    drop(folium);

    // Somebody has lost the catalog, and its copy is still there.
    let other = tempfile::tempdir().unwrap();
    let KeptWork::OnlyCopy { path, .. } = ({
        let point = SqliteCatalog::recovery_points(home.path()).unwrap().remove(0);
        std::os::unix::fs::symlink(&point.path, other.path().join("one.foliumcatalog")).unwrap();
        std::os::unix::fs::symlink(home.path().join("none"), other.path().join("x")).unwrap();
        kept_work(other.path().display().to_string())
    }) else {
        panic!("the copy was not found")
    };
    restore_work(path, other.path().display().to_string()).unwrap();
    let folium = start(other.path(), None);
    let again = photos(&folium).into_iter().find(|p| p.capture == photo).unwrap();
    assert_eq!(again.rating, 3);
}

/// A file that Folium did not finish, or that is not what it was.
fn broken(home: &Path, name: &str, content: &[u8]) {
    std::fs::File::create_new(home.join(name)).unwrap().write_all(content).unwrap();
}

/// A catalog with three stars on a photo and a recovery point of it. Returns the photo.
fn with_a_copy(home: &Path) -> i64 {
    let folium = start(home, Some(&Files::samples()));
    let photo = photos(&folium)[0].capture;
    folium.mark_photos(vec![photo], crate::marks::PhotoMark::Rating { stars: 3 }).unwrap();
    assert!(folium.save_work(home.display().to_string(), None).unwrap());
    photo
}

#[test]
fn a_damaged_catalog_and_a_restore_that_broke_off_leave_the_copy_in_reach() {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().display().to_string();
    let photo = with_a_copy(home.path());
    let whole = std::fs::read(home.path().join("catalog.sqlite")).unwrap();
    for (name, content) in [
        ("catalog-2.sqlite", &[b'x'; 5000][..]),
        ("catalog-3.sqlite", &whole[..whole.len() / 2]),
        // The disk was full, before the first byte and in the middle.
        ("catalog-4.sqlite", b""),
        ("catalog-5.sqlite", &[0; 9000][..]),
    ] {
        broken(home.path(), name, content);
        let found = kept_work(place.clone());
        let left = match Folium::own(home.path(), "x".into(), None) {
            Err(FoliumError::Damaged(_)) => kept_copy(place.clone()),
            _ => found,
        };
        assert!(
            matches!(left, KeptWork::OnlyCopy { .. }),
            "{name}, {} bytes: {left:?}",
            content.len()
        );
    }
    let KeptWork::OnlyCopy { path, .. } = kept_work(place.clone()) else { panic!("no copy") };
    restore_work(path, place.clone()).unwrap();
    assert!(home.path().join("catalog-6.sqlite").exists());
    assert_eq!(kept_work(place), KeptWork::Catalog);
    let folium = start(home.path(), None);
    assert_eq!(photos(&folium).into_iter().find(|p| p.capture == photo).unwrap().rating, 3);
    assert_eq!(
        std::fs::read(home.path().join("catalog-3.sqlite")).unwrap(),
        whole[..whole.len() / 2]
    );
}

#[test]
fn damaged_thumbnails_are_no_damaged_catalog() {
    let home = tempfile::tempdir().unwrap();
    let photo = with_a_copy(home.path());
    // The catalog of another day, with a file of thumbnails that is none.
    let other = tempfile::tempdir().unwrap();
    let other_place = other.path().display().to_string();
    let KeptWork::OnlyCopy { path, .. } = kept_copy(home.path().display().to_string()) else {
        panic!("no copy")
    };
    let whole = std::fs::read(home.path().join("catalog.thumbnails")).unwrap();
    let mut bad = whole.clone();
    bad[4096..].fill(b'x');
    broken(other.path(), "catalog.thumbnails", &bad);
    restore_work(path, other_place).unwrap();
    let folium = start(other.path(), None);
    assert_eq!(photos(&folium).into_iter().find(|p| p.capture == photo).unwrap().rating, 3);
}

#[test]
fn a_new_catalog_begins_beside_a_damaged_one() {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().display().to_string();
    broken(home.path(), "catalog.sqlite", &[b'x'; 5000]);
    assert_eq!(kept_work(place.clone()), KeptWork::Damaged);
    begin_anew(place.clone()).unwrap();
    assert_eq!(kept_work(place), KeptWork::Catalog);
    assert!(photos(&start(home.path(), None)).is_empty());
    assert_eq!(std::fs::read(home.path().join("catalog.sqlite")).unwrap(), [b'x'; 5000]);
}

#[test]
fn a_copy_that_was_cut_off_does_not_count_as_the_last_one() {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().display().to_string();
    let folium = start(home.path(), Some(&Files::samples()));
    broken(home.path(), "Folium catalog 2026.foliumcatalog", &[b'x'; 5000]);
    assert!(!folium.save_work(place.clone(), Some(9 << 20)).unwrap(), "there is no room");
    assert!(folium.save_work(place.clone(), Some(9 << 30)).unwrap());
    assert!(!folium.save_work(place, None).unwrap());
}

#[test]
fn a_folder_that_can_be_written_to_leaves_nothing_behind() {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().join("place");
    let open = |folder: String| {
        Folium::own_photos(place.display().to_string(), "x".into(), Some(folder)).err().unwrap()
    };
    // Whoever runs this check may write there.
    let why = open(home.path().display().to_string()).to_string();
    assert_eq!(why, "macOS would let Folium change this folder, so Folium does not open it.");
    let why = open(home.path().join("none").display().to_string()).to_string();
    assert_eq!(why, "This folder cannot be opened.");
    assert!(!place.exists());
}
