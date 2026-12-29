//! The drive is read behind everything else (ADR 018, part 4).

use crate::library::{LibraryFilter, LibraryOrder, PlayablePlace, ScanAccount, ScanOutcome};
use crate::{ARCHIVE, Folium, PickerImage, SyntheticFile, Waiting, mixed_card};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

/// A drive with photos that Folium has listed and nobody has read.
fn new_drive() -> Arc<Folium> {
    let folium = Folium::synthetic(None).unwrap();
    folium.simulate_sample_library();
    folium.simulate_archive(Some(ARCHIVE.into()));
    assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
    folium
}

fn last_look(folium: &Folium) -> ScanAccount {
    folium.archive_report().unwrap().scan.unwrap()
}

#[test]
fn a_card_goes_first() {
    let folium = new_drive();
    let all = last_look(&folium).unread;
    assert!(all > 20);
    let import = folium.busy();
    thread::scope(|threads| {
        let reading = threads.spawn(|| folium.read_drive().unwrap());
        thread::sleep(Duration::from_millis(100));
        assert_eq!(last_look(&folium).unread, all, "it waits as long as anything else goes on");
        assert!(!reading.is_finished());
        drop(import);
        assert!(reading.join().unwrap());
    });
    assert_eq!(last_look(&folium).unread, 0);
}

#[test]
fn a_look_that_is_asked_for_reads_nothing_itself() {
    let folium = new_drive();
    let all = last_look(&folium).unread;
    folium.simulate_file_on_archive("Old/new.JPG".into(), b"from another program".to_vec());
    assert_eq!(folium.scan_archive().unwrap(), ScanOutcome::Finished);
    assert_eq!(last_look(&folium).unread, all + 1);
    folium.work(0).unwrap();
    assert!(folium.read_drive().unwrap());
    assert_eq!(last_look(&folium).unread, 0);
}

#[test]
fn a_look_that_is_asked_for_does_not_read_a_drive_that_may_be_damaged() {
    let folium = new_drive();
    folium.read_drive().unwrap();
    for path in folium.mac.contents_of(ARCHIVE).into_keys().take(25) {
        folium.simulate_file_vanished(path);
    }
    folium.simulate_file_on_archive("Old/new.JPG".into(), b"from another program".to_vec());
    assert_eq!(folium.scan_archive().unwrap(), ScanOutcome::Finished);
    assert_eq!(folium.work(0).unwrap(), Waiting::ManyGone { files: 25 });
    assert!(!folium.read_drive().unwrap());
    assert_eq!(last_look(&folium).unread, 1, "it is spared until somebody has answered");
}

/// Only a few cameras put their picture where their own format says it.
#[test]
fn a_raw_of_any_camera_has_a_picture_in_the_picker() {
    let folium = Folium::synthetic(None).unwrap();
    let is_jpeg = |name: &String| name.ends_with("DSCF8021.JPG");
    let (_, jpeg) = mixed_card().into_iter().find(|(name, _)| is_jpeg(name)).unwrap();
    // The camera was held on its side. Behind the picture come the values of the sensor.
    let mut raw = b"II*\0\x08\0\0\0\x03\0".to_vec();
    for (tag, value) in [(0x0112u16, 6), (0x0201, 50), (0x0202, jpeg.len() as u32)] {
        raw.extend([tag.to_le_bytes(), 4u16.to_le_bytes()].concat());
        raw.extend([1u32.to_le_bytes(), value.to_le_bytes()].concat());
    }
    raw.extend([0; 4]);
    raw.extend(&jpeg);
    raw.resize(3_000_000, 7);
    let name = "DCIM/100MSDCF/DSC00001.ARW".to_owned();
    let file = SyntheticFile { name, bytes: raw, captured: None };
    let mount = folium.insert("sony", "Sony", vec![file]).unwrap();
    let item = folium.open_picker(mount.clone()).unwrap().remove(0);
    let found = folium.picker_image(mount, item).unwrap();
    let PickerImage::Image { image } = found else { panic!("no picture") };
    assert!(image.ends_with(&jpeg[2..]) && image.len() == jpeg.len() + 36);
}

#[test]
fn a_video_and_the_motion_of_a_live_photo_can_be_played() {
    let folium = Folium::synthetic(None).unwrap();
    folium.simulate_sample_library();
    folium.simulate_live_photo();
    folium.simulate_archive(Some(ARCHIVE.into()));
    folium.work(0).unwrap();
    folium.read_drive().unwrap();
    let photos =
        folium.library_page_in_order(LibraryFilter::default(), LibraryOrder::Newest, 0, 200);
    let photos = photos.unwrap();
    let playable = |name: &str| {
        let photo = photos.iter().find(|photo| photo.name.starts_with(name)).unwrap();
        folium.playable(photo.capture).unwrap()
    };
    let live = playable("IMG_7001").unwrap();
    assert!(live.is_live && live.name == "IMG_7001.MOV");
    let PlayablePlace::Here { movie } = live.place else { panic!("not here") };
    assert_eq!(folium.read_movie(movie, 4, 4).unwrap(), b"ftyp");
    let video = photos.iter().find(|photo| photo.has_video && !photo.has_image).unwrap();
    let found = folium.playable(video.capture).unwrap().unwrap();
    assert!(!found.is_live && matches!(found.place, PlayablePlace::Here { .. }));
    assert_eq!(playable("DSCF6070"), None);
    folium.simulate_archive(None);
    assert_eq!(playable("IMG_7001").unwrap().place, PlayablePlace::NoDrive);
}
