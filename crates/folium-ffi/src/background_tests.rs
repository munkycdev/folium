//! The drive is read behind everything else (ADR 018, part 4).

use crate::library::{ScanAccount, ScanOutcome};
use crate::{ARCHIVE, Folium, PickerImage, RAMP, SyntheticFile, Waiting};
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

/// Not every camera puts its picture where its own format says, so then the whole file is given.
#[test]
fn a_raw_of_any_camera_has_a_picture_in_the_picker() {
    let folium = Folium::synthetic(None).unwrap();
    let name = "DCIM/100MSDCF/DSC00001.ARW".to_owned();
    let file = SyntheticFile { name, bytes: RAMP.to_vec(), captured: None };
    let mount = folium.insert("sony", "Sony", vec![file]).unwrap();
    let item = folium.open_picker(mount.clone()).unwrap().remove(0);
    let found = folium.picker_image(mount, item).unwrap();
    assert_eq!(found, PickerImage::Image { image: RAMP.to_vec() });
}
