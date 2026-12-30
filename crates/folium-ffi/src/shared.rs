//! Shared albums as the app shows them (ADR 030). In a synthetic library a site that exists in memory only plays along.
//! Those of somebody's own are kept in a folder, and the app takes each request to the service that sends.

use crate::library::Original;
use crate::{Folium, FoliumError, count, refused};
use folium_catalog::shared::{
    AlbumState, Draft, DraftPhoto, GuestCopies, InvitationState, ShareFrom, SharedAlbums,
    SiteAnswer, SiteRequest, Then, Trouble,
};
use folium_domain::{ContentDigest, InviteCode, Unfit, check_words, tidy_introduction, tidy_title};
use folium_testkit::guests::PretendSite;
use std::sync::{Mutex, MutexGuard, PoisonError};

/// Where the site answers in a synthetic library.
const HOME: &str = "folium.munkyc.dev";

/// Where a shared album stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SharedState {
    /// Approved, and still on its way.
    Waiting,
    /// Guests with a code see it.
    Live,
    /// Closed here, and guests can still get in.
    Closing,
    /// Nobody gets in.
    Closed,
    /// Stopped before it was live.
    Stopped,
    /// Stopped, and nobody knows yet whether that was in time.
    Stopping,
    /// It has to be approved again, because the shared albums were restored.
    NeedsApproval,
    /// Guests may see it, and this Folium does not know.
    Unknown,
}

/// Where a code stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum CodeState {
    /// The site does not know it yet.
    Waiting,
    /// It opens the album.
    Good,
    /// Revoked here, and it can still open the album.
    TakingBack,
    /// Revoked. It opens nothing.
    TakenBack,
    /// It never opened anything.
    NeverSent,
    /// Nobody knows yet whether it opens the album.
    Unknown,
}

/// What keeps Folium from sending, in so far as somebody can do something about it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SendingTrouble {
    /// No answer, such as without a network. It goes on by itself.
    NoAnswer,
    /// The site has a problem. It goes on by itself.
    SiteFails,
    /// The site does not let this Mac publish.
    NotAllowed {
        /// Why.
        why: String,
    },
    /// The site knows less than it did, so nothing is sent.
    SiteForgot,
}

/// A photo as guests get it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct GuestPhoto {
    /// Width of the large picture.
    pub width: u32,
    /// Its height.
    pub height: u32,
    /// Names the picture for the wall.
    pub small: String,
    /// Names the one that fills the screen.
    pub large: String,
}

/// A code.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct AlbumCode {
    /// Identifies it.
    pub id: i64,
    /// The code. Nothing if this Mac does not know it.
    pub code: Option<String>,
    /// The link that opens the album.
    pub link: Option<String>,
    /// Where it stands.
    pub state: CodeState,
}

/// An album that is or was shared.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SharedAlbumInfo {
    /// Identifies it.
    pub id: i64,
    /// Where it stands.
    pub state: SharedState,
    /// Its title. If guests see an album, this and the rest is what they see.
    pub title: String,
    /// Its introduction.
    pub introduction: String,
    /// Whether somebody has erased both.
    pub is_erased: bool,
    /// Which photo is at the top.
    pub cover: u32,
    /// The photos in their order.
    pub photos: Vec<GuestPhoto>,
    /// The album or Smart Album of this library that it was made from, if it was one.
    pub album: Option<i64>,
    /// Pictures that the site still needs before it can go live.
    pub to_send: u32,
    /// Of how many.
    pub sends: u32,
    /// Why the site did not take the last thing that was asked for.
    pub refused: Option<String>,
    /// Its codes, the newest first.
    pub codes: Vec<AlbumCode>,
}

/// Two pictures that were made for guests.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MadeForGuests {
    /// Identifies them.
    pub id: i64,
    /// What they show.
    pub photo: GuestPhoto,
}

/// What to make the pictures for guests from.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum GuestSource {
    /// They are there already.
    Made {
        /// They.
        made: MadeForGuests,
    },
    /// From this image.
    Image {
        /// Goes back with what was made.
        source: String,
        /// The image, as it is in its file.
        image: Vec<u8>,
        /// Whether it is only the picture that the camera has put inside a RAW file.
        is_inside: bool,
    },
    /// The original is needed, and its drive is away.
    NoDrive,
    /// The version that was chosen for it is not developed yet, or its picture was damaged. Folium makes it once it can.
    Unfinished,
    /// It has no picture that stands still.
    Video,
    /// The file is damaged, too large, or not archived yet.
    Unreadable,
}

/// A photo for a new edition.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ApprovedPhoto {
    /// The photo in the library.
    pub capture: i64,
    /// The pictures that were made of it and shown.
    pub made: i64,
}

/// Everything that somebody has approved.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ApprovedAlbum {
    /// The title.
    pub title: String,
    /// The introduction.
    pub introduction: String,
    /// The photos in their order.
    pub photos: Vec<ApprovedPhoto>,
    /// Which of them is at the top.
    pub cover: u32,
    /// The album or Smart Album that was shared, if it was one.
    pub album: Option<i64>,
}

/// What one step of sending came to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Sending {
    /// Something was done, and there may be more.
    GoesOn,
    /// Nothing can be done now. Try again later.
    Waits,
    /// There is nothing to do.
    Nothing,
}

/// How the synthetic site behaves.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Enum)]
pub enum SimulatedSite {
    /// It answers.
    #[default]
    Answers,
    /// There is no network.
    Offline,
    /// It lets nobody publish.
    Refuses,
    /// It takes no entry, as if each were at fault.
    RefusesEntries,
}

/// What there is of the shared albums on this Mac.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SharesKept {
    /// They are open.
    Open,
    /// Their file is gone or damaged, and guests may still see albums.
    Lost {
        /// When the newest whole copy was made, in seconds since 1970, if there is one.
        taken: Option<i64>,
    },
    /// They cannot be opened now, and nothing was changed.
    Closed {
        /// Why.
        why: String,
    },
}

/// Something to ask the site. The service that sends signs it.
#[derive(Clone, PartialEq, Eq, uniffi::Enum)]
pub enum SiteQuestion {
    /// Which number the journal takes next.
    Look,
    /// An entry of the journal.
    Read {
        /// Its number.
        number: u64,
    },
    /// To take this entry.
    AddEntry {
        /// Its number.
        number: u64,
        /// Its text, which is to be sealed.
        text: String,
    },
    /// A picture.
    GetPicture {
        /// Its checksum.
        name: String,
    },
    /// To take this picture.
    AddPicture {
        /// Its checksum.
        name: String,
        /// The picture.
        picture: Vec<u8>,
    },
}

/// What the site said.
#[derive(Clone, PartialEq, Eq, uniffi::Record)]
pub struct SiteReply {
    /// The status of HTTP.
    pub status: u16,
    /// The content.
    pub body: Vec<u8>,
}

/// What this Mac knows of the site.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct SharesKnown {
    /// Somebody should look through what guests can see, because the shared albums were restored or begun anew.
    pub needs_review: bool,
    /// The site was not asked since then, so guests may see albums that are not here.
    pub is_unsure: bool,
    /// Another Mac has published something there. It can be neither shown nor closed here.
    pub has_others: bool,
}

/// What to do next for the site.
#[derive(Clone, PartialEq, Eq, uniffi::Enum)]
pub enum NextStep {
    /// Ask this, and say what came of it.
    Ask {
        /// The question.
        question: SiteQuestion,
    },
    /// Something waits and can't be done now.
    Wait,
    /// Nothing waits.
    Nothing,
}

/// The shared albums, and the site that plays along in a synthetic library.
pub(crate) struct Sharing {
    albums: Mutex<SharedAlbums>,
    pretended: Option<Mutex<(PretendSite, SimulatedSite)>>,
}

impl Sharing {
    pub(crate) fn pretended() -> Result<Self, FoliumError> {
        let albums = SharedAlbums::in_memory().map_err(refused)?;
        Ok(Self { albums: Mutex::new(albums), pretended: Some(Mutex::default()) })
    }

    pub(crate) fn kept(albums: SharedAlbums) -> Self {
        Self { albums: Mutex::new(albums), pretended: None }
    }

    pub(crate) fn albums(&self) -> MutexGuard<'_, SharedAlbums> {
        self.albums.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn site(&self) -> Option<MutexGuard<'_, (PretendSite, SimulatedSite)>> {
        self.pretended.as_ref().map(|site| site.lock().unwrap_or_else(PoisonError::into_inner))
    }

    fn deliver(&self, request: &SiteRequest) -> Option<SiteAnswer> {
        let (site, behaves) = &mut *self.site()?;
        let (status, body) = match (behaves, request) {
            (SimulatedSite::Offline, _) => return None,
            (SimulatedSite::Refuses, _) => (401, br#"{"refused":"unknown key"}"#.to_vec()),
            (SimulatedSite::RefusesEntries, SiteRequest::AddEntry(..)) => {
                (400, br#"{"refused":"this entry is at fault"}"#.to_vec())
            }
            (_, SiteRequest::Look) => site.look(),
            (_, SiteRequest::Read(number)) => site.read(*number),
            (_, SiteRequest::AddEntry(number, text)) => site.add_entry(*number, text),
            (_, SiteRequest::GetPicture(picture)) => site.picture(&picture.to_string()),
            (_, SiteRequest::AddPicture(picture, bytes)) => {
                site.add_picture(&picture.to_string(), bytes)
            }
        };
        Some(SiteAnswer { status, body })
    }
}

impl From<AlbumState> for SharedState {
    fn from(state: AlbumState) -> Self {
        match state {
            AlbumState::Waiting => Self::Waiting,
            AlbumState::Live => Self::Live,
            AlbumState::Closing => Self::Closing,
            AlbumState::Closed => Self::Closed,
            AlbumState::Stopped => Self::Stopped,
            AlbumState::Stopping => Self::Stopping,
            AlbumState::NeedsApproval => Self::NeedsApproval,
            AlbumState::Unknown => Self::Unknown,
        }
    }
}

impl From<InvitationState> for CodeState {
    fn from(state: InvitationState) -> Self {
        match state {
            InvitationState::Waiting => Self::Waiting,
            InvitationState::Good => Self::Good,
            InvitationState::TakingBack => Self::TakingBack,
            InvitationState::TakenBack => Self::TakenBack,
            InvitationState::NeverSent => Self::NeverSent,
            InvitationState::Unknown => Self::Unknown,
        }
    }
}

/// Why an album cannot have these words, if it cannot. It is said while somebody writes them.
#[uniffi::export]
pub fn why_not_these_words(title: String, introduction: String) -> Option<String> {
    let (title, introduction) = (tidy_title(&title), tidy_introduction(&introduction));
    check_words(&title, &introduction).err().map(|why| match why {
        Unfit::NoTitle => "The album needs a title.".into(),
        why => why.to_string(),
    })
}

fn made(copies: &GuestCopies) -> MadeForGuests {
    let (width, height) = copies.size;
    let (small, large) = (copies.small.to_string(), copies.large.to_string());
    MadeForGuests { id: copies.id, photo: GuestPhoto { width, height, small, large } }
}

impl Folium {
    fn sharing(&self) -> Result<&Sharing, FoliumError> {
        self.sharing.get().ok_or_else(|| refused("Folium cannot share these photos."))
    }
}

#[uniffi::export]
impl Folium {
    /// Whether this Folium has shared albums at all.
    pub fn can_share(&self) -> bool {
        self.sharing.get().is_some()
    }

    /// All albums that are or were shared, the newest first. `now` is in seconds since 1970. With many large albums this takes
    /// a moment, so not on the main thread.
    pub fn shared_albums(&self, now: i64) -> Result<Vec<SharedAlbumInfo>, FoliumError> {
        let Some(sharing) = self.sharing.get() else { return Ok(vec![]) };
        let here = self.engine().catalog().identity().map_err(refused)?;
        let albums = sharing.albums().albums(now).map_err(refused)?;
        let info = |album: folium_catalog::shared::SharedAlbum| {
            let (to_send, sends) = album.to_send.unwrap_or_default();
            SharedAlbumInfo {
                id: album.id,
                state: album.state.into(),
                title: album.title,
                introduction: album.introduction,
                is_erased: album.is_erased,
                cover: count(album.cover),
                photos: album
                    .pictures
                    .iter()
                    .map(|picture| GuestPhoto {
                        width: picture.size.0,
                        height: picture.size.1,
                        small: picture.small.to_string(),
                        large: picture.large.to_string(),
                    })
                    .collect(),
                album: album.from.filter(|(catalog, _)| *catalog == here).and_then(|from| from.1),
                to_send: count(to_send),
                sends: count(sends),
                refused: album.refused,
                codes: album
                    .invitations
                    .into_iter()
                    .map(|invitation| AlbumCode {
                        id: invitation.id,
                        link: invitation
                            .code
                            .as_ref()
                            .map(|code| format!("https://{HOME}/open#{}", code.as_str())),
                        code: invitation.code.map(|code| code.as_str().to_owned()),
                        state: invitation.state.into(),
                    })
                    .collect(),
            }
        };
        Ok(albums.into_iter().map(info).collect())
    }

    /// Whether guests can still see something that was taken back. Folium says so before it quits.
    pub fn can_guests_still_get_in(&self, now: i64) -> Result<bool, FoliumError> {
        let Some(sharing) = self.sharing.get() else { return Ok(false) };
        sharing.albums().can_still_get_in(now).map_err(refused)
    }

    /// Why nothing is sent although something waits.
    pub fn sending_trouble(&self) -> Option<SendingTrouble> {
        self.sharing.get()?.albums().trouble().map(|trouble| match trouble {
            Trouble::NoAnswer => SendingTrouble::NoAnswer,
            Trouble::SiteFails(_) => SendingTrouble::SiteFails,
            Trouble::NotAllowed(why) => SendingTrouble::NotAllowed { why: why.clone() },
            Trouble::SiteForgot => SendingTrouble::SiteForgot,
        })
    }

    /// A picture exactly as guests get it. Nothing if it is not on this Mac or was damaged.
    pub fn guest_picture(&self, name: String) -> Result<Option<Vec<u8>>, FoliumError> {
        let picture: ContentDigest =
            name.parse().map_err(|_| refused("There is no such picture."))?;
        self.sharing()?.albums().guest_picture(picture).map_err(refused)
    }

    /// Those of these photos that guests could get, in the same order. Videos are left out.
    pub fn stills(&self, captures: Vec<i64>) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog().stills(&captures).map_err(refused)
    }

    /// What to make the pictures for guests of a photo from: the version that the Catalog shows, or else the original. If
    /// the original is away, the large preview is good enough, because it is larger than what guests get.
    pub fn guest_source(&self, capture: i64) -> Result<GuestSource, FoliumError> {
        let sharing = self.sharing()?;
        let shown = self.engine().catalog().to_share(capture).map_err(refused)?;
        let Some(shown) = shown else { return Ok(GuestSource::Video) };
        // Of a RAW file whose camera has put only a small picture inside, Folium may have made a sharp one (ADR 031). It is
        // what the large view shows, so guests get the same.
        let sharp = match &shown.from {
            ShareFrom::Original => self.sharp_preview(capture)?,
            _ => None,
        };
        let source = match &shown.from {
            ShareFrom::Original => sharp.as_deref().map_or(shown.original, ContentDigest::of),
            ShareFrom::Version(_, picture) => *picture,
            ShareFrom::Unfinished => return Ok(GuestSource::Unfinished),
        };
        if let Some(copies) = sharing.albums().copies_of(source).map_err(refused)? {
            return Ok(GuestSource::Made { made: made(&copies) });
        }
        let source = source.to_string();
        if let ShareFrom::Version(finished, _) = &shown.from {
            // Without it the original would stand for something that somebody has edited away.
            return Ok(self.read_finished(finished).map_or(GuestSource::Unfinished, |image| {
                GuestSource::Image { source, image, is_inside: false }
            }));
        }
        if let Some(image) = sharp {
            return Ok(GuestSource::Image { source, image, is_inside: false });
        }
        let original = self.read_original(capture)?;
        if let Original::Read { image, is_inside, .. } = original {
            return Ok(GuestSource::Image { source, image, is_inside });
        }
        Ok(match self.preview(capture)? {
            Some(image) => GuestSource::Image { source, image, is_inside: false },
            None if original == Original::NoDrive => GuestSource::NoDrive,
            None => GuestSource::Unreadable,
        })
    }

    /// Keeps two pictures for guests that were made from that source. Everything but the picture itself is left out.
    pub fn keep_for_guests(
        &self,
        source: String,
        small: Vec<u8>,
        large: Vec<u8>,
    ) -> Result<MadeForGuests, FoliumError> {
        let source: ContentDigest =
            source.parse().map_err(|_| refused("There is no such picture."))?;
        let kept = self.sharing()?.albums().keep_copies(source, &small, &large);
        kept.map(|copies| made(&copies)).map_err(refused)
    }

    /// Approves exactly these pictures and words for everybody with a code, and lets them go to the site. Without `shared`
    /// it becomes a new shared album. Returns which one it is.
    pub fn approve_album(
        &self,
        shared: Option<i64>,
        album: ApprovedAlbum,
    ) -> Result<i64, FoliumError> {
        let sharing = self.sharing()?;
        let mut photos = Vec::with_capacity(album.photos.len());
        let catalog = {
            let engine = self.engine();
            for photo in &album.photos {
                let shown = engine.catalog().to_share(photo.capture).map_err(refused)?;
                let shown =
                    shown.ok_or_else(|| refused("A photo is not in the library any more."))?;
                photos.push(DraftPhoto { original: shown.original, copies: photo.made });
            }
            engine.catalog().identity().map_err(refused)?
        };
        let draft = Draft {
            title: album.title,
            introduction: album.introduction,
            photos,
            cover: album.cover as usize,
            catalog,
            collection: album.album,
        };
        sharing.albums().approve(shared, &draft).map_err(refused)
    }

    /// Approves once more exactly what was approved last, such as after the album was closed. It needs new codes.
    pub fn approve_album_again(&self, shared: i64) -> Result<(), FoliumError> {
        self.sharing()?.albums().approve_again(shared).map_err(refused)
    }

    /// Makes a new code for an album. `chance` is 64 random bytes.
    pub fn invite_guests(&self, shared: i64, chance: Vec<u8>) -> Result<String, FoliumError> {
        let chance: [u8; InviteCode::CHANCE] =
            chance.try_into().map_err(|_| refused("A code needs more chance."))?;
        let code = self.sharing()?.albums().invite(shared, &chance).map_err(refused)?;
        Ok(code.as_str().to_owned())
    }

    /// Holds back an edition that is not live yet. Returns whether there was one.
    pub fn stop_sharing(&self, shared: i64) -> Result<bool, FoliumError> {
        self.sharing()?.albums().stop(shared).map_err(refused)
    }

    /// Closes an album for everybody.
    pub fn close_shared_album(&self, shared: i64) -> Result<(), FoliumError> {
        self.sharing()?.albums().close(shared).map_err(refused)
    }

    /// Erases every title and introduction of an album that nobody can see any more, on this Mac. Its photos and pictures
    /// stay. Older recovery points and the site keep the words.
    pub fn erase_words(&self, shared: i64, now: i64) -> Result<(), FoliumError> {
        self.sharing()?.albums().erase_words(shared, now).map_err(refused)
    }

    /// Takes one code back for good.
    pub fn revoke_code(&self, code: i64) -> Result<(), FoliumError> {
        self.sharing()?.albums().revoke(code).map_err(refused)
    }

    /// Whether each request has to be taken to the real site, with [`Folium::next_for_site`]. Otherwise one plays along.
    pub fn has_real_site(&self) -> bool {
        self.sharing.get().is_some_and(|sharing| sharing.pretended.is_none())
    }

    /// What to ask the real site next. Only one question is under way at a time.
    pub fn next_for_site(&self) -> Result<NextStep, FoliumError> {
        let Some(sharing) = self.sharing.get().filter(|s| s.pretended.is_none()) else {
            return Ok(NextStep::Nothing);
        };
        let mut albums = sharing.albums();
        let question = match albums.next_request().map_err(refused)? {
            None if albums.trouble().is_some() => return Ok(NextStep::Wait),
            None => return Ok(NextStep::Nothing),
            Some(SiteRequest::Look) => SiteQuestion::Look,
            Some(SiteRequest::Read(number)) => SiteQuestion::Read { number },
            Some(SiteRequest::AddEntry(number, text)) => SiteQuestion::AddEntry { number, text },
            Some(SiteRequest::GetPicture(picture)) => {
                SiteQuestion::GetPicture { name: picture.to_string() }
            }
            Some(SiteRequest::AddPicture(picture, bytes)) => {
                SiteQuestion::AddPicture { name: picture.to_string(), picture: bytes }
            }
        };
        Ok(NextStep::Ask { question })
    }

    /// Takes in what the site said to the last question, or that nothing came back.
    pub fn site_replied(&self, reply: Option<SiteReply>) -> Result<Sending, FoliumError> {
        let answer = reply.map(|reply| SiteAnswer { status: reply.status, body: reply.body });
        Ok(match self.sharing()?.albums().answered(answer).map_err(refused)? {
            Then::GoOn => Sending::GoesOn,
            Then::Wait => Sending::Waits,
        })
    }

    /// What this Mac knows of the site.
    pub fn shares_known(&self) -> Result<SharesKnown, FoliumError> {
        let Some(sharing) = self.sharing.get() else { return Ok(SharesKnown::default()) };
        let albums = sharing.albums();
        Ok(SharesKnown {
            needs_review: albums.needs_review().map_err(refused)?,
            is_unsure: albums.is_unsure().map_err(refused)?,
            has_others: albums.has_others().map_err(refused)?,
        })
    }

    /// Somebody has looked through it.
    pub fn shares_were_reviewed(&self) -> Result<(), FoliumError> {
        self.sharing()?.albums().note_review().map_err(refused)
    }

    /// Does the next thing that waits for the pretended site. Call it away from the main thread, and again until there is nothing to do.
    pub fn send_shared(&self) -> Result<Sending, FoliumError> {
        let Some(sharing) = self.sharing.get().filter(|s| s.pretended.is_some()) else {
            return Ok(Sending::Nothing);
        };
        let request = sharing.albums().next_request().map_err(refused)?;
        let Some(request) = request else {
            let is_stuck = sharing.albums().trouble().is_some();
            return Ok(if is_stuck { Sending::Waits } else { Sending::Nothing });
        };
        let answer = sharing.deliver(&request);
        Ok(match sharing.albums().answered(answer).map_err(refused)? {
            Then::GoOn => Sending::GoesOn,
            Then::Wait => Sending::Waits,
        })
    }

    /// Asks the site anew, such as when somebody wants to try again.
    pub fn look_at_site_again(&self) {
        if let Some(sharing) = self.sharing.get() {
            sharing.albums().look_again();
        }
    }

    /// Synthetic: how the site behaves from now on.
    pub fn simulate_site(&self, site: SimulatedSite) {
        if let Some(mut pretended) = self.sharing.get().and_then(Sharing::site) {
            pretended.1 = site;
        }
    }

    /// Synthetic: the title of the album that a guest sees with this code now.
    pub fn simulated_guest_sees(&self, code: String) -> Option<String> {
        self.sharing.get()?.site()?.0.sees(&InviteCode::known(code))
    }
}
