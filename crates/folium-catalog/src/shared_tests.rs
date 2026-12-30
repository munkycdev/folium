use super::*;
use crate::tests::new_file;
use folium_testkit::guests::{PretendSite, picture, sealed};
use std::time::{SystemTime, UNIX_EPOCH};
use tempfile::TempDir;

/// What names the catalog of these photos.
const CATALOG: &str = "00112233445566778899aabbccddeeff";

/// What happens to a request on its way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Way {
    Good,
    /// It never arrives.
    LostBefore,
    /// It arrives, and its answer does not.
    LostAfter,
    /// It arrives after everything else that is asked in the same run. Its answer does not.
    Late,
}

/// A Mac with its shared albums, and a site that plays along.
struct Desk {
    folder: TempDir,
    shared: SharedAlbums,
    site: PretendSite,
    late: Option<SiteRequest>,
    codes: u8,
}

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64
}

/// Long enough after everything for the site to have noticed.
fn later() -> i64 {
    now() + 60
}

fn chance(number: u8) -> [u8; InviteCode::CHANCE] {
    std::array::from_fn(|at| {
        ContentDigest::of(&[number, at as u8]).to_string().as_bytes()[0] ^ at as u8
    })
}

/// Makes files that were copied believe that they are where they always were.
fn nobody_notices(folder: &Path, files: &[&str]) {
    let shared = folder.join("shared.sqlite");
    let here = std::fs::metadata(shared).unwrap().ino() as i64;
    for file in files {
        let db = Connection::open(folder.join(file)).unwrap();
        db.execute("INSERT INTO homes (file) VALUES (?1)", [here]).unwrap();
        if *file == "shared.sqlite" {
            let looks = "INSERT INTO looks (home_id) SELECT max(id) FROM homes";
            db.execute(looks, []).unwrap();
        }
    }
}

impl Desk {
    fn new() -> Self {
        let folder = TempDir::new().unwrap();
        let shared = SharedAlbums::open(folder.path()).unwrap();
        Self { folder, shared, site: PretendSite::default(), late: None, codes: 0 }
    }

    /// As after a crash: nothing that was only in memory is left.
    fn restart(&mut self) {
        self.shared = SharedAlbums::in_memory().unwrap();
        self.shared = SharedAlbums::open(self.folder.path()).unwrap();
    }

    /// Goes on in another folder, with everything as it is here and one file changed. The shared albums do not notice that
    /// they are another file, as if this were the same place.
    fn move_with(&mut self, name: &str, change: impl Fn(&mut Vec<u8>)) {
        // The last one to close a file puts everything into it.
        self.shared = SharedAlbums::in_memory().unwrap();
        let new = TempDir::new().unwrap();
        for entry in std::fs::read_dir(self.folder.path()).unwrap() {
            let entry = entry.unwrap();
            if entry.path().is_file() {
                let mut bytes = std::fs::read(entry.path()).unwrap();
                if entry.file_name() == name {
                    change(&mut bytes);
                }
                new_file(&new.path().join(entry.file_name()), &bytes);
            }
        }
        self.pictures_go_to(new.path(), |file, bytes| {
            if file == name {
                change(bytes);
            }
        });
        let files: Vec<_> =
            ["shared.sqlite", "codes.sqlite"].into_iter().filter(|file| *file != name).collect();
        nobody_notices(new.path(), &files);
        self.folder = new;
    }

    /// The same Folium with an older copy of the file, as a backup brings it back, and the site as it goes on.
    fn older_copy(&self) -> TempDir {
        let older = TempDir::new().unwrap();
        let point = recovery::save_as(&self.shared.db, self.folder.path(), &KIND).unwrap();
        recovery::restore_file(&point, &older.path().join("shared.sqlite"), &KIND).unwrap();
        self.shared.db.execute_batch("PRAGMA codes.wal_checkpoint(FULL)").unwrap();
        let codes = std::fs::read(self.folder.path().join("codes.sqlite")).unwrap();
        new_file(&older.path().join("codes.sqlite"), &codes);
        self.pictures_go_to(older.path(), |_, _| ());
        older
    }

    fn pictures_go_to(&self, folder: &Path, change: impl Fn(&str, &mut Vec<u8>)) {
        let to = Store::called(PICTURES, Some(&folder.join("shared.sqlite")));
        let mut changed = vec![];
        for entry in std::fs::read_dir(self.folder.path().join(PICTURES)).unwrap() {
            let entry = entry.unwrap();
            let name = entry.file_name().into_string().unwrap();
            let bytes = std::fs::read(entry.path()).unwrap();
            let mut other = bytes.clone();
            change(&name, &mut other);
            if other == bytes {
                drop(to.keep(&bytes).unwrap())
            } else {
                changed.push((name, other))
            }
        }
        changed.iter().for_each(|(name, bytes)| new_file(&folder.join(PICTURES).join(name), bytes));
    }

    fn copies(&mut self, look: u8) -> GuestCopies {
        let source = ContentDigest::of(&[look]);
        let made = self.shared.copies_of(source).unwrap();
        made.unwrap_or_else(|| {
            self.shared
                .keep_copies(source, &picture(1024, 683, look), &picture(2048, 1365, look))
                .unwrap()
        })
    }

    fn draft(&mut self, title: &str, looks: &[u8]) -> Draft {
        let photo = |look: &u8| DraftPhoto {
            original: ContentDigest::of(&[*look, 1]),
            copies: self.copies(*look).id,
        };
        let photos = looks.iter().map(photo).collect();
        Draft {
            title: title.into(),
            introduction: String::new(),
            photos,
            cover: 0,
            catalog: CATALOG.into(),
            collection: Some(3),
        }
    }

    fn approve(&mut self, album: Option<i64>, title: &str, looks: &[u8]) -> i64 {
        let draft = self.draft(title, looks);
        self.shared.approve(album, &draft).unwrap()
    }

    fn invite(&mut self, album: i64) -> InviteCode {
        self.codes += 1;
        self.shared.invite(album, &chance(self.codes)).unwrap()
    }

    fn deliver(&mut self, request: &SiteRequest) -> SiteAnswer {
        let (status, body) = match request {
            SiteRequest::Look => self.site.look(),
            SiteRequest::Read(number) => self.site.read(*number),
            SiteRequest::AddEntry(number, text) => self.site.add_entry(*number, text),
            SiteRequest::GetPicture(picture) => self.site.picture(&picture.to_string()),
            SiteRequest::AddPicture(picture, bytes) => {
                self.site.add_picture(&picture.to_string(), bytes)
            }
        };
        SiteAnswer { status, body }
    }

    /// One request and its answer. Nothing if there is nothing to ask.
    fn step(&mut self, way: Way) -> Option<Then> {
        let request = self.shared.next_request().unwrap()?;
        let answer = match way {
            Way::Good => Some(self.deliver(&request)),
            Way::LostBefore => None,
            Way::LostAfter => {
                self.deliver(&request);
                None
            }
            Way::Late => {
                self.late = Some(request);
                None
            }
        };
        Some(self.shared.answered(answer).unwrap())
    }

    /// Everything that can be done now. It must come to an end.
    fn run(&mut self) {
        for _ in 0..500 {
            match self.step(Way::Good) {
                Some(Then::GoOn) => {}
                Some(Then::Wait) => panic!("it waits: {:?}", self.shared.trouble()),
                None => return,
            }
        }
        panic!("it goes on for ever: {:?}", &self.site.asked[self.site.asked.len() - 9..]);
    }

    fn album(&self, id: i64, now: i64) -> SharedAlbum {
        self.shared.albums(now).unwrap().into_iter().find(|album| album.id == id).unwrap()
    }

    fn state(&self, id: i64) -> AlbumState {
        self.album(id, later()).state
    }

    fn kinds(&self) -> Vec<&str> {
        let kinds = ["live", "closed", "invited", "revoked"];
        let kind = |text: &String| {
            *kinds.iter().find(|kind| text.contains(&format!("\"kind\":\"{kind}\""))).unwrap()
        };
        self.site.journal.iter().map(kind).collect()
    }
}

#[test]
fn an_approved_album_goes_to_the_site_and_its_code_opens_it() {
    let mut desk = Desk::new();
    let album = desk.approve(None, " The \n coast ", &[1, 2]);
    let code = desk.invite(album);
    let waiting = desk.album(album, now());
    assert_eq!((waiting.state, waiting.to_send), (AlbumState::Waiting, Some((4, 4))));
    assert_eq!(waiting.invitations[0].state, InvitationState::Waiting);
    desk.run();
    let asked = "look picture picture picture picture live 1 invited 2";
    assert_eq!(desk.site.asked.join(" "), asked);
    assert_eq!(desk.site.sees(&code).as_deref(), Some("The coast"));
    let live = desk.album(album, now());
    assert_eq!((live.state, live.to_send), (AlbumState::Live, None));
    assert_eq!(live.invitations[0].code.as_ref(), Some(&code));
    assert_eq!(live.invitations[0].state, InvitationState::Good);
    // What the preview shows is what the site has, byte by byte, and nothing says where it came from.
    for shown in &live.pictures {
        assert!(shown.original.is_some());
        for picture in [shown.small, shown.large] {
            let bytes = desk.shared.guest_picture(picture).unwrap().unwrap();
            assert_eq!(desk.site.pictures[&picture.to_string()], bytes);
            assert!(!bytes.windows(4).any(|part| part == b"Exif"));
        }
        let all = desk.site.journal.join("");
        assert!(!all.contains(&shown.original.unwrap().to_string()));
        assert!(!all.contains(CATALOG) && !all.contains(code.as_str()));
    }
    // There is nothing left to do, and nobody is asked again.
    assert_eq!(desk.step(Way::Good), None);
}

#[test]
fn a_folium_that_never_shared_anything_never_asks_the_site() {
    let mut desk = Desk::new();
    desk.copies(1);
    desk.restart();
    assert_eq!(desk.shared.next_request().unwrap(), None);
    // And once there was something, it looks when it starts, because this file may be an old copy.
    desk.approve(None, "The coast", &[1]);
    desk.run();
    desk.site.asked.clear();
    desk.restart();
    desk.run();
    assert_eq!(desk.site.asked, ["look"]);
}

#[test]
fn it_can_break_off_anywhere_and_guests_never_see_a_mixture() {
    let publish = |desk: &mut Desk| {
        let album = desk.approve(None, "Old", &[1, 2]);
        let code = desk.invite(album);
        desk.run();
        desk.approve(Some(album), "New", &[2, 3, 4]);
        let second = desk.invite(album);
        desk.shared.revoke(1).unwrap();
        (code, second)
    };
    let mut whole = Desk::new();
    publish(&mut whole);
    whole.site.asked.clear();
    whole.run();
    let steps = whole.site.asked.len();
    assert_eq!(steps, 7);
    for way in [Way::LostBefore, Way::LostAfter] {
        for is_restarted in [false, true] {
            for step in 0..steps {
                let mut desk = Desk::new();
                let (first, second) = publish(&mut desk);
                for _ in 0..step {
                    desk.step(Way::Good);
                }
                assert_eq!(desk.step(way), Some(Then::Wait));
                if is_restarted {
                    desk.restart();
                }
                assert!(
                    matches!(desk.site.live()[..], [ref title] if title == "Old" || title == "New")
                );
                desk.run();
                let what = format!("{way:?} at step {step}, restarted: {is_restarted}");
                assert_eq!(desk.site.sees(&first), None, "{what}");
                assert_eq!(desk.site.sees(&second).as_deref(), Some("New"), "{what}");
                assert_eq!(
                    desk.kinds(),
                    ["live", "invited", "revoked", "live", "invited"],
                    "{what}"
                );
                assert_eq!(desk.state(1), AlbumState::Live, "{what}");
            }
        }
    }
}

#[test]
fn stop_holds_an_album_back_as_long_as_it_is_not_live() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1, 2]);
    desk.invite(album);
    for _ in 0..4 {
        desk.step(Way::Good);
    }
    assert_eq!(desk.album(album, now()).to_send, Some((1, 4)));
    assert!(desk.shared.stop(album).unwrap());
    desk.run();
    assert_eq!(desk.site.journal, Vec::<String>::new());
    assert_eq!(desk.state(album), AlbumState::Stopped);
    assert_eq!(desk.album(album, now()).invitations[0].state, InvitationState::NeverSent);
    assert_eq!(desk.shared.invite(album, &chance(9)), Err(ShareError::NotShared));
    // Approved again, it sends only what the site does not have.
    desk.approve(Some(album), "The coast", &[1, 2]);
    assert_eq!(desk.album(album, now()).to_send, Some((1, 4)));
    desk.run();
    assert_eq!(desk.state(album), AlbumState::Live);
    assert!(!desk.shared.stop(album).unwrap());
    assert_eq!(desk.state(album), AlbumState::Live);
}

#[test]
fn stop_says_when_nobody_knows_whether_it_was_in_time() {
    for (way, state) in [(Way::LostAfter, AlbumState::Live), (Way::LostBefore, AlbumState::Stopped)]
    {
        let mut desk = Desk::new();
        let album = desk.approve(None, "The coast", &[1]);
        let code = desk.invite(album);
        for _ in 0..3 {
            desk.step(Way::Good);
        }
        desk.step(way);
        desk.shared.stop(album).unwrap();
        assert_eq!(desk.state(album), AlbumState::Stopping);
        desk.restart();
        assert_eq!(desk.state(album), AlbumState::Stopping);
        desk.run();
        assert_eq!(desk.state(album), state);
        // It may be live, but its invitation was stopped with it.
        assert_eq!(desk.site.sees(&code), None);
    }
}

#[test]
fn taking_back_goes_before_everything_else() {
    let mut desk = Desk::new();
    let old = desk.approve(None, "Old", &[1]);
    let code = desk.invite(old);
    desk.run();
    desk.approve(None, "Another", &[2, 3, 4]);
    desk.step(Way::Good);
    desk.shared.close(old).unwrap();
    assert_eq!(desk.site.sees(&code).as_deref(), Some("Old"));
    let closing = desk.album(old, later());
    assert_eq!(closing.state, AlbumState::Closing);
    assert_eq!(closing.invitations[0].state, InvitationState::TakingBack);
    assert!(desk.shared.can_still_get_in(later()).unwrap());
    desk.step(Way::Good);
    assert_eq!(desk.site.sees(&code), None);
    // The site needs a moment to notice.
    assert_eq!(desk.album(old, now()).state, AlbumState::Closing);
    assert_eq!(desk.album(old, now()).invitations[0].state, InvitationState::TakingBack);
    assert!(desk.shared.can_still_get_in(now()).unwrap());
    let closed = desk.album(old, now() + 12);
    assert_eq!(closed.state, AlbumState::Closed);
    assert_eq!(closed.invitations[0].state, InvitationState::TakenBack);
    assert!(!desk.shared.can_still_get_in(now() + 12).unwrap());
    desk.run();
    assert_eq!(desk.site.live(), ["Another"]);
    // Shared again, it needs a new code.
    desk.approve(Some(old), "Old again", &[1]);
    let new = desk.invite(old);
    desk.run();
    assert_eq!(desk.site.sees(&code), None);
    assert_eq!(desk.site.sees(&new).as_deref(), Some("Old again"));
    let states: Vec<_> = desk.album(old, later()).invitations.iter().map(|i| i.state).collect();
    assert_eq!(states, [InvitationState::Good, InvitationState::TakenBack]);
}

#[test]
fn closing_takes_with_it_what_waits() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1, 2]);
    desk.invite(album);
    desk.step(Way::Good);
    desk.step(Way::Good);
    desk.shared.close(album).unwrap();
    assert_eq!(desk.state(album), AlbumState::Closed);
    assert!(!desk.shared.can_still_get_in(now()).unwrap());
    desk.run();
    assert_eq!(desk.site.journal, Vec::<String>::new());
    // A second time changes nothing.
    desk.shared.close(album).unwrap();
    desk.run();
    assert_eq!(desk.site.journal, Vec::<String>::new());
    assert_eq!(desk.shared.close(77), Err(ShareError::NotShared));
}

#[test]
fn an_album_that_arrived_after_all_is_closed_all_the_same() {
    for (way, kinds) in [
        (Way::LostAfter, &["live", "closed"][..]),
        (Way::LostBefore, &[]),
        // The site gets it only after it said that it does not have it.
        (Way::Late, &["live", "closed"]),
    ] {
        for is_restarted in [false, true] {
            let mut desk = Desk::new();
            let album = desk.approve(None, "The coast", &[1]);
            for _ in 0..3 {
                desk.step(Way::Good);
            }
            desk.step(way);
            desk.shared.close(album).unwrap();
            assert_eq!(desk.state(album), AlbumState::Closing);
            assert!(desk.shared.can_still_get_in(later()).unwrap());
            if is_restarted {
                desk.restart();
            }
            desk.run();
            if let Some(late) = desk.late.take() {
                desk.deliver(&late);
                desk.shared.look_again();
                desk.run();
            }
            assert_eq!(desk.kinds(), kinds, "{way:?}");
            assert_eq!(desk.site.live(), Vec::<String>::new());
            assert_eq!(desk.state(album), AlbumState::Closed);
        }
    }
}

#[test]
fn one_code_can_be_taken_back_and_the_others_stay_good() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let codes = [desk.invite(album), desk.invite(album), desk.invite(album)];
    // One that was not sent yet never is.
    desk.shared.revoke(3).unwrap();
    desk.run();
    assert_eq!(desk.kinds(), ["live", "invited", "invited"]);
    desk.shared.revoke(1).unwrap();
    let states = |desk: &Desk, now| -> Vec<_> {
        desk.album(album, now).invitations.iter().map(|i| i.state).collect()
    };
    use InvitationState::*;
    assert_eq!(states(&desk, later()), [TakenBack, Good, TakingBack]);
    desk.run();
    assert_eq!(states(&desk, now()), [TakenBack, Good, TakingBack]);
    assert_eq!(states(&desk, later()), [TakenBack, Good, TakenBack]);
    let seen = codes.map(|code| desk.site.sees(&code).is_some());
    assert_eq!(seen, [false, true, false]);
    assert_eq!(desk.state(album), AlbumState::Live);
    assert_eq!(desk.shared.revoke(99), Err(ShareError::NotShared));
}

#[test]
fn a_newer_edition_takes_the_place_of_one_that_waits() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "First", &[1, 2]);
    let code = desk.invite(album);
    desk.step(Way::Good);
    desk.step(Way::Good);
    desk.approve(Some(album), "Second", &[2, 3]);
    desk.run();
    assert_eq!(desk.kinds(), ["live", "invited"]);
    assert_eq!(desk.site.sees(&code).as_deref(), Some("Second"));
    // A photo keeps its address in the next edition, and has another one in another album.
    desk.approve(Some(album), "Third", &[3, 2]);
    desk.approve(None, "Another", &[2]);
    desk.run();
    let editions: Vec<Edition> =
        [2, 3, 4].map(|edition| desk.shared.edition(edition).unwrap()).into();
    assert_eq!(editions[0].photos[0], editions[1].photos[1]);
    assert_ne!(editions[0].photos[0].address, editions[2].photos[0].address);
    assert_eq!(desk.site.sees(&code).as_deref(), Some("Third"));
    assert_eq!(desk.album(album, now()).title, "Third");
}

#[test]
fn after_a_restore_what_waits_needs_a_new_yes_and_what_was_taken_back_is_sent() {
    let mut desk = Desk::new();
    let closed = desk.approve(None, "Closed", &[1]);
    let code = desk.invite(closed);
    let live = desk.approve(None, "Live later", &[2]);
    desk.run();
    desk.approve(Some(live), "Live later, new", &[2, 5]);
    let waits = desk.approve(None, "Waits", &[3]);
    desk.shared.close(closed).unwrap();
    let place = desk.folder.path().to_owned();
    let point = desk.shared.save_recovery_point_if_due(&place, None).unwrap().unwrap();
    // One of them goes on before the file is lost.
    desk.shared.stop(waits).unwrap();
    desk.step(Way::LostBefore);
    let changed = desk.shared.stop(live).unwrap();
    assert!(changed);
    drop(std::mem::replace(&mut desk.shared, SharedAlbums::in_memory().unwrap()));
    desk.shared = SharedAlbums::restore(&point, &place).unwrap();
    assert_eq!(desk.state(waits), AlbumState::NeedsApproval);
    assert_eq!(desk.site.sees(&code).as_deref(), Some("Closed"));
    desk.run();
    assert_eq!(desk.site.sees(&code), None);
    assert_eq!(desk.site.live(), ["Live later"]);
    assert_eq!(desk.state(waits), AlbumState::NeedsApproval);
    assert_eq!(desk.state(live), AlbumState::Live);
    // Both files are there, and the newer one is in use.
    assert!(place.join("shared.sqlite").exists());
    assert_eq!(SharedAlbums::file_in(&place).0, Some(place.join("shared-2.sqlite")));
    desk.restart();
    assert_eq!(desk.state(waits), AlbumState::NeedsApproval);
    desk.approve(Some(waits), "Waits", &[3]);
    desk.run();
    assert_eq!(desk.state(waits), AlbumState::Live);
}

#[test]
fn an_older_copy_of_the_file_does_not_publish_what_nobody_wants_any_more() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "Regretted", &[1]);
    let older = desk.older_copy();
    desk.shared.stop(album).unwrap();
    desk.approve(None, "Wanted", &[2]);
    desk.run();
    let mut old = Desk { folder: older, ..desk };
    old.restart();
    old.run();
    assert_eq!(old.site.live(), ["Wanted"]);
    assert_eq!(old.state(album), AlbumState::NeedsApproval);
}

#[test]
fn an_older_state_in_the_same_file_is_looked_through() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "Closed offline", &[1]);
    desk.run();
    let older = desk.older_copy();
    desk.approve(None, "Later", &[2]);
    desk.run();
    // It never reached the site, and is lost with the newer state.
    desk.shared.close(album).unwrap();
    nobody_notices(older.path(), &["shared.sqlite", "codes.sqlite"]);
    let mut old = Desk { folder: older, ..desk };
    old.restart();
    // Nobody was ever asked to look through it, as if it had always been here.
    old.shared.note_review().unwrap();
    assert!(!old.shared.needs_review().unwrap() && !old.shared.is_unsure().unwrap());
    old.run();
    assert_eq!(old.state(album), AlbumState::Live);
    assert!(old.shared.needs_review().unwrap() && !old.shared.is_unsure().unwrap());
    old.shared.note_review().unwrap();
    old.restart();
    old.run();
    assert!(!old.shared.needs_review().unwrap());
}

#[test]
fn what_another_mac_has_signed_is_known_to_be_there() {
    let mut desk = Desk::new();
    desk.approve(None, "Of the other", &[1]);
    desk.run();
    assert!(!desk.shared.has_others().unwrap());
    let new = TempDir::new().unwrap();
    let mut shared = SharedAlbums::begin_anew(new.path()).unwrap();
    assert!(shared.is_unsure().unwrap());
    assert_eq!(shared.next_request().unwrap(), Some(SiteRequest::Look));
    let answer = |body: &[u8]| Some(SiteAnswer { status: 200, body: body.to_vec() });
    shared.answered(answer(b"{\"next\":3}")).unwrap();
    for (number, seal) in [(1, OF_ANOTHER_MAC), (2, b"folium-entry-torn".as_slice())] {
        assert_eq!(shared.next_request().unwrap(), Some(SiteRequest::Read(number)));
        shared.answered(answer(seal)).unwrap();
    }
    assert_eq!(shared.next_request().unwrap(), None);
    assert!(shared.has_others().unwrap() && !shared.is_unsure().unwrap());
    assert!(shared.albums(later()).unwrap().is_empty() && !shared.needs_review().unwrap());
}

#[test]
fn a_new_mac_learns_from_the_site_and_can_take_back() {
    let mut desk = Desk::new();
    let coast = desk.approve(None, "The coast", &[1, 2]);
    let code = desk.invite(coast);
    let gone = desk.invite(coast);
    desk.run();
    desk.shared.revoke(2).unwrap();
    let shut = desk.approve(None, "Shut", &[3]);
    desk.run();
    desk.shared.close(shut).unwrap();
    desk.run();
    let new = TempDir::new().unwrap();
    let shared = SharedAlbums::begin_anew(new.path()).unwrap();
    let mut new = Desk { folder: new, shared, ..desk };
    new.site.asked.clear();
    new.run();
    // It fetches only the pictures that guests can see now.
    assert_eq!(new.site.asked.iter().filter(|asked| *asked == "get picture").count(), 4);
    let albums = new.shared.albums(later()).unwrap();
    let said: Vec<_> = albums.iter().map(|a| (a.title.as_str(), a.state)).collect();
    assert_eq!(said, [("Shut", AlbumState::Closed), ("The coast", AlbumState::Live)]);
    let coast = &albums[1];
    for shown in &coast.pictures {
        assert_eq!(shown.original, None);
        assert!(new.shared.guest_picture(shown.large).unwrap().is_some());
    }
    let states: Vec<_> = coast.invitations.iter().map(|i| (i.code.is_some(), i.state)).collect();
    assert_eq!(states, [(false, InvitationState::TakenBack), (false, InvitationState::Good)]);
    assert_eq!((new.site.sees(&gone), new.site.sees(&code).is_some()), (None, true));
    new.shared.close(coast.id).unwrap();
    new.run();
    assert_eq!(new.site.sees(&code), None);
}

#[test]
fn a_recovery_point_holds_no_code() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let code = desk.invite(album);
    desk.run();
    let place = desk.folder.path().to_owned();
    let point = desk.shared.save_recovery_point_if_due(&place, None).unwrap().unwrap();
    assert_eq!(desk.shared.save_recovery_point_if_due(&place, None).unwrap(), None);
    let bytes = std::fs::read(&point).unwrap();
    let has = |text: &str| bytes.windows(text.len()).any(|part| part == text.as_bytes());
    assert!(has("The coast"));
    assert!(!has(code.as_str()) && !has(&code.hash().to_string()));
}

#[test]
fn without_the_file_of_the_codes_everything_else_goes_on() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let old = desk.invite(album);
    desk.run();
    let waits = desk.invite(album);
    // It is damaged, and stays as it is.
    desk.move_with("codes.sqlite", |bytes| bytes[..100].fill(b'x'));
    let codes = desk.folder.path().join("codes.sqlite");
    let before = std::fs::read(&codes).unwrap();
    desk.restart();
    desk.run();
    assert_eq!(std::fs::read(&codes).unwrap(), before);
    assert_eq!(desk.site.sees(&old).as_deref(), Some("The coast"));
    assert_eq!(desk.site.sees(&waits), None);
    let new = desk.invite(album);
    desk.restart();
    desk.run();
    assert!(desk.site.sees(&new).is_some());
    let shown: Vec<_> =
        desk.album(album, now()).invitations.into_iter().map(|i| (i.code, i.state)).collect();
    use InvitationState::*;
    assert_eq!(shown, [(Some(new), Good), (None, NeverSent), (None, Good)]);
}

#[test]
fn a_damaged_file_is_said_and_stays() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    desk.run();
    let place = desk.folder.path().to_owned();
    let point = desk.shared.save_recovery_point_if_due(&place, None).unwrap().unwrap();
    desk.move_with("shared.sqlite", |bytes| bytes[..3000].fill(b'x'));
    let place = desk.folder.path().to_owned();
    let point = place.join(point.file_name().unwrap());
    let file = place.join("shared.sqlite");
    let error = SharedAlbums::open(&place).err().unwrap();
    assert!(crate::is_damage(&error), "{error:?}");
    desk.shared = SharedAlbums::restore(&point, &place).unwrap();
    assert_eq!(desk.state(1), AlbumState::Live);
    // Somebody may have closed it after the copy was made. That is asked once the site has said what it knows.
    assert!(!desk.shared.needs_review().unwrap());
    desk.run();
    assert!(desk.shared.needs_review().unwrap());
    desk.restart();
    assert!(desk.shared.needs_review().unwrap());
    desk.shared.note_review().unwrap();
    desk.restart();
    assert!(!desk.shared.needs_review().unwrap());
    assert!(std::fs::read(&file).unwrap().starts_with(b"xxx"));
    // A copy that was changed is no recovery point.
    let mut bytes = std::fs::read(&point).unwrap();
    let title = bytes.windows(9).position(|part| part == b"The coast").unwrap();
    bytes[title] = b'A';
    let changed = place.join("changed.foliumshared");
    new_file(&changed, &bytes);
    assert!(SharedAlbums::restore(&changed, &place).is_err());
}

#[test]
fn nothing_that_was_written_down_can_be_changed_or_removed() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    desk.invite(album);
    desk.run();
    desk.approve(Some(album), "Stopped", &[1]);
    desk.shared.stop(album).unwrap();
    desk.restart();
    desk.run();
    let db = &desk.shared.db;
    let tables: Vec<String> = db
        .prepare(
            "SELECT name FROM main.sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
        )
        .and_then(|mut s| s.query_map([], |r| r.get(0))?.collect())
        .unwrap();
    assert_eq!(tables.len(), 18);
    for table in tables {
        let rows: i64 =
            db.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0)).unwrap();
        assert!(rows > 0, "the example has nothing in {table}");
        let column: String = db
            .query_row("SELECT name FROM pragma_table_info(?1) LIMIT 1", [&table], |r| r.get(0))
            .unwrap();
        for change in [
            format!("{} FROM {table}", "DELETE"),
            format!("UPDATE {table} SET {column} = {column}"),
        ] {
            let error = db.execute(&change, []).unwrap_err().to_string();
            assert!(error.contains("history"), "{change}: {error}");
        }
    }
    for change in [
        format!("{} FROM codes.codes", "DELETE"),
        format!("{} FROM codes.homes", "DELETE"),
        "UPDATE codes.homes SET file = 1".into(),
        "UPDATE codes.codes SET code = ''".into(),
    ] {
        assert!(db.execute(&change, []).unwrap_err().to_string().contains("history"), "{change}");
    }
}

#[test]
fn a_copy_of_the_file_sends_nothing_that_was_stopped_or_taken_back_elsewhere() {
    let mut desk = Desk::new();
    desk.approve(None, "Wanted", &[2]);
    let regretted = desk.approve(None, "Regretted", &[1]);
    let code = desk.invite(1);
    let older = desk.older_copy();
    desk.shared.stop(regretted).unwrap();
    desk.shared.revoke(1).unwrap();
    desk.run();
    let mut old = Desk { folder: older, ..desk };
    old.restart();
    assert_eq!(old.state(1), AlbumState::NeedsApproval);
    assert_eq!(old.album(1, now()).invitations[0].state, InvitationState::Unknown);
    // The site says that one of them went on.
    old.run();
    assert_eq!(old.site.live(), ["Wanted"]);
    assert_eq!(old.site.sees(&code), None);
    assert_eq!((old.state(1), old.state(regretted)), (AlbumState::Live, AlbumState::NeedsApproval));
    assert_eq!(old.album(1, now()).invitations[0].state, InvitationState::NeverSent);
    // Approved here, it stays approved the next time.
    old.approve(Some(regretted), "Wanted after all", &[1]);
    old.restart();
    old.run();
    assert_eq!(old.site.live().len(), 2);
}

#[test]
fn even_a_copy_that_nobody_notices_sends_only_what_the_newer_one_did_not_stop() {
    let mut desk = Desk::new();
    desk.approve(None, "Wanted", &[2]);
    let regretted = desk.approve(None, "Regretted", &[1]);
    let older = desk.older_copy();
    nobody_notices(older.path(), &["shared.sqlite", "codes.sqlite"]);
    desk.shared.stop(regretted).unwrap();
    desk.run();
    let mut old = Desk { folder: older, ..desk };
    old.restart();
    assert_eq!(old.state(regretted), AlbumState::Waiting);
    // It never sent the entry that it finds at the site.
    old.run();
    assert_eq!(old.site.live(), ["Wanted"]);
    assert_eq!(old.state(regretted), AlbumState::NeedsApproval);
}

#[test]
fn until_the_site_was_asked_a_copy_does_not_say_that_nobody_gets_in() {
    for is_closed in [true, false] {
        let mut desk = Desk::new();
        let album = desk.approve(None, "The coast", &[1]);
        let code = desk.invite(album);
        let older = desk.older_copy();
        // It goes live only after the copy was made, which has no network at first.
        desk.run();
        let mut old = Desk { folder: older, ..desk };
        old.restart();
        assert_eq!(old.album(album, later()).invitations[0].state, InvitationState::Unknown);
        if is_closed {
            old.shared.close(album).unwrap();
            assert_eq!(old.state(album), AlbumState::Closing);
        } else {
            old.shared.revoke(1).unwrap();
        }
        assert_eq!(old.album(album, later()).invitations[0].state, InvitationState::TakingBack);
        assert!(old.shared.can_still_get_in(later()).unwrap());
        assert!(old.site.sees(&code).is_some());
        old.run();
        assert_eq!(old.site.sees(&code), None);
        assert!(!old.shared.can_still_get_in(later()).unwrap());
        assert_eq!(old.album(album, later()).invitations[0].state, InvitationState::TakenBack);
    }
}

#[test]
fn an_album_that_was_opened_again_elsewhere_is_closed_all_the_same() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    desk.run();
    let older = desk.older_copy();
    desk.shared.close(album).unwrap();
    desk.run();
    desk.approve(Some(album), "The coast again", &[1]);
    let code = desk.invite(album);
    desk.run();
    let mut old = Desk { folder: older, ..desk };
    old.restart();
    old.shared.close(album).unwrap();
    old.run();
    assert_eq!(old.site.sees(&code), None);
    assert_eq!(old.kinds(), ["live", "closed", "live", "invited", "closed"]);
    assert_eq!(old.state(album), AlbumState::Closed);
}

#[test]
fn a_file_that_is_used_again_after_a_later_one_is_gone_publishes_nothing() {
    let mut desk = Desk::new();
    let place = desk.folder.path().to_owned();
    let album = desk.approve(None, "Regretted", &[1]);
    let point = desk.shared.save_recovery_point_if_due(&place, None).unwrap().unwrap();
    desk.shared = SharedAlbums::in_memory().unwrap();
    desk.shared = SharedAlbums::restore(&point, &place).unwrap();
    desk.approve(Some(album), "Regretted", &[1]);
    desk.shared.stop(album).unwrap();
    desk.shared = SharedAlbums::in_memory().unwrap();
    // The same folder without the later file.
    let rest = TempDir::new().unwrap();
    for name in ["shared.sqlite", "codes.sqlite"] {
        new_file(&rest.path().join(name), &std::fs::read(place.join(name)).unwrap());
    }
    desk.pictures_go_to(rest.path(), |_, _| ());
    nobody_notices(rest.path(), &["shared.sqlite"]);
    desk.folder = rest;
    desk.restart();
    desk.run();
    assert_eq!(desk.site.live(), Vec::<String>::new());
    assert_eq!(desk.state(album), AlbumState::NeedsApproval);
    // Only once.
    desk.approve(Some(album), "Wanted after all", &[1]);
    desk.restart();
    desk.run();
    assert_eq!(desk.site.live(), ["Wanted after all"]);
}

#[test]
fn codes_that_another_program_has_open_are_not_set_aside() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let code = desk.invite(album);
    desk.shared = SharedAlbums::in_memory().unwrap();
    let codes = desk.folder.path().join("codes.sqlite");
    let other = Connection::open(&codes).unwrap();
    let count: i64 = other.query_row("SELECT count(*) FROM codes", [], |r| r.get(0)).unwrap();
    assert_eq!(count, 1);
    assert!(SharedAlbums::open(desk.folder.path()).is_err());
    drop(other);
    assert!(!desk.folder.path().join("codes-2.sqlite").exists());
    desk.restart();
    desk.run();
    assert!(desk.site.sees(&code).is_some());
    assert_eq!(desk.album(album, now()).invitations[0].code, Some(code));
}

#[test]
fn what_a_newer_folium_said_elsewhere_ends_what_waits_here() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1, 2]);
    desk.run();
    desk.approve(Some(album), "With a photo that was withdrawn", &[1, 2]);
    let address = desk.album(album, now()).address;
    let said = format!(r#"{{"form":1,"number":2,"album":"{address}","kind":"withdrawn"}}"#);
    desk.site.journal.push(said);
    desk.run();
    assert_eq!(desk.site.journal.len(), 2);
    assert_eq!(desk.state(album), AlbumState::Unknown);
}

#[test]
fn an_edition_that_was_replaced_was_not_stopped() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "First", &[1]);
    desk.run();
    desk.approve(Some(album), "Second", &[1]);
    desk.step(Way::LostBefore);
    desk.approve(Some(album), "Third", &[1]);
    assert_eq!(desk.state(album), AlbumState::Live);
}

#[test]
fn a_start_that_broke_off_before_anything_was_shared_asks_nobody() {
    let folder = TempDir::new().unwrap();
    new_file(&folder.path().join("shared.sqlite"), b"");
    let mut shared = SharedAlbums::open(folder.path()).unwrap();
    assert_eq!(shared.next_request().unwrap(), None);
}

#[test]
fn a_restore_can_break_off_anywhere() {
    let mut desk = Desk::new();
    let live = desk.approve(None, "Live", &[2]);
    desk.run();
    let regretted = desk.approve(None, "Regretted", &[1]);
    let place = desk.folder.path().to_owned();
    let point = desk.shared.save_recovery_point_if_due(&place, None).unwrap().unwrap();
    desk.shared.stop(regretted).unwrap();
    // It broke off before anything was in the new file: the one before is still in use.
    desk.shared = SharedAlbums::in_memory().unwrap();
    new_file(&place.join("shared-2.sqlite"), b"");
    desk.restart();
    assert_eq!((desk.state(live), desk.state(regretted)), (AlbumState::Live, AlbumState::Stopped));
    // It broke off when everything was copied, and before anything else.
    desk.shared = SharedAlbums::in_memory().unwrap();
    let (_, next) = SharedAlbums::file_in(&place);
    assert_eq!(next, place.join("shared-3.sqlite"));
    recovery::restore_file(&point, &next, &KIND).unwrap();
    desk.restart();
    desk.run();
    assert_eq!(desk.site.live(), ["Live"]);
    assert_eq!(desk.state(regretted), AlbumState::NeedsApproval);
}

#[test]
fn begun_anew_without_a_network_it_asks_until_the_site_has_answered() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    desk.run();
    let place = desk.folder.path().to_owned();
    desk.shared = SharedAlbums::in_memory().unwrap();
    desk.shared = SharedAlbums::begin_anew(&place).unwrap();
    assert_eq!(desk.step(Way::LostBefore), Some(Then::Wait));
    for _ in 0..2 {
        desk.restart();
        assert_eq!(desk.step(Way::LostBefore), Some(Then::Wait));
    }
    desk.restart();
    desk.run();
    assert_eq!(desk.state(1), AlbumState::Live);
}

#[test]
fn a_file_that_is_gone_is_said_and_not_begun_anew_by_itself() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    desk.run();
    // The folder without the file, as somebody may leave it.
    let rest = TempDir::new().unwrap();
    assert!(!SharedAlbums::is_lost(rest.path()));
    desk.pictures_go_to(rest.path(), |_, _| ());
    assert!(SharedAlbums::is_lost(rest.path()));
    assert!(SharedAlbums::open(rest.path()).is_err());
    assert_eq!(SharedAlbums::file_in(rest.path()).0, None);
    let shared = SharedAlbums::begin_anew(rest.path()).unwrap();
    let mut desk = Desk { folder: rest, shared, ..desk };
    // Even if this ends before the site has answered.
    desk.restart();
    desk.run();
    assert_eq!(desk.state(1), AlbumState::Live);
}

#[test]
fn codes_that_are_damaged_further_in_hide_no_album() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let code = desk.invite(album);
    desk.run();
    desk.move_with("codes.sqlite", |bytes| bytes[4096..].fill(b'x'));
    desk.restart();
    let shown = desk.album(album, later());
    assert_eq!(shown.state, AlbumState::Live);
    assert_eq!(shown.invitations[0].code, None);
    let new = desk.invite(album);
    desk.run();
    assert!(desk.site.sees(&code).is_some() && desk.site.sees(&new).is_some());
}

#[test]
fn an_entry_of_an_odd_shape_holds_nothing_up() {
    let picture = ContentDigest::of(b"a picture");
    let live = |album: &str, edition: String| {
        format!(r#"{{"form":1,"number":2,"album":"{album}","kind":"live","edition":{edition}}}"#)
    };
    let photo = |width: &str| {
        format!(
            r#"{{"title":"x","introduction":"","cover":"pppppppppppp","pictures":[{{"id":"pppppppppppp","width":{width},"height":3,"small":"{picture}","large":"{picture}"}}]}}"#
        )
    };
    let odd = "aaaaaaaaaaaaaaaa";
    for said in [
        live(odd, photo("\"abc\"")),
        live(odd, photo("4294967297")),
        live(odd, photo("-1")),
        live(odd, photo("1.5")),
        live(odd, r#"{"title":5,"introduction":"","cover":"pppppppppppp","pictures":[]}"#.into()),
        live(
            odd,
            r#"{"title":"x","introduction":"","cover":"pppppppppppp","pictures":[1,2]}"#.into(),
        ),
        live(odd, "7".into()),
        // Every photo of an album that is there already.
        String::new(),
        "<html>".into(),
    ] {
        let mut desk = Desk::new();
        let album = desk.approve(None, "The coast", &[1]);
        desk.run();
        let said = match said.is_empty() {
            false => said,
            true => desk.site.journal[0]
                .replace(&desk.album(album, now()).address, odd)
                .replace("\"number\":1", "\"number\":2"),
        };
        desk.site.journal.push(said.clone());
        desk.shared.look_again();
        desk.run();
        assert_eq!(desk.state(album), AlbumState::Live, "{said}");
        desk.shared.close(album).unwrap();
        desk.run();
        assert_eq!(desk.state(album), AlbumState::Closed, "{said}");
        let (last, address) = (desk.site.journal.last().unwrap(), desk.album(album, now()).address);
        assert!(last.contains("closed") && last.contains(&address), "{said}");
    }
}

#[test]
fn an_album_that_a_newer_folium_changed_can_only_be_closed() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    desk.run();
    let address = desk.album(album, now()).address;
    let said =
        |number| format!(r#"{{"form":1,"number":{number},"album":"{address}","kind":"until"}}"#);
    desk.site.journal.push(said(2));
    // What comes later and is known does not make it any clearer: the site keeps it shut.
    desk.site.journal.push(desk.site.journal[0].replace("\"number\":1", "\"number\":3"));
    desk.shared.look_again();
    desk.run();
    assert_eq!(desk.state(album), AlbumState::Unknown);
    let draft = desk.draft("The coast", &[1]);
    assert_eq!(desk.shared.approve(Some(album), &draft), Err(ShareError::TooNew));
    desk.shared.close(album).unwrap();
    assert_eq!(desk.state(album), AlbumState::Closing);
    desk.run();
    assert_eq!(desk.state(album), AlbumState::Closed);
}

#[test]
fn only_the_site_can_say_that_it_has_an_entry() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let code = desk.invite(album);
    desk.run();
    desk.shared.close(album).unwrap();
    for hotel in ["<html>Welcome to the hotel</html>", "{}", r#"{"next":3}"#] {
        let request = desk.shared.next_request().unwrap().unwrap();
        assert!(matches!(request, SiteRequest::AddEntry(3, _)));
        let body = hotel.into();
        let then = desk.shared.answered(Some(SiteAnswer { status: 200, body })).unwrap();
        assert_eq!((then, desk.state(album)), (Then::Wait, AlbumState::Closing));
        assert_eq!(desk.shared.trouble(), Some(&Trouble::SiteFails(200)));
        // It looks first.
        assert_eq!(desk.step(Way::Good), Some(Then::GoOn));
    }
    desk.run();
    assert_eq!(desk.site.sees(&code), None);
    // Nor can anybody else refuse something.
    let another = desk.approve(None, "Another", &[2]);
    desk.shared.next_request().unwrap().unwrap();
    let body = b"<html>Bad Request</html>".to_vec();
    let then = desk.shared.answered(Some(SiteAnswer { status: 400, body })).unwrap();
    assert_eq!((then, desk.album(another, now()).refused), (Then::Wait, None));
    // The same for what it is asked to read out.
    for _ in 0..2 {
        desk.step(Way::Good);
    }
    desk.step(Way::LostAfter);
    desk.step(Way::Good);
    assert_eq!(desk.shared.next_request().unwrap(), Some(SiteRequest::Read(4)));
    let body = b"<html>Welcome to the hotel</html>".to_vec();
    let then = desk.shared.answered(Some(SiteAnswer { status: 200, body })).unwrap();
    assert_eq!((then, desk.state(2)), (Then::Wait, AlbumState::Waiting));
    desk.run();
    assert_eq!(desk.state(2), AlbumState::Live);
}

#[test]
fn a_site_that_misses_a_picture_of_nobody_is_not_asked_for_ever() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let other = ContentDigest::of(b"another");
    for step in 0.. {
        assert!(step < 20, "it goes on for ever");
        let Some(request) = desk.shared.next_request().unwrap() else { break };
        let answer = match request {
            SiteRequest::AddEntry(..) => SiteAnswer {
                status: 400,
                body: format!(r#"{{"refused":"picture {other} is not there"}}"#).into(),
            },
            _ => desk.deliver(&request),
        };
        desk.shared.answered(Some(answer)).unwrap();
    }
    assert!(desk.album(album, now()).refused.is_some());
}

#[test]
fn a_newer_edition_that_was_stopped_too_late_is_not_called_the_old_one() {
    for (way, title) in [(Way::LostAfter, "New"), (Way::LostBefore, "Old")] {
        let mut desk = Desk::new();
        let album = desk.approve(None, "Old", &[1]);
        let code = desk.invite(album);
        desk.run();
        desk.approve(Some(album), "New", &[1]);
        desk.step(way);
        assert!(desk.shared.stop(album).unwrap());
        assert_eq!(desk.state(album), AlbumState::Stopping);
        assert_eq!(desk.album(album, now()).invitations[0].state, InvitationState::Good);
        desk.run();
        let known = desk.album(album, now());
        assert_eq!((known.state, known.title.as_str()), (AlbumState::Live, title));
        assert_eq!(desk.site.sees(&code).as_deref(), Some(title));
    }
}

#[test]
fn stop_after_close_leaves_no_code_behind() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "Old", &[1]);
    desk.run();
    desk.shared.close(album).unwrap();
    // Before the site knows that, somebody shares it again and thinks better of it.
    desk.approve(Some(album), "New", &[1]);
    let code = desk.invite(album);
    assert!(desk.shared.stop(album).unwrap());
    assert_eq!(desk.album(album, now()).invitations[0].state, InvitationState::NeverSent);
    desk.run();
    assert_eq!((desk.site.sees(&code), desk.state(album)), (None, AlbumState::Stopped));
}

#[test]
fn a_photo_that_came_back_from_the_site_keeps_its_address() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1, 2]);
    desk.run();
    let before = desk.shared.edition(1).unwrap();
    let new = TempDir::new().unwrap();
    let shared = SharedAlbums::begin_anew(new.path()).unwrap();
    let mut new = Desk { folder: new, shared, ..desk };
    new.run();
    assert!(new.album(album, now()).pictures.iter().all(|shown| shown.original.is_none()));
    // The same two files and a third one, in another order.
    new.approve(Some(album), "The coast", &[3, 2, 1]);
    new.run();
    let after = new.shared.edition(2).unwrap();
    assert_eq!([&after.photos[2], &after.photos[1]], [&before.photos[0], &before.photos[1]]);
    let shown = new.album(album, now()).pictures;
    assert_eq!(shown[2].original, Some(ContentDigest::of(&[1, 1])));
}

#[test]
fn it_is_known_where_an_edition_came_from_and_only_by_the_name_of_the_catalog() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    let from: (String, i64) = desk
        .shared
        .db
        .query_row("SELECT catalog, collection FROM editions", [], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap();
    assert_eq!(from, (CATALOG.into(), 3));
    let mut draft = desk.draft("The coast", &[1]);
    for path in ["/Users/somebody/Pictures", ""] {
        draft.catalog = path.into();
        assert!(matches!(desk.shared.approve(None, &draft), Err(ShareError::Kept(_))), "{path}");
    }
    let named = SqliteCatalog::in_memory().unwrap().identity().unwrap();
    draft.catalog = named;
    desk.shared.approve(None, &draft).unwrap();
}

#[test]
fn a_picture_that_the_site_lost_is_sent_again_once() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    for _ in 0..3 {
        desk.step(Way::Good);
    }
    let lost = desk.site.pictures.keys().next().unwrap().clone();
    desk.site.pictures.remove(&lost);
    desk.run();
    assert_eq!(desk.site.live(), ["The coast"]);
    assert_eq!(desk.site.asked.join(" "), "look picture picture live 1 look picture live 1");
}

#[test]
fn a_site_that_loses_a_picture_every_time_is_not_sent_it_for_ever() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    for _ in 0..30 {
        if desk.step(Way::Good).is_none() {
            break;
        }
        let lost = desk.site.pictures.keys().next().cloned();
        lost.map(|lost| desk.site.pictures.remove(&lost));
    }
    assert_eq!(desk.site.asked.iter().filter(|asked| asked.starts_with("live")).count(), 2);
    assert!(desk.album(album, now()).refused.unwrap().ends_with("is not there"));
}

#[test]
fn what_the_site_refuses_is_said_and_holds_nothing_else_up() {
    let mut desk = Desk::new();
    let bad = desk.approve(None, "Refused", &[1]);
    desk.invite(bad);
    let good = desk.approve(None, "Good", &[2]);
    for _ in 0..3 {
        desk.step(Way::Good);
    }
    assert!(matches!(desk.shared.next_request().unwrap(), Some(SiteRequest::AddEntry(1, _))));
    let body = br#"{"refused":"the title is not a proper one","next":1}"#.to_vec();
    let then = desk.shared.answered(Some(SiteAnswer { status: 400, body })).unwrap();
    assert_eq!(then, Then::GoOn);
    desk.run();
    assert_eq!(desk.site.live(), ["Good"]);
    let said = desk.album(bad, now()).refused;
    assert_eq!(said.as_deref(), Some("the title is not a proper one"));
    assert_eq!(desk.album(good, now()).refused, None);
    assert_eq!(desk.album(bad, now()).invitations[0].state, InvitationState::Waiting);
    assert!(!desk.site.asked.iter().any(|asked| asked.starts_with("invited")));
    // The next session tries it again.
    desk.restart();
    desk.run();
    assert_eq!(desk.state(bad), AlbumState::Live);
}

#[test]
fn a_site_in_trouble_gets_nothing_until_it_is_well() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    let answer = |status, body: &str| Some(SiteAnswer { status, body: body.into() });
    for (said, trouble) in [
        (None, Trouble::NoAnswer),
        (answer(503, ""), Trouble::SiteFails(503)),
        (answer(302, "sign in"), Trouble::SiteFails(302)),
        (answer(200, "<html>Welcome to the hotel</html>"), Trouble::SiteFails(200)),
        (answer(200, r#"{"next":0}"#), Trouble::SiteFails(200)),
        (answer(401, r#"{"refused":"unknown key"}"#), Trouble::NotAllowed("unknown key".into())),
    ] {
        assert_eq!(desk.shared.next_request().unwrap(), Some(SiteRequest::Look));
        assert_eq!(desk.shared.answered(said).unwrap(), Then::Wait);
        assert_eq!(desk.shared.trouble(), Some(&trouble));
    }
    desk.run();
    assert_eq!(desk.shared.trouble(), None);
    // A site that knows less than before is not told anything, whatever waits.
    let journal = std::mem::take(&mut desk.site.journal);
    desk.approve(None, "Another", &[2]);
    desk.restart();
    desk.step(Way::Good);
    assert_eq!(desk.shared.next_request().unwrap(), None);
    assert_eq!(desk.shared.trouble(), Some(&Trouble::SiteForgot));
    desk.site.journal = journal;
    desk.shared.look_again();
    desk.run();
    assert_eq!(desk.site.live().len(), 2);
}

#[test]
fn a_site_that_contradicts_itself_is_not_asked_without_a_pause() {
    let mut desk = Desk::new();
    desk.approve(None, "The coast", &[1]);
    // It says that number 1 is next, and that it is taken.
    let mut then = vec![];
    while then.len() < 3 {
        let request = desk.shared.next_request().unwrap().unwrap();
        let answer = match request {
            SiteRequest::AddEntry(..) => SiteAnswer { status: 409, body: vec![] },
            _ => desk.deliver(&request),
        };
        let after = desk.shared.answered(Some(answer)).unwrap();
        if matches!(request, SiteRequest::AddEntry(..)) {
            then.push(after);
        }
    }
    assert_eq!(then, [Then::GoOn, Then::Wait, Then::Wait]);
    desk.run();
    assert_eq!(desk.site.live(), ["The coast"]);
}

#[test]
fn a_picture_that_was_damaged_on_the_mac_is_not_sent() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    let large = desk.album(album, now()).pictures[0].large;
    let name = format!("{large}.jpg");
    // It is still a picture, but not the one that was approved.
    desk.move_with(&name, |bytes| *bytes.iter_mut().rev().nth(4).unwrap() = 9);
    let file = desk.folder.path().join(PICTURES).join(name);
    let bytes = std::fs::read(&file).unwrap();
    desk.restart();
    desk.run();
    assert_eq!(desk.site.live(), Vec::<String>::new());
    assert!(desk.album(album, now()).refused.unwrap().contains("damaged"));
    // Made again, it gets another file, and what was damaged stays.
    let source = ContentDigest::of(&[1]);
    assert_eq!(desk.shared.copies_of(source).unwrap(), None);
    desk.shared.keep_copies(source, &picture(1024, 683, 1), &picture(2048, 1365, 1)).unwrap();
    desk.approve(Some(album), "The coast", &[1]);
    desk.run();
    assert_eq!(desk.site.live(), ["The coast"]);
    assert_eq!(std::fs::read(&file).unwrap(), bytes);
}

#[test]
fn an_entry_that_this_folium_does_not_know_shuts_its_album_as_on_the_site() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "The coast", &[1]);
    desk.run();
    let address = desk.album(album, now()).address;
    for (said, state) in [
        ("no JSON at all".to_owned(), AlbumState::Live),
        (
            format!(r#"{{"form":1,"number":9,"album":"{address}","kind":"closed"}}"#),
            AlbumState::Live,
        ),
        (
            format!(r#"{{"form":1,"number":4,"album":"{address}","kind":"until"}}"#),
            AlbumState::Unknown,
        ),
    ] {
        desk.site.journal.push(said);
        desk.shared.look_again();
        // The pretend site reads only JSON, and here only its journal is asked for.
        desk.run();
        assert_eq!(desk.state(album), state);
    }
    let seal = sealed(&format!(
        r#"{{"form":1,"number":6,"album":"{address}","kind":"closed","but":"only half"}}"#
    ));
    let text = folium_domain::unsealed(&seal).unwrap();
    assert_eq!(desk.shared.read_entry(&text, 6).unwrap(), Some((address, None)));
}

#[test]
fn pictures_that_are_not_for_guests_are_refused_and_good_ones_are_made_once() {
    let mut desk = Desk::new();
    let source = ContentDigest::of(b"a photo");
    let small = picture(1024, 683, 1);
    let mut keep = |small: &[u8], large: &[u8]| desk.shared.keep_copies(source, small, large);
    let refused = |why| Err(ShareError::Picture(why));
    assert_eq!(keep(&small, &picture(1365, 2048, 1)), refused(NotForGuests::OtherShape));
    assert_eq!(keep(&small, &picture(3000, 2000, 1)), refused(NotForGuests::TooLarge));
    assert_eq!(keep(b"nothing", &picture(2048, 1365, 1)), refused(NotForGuests::NotAJpeg));
    assert_eq!(desk.shared.copies_of(source).unwrap(), None);
    let made = desk.shared.keep_copies(source, &small, &picture(2048, 1365, 1)).unwrap();
    assert_eq!(desk.shared.copies_of(source).unwrap(), Some(made.clone()));
    let photo = DraftPhoto { original: source, copies: made.id };
    let mut draft = Draft { photos: vec![photo], ..desk.draft(" ", &[]) };
    let mut approve = |draft: &Draft| desk.shared.approve(None, draft).map(drop);
    assert_eq!(approve(&draft), Err(ShareError::Unfit(Unfit::NoTitle)));
    draft.title = "Good".into();
    draft.cover = 1;
    assert_eq!(approve(&draft), Err(ShareError::Unfit(Unfit::NoCover)));
    draft.photos.push(photo);
    assert_eq!(approve(&draft), Err(ShareError::Unfit(Unfit::Twice)));
    draft.photos[1].copies = 77;
    assert_eq!(approve(&draft), Err(ShareError::PictureGone));
    // Nothing of all this is left behind.
    assert_eq!(desk.shared.albums(now()).unwrap(), []);
    assert_eq!(desk.shared.next_request().unwrap(), None);
}

#[test]
fn a_closed_album_can_be_shared_again_as_it_was() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "Coast", &[1, 2]);
    let old = desk.invite(album);
    desk.run();
    let before = desk.album(album, now());
    desk.shared.close(album).unwrap();
    desk.run();
    desk.shared.approve_again(album).unwrap();
    assert_eq!(desk.state(album), AlbumState::Waiting);
    desk.run();
    let after = desk.album(album, now());
    assert_eq!(
        (&after.title, &after.pictures, &after.from),
        (&before.title, &before.pictures, &before.from)
    );
    assert_eq!(desk.site.live(), ["Coast"]);
    assert_eq!(desk.site.sees(&old), None, "it needs a new code");
    // Without words there is nothing to approve, and a picture that is gone is not shared.
    desk.shared.close(album).unwrap();
    desk.run();
    desk.shared.erase_words(album, later()).unwrap();
    assert!(matches!(desk.shared.approve_again(album), Err(ShareError::Unfit(_))));
    assert_eq!(desk.shared.approve_again(77), Err(ShareError::NotShared));
    assert_eq!(desk.state(album), AlbumState::Closed);
}

#[test]
fn the_words_of_a_closed_album_can_be_erased_and_nothing_else() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "First Regretted", &[1]);
    let mut draft = desk.draft("Second Regretted", &[1, 2]);
    // So long that it needs pages of its own.
    draft.introduction = "Regretted too. ".repeat(200);
    let other = desk.approve(None, "Another", &[3]);
    desk.run();
    desk.shared.approve(Some(album), &draft).unwrap();
    assert_eq!(desk.shared.erase_words(album, later()), Err(ShareError::StillShared));
    desk.run();
    assert_eq!(desk.shared.erase_words(album, later()), Err(ShareError::StillShared));
    desk.shared.close(album).unwrap();
    assert_eq!(desk.shared.erase_words(album, later()), Err(ShareError::StillShared));
    desk.run();
    // Until the site has noticed.
    assert_eq!(desk.shared.erase_words(album, now()), Err(ShareError::StillShared));
    let holds = |desk: &Desk| {
        ["shared.sqlite", "shared.sqlite-wal"].iter().any(|file| {
            let bytes = std::fs::read(desk.folder.path().join(file)).unwrap_or_default();
            bytes.windows(9).any(|part| part == b"Regretted")
        })
    };
    assert!(holds(&desk));
    let pictures = desk.album(album, later()).pictures;
    desk.shared.erase_words(album, later()).unwrap();
    assert!(!holds(&desk));
    let shown = desk.album(album, later());
    assert_eq!((shown.title.as_str(), shown.introduction.as_str()), ("", ""));
    assert_eq!((shown.is_erased, shown.state), (true, AlbumState::Closed));
    assert_eq!(shown.pictures, pictures);
    assert!(desk.shared.guest_picture(pictures[1].large).unwrap().is_some());
    assert_eq!(desk.album(other, now()).title, "Another");
    // A second time changes nothing, and it does not come back from the site by itself.
    desk.shared.erase_words(album, later()).unwrap();
    desk.restart();
    desk.run();
    assert!(!holds(&desk));
    // It can be shared again, with new words.
    desk.approve(Some(album), "Wanted", &[1]);
    desk.run();
    assert_eq!(desk.album(album, now()).title, "Wanted");
    assert!(!desk.album(album, now()).is_erased);
    assert_eq!(desk.shared.erase_words(77, later()), Err(ShareError::NotShared));
}

#[test]
fn an_album_without_words_that_arrives_late_is_closed_all_the_same() {
    let mut desk = Desk::new();
    let album = desk.approve(None, "Regretted", &[1]);
    for _ in 0..3 {
        desk.step(Way::Good);
    }
    desk.step(Way::Late);
    desk.shared.close(album).unwrap();
    // It may have arrived.
    assert_eq!(desk.shared.erase_words(album, later()), Err(ShareError::StillShared));
    desk.run();
    desk.shared.erase_words(album, later()).unwrap();
    let late = desk.late.take().unwrap();
    desk.deliver(&late);
    assert_eq!(desk.site.live(), ["Regretted"]);
    desk.shared.look_again();
    desk.run();
    assert_eq!(desk.site.live(), Vec::<String>::new());
    assert_eq!(
        (desk.state(album), desk.album(album, now()).title.as_str()),
        (AlbumState::Closed, "")
    );
}

/// What somebody wants of an album, whatever happens on the way.
#[derive(Default)]
struct Wish {
    approved: Vec<String>,
    is_closed: bool,
    /// The last edition was stopped, so an earlier one may show, or this one if it was too late.
    is_stopped: bool,
    codes: Vec<(i64, InviteCode, bool)>,
}

#[test]
fn whatever_happens_guests_see_only_what_somebody_wants() {
    let mut seen = [0; 4];
    for seed in 0..80_u64 {
        let mut state = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1;
        let mut dice = |sides: u64| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state % sides
        };
        let mut desk = Desk::new();
        let mut wishes: Vec<Wish> = vec![];
        let mut late = vec![];
        for turn in 0..40 {
            let album = dice(3) as usize;
            let what = dice(20);
            match (what, wishes.get_mut(album)) {
                (0..=2, wish) => {
                    let title = format!("Edition {turn}");
                    let looks = [dice(4) as u8, 4 + dice(4) as u8];
                    let id = wish.is_some().then_some(album as i64 + 1);
                    let id = desk.approve(id, &title, &looks[..1 + dice(2) as usize]) as usize;
                    if id > wishes.len() {
                        wishes.push(Wish::default());
                    }
                    let wish = &mut wishes[id - 1];
                    wish.approved.push(title);
                    (wish.is_closed, wish.is_stopped) = (false, false);
                }
                (3 | 4, Some(wish)) => {
                    desk.codes += 1;
                    let made = desk.shared.invite(album as i64 + 1, &chance(desk.codes));
                    if let Ok(code) = made {
                        let id = desk.album(album as i64 + 1, 0).invitations[0].id;
                        wish.codes.push((id, code, true));
                    }
                }
                (5, Some(wish)) => {
                    desk.shared.close(album as i64 + 1).unwrap();
                    wish.is_closed = true;
                    wish.codes.iter_mut().for_each(|code| code.2 = false);
                }
                (6, Some(wish)) if !wish.codes.is_empty() => {
                    let code = dice(wish.codes.len() as u64) as usize;
                    desk.shared.revoke(wish.codes[code].0).unwrap();
                    wish.codes[code].2 = false;
                }
                (7, Some(wish)) => {
                    let was_live = desk.state(album as i64 + 1) == AlbumState::Live;
                    if desk.shared.stop(album as i64 + 1).unwrap() {
                        wish.is_stopped = true;
                        if !was_live {
                            wish.codes.iter_mut().for_each(|code| code.2 = false);
                        }
                    }
                }
                (8, _) => desk.restart(),
                (9, _) => drop(desk.step(Way::LostBefore)),
                (10, _) => drop(desk.step(Way::LostAfter)),
                (11, _) if seed % 2 == 1 => {
                    desk.step(Way::Late);
                    late.extend(desk.late.take());
                }
                (12, _) if !late.is_empty() => {
                    let request = late.swap_remove(dice(late.len() as u64) as usize);
                    desk.deliver(&request);
                }
                _ => drop(desk.step(Way::Good)),
            }
            // At no moment does anybody see what was not approved for this album.
            for wish in &wishes {
                for (_, code, _) in &wish.codes {
                    let title = desk.site.sees(code);
                    assert!(title.is_none_or(|t| wish.approved.contains(&t)), "seed {seed}");
                }
            }
            // Folium never says that something is shut while it is open. Of a request that is still on
            // its way it can't know.
            if seed % 2 == 0 {
                for (number, wish) in wishes.iter().enumerate() {
                    let album = desk.album(number as i64 + 1, later());
                    for invitation in &album.invitations {
                        let code = &wish.codes.iter().find(|c| c.0 == invitation.id).unwrap().1;
                        let is_open = desk.site.sees(code).is_some();
                        assert!(
                            !is_open || invitation.state != InvitationState::TakenBack,
                            "seed {seed}, turn {turn}: {album:?}"
                        );
                    }
                }
            }
        }
        for request in late {
            desk.deliver(&request);
        }
        desk.shared.look_again();
        desk.run();
        let live = desk.site.live();
        for (number, wish) in wishes.iter().enumerate() {
            let album = desk.album(number as i64 + 1, later());
            let what = format!("seed {seed}: {album:?}\n{:#?}", desk.site.journal);
            let shows = live.iter().find(|title| wish.approved.contains(title));
            if wish.is_closed {
                assert_eq!(shows, None, "{what}");
                assert_eq!(album.state, AlbumState::Closed, "{what}");
                seen[0] += 1;
            } else if !wish.is_stopped {
                assert_eq!(shows, wish.approved.last(), "{what}");
                assert_eq!(album.state, AlbumState::Live, "{what}");
                seen[1] += 1;
            }
            for (_, code, is_wanted) in &wish.codes {
                assert_eq!(desk.site.sees(code).is_some(), *is_wanted, "{what}");
                seen[2 + usize::from(*is_wanted)] += 1;
            }
        }
    }
    assert!(seen.iter().all(|count| *count > 20), "the walk met too little: {seen:?}");
}
