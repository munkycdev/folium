//! What waits for the site, one request after another. Whatever takes something back goes first.

use super::*;
use folium_domain::{Entry, Said, unsealed};
use rusqlite::types::Value;
use std::collections::{BTreeMap, BTreeSet};

/// What stands in the place of an entry that this Mac has not signed. The part that sends puts it there.
pub const OF_ANOTHER_MAC: &[u8] = b"folium-entry-of-another-key";

/// Something to ask the site. Whoever sends it signs it, and seals the text of an entry.
#[derive(Clone, PartialEq, Eq)]
pub enum SiteRequest {
    /// `GET /publish/journal`: which number is next.
    Look,
    /// `GET /publish/journal/{number}`.
    Read(u64),
    /// `PUT /publish/journal/{number}` with this text, sealed.
    AddEntry(u64, String),
    /// `GET /publish/pictures/{checksum}`.
    GetPicture(ContentDigest),
    /// `PUT /publish/pictures/{checksum}` with these bytes.
    AddPicture(ContentDigest, Vec<u8>),
}

/// An entry can hold the checksum of a code, and a picture is long. A report gets neither.
impl fmt::Debug for SiteRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Look => f.write_str("Look"),
            Self::Read(number) => write!(f, "Read({number})"),
            Self::AddEntry(number, _) => write!(f, "AddEntry({number})"),
            Self::GetPicture(picture) => write!(f, "GetPicture({picture})"),
            Self::AddPicture(picture, _) => write!(f, "AddPicture({picture})"),
        }
    }
}

/// What the site said.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SiteAnswer {
    /// The status of HTTP.
    pub status: u16,
    /// The content.
    pub body: Vec<u8>,
}

/// When to ask for the next request.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Then {
    /// At once.
    GoOn,
    /// After a while, longer each time.
    Wait,
}

/// Why nothing is sent although something waits.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Trouble {
    /// The site cannot be reached.
    NoAnswer,
    /// The site has a fault of its own. The number is its status.
    SiteFails(u16),
    /// The site does not take requests from this Mac, and says why.
    NotAllowed(String),
    /// The site knows less than it did. Somebody has to look at it before anything is added.
    SiteForgot,
}

/// What is known of the site since the shared albums were opened.
#[derive(Default)]
pub(super) struct Session {
    /// The number that the journal takes next. Nothing is sent without it.
    next: Option<u64>,
    /// Look at the site although nothing waits.
    looks: bool,
    asked: Option<Asked>,
    pub(super) trouble: Option<Trouble>,
    /// What the site would not take, and why. It is tried again in the next session.
    pub(super) refused: BTreeMap<i64, String>,
    /// Pictures that the site said it does not have although it took them, and those that were sent again for that.
    lost: BTreeSet<ContentDigest>,
    sent_again: BTreeSet<ContentDigest>,
    /// Pictures of live albums that are not on this Mac, once that was looked at.
    missing: Option<Vec<ContentDigest>>,
    has_conflict: bool,
}

struct Asked {
    request: SiteRequest,
    /// The entry of the line that it is for, and its attempt.
    line: Option<i64>,
    attempt: Option<i64>,
}

impl Session {
    /// Something new waits, so what did not go before gets another chance.
    pub(super) fn was_asked(&mut self) {
        self.refused.clear();
    }
}

/// An entry of the line.
struct Waiting {
    id: i64,
    album: i64,
    kind: String,
    edition: Option<i64>,
    invitation: Option<i64>,
}

impl SharedAlbums {
    /// Asks the site anew what it knows, such as when the app starts or somebody wants to try again.
    pub fn look_again(&mut self) {
        self.session = Session { looks: true, ..Session::default() };
    }

    /// Why nothing is sent although something waits.
    #[must_use]
    pub fn trouble(&self) -> Option<&Trouble> {
        self.session.trouble.as_ref()
    }

    /// The next thing to ask the site, or nothing if there is nothing to do. Only one is under way at a time.
    pub fn next_request(&mut self) -> Result<Option<SiteRequest>> {
        if self.session.asked.take().is_some_and(|asked| asked.attempt.is_some()) {
            // Nobody knows what became of it.
            self.session.next = None;
        }
        let is_open = self.exists(
            "SELECT 1 FROM attempts WHERE id NOT IN (SELECT attempt_id FROM outcomes)",
            [],
        )?;
        let waits = self.exists(&format!("SELECT 1 FROM line l WHERE {WAITS}"), [])?;
        if self.session.trouble == Some(Trouble::SiteForgot) {
            return Ok(None);
        }
        if !(self.session.looks || waits || is_open) {
            // Whatever it was, nothing waits for it any more.
            self.session.trouble = None;
            return Ok(None);
        }
        let Some(next) = self.session.next else { return self.ask(SiteRequest::Look, None, None) };
        // The site is right. Everything that it knows is read before anything is added.
        let known = self.known()?;
        if known + 1 < next {
            return self.ask(SiteRequest::Read(known + 1), None, None);
        }
        if known + 1 > next {
            self.session.trouble = Some(Trouble::SiteForgot);
            return Ok(None);
        }
        self.note_look()?;
        for waiting in self.waiting()? {
            if !self.session.refused.contains_key(&waiting.id)
                && let Some((request, attempt)) = self.request_for(&waiting, next)?
            {
                return self.ask(request, Some(waiting.id), attempt);
            }
        }
        if self.session.missing.is_none() {
            self.session.missing = Some(self.missing()?);
        }
        if let Some(picture) = self.session.missing.as_ref().and_then(|m| m.last()).copied() {
            return self.ask(SiteRequest::GetPicture(picture), None, None);
        }
        self.session.looks = false;
        Ok(None)
    }

    /// Takes in what the site said to the last request, or that it said nothing.
    pub fn answered(&mut self, answer: Option<SiteAnswer>) -> Result<Then> {
        let Some(asked) = self.session.asked.take() else { return Ok(Then::Wait) };
        if asked.attempt.is_some() {
            // The site is asked first what became of it, unless it says that now.
            self.session.next = None;
        }
        let taken = self.take_in(&asked, answer.as_ref());
        if taken.is_err() {
            self.session.next = None;
        }
        taken
    }

    fn take_in(&mut self, asked: &Asked, answer: Option<&SiteAnswer>) -> Result<Then> {
        let Some(SiteAnswer { status, body }) = answer else {
            return Ok(self.wait_for(Trouble::NoAnswer));
        };
        match (&asked.request, status) {
            (_, 401) => {
                return Ok(self.wait_for(Trouble::NotAllowed(
                    self.refusal(body).unwrap_or_else(|| "it gives no reason".into()),
                )));
            }
            (SiteRequest::Look, 200) => {
                let next = self.json(body, "$.next")?.and_then(|n| u64::try_from(n).ok());
                let Some(next) = next.filter(|next| *next > 0) else {
                    return Ok(self.wait_for(Trouble::SiteFails(200)));
                };
                // An attempt with a number that is still free did not arrive.
                self.run(
                    "INSERT INTO outcomes (attempt_id, arrived) SELECT id, 0 FROM attempts
                     WHERE number >= ?1 AND id NOT IN (SELECT attempt_id FROM outcomes)",
                    [next],
                )?;
                self.session.next = Some(next);
            }
            // Something else than the site can answer with 200, such as the page of a hotel.
            (SiteRequest::Read(number), 200) if body.starts_with(b"folium-entry-") => {
                self.learn(*number, body)?;
            }
            (SiteRequest::AddEntry(number, _), 200 | 201)
                if self.json(body, "$.next")?.is_some_and(|next| next > *number as i64) =>
            {
                let tx = self.db.unchecked_transaction().map_err(failed)?;
                let line = asked.line.ok_or_else(|| failed("an entry belongs to nothing"))?;
                self.note_arrival(*number, line)?;
                tx.commit().map_err(failed)?;
                self.session.next = Some(number + 1);
                self.session.has_conflict = false;
            }
            (SiteRequest::AddEntry(..), 409) => {
                // Something else has this number. The journal says what, and that settles this attempt.
                self.session.trouble = None;
                let is_second = std::mem::replace(&mut self.session.has_conflict, true);
                return Ok(if is_second { Then::Wait } else { Then::GoOn });
            }
            (SiteRequest::AddPicture(picture, _), 200 | 201) => {
                self.note_upload(*picture)?;
                if self.session.lost.remove(picture) {
                    self.session.sent_again.insert(*picture);
                }
            }
            (SiteRequest::GetPicture(picture), 200) => {
                let whole = GuestPicture::whole(body.clone());
                if let Some(whole) = whole.ok().filter(|p| ContentDigest::of(p.bytes()) == *picture)
                {
                    self.keep(&whole)?;
                }
                self.session.missing.as_mut().map(Vec::pop);
            }
            (SiteRequest::GetPicture(_), 404) => {
                self.session.missing.as_mut().map(Vec::pop);
            }
            (SiteRequest::AddEntry(..) | SiteRequest::AddPicture(..), 400 | 413)
                if let Some(reason) = self.refusal(body) =>
            {
                if let Some(attempt) = asked.attempt {
                    self.run(
                        "INSERT INTO outcomes (attempt_id, arrived) VALUES (?1, 0)",
                        [attempt],
                    )?;
                }
                // It took this picture once. So it gets it once more before somebody hears of it.
                let named = reason
                    .split_whitespace()
                    .find_map(|word| word.parse::<ContentDigest>().ok())
                    .filter(|_| reason.ends_with("is not there"));
                let is_ours = match (named, asked.line) {
                    (Some(picture), Some(line)) => self.exists(
                        "SELECT 1 FROM line l JOIN edition_photos e ON e.edition_id = l.edition_id
                         WHERE l.id = ?1 AND ?2 IN (e.small, e.large)",
                        params![line, picture.to_string()],
                    )?,
                    _ => false,
                };
                match named.filter(|_| is_ours) {
                    Some(picture) if !self.session.sent_again.contains(&picture) => {
                        self.session.lost.insert(picture);
                    }
                    _ => drop(asked.line.map(|line| self.session.refused.insert(line, reason))),
                }
            }
            (_, status) => return Ok(self.wait_for(Trouble::SiteFails(*status))),
        }
        self.session.trouble = None;
        Ok(Then::GoOn)
    }

    fn wait_for(&mut self, trouble: Trouble) -> Then {
        self.session.trouble = Some(trouble);
        Then::Wait
    }

    fn ask(
        &mut self,
        request: SiteRequest,
        line: Option<i64>,
        attempt: Option<i64>,
    ) -> Result<Option<SiteRequest>> {
        self.session.asked = Some(Asked { request: request.clone(), line, attempt });
        Ok(Some(request))
    }

    /// The last number that is known.
    fn known(&self) -> Result<u64> {
        self.one("SELECT coalesce(max(number), 0) FROM journal", [])
    }

    /// Everything that waits, in the order in which it is sent.
    fn waiting(&self) -> Result<Vec<Waiting>> {
        self.all(
            &format!(
                "SELECT l.id, l.album_id, l.kind, l.edition_id, l.invitation_id FROM line l
                 WHERE {WAITS}
                 ORDER BY CASE l.kind WHEN 'live' THEN 1 WHEN 'invited' THEN 2 ELSE 0 END, l.id"
            ),
            [],
            |r| {
                Ok(Waiting {
                    id: r.get(0)?,
                    album: r.get(1)?,
                    kind: r.get(2)?,
                    edition: r.get(3)?,
                    invitation: r.get(4)?,
                })
            },
        )
    }

    /// What to send for an entry of the line. Nothing if it has to wait for another one, or if there is no need for it any more.
    fn request_for(
        &mut self,
        waiting: &Waiting,
        number: u64,
    ) -> Result<Option<(SiteRequest, Option<i64>)>> {
        let last = self.last_said(waiting.album)?.map(|(kind, _)| kind);
        let is_live = last.as_deref() == Some("live");
        let said = match (waiting.kind.as_str(), waiting.edition, waiting.invitation) {
            // An album that is shut because of an entry that this Folium does not know can still be closed.
            ("closed", ..) if is_live || last.as_deref() == Some("unknown") => Said::Closed,
            ("revoked", _, Some(invitation)) if self.opens(invitation)? => {
                Said::Revoked { invitation: self.address(invitation)? }
            }
            ("live", Some(edition), _) => {
                if let Some(picture) = self.unsent(edition)? {
                    let bytes = self.guest_picture(picture)?;
                    let Some(bytes) = bytes.filter(|b| GuestPicture::whole(b.clone()).is_ok())
                    else {
                        let why = "a picture for guests is missing or damaged on this Mac";
                        self.session.refused.insert(waiting.id, why.into());
                        return Ok(None);
                    };
                    return Ok(Some((SiteRequest::AddPicture(picture, bytes), None)));
                }
                Said::Live(self.edition(edition)?)
            }
            ("invited", _, Some(invitation)) if is_live => {
                let invitation = self.address(invitation)?;
                let code: Option<String> = self
                    .maybe("SELECT hash FROM codes.codes WHERE invitation = ?1", [&invitation])?;
                let Some(code) = code.and_then(|code| code.parse().ok()) else {
                    self.end("l.id = ?1", [waiting.id], "code lost")?;
                    return Ok(None);
                };
                Said::Invited { invitation, code }
            }
            // It waits until the album is live.
            ("invited", ..)
                if self.exists(
                    &format!(
                        "SELECT 1 FROM line l WHERE l.album_id = ?1 AND l.kind = 'live' AND {WAITS}"
                    ),
                    [waiting.album],
                )? =>
            {
                return Ok(None);
            }
            _ => {
                self.end("l.id = ?1", [waiting.id], "needless")?;
                return Ok(None);
            }
        };
        let album = self.one("SELECT address FROM albums WHERE id = ?1", [waiting.album])?;
        let text = Entry { number, album, said }.to_text();
        // This is written down before it is sent. If the Mac fails now, the journal of the site says what became of it.
        self.run(
            "INSERT INTO attempts (line_id, number) VALUES (?1, ?2)",
            params![waiting.id, number],
        )?;
        Ok(Some((SiteRequest::AddEntry(number, text), Some(self.db.last_insert_rowid()))))
    }

    /// Whether an invitation is good for all that is known of the site.
    pub(super) fn opens(&self, invitation: i64) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM journal i JOIN line l ON l.id = i.line_id
             WHERE l.invitation_id = ?1 AND i.kind = 'invited' AND NOT EXISTS (
                 SELECT 1 FROM journal t LEFT JOIN line o ON o.id = t.line_id
                 WHERE t.number > i.number AND (t.kind = 'closed' AND t.album_id = i.album_id
                     OR t.kind = 'revoked' AND o.invitation_id = ?1))",
            [invitation],
        )
    }

    fn address(&self, invitation: i64) -> Result<String> {
        self.one("SELECT address FROM invitations WHERE id = ?1", [invitation])
    }

    /// A picture of an edition that the site does not have yet.
    fn unsent(&self, edition: i64) -> Result<Option<ContentDigest>> {
        for picture in &self.session.lost {
            if self.exists(
                "SELECT 1 FROM edition_photos WHERE edition_id = ?1 AND ?2 IN (small, large)",
                params![edition, picture.to_string()],
            )? {
                return Ok(Some(*picture));
            }
        }
        self.maybe_row(
            "SELECT CASE WHEN small IN (SELECT sha256 FROM uploads) THEN large ELSE small END
             FROM edition_photos WHERE edition_id = ?1
             AND (small NOT IN (SELECT sha256 FROM uploads)
                 OR large NOT IN (SELECT sha256 FROM uploads)) ORDER BY place LIMIT 1",
            [edition],
            |r| digest(r, 0),
        )
    }

    fn note_upload(&self, picture: ContentDigest) -> Result<()> {
        self.run(
            "INSERT INTO uploads (sha256) VALUES (?1) ON CONFLICT DO NOTHING",
            [picture.to_string()],
        )
        .map(drop)
    }

    /// The site has this entry of the line under this number.
    fn note_arrival(&self, number: u64, line: i64) -> Result<()> {
        self.run(
            "INSERT INTO journal (number, line_id, album_id, kind)
             SELECT ?1, id, album_id, kind FROM line WHERE id = ?2",
            params![number, line],
        )?;
        self.settle(number, Some(line))
    }

    /// The journal says what has this number, so it is known which attempts arrived.
    fn settle(&self, number: u64, line: Option<i64>) -> Result<()> {
        self.run(
            "INSERT INTO outcomes (attempt_id, arrived)
             SELECT id, line_id IS ?2 FROM attempts WHERE number = ?1
             AND id NOT IN (SELECT attempt_id FROM outcomes)",
            params![number, line],
        )
        .map(drop)
    }

    /// Takes in an entry that the site has and this file does not know to be there. It can be one of its own whose answer was
    /// lost, or one from before a restore, or from another Mac.
    fn learn(&mut self, number: u64, seal: &[u8]) -> Result<()> {
        let read = std::str::from_utf8(seal).ok().and_then(unsealed);
        let read = read.map(|text| self.read_entry(&text, number)).transpose()?.flatten();
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        let Some((address, said)) = read else {
            // The site passes over what it can't read, and so does this.
            let kind = if seal == OF_ANOTHER_MAC { "foreign" } else { "unreadable" };
            self.run("INSERT INTO journal (number, kind) VALUES (?1, ?2)", params![number, kind])?;
            self.settle(number, None)?;
            return tx.commit().map_err(failed);
        };
        self.run(
            "INSERT INTO albums (address) VALUES (?1) ON CONFLICT (address) DO NOTHING",
            [&address],
        )?;
        let album = self.one("SELECT id FROM albums WHERE address = ?1", [&address])?;
        // A photo that is in another album already would be in both. Folium never writes that.
        let is_mixed = |edition: &Edition| -> Result<bool> {
            for photo in &edition.photos {
                let elsewhere = "SELECT 1 FROM photos WHERE address = ?1 AND album_id <> ?2";
                if self.exists(elsewhere, params![photo.address, album])? {
                    return Ok(true);
                }
            }
            Ok(false)
        };
        let said = match said {
            Some(Said::Live(edition)) if is_mixed(&edition)? => None,
            said => said,
        };
        let Some(said) = said else {
            // The site keeps an album shut if it does not know what was said about it.
            self.run(
                "INSERT INTO journal (number, album_id, kind) VALUES (?1, ?2, 'unknown')",
                params![number, album],
            )?;
            self.settle(number, None)?;
            self.note_older()?;
            return tx.commit().map_err(failed);
        };
        if let Said::Live(edition) = &said {
            for photo in &edition.photos {
                self.note_upload(photo.small)?;
                self.note_upload(photo.large)?;
            }
        }
        match self.own(album, number, &said)? {
            Some(line) => {
                // One that says the same and was never sent from here was sent by a newer state of this file.
                let is_from_here = self.exists(
                    "SELECT 1 FROM attempts WHERE line_id = ?1 AND number = ?2",
                    params![line, number],
                )?;
                self.note_arrival(number, line)?;
                self.take_back_again(album, line)?;
                if !is_from_here {
                    self.note_older()?;
                }
            }
            None => {
                let line = self.add_learned(album, said)?;
                self.note_arrival(number, line)?;
                // This file is older than the site. Nobody knows whether somebody still wants what waits here.
                self.note_older()?;
            }
        }
        tx.commit().map_err(failed)
    }

    /// The entry of the line that says the same and is not known to have arrived.
    fn own(&self, album: i64, number: u64, said: &Said) -> Result<Option<i64>> {
        let (kind, invitation) = match said {
            Said::Live(_) => ("live", None),
            Said::Closed => ("closed", None),
            Said::Invited { invitation, .. } => ("invited", Some(invitation)),
            Said::Revoked { invitation } => ("revoked", Some(invitation)),
        };
        // First the one that was sent with this number, then what still waits.
        let lines: Vec<(i64, Option<i64>)> = self.all(
            "SELECT l.id, l.edition_id FROM line l LEFT JOIN invitations i ON i.id = l.invitation_id
             WHERE l.album_id = ?1 AND l.kind = ?2 AND i.address IS ?3
             AND NOT EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id)
             -- An album can be closed more than once. An earlier time does not do what is asked for now.
             AND (l.kind <> 'closed'
                 OR EXISTS (SELECT 1 FROM attempts a WHERE a.line_id = l.id AND a.number = ?4))
             ORDER BY EXISTS (SELECT 1 FROM attempts a WHERE a.line_id = l.id AND a.number = ?4) DESC,
                 EXISTS (SELECT 1 FROM ended e WHERE e.line_id = l.id), l.id",
            params![album, kind, invitation, number],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        for (line, edition) in lines {
            match (said, edition) {
                (Said::Live(live), Some(edition)) => {
                    let mut live = live.clone();
                    let known = self.edition(edition)?;
                    // Erased words can't be compared. The photos can, and the words don't come back this way.
                    if self.is_erased(edition)? {
                        (live.title, live.introduction) = Default::default();
                    }
                    if known == live {
                        return Ok(Some(line));
                    }
                }
                _ => return Ok(Some(line)),
            }
        }
        Ok(None)
    }

    /// Something arrived late, after it was taken back and after the site seemed not to have it. So it is taken back again.
    fn take_back_again(&self, album: i64, line: i64) -> Result<()> {
        let needless = "l.id > ?1 AND EXISTS (SELECT 1 FROM ended e
             WHERE e.line_id = l.id AND e.why = 'needless')
             AND NOT EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id)";
        let (kind, invitation): (String, Option<i64>) = self
            .maybe_row("SELECT kind, invitation_id FROM line WHERE id = ?1", [line], |r| {
                Ok((r.get(0)?, r.get(1)?))
            })?
            .ok_or_else(|| failed("an entry is gone"))?;
        if kind == "live"
            && !self.is_closing(album)?
            && self.exists(
                &format!(
                    "SELECT 1 FROM line l WHERE l.album_id = ?2 AND l.kind = 'closed' AND {needless}"
                ),
                params![line, album],
            )?
        {
            self.add_line(album, "closed", None, None)?;
        }
        if kind == "invited"
            && self.exists(
                &format!(
                    "SELECT 1 FROM line l WHERE l.invitation_id = ?2 AND l.kind = 'revoked' AND {needless}"
                ),
                params![line, invitation],
            )?
        {
            self.add_line(album, "revoked", None, invitation)?;
        }
        Ok(())
    }

    /// Adds what only the site knew. Where its photos came from stays unknown.
    fn add_learned(&self, album: i64, said: Said) -> Result<i64> {
        let known =
            |address: &str| self.maybe("SELECT id FROM invitations WHERE address = ?1", [address]);
        match said {
            Said::Live(edition) => {
                for photo in &edition.photos {
                    self.run(
                        "INSERT INTO photos (album_id, address) VALUES (?1, ?2)
                         ON CONFLICT (address) DO NOTHING",
                        params![album, photo.address],
                    )?;
                }
                let edition = self.add_edition(album, &edition, (None, None))?;
                self.add_line(album, "live", Some(edition), None)
            }
            Said::Closed => self.add_line(album, "closed", None, None),
            Said::Invited { invitation, code } => {
                self.run(
                    "INSERT INTO codes.codes (invitation, hash) VALUES (?1, ?2)
                     ON CONFLICT DO NOTHING",
                    params![invitation, code.to_string()],
                )?;
                let id = match known(&invitation)? {
                    Some(id) => id,
                    None => self.add_invitation(album, &invitation)?,
                };
                self.add_line(album, "invited", None, Some(id))
            }
            Said::Revoked { invitation } => {
                let id = match known(&invitation)? {
                    Some(id) => id,
                    None => self.add_invitation(album, &invitation)?,
                };
                self.add_line(album, "revoked", None, Some(id))
            }
        }
    }

    /// The album that an entry is about and what it says, if this Folium knows that. Nothing if it has not even the outer
    /// form of an entry.
    pub(super) fn read_entry(
        &self,
        text: &str,
        number: u64,
    ) -> Result<Option<(String, Option<Said>)>> {
        if !self.one::<bool>("SELECT json_valid(?1)", [text])? {
            return Ok(None);
        }
        let at =
            |path: &str| -> Result<Value> { self.one("SELECT json_extract(?1, ?2)", [text, path]) };
        let words = |path: &str| {
            at(path).map(|value| match value {
                Value::Text(text) => Some(text),
                _ => None,
            })
        };
        let is_address = |text: &String| {
            (12..=40).contains(&text.len())
                && text.bytes().all(|c| c.is_ascii_digit() || c.is_ascii_lowercase())
        };
        let (Some(album), Some(kind)) = (words("$.album")?.filter(is_address), words("$.kind")?)
        else {
            return Ok(None);
        };
        if at("$.number")? != Value::Integer(number as i64) {
            return Ok(None);
        }
        // A word that this Folium does not know can change what the others mean.
        let is_known = at("$.form")? == Value::Integer(1)
            && !self.exists(
                "SELECT 1 FROM json_tree(?1) WHERE typeof(key) = 'text' AND key NOT IN
                     ('form', 'number', 'album', 'kind', 'edition', 'invitation', 'id', 'codeHash', 'title',
                      'introduction', 'cover', 'pictures', 'width', 'height', 'small', 'large')",
                [text],
            )?;
        let invitation = words("$.invitation.id")?.filter(is_address);
        let said = match (kind.as_str(), invitation) {
            _ if !is_known => None,
            ("live", None) => self.read_edition(text)?.map(Said::Live),
            ("closed", None) => Some(Said::Closed),
            ("invited", Some(invitation)) => words("$.invitation.codeHash")?
                .and_then(|code| code.parse().ok())
                .map(|code| Said::Invited { invitation, code }),
            ("revoked", Some(invitation)) => Some(Said::Revoked { invitation }),
            _ => None,
        };
        Ok(Some((album, said)))
    }

    fn read_edition(&self, json: &str) -> Result<Option<Edition>> {
        // A value of another kind than it should have makes the entry one that Folium does not know.
        type Row = (Option<String>, Option<u32>, Option<u32>, Option<String>, Option<String>);
        fn text(r: &rusqlite::Row<'_>, at: usize) -> rusqlite::Result<Option<String>> {
            Ok(match r.get(at)? {
                Value::Text(text) => Some(text),
                _ => None,
            })
        }
        fn number(r: &rusqlite::Row<'_>, at: usize) -> rusqlite::Result<Option<u32>> {
            Ok(match r.get(at)? {
                Value::Integer(number) => u32::try_from(number).ok(),
                _ => None,
            })
        }
        let photos: Vec<Row> = self.all(
            "SELECT p.value ->> 'id', p.value ->> 'width', p.value ->> 'height',
                 p.value ->> 'small', p.value ->> 'large'
             FROM json_each(?1, '$.edition.pictures') p WHERE p.type = 'object' ORDER BY p.key",
            [json],
            |r| Ok((text(r, 0)?, number(r, 1)?, number(r, 2)?, text(r, 3)?, text(r, 4)?)),
        )?;
        let words: (Option<String>, Option<String>, Option<String>) = self
            .maybe_row(
                "SELECT ?1 ->> '$.edition.title', ?1 ->> '$.edition.introduction', ?1 ->> '$.edition.cover'",
                [json],
                |r| Ok((text(r, 0)?, text(r, 1)?, text(r, 2)?)),
            )?
            .unwrap_or_default();
        let photo = |(address, width, height, small, large): Row| {
            Some(SharedPhoto {
                address: address?,
                size: (width?, height?),
                small: small?.parse().ok()?,
                large: large?.parse().ok()?,
            })
        };
        let edition = || {
            Some(Edition {
                title: words.0?,
                introduction: words.1?,
                cover: words.2?,
                photos: photos.into_iter().map(photo).collect::<Option<_>>()?,
            })
        };
        Ok(edition().filter(|edition| edition.check().is_ok()))
    }

    /// Pictures of albums that guests see now, and that are not on this Mac, such as after a move to a new one.
    fn missing(&self) -> Result<Vec<ContentDigest>> {
        let shown: Vec<ContentDigest> = self.all(
            "SELECT small FROM edition_photos WHERE edition_id IN (SELECT l.edition_id FROM journal j
                 JOIN line l ON l.id = j.line_id WHERE j.kind = 'live' AND j.number = (SELECT max(k.number)
                     FROM journal k WHERE k.album_id = j.album_id AND k.kind IN ('live', 'closed', 'unknown')))
             UNION SELECT large FROM edition_photos WHERE edition_id IN (SELECT l.edition_id FROM journal j
                 JOIN line l ON l.id = j.line_id WHERE j.kind = 'live' AND j.number = (SELECT max(k.number)
                     FROM journal k WHERE k.album_id = j.album_id AND k.kind IN ('live', 'closed', 'unknown')))",
            [],
            |r| digest(r, 0),
        )?;
        let mut missing = vec![];
        for picture in shown {
            if !self.is_kept(picture)? {
                missing.push(picture);
            }
        }
        Ok(missing)
    }

    /// Why the site refused something. Nothing if this is not an answer of the site.
    fn refusal(&self, body: &[u8]) -> Option<String> {
        let text = std::str::from_utf8(body).unwrap_or_default();
        self.maybe::<Option<String>>("SELECT ?1 ->> '$.refused' WHERE json_valid(?1)", [text])
            .ok()
            .flatten()
            .flatten()
    }

    fn json(&self, body: &[u8], path: &str) -> Result<Option<i64>> {
        let text = std::str::from_utf8(body).unwrap_or_default();
        self.maybe(
            "SELECT json_extract(?1, ?2) WHERE json_valid(?1) AND json_type(?1, ?2) = 'integer'",
            [text, path],
        )
    }
}
