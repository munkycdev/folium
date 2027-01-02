//! Shared albums through the interface of the app, with a site that exists in memory only.

use crate::edits::{FinishedPicture, NewPhotoEdit};
use crate::library::{LibraryFilter, LibraryOrder};
use crate::shared::{
    ApprovedAlbum, ApprovedPhoto, CodeState, GuestSource, MadeForGuests, NextStep, Sending,
    SendingTrouble, SharedAlbumInfo, SharedState, SharesKept, SharesKnown, SimulatedSite,
    SiteQuestion, SiteReply, why_not_these_words,
};
use crate::{ARCHIVE, Folium, FoliumError, Waiting};
use folium_domain::InviteCode;
use folium_testkit::guests::{PretendSite, picture};
use std::path::Path;
use std::sync::Arc;

/// Long after everything.
const LATER: i64 = 1 << 40;

struct Bench {
    folium: Arc<Folium>,
    photos: Vec<i64>,
}

impl Bench {
    fn new() -> Self {
        let folium = Folium::synthetic(None).unwrap();
        folium.simulate_sample_library();
        Self::around(folium)
    }

    fn around(folium: Arc<Folium>) -> Self {
        folium.simulate_archive(Some(ARCHIVE.into()));
        assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
        folium.read_drive().unwrap();
        let all = LibraryFilter::default();
        let photos = folium.library_page_in_order(all, LibraryOrder::Newest, 0, 999).unwrap();
        let photos = photos.iter().filter(|p| p.name.starts_with("DSCF60")).map(|p| p.capture);
        Self { photos: photos.collect(), folium }
    }

    /// What the app does with a photo before it shows it for approval.
    fn made(&self, photo: i64, look: u8) -> MadeForGuests {
        match self.folium.guest_source(photo).unwrap() {
            GuestSource::Made { made } => made,
            GuestSource::Image { source, .. } => {
                let (small, large) = (picture(1024, 683, look), picture(2048, 1365, look));
                self.folium.keep_for_guests(source, small, large).unwrap()
            }
            other => panic!("{other:?}"),
        }
    }

    fn album(&self, title: &str, photos: &[i64]) -> ApprovedAlbum {
        let photo = |(look, photo): (usize, &i64)| ApprovedPhoto {
            capture: *photo,
            made: self.made(*photo, look as u8).id,
        };
        ApprovedAlbum {
            title: title.into(),
            introduction: String::new(),
            photos: photos.iter().enumerate().map(photo).collect(),
            cover: 0,
            album: None,
        }
    }

    fn send(&self) -> Sending {
        for _ in 0..99 {
            match self.folium.send_shared().unwrap() {
                Sending::GoesOn => {}
                end => return end,
            }
        }
        panic!("it goes on for ever");
    }

    fn shown(&self, id: i64) -> SharedAlbumInfo {
        let albums = self.folium.shared_albums(LATER).unwrap();
        albums.into_iter().find(|album| album.id == id).unwrap()
    }
}

#[test]
fn an_album_is_approved_sent_and_taken_back() {
    let bench = Bench::new();
    let mut album = bench.album("The coast", &bench.photos[..2]);
    let from = bench.folium.create_album("Coast".into(), bench.photos[..2].into()).unwrap();
    album.album = Some(from);
    let id = bench.folium.approve_album(None, album).unwrap();
    let code = bench.folium.invite_guests(id, (0..64).collect()).unwrap();
    let waiting = bench.shown(id);
    assert_eq!((waiting.state, waiting.to_send, waiting.sends), (SharedState::Waiting, 4, 4));
    assert_eq!(waiting.album, Some(from));
    assert_eq!(bench.folium.simulated_guest_sees(code.clone()), None);
    assert_eq!(bench.send(), Sending::Nothing);
    assert_eq!(bench.folium.simulated_guest_sees(code.clone()).as_deref(), Some("The coast"));
    let live = bench.shown(id);
    assert_eq!((live.state, live.codes[0].state), (SharedState::Live, CodeState::Good));
    assert_eq!(live.codes[0].code.as_deref(), Some(&*code));
    let link = format!("https://folium.munkyc.dev/open#{code}");
    assert_eq!(live.codes[0].link.as_deref(), Some(&*link));
    assert!(bench.folium.guest_picture(live.photos[0].large.clone()).unwrap().is_some());
    bench.folium.revoke_code(live.codes[0].id).unwrap();
    assert!(bench.folium.can_guests_still_get_in(LATER).unwrap());
    assert_eq!(bench.send(), Sending::Nothing);
    assert_eq!(bench.folium.simulated_guest_sees(code), None);
    assert!(!bench.folium.can_guests_still_get_in(LATER).unwrap());
    bench.folium.close_shared_album(id).unwrap();
    bench.send();
    assert_eq!(bench.shown(id).state, SharedState::Closed);
    bench.folium.erase_words(id, LATER).unwrap();
    assert!(bench.shown(id).is_erased);
}

#[test]
fn the_version_that_the_catalog_shows_is_what_guests_get() {
    let bench = Bench::new();
    let photo = bench.photos[0];
    let before = bench.made(photo, 1);
    assert_eq!(bench.folium.guest_source(photo).unwrap(), GuestSource::Made { made: before });
    let asset = bench.folium.files_to_edit(photo).unwrap()[0].asset;
    let state = NewPhotoEdit {
        format: 1,
        adjustments: "{\"exposure\":10}".into(),
        instructions: "{}".into(),
        release: "greycard 0".into(),
        is_plain: false,
    };
    bench.folium.store_edit(asset, state, vec![]).unwrap();
    let edit = bench.folium.save_edit_version(asset, "Warm".into()).unwrap();
    bench.folium.prefer_edit(asset, Some(edit)).unwrap();
    let source = || bench.folium.guest_source(photo).unwrap();
    assert_eq!(source(), GuestSource::Unfinished, "guests never get the original in its place");
    let jpeg = picture(600, 400, 9);
    let finished = FinishedPicture {
        edit,
        release: "greycard 0".into(),
        width: 600,
        height: 400,
        jpeg: jpeg.clone(),
    };
    bench.folium.keep_finished(finished.clone()).unwrap();
    match source() {
        GuestSource::Image { image, is_inside: false, .. } => assert_eq!(image, jpeg),
        other => panic!("{other:?}"),
    }
    // Its picture turns out to be damaged, and is developed again.
    {
        let engine = bench.folium.engine();
        engine.catalog().note_damaged(&engine.catalog().finished(edit).unwrap());
    }
    assert_eq!(source(), GuestSource::Unfinished);
    bench.folium.keep_finished(finished).unwrap();
    match source() {
        GuestSource::Image { image, .. } => assert_eq!(image, jpeg),
        other => panic!("{other:?}"),
    }
}

#[test]
fn words_that_are_too_long_are_named_while_they_are_written() {
    let why = |title: &str, words: &str| why_not_these_words(title.into(), words.into());
    assert_eq!(why("Coast", ""), None);
    assert_eq!(why(&format!("  {}  ", "a".repeat(200)), &"b\n".repeat(2000)), None);
    assert_eq!(why(" \t", "").unwrap(), "The album needs a title.");
    let long = "This title is too long. It can have 200 characters.";
    assert_eq!(why(&"a".repeat(201), "").unwrap(), long);
    assert!(why("Coast", &"b".repeat(4001)).unwrap().contains("introduction is too long"));
}

#[test]
fn without_the_drive_the_large_preview_is_good_enough() {
    let bench = Bench::new();
    let (with, without) = (bench.photos[0], bench.photos[1]);
    let request = bench.folium.request_preview(with).unwrap().unwrap();
    let jpeg = picture(2560, 1707, 3);
    bench.folium.store_preview(request.asset, Some(jpeg.clone()), 1 << 40).unwrap();
    bench.folium.simulate_archive(None);
    match bench.folium.guest_source(with).unwrap() {
        GuestSource::Image { image, .. } => assert_eq!(image, jpeg),
        other => panic!("{other:?}"),
    }
    assert_eq!(bench.folium.guest_source(without).unwrap(), GuestSource::NoDrive);
}

#[test]
fn a_sharp_picture_of_a_raw_file_takes_the_place_of_the_small_one() {
    let bench = Bench::new();
    let all = LibraryFilter::default();
    let photos = bench.folium.library_page_in_order(all, LibraryOrder::Newest, 0, 999).unwrap();
    let raw = photos.iter().find(|p| p.has_raw && !p.has_image).unwrap().capture;
    let small = bench.made(raw, 1);
    let asset = bench.folium.request_preview(raw).unwrap().unwrap().asset;
    let keep = |jpeg: &Vec<u8>| bench.folium.store_preview(asset, Some(jpeg.clone()), 1 << 40);
    keep(&picture(1616, 1080, 2)).unwrap();
    assert_eq!(bench.folium.guest_source(raw).unwrap(), GuestSource::Made { made: small });
    let sharp = picture(2560, 1707, 3);
    keep(&sharp).unwrap();
    match bench.folium.guest_source(raw).unwrap() {
        GuestSource::Image { image, is_inside: false, .. } => assert_eq!(image, sharp),
        other => panic!("{other:?}"),
    }
    let made = bench.made(raw, 4);
    bench.folium.simulate_archive(None);
    assert_eq!(bench.folium.guest_source(raw).unwrap(), GuestSource::Made { made });
}

#[test]
fn what_keeps_it_from_being_sent_is_said() {
    let bench = Bench::new();
    let album = bench.album("The coast", &bench.photos[..1]);
    let id = bench.folium.approve_album(None, album).unwrap();
    for (site, trouble) in [
        (SimulatedSite::Offline, SendingTrouble::NoAnswer),
        (SimulatedSite::Refuses, SendingTrouble::NotAllowed { why: "unknown key".into() }),
    ] {
        bench.folium.simulate_site(site);
        assert_eq!(bench.send(), Sending::Waits);
        assert_eq!(bench.folium.sending_trouble(), Some(trouble));
        assert_eq!(bench.shown(id).state, SharedState::Waiting);
    }
    assert!(bench.folium.stop_sharing(id).unwrap());
    bench.folium.simulate_site(SimulatedSite::Answers);
    assert_eq!(bench.send(), Sending::Nothing);
    assert_eq!(bench.folium.sending_trouble(), None);
    assert_eq!(bench.shown(id).state, SharedState::Stopped);
}

#[test]
fn without_shared_albums_nothing_is_shared() {
    let own = Folium::synthetic_own().unwrap();
    assert!(
        !own.can_share()
            && !own.has_real_site()
            && own.shares_known().unwrap() == SharesKnown::default()
    );
    assert_eq!(own.shared_albums(0).unwrap(), []);
    assert_eq!(own.send_shared().unwrap(), Sending::Nothing);
    assert!(own.next_for_site().unwrap() == NextStep::Nothing);
    let album = ApprovedAlbum {
        title: "Mine".into(),
        introduction: String::new(),
        photos: vec![],
        cover: 0,
        album: None,
    };
    assert!(matches!(own.approve_album(None, album), Err(FoliumError::Refused(_))));
}

/// Takes each question to a site, as the app does to the real one.
fn carry(folium: &Folium, site: &mut PretendSite) -> Vec<&'static str> {
    let mut asked = vec![];
    while let NextStep::Ask { question } = folium.next_for_site().unwrap() {
        let (what, (status, body)) = match question {
            SiteQuestion::Look => ("look", site.look()),
            SiteQuestion::Read { number } => ("read", site.read(number)),
            SiteQuestion::AddEntry { number, text } => ("entry", site.add_entry(number, &text)),
            SiteQuestion::GetPicture { name } => ("get", site.picture(&name)),
            SiteQuestion::AddPicture { name, picture } => {
                ("picture", site.add_picture(&name, &picture))
            }
        };
        asked.push(what);
        assert_eq!(folium.site_replied(Some(SiteReply { status, body })).unwrap(), Sending::GoesOn);
    }
    asked
}

#[test]
fn albums_of_somebodys_own_are_kept_for_all_folders_and_sent_by_the_app() {
    let folder = tempfile::tempdir().unwrap();
    let place = folder.path().join("Shared albums").display().to_string();
    let mut site = PretendSite::default();
    let open = |place: &str| {
        let own = Folium::synthetic_own().unwrap();
        (own.open_shared_albums(place.into()), own)
    };
    let (kept, first) = open(&place);
    assert_eq!(kept, SharesKept::Open);
    assert!(first.can_share() && first.has_real_site());
    // Nothing was ever shared, so nobody is asked.
    assert!(first.next_for_site().unwrap() == NextStep::Nothing);
    assert_eq!(
        open(&place).0,
        SharesKept::Closed { why: "Another Folium has your shared albums open.".into() }
    );

    first.simulate_sample_library();
    let bench = Bench::around(first);
    let album = bench.album("The coast", &bench.photos[..1]);
    let id = bench.folium.approve_album(None, album).unwrap();
    let code = bench.folium.invite_guests(id, vec![7; 64]).unwrap();
    assert_eq!(bench.folium.send_shared().unwrap(), Sending::Nothing, "nobody plays along");
    assert_eq!(carry(&bench.folium, &mut site), ["look", "picture", "picture", "entry", "entry"]);
    assert_eq!(site.sees(&InviteCode::known(code.clone())).as_deref(), Some("The coast"));
    assert!(bench.folium.save_shared_albums(place.clone(), None).unwrap());
    drop(bench);

    // Another folder of somebody's own shows them too.
    let (_, second) = open(&place);
    assert_eq!(second.shared_albums(0).unwrap()[0].codes[0].code.as_deref(), Some(&*code));
    drop(second);

    let other = tempfile::tempdir().unwrap();
    crate::own_tests::copy_all(Path::new(&place), other.path(), ".foliumshared");
    let elsewhere = other.path().display().to_string();
    let (kept, third) = open(&elsewhere);
    assert!(matches!(kept, SharesKept::Lost { taken: Some(_) }), "{kept:?}");
    assert!(!third.can_share());
    assert_eq!(third.restore_shared_albums(elsewhere), SharesKept::Open);
    assert_eq!(carry(&third, &mut site), ["look", "get", "get"]);
    assert!(third.shares_known().unwrap().needs_review);
    third.shares_were_reviewed().unwrap();
    assert!(!third.shares_known().unwrap().needs_review);
}
