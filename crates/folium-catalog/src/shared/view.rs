//! What the page *Shared* says about each album.

use super::*;

/// The site asks its store again at least every five seconds. After twice that, no guest gets in any more.
const SETTLED: i64 = 10;

/// Where an album stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AlbumState {
    /// Approved, and not at the site yet.
    Waiting,
    /// Guests with a code see it.
    Live,
    /// Somebody has closed it, and guests can still get in.
    Closing,
    /// Nobody gets in.
    Closed,
    /// It was stopped before it was live.
    Stopped,
    /// It was stopped, and nobody knows yet whether that was in time.
    Stopping,
    /// It waited when this file was restored, so somebody has to approve it again. Until the site was asked, guests may
    /// see it all the same.
    NeedsApproval,
    /// Guests may see the album, and it can be closed. The site was told something that this Folium does not know, such as
    /// by a newer one, or this file was restored and the site was not asked yet.
    Unknown,
}

/// Where an invitation stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InvitationState {
    /// The site does not know it yet.
    Waiting,
    /// Its code opens the album.
    Good,
    /// It was taken back, and its code can still open the album.
    TakingBack,
    /// It was taken back, and its code opens nothing.
    TakenBack,
    /// Its code never opened anything, because the album was stopped, or this file was restored or lost its codes first.
    NeverSent,
    /// This file was restored, and the site was not asked yet. So its code may open the album.
    Unknown,
}

/// A photo as guests get it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedPicture {
    /// The file that the photo is, if it was shared with this file of shared albums.
    pub original: Option<ContentDigest>,
    /// Width and height of the large picture.
    pub size: (u32, u32),
    /// The one for the wall.
    pub small: ContentDigest,
    /// The one that fills the screen.
    pub large: ContentDigest,
}

/// Somebody who may see an album.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedInvitation {
    /// Its number here.
    pub id: i64,
    /// Its code, unless the file with the codes was lost.
    pub code: Option<InviteCode>,
    /// Where it stands.
    pub state: InvitationState,
}

/// An album that is or was shared.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedAlbum {
    /// Its number here.
    pub id: i64,
    /// The end of its address at the site.
    pub address: String,
    /// Where it stands.
    pub state: AlbumState,
    /// The title that guests see. If they see nothing, it is the last one that was approved. So are the others.
    pub title: String,
    /// The introduction.
    pub introduction: String,
    /// Whether somebody has erased both.
    pub is_erased: bool,
    /// Which of the pictures is at the top.
    pub cover: usize,
    /// The photos in their order.
    pub pictures: Vec<SharedPicture>,
    /// The catalog that they are from, and the album or Smart Album there that was shared, if it was one. Nothing for an
    /// edition that was read from the site.
    pub from: Option<(String, Option<i64>)>,
    /// How many pictures the site still needs before a waiting edition can go live, and of how many.
    pub to_send: Option<(usize, usize)>,
    /// Why the site did not take the last thing that was asked for.
    pub refused: Option<String>,
    /// The newest first.
    pub invitations: Vec<SharedInvitation>,
}

impl SharedAlbums {
    /// All albums, the newest first. `now` is in seconds since 1970.
    pub fn albums(&self, now: i64) -> Result<Vec<SharedAlbum>> {
        let albums: Vec<(i64, String)> = self.all(
            "SELECT id, address FROM albums a WHERE EXISTS (SELECT 1 FROM editions e WHERE e.album_id = a.id)
             ORDER BY id DESC",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        albums.into_iter().map(|(id, address)| self.album(id, address, now)).collect()
    }

    /// Whether something was taken back that guests can still see. Folium says so before it quits.
    pub fn can_still_get_in(&self, now: i64) -> Result<bool> {
        Ok(self.albums(now)?.iter().any(|album| {
            album.state == AlbumState::Closing
                || album.invitations.iter().any(|i| i.state == InvitationState::TakingBack)
        }))
    }

    fn album(&self, id: i64, address: String, now: i64) -> Result<SharedAlbum> {
        let state = self.album_state(id, now)?;
        let waits = format!("l.album_id = ?1 AND l.kind = 'live' AND {WAITS}");
        let waiting: Option<i64> =
            self.maybe(&format!("SELECT edition_id FROM line l WHERE {waits}"), [id])?;
        let live = "SELECT l.edition_id FROM journal j JOIN line l ON l.id = j.line_id
             WHERE j.album_id = ?1 AND j.kind = 'live' ORDER BY j.number DESC LIMIT 1";
        let live = match state {
            AlbumState::Live | AlbumState::Closing | AlbumState::Stopping => {
                self.maybe(live, [id])?
            }
            _ => None,
        };
        let shown = match live {
            Some(edition) => edition,
            None => self.one("SELECT max(id) FROM editions WHERE album_id = ?1", [id])?,
        };
        let edition = self.edition(shown)?;
        let pictures = self.all(
            "SELECT (SELECT o.original FROM origins o WHERE o.photo_id = p.id ORDER BY o.id DESC LIMIT 1),
                 e.width, e.height, e.small, e.large FROM edition_photos e
             JOIN photos p ON p.id = e.photo_id WHERE e.edition_id = ?1 ORDER BY e.place",
            [shown],
            |r| {
                Ok(SharedPicture {
                    original: r.get::<_, Option<String>>(0)?.and_then(|text| text.parse().ok()),
                    size: (r.get(1)?, r.get(2)?),
                    small: digest(r, 3)?,
                    large: digest(r, 4)?,
                })
            },
        )?;
        let from = self.maybe_row(
            "SELECT catalog, collection FROM editions WHERE id = ?1 AND catalog IS NOT NULL",
            [shown],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let to_send = waiting.map(|waiting| self.to_send(waiting)).transpose()?;
        let refused = self.all(
            &format!(
                "SELECT l.id FROM line l WHERE l.album_id = ?1 AND {WAITS} ORDER BY l.id DESC"
            ),
            [id],
            |r| r.get::<_, i64>(0),
        )?;
        let refused = refused.iter().find_map(|line| self.session.refused.get(line)).cloned();
        let invitations: Vec<(i64, Option<String>)> = self.all(
            "SELECT i.id, c.code FROM invitations i LEFT JOIN codes.codes c ON c.invitation = i.address
             WHERE i.album_id = ?1 ORDER BY i.id DESC",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let invitations = invitations.into_iter().map(|(invitation, code)| {
            Ok(SharedInvitation {
                id: invitation,
                code: code.map(InviteCode::known),
                state: self.invitation_state(id, invitation, now)?,
            })
        });
        Ok(SharedAlbum {
            id,
            address,
            state,
            cover: edition.photos.iter().position(|p| p.address == edition.cover).unwrap_or(0),
            title: edition.title,
            introduction: edition.introduction,
            is_erased: self.is_erased(shown)?,
            pictures,
            from,
            to_send,
            refused,
            invitations: invitations.collect::<Result<_>>()?,
        })
    }

    pub(super) fn album_state(&self, album: i64, now: i64) -> Result<AlbumState> {
        let last = self.last_said(album)?;
        let is_closing = self.is_closing(album)?;
        // An edition that was sent and never answered can be there all the same.
        let may_be_live = self.exists(
            "SELECT 1 FROM attempts a JOIN line l ON l.id = a.line_id WHERE l.album_id = ?1
             AND l.kind = 'live' AND a.id NOT IN (SELECT attempt_id FROM outcomes)
             AND EXISTS (SELECT 1 FROM ended e WHERE e.line_id = l.id AND e.why <> 'replaced')",
            [album],
        )?;
        match last.as_ref().map(|(kind, _)| kind.as_str()) {
            Some("live" | "unknown") if is_closing => return Ok(AlbumState::Closing),
            Some("unknown") => return Ok(AlbumState::Unknown),
            Some("live") if may_be_live => return Ok(AlbumState::Stopping),
            Some("live") => return Ok(AlbumState::Live),
            _ => {}
        }
        let is_recent = last.is_some_and(|(_, known)| now <= known + SETTLED);
        let is_unsure = self.is_unsure()?;
        if is_recent || is_closing && (may_be_live || is_unsure) {
            return Ok(AlbumState::Closing);
        }
        let end: Option<String> = self.maybe_row(
            "SELECT coalesce(e.why, 'waits') FROM line l LEFT JOIN ended e ON e.line_id = l.id
             WHERE l.album_id = ?1 AND l.kind = 'live'
             AND NOT EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id) ORDER BY l.id DESC LIMIT 1",
            [album],
            |r| r.get(0),
        )?;
        // It was live after that, or somebody has closed it since.
        let went_on = self.exists(
            "SELECT 1 FROM line l WHERE l.album_id = ?1 AND l.id > (SELECT max(o.id) FROM line o
                 WHERE o.album_id = ?1 AND o.kind = 'live'
                 AND NOT EXISTS (SELECT 1 FROM journal k WHERE k.line_id = o.id))
             AND (l.kind = 'closed' OR l.kind = 'live'
                 AND EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id))",
            [album],
        )?;
        Ok(match end.as_deref() {
            Some("waits") => AlbumState::Waiting,
            Some("restored") if !(went_on || is_closing) => AlbumState::NeedsApproval,
            _ if is_unsure => AlbumState::Unknown,
            _ if went_on || is_closing => AlbumState::Closed,
            Some("stopped") if may_be_live => AlbumState::Stopping,
            Some("stopped") => AlbumState::Stopped,
            _ => AlbumState::Closed,
        })
    }

    fn invitation_state(&self, album: i64, invitation: i64, now: i64) -> Result<InvitationState> {
        let is_revoking = self.is_closing(album)?
            || self.exists(
                &format!(
                    "SELECT 1 FROM line l WHERE l.invitation_id = ?1 AND l.kind = 'revoked' AND {WAITS}"
                ),
                [invitation],
            )?;
        if self.opens(invitation)? {
            let state =
                if is_revoking { InvitationState::TakingBack } else { InvitationState::Good };
            return Ok(state);
        }
        let line = format!(
            "SELECT EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id), ({WAITS}),
                 (SELECT e.why FROM ended e WHERE e.line_id = l.id),
                 EXISTS (SELECT 1 FROM attempts a WHERE a.line_id = l.id
                     AND a.id NOT IN (SELECT attempt_id FROM outcomes))
             FROM line l WHERE l.invitation_id = ?1 AND l.kind = 'invited' ORDER BY l.id DESC LIMIT 1"
        );
        let (arrived, waits, why, is_open): (bool, bool, Option<String>, bool) = self
            .maybe_row(&line, [invitation], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?
            .unwrap_or_default();
        if waits {
            return Ok(InvitationState::Waiting);
        }
        // What the site is known to have ended never becomes good again.
        if !arrived && self.is_unsure()? {
            // If it was taken back, that goes to the site as soon as it is asked.
            let state =
                if is_revoking { InvitationState::TakingBack } else { InvitationState::Unknown };
            return Ok(state);
        }
        let ended: Option<i64> = self.one(
            "SELECT max(j.known_at) FROM journal j LEFT JOIN line l ON l.id = j.line_id
             WHERE j.kind = 'closed' AND j.album_id = ?1 OR j.kind = 'revoked' AND l.invitation_id = ?2",
            [album, invitation],
        )?;
        let is_recent = arrived && ended.is_some_and(|known| now <= known + SETTLED);
        Ok(if is_open || is_recent {
            InvitationState::TakingBack
        } else if arrived || why.is_none_or(|why| why == "taken back") {
            InvitationState::TakenBack
        } else {
            InvitationState::NeverSent
        })
    }

    /// Whether the words of an edition were erased.
    pub(super) fn is_erased(&self, edition: i64) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM words WHERE edition_id = ?1 AND erased_at IS NOT NULL",
            [edition],
        )
    }

    fn to_send(&self, edition: i64) -> Result<(usize, usize)> {
        self.maybe_row(
            "SELECT count(*) - count(u.sha256), count(*) FROM (
                 SELECT small AS picture FROM edition_photos WHERE edition_id = ?1
                 UNION SELECT large FROM edition_photos WHERE edition_id = ?1)
             LEFT JOIN uploads u ON u.sha256 = picture",
            [edition],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .map(Option::unwrap_or_default)
    }
}
