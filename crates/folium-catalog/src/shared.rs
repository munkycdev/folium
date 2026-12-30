//! Shared albums (ADR 030): what somebody approved for guests, who may see it, and what the site has to be told.
//!
//! They belong to Folium and not to a catalog, so they are in a file of their own. The codes are in another one, because
//! recovery points must not contain them. The pictures for guests are in a folder beside both, which is no cache.
//! Nothing here goes online. [`SharedAlbums::next_request`] says what to ask the site, and whoever can do that brings its
//! answer back.

mod line;
#[cfg(test)]
#[path = "shared_tests.rs"]
mod tests;
mod view;

pub use line::{OF_ANOTHER_MAC, SiteAnswer, SiteRequest, Then, Trouble};
pub use view::{AlbumState, InvitationState, SharedAlbum, SharedInvitation, SharedPicture};

use crate::recovery::{self, Kind, PossiblePoint};
use crate::renditions::Finished;
use crate::{
    Condition, Result, SqliteCatalog, Store, bring_up_to_date, failed, set_up, version_of,
};
use folium_domain::{
    ContentDigest, Edition, GuestPicture, InviteCode, LARGE_SIDE, NotForGuests, SMALL_SIDE,
    SharedPhoto, Unfit, tidy_introduction, tidy_title,
};
use folium_engine::ports::CatalogError;
use line::Session;
use rusqlite::types::FromSql;
use rusqlite::{Connection, OptionalExtension, Params, Row, params};
use std::fmt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

const MIGRATIONS: &[&str] = &[include_str!("../migrations/shared/001_albums.sql")];
const KIND: Kind =
    Kind { name: "Folium shared albums", ending: "foliumshared", schema: MIGRATIONS.len() };
const FILE: &str = "shared";
const CODES: &str = "codes";
const PICTURES: &str = "Guest pictures";
/// How the pictures for guests are made. Another way gets another number, and then they are made anew.
const RECIPE: i64 = 1;

/// What waits: nobody has ended it, and the site is not known to have it.
const WAITS: &str = "NOT EXISTS (SELECT 1 FROM ended e WHERE e.line_id = l.id)
     AND NOT EXISTS (SELECT 1 FROM journal j WHERE j.line_id = l.id)";

/// Why something that was asked for did not happen.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ShareError {
    /// The album cannot be shared as it is.
    Unfit(Unfit),
    /// A picture is not for guests.
    Picture(NotForGuests),
    /// There is no such album or invitation, or it has ended.
    NotShared,
    /// The site says something about the album that this Folium does not know.
    TooNew,
    /// Guests may see the album, or it waits for them.
    StillShared,
    /// A picture that was made for guests is not in its folder any more.
    PictureGone,
    /// The file or the folder beside it could not be used.
    Kept(CatalogError),
}

impl fmt::Display for ShareError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Unfit(unfit) => unfit.fmt(f),
            Self::Picture(why) => {
                write!(f, "Folium could not make the pictures for guests: {why}. Your photo is fine.")
            }
            Self::NotShared => f.write_str("This album is not shared. Approve it first."),
            Self::TooNew => f.write_str(
                "A newer Folium has changed this album. Update Folium to share it again. You can close it.",
            ),
            Self::StillShared => f.write_str("Close this album first. Then its words can be erased."),
            Self::PictureGone => {
                f.write_str("A picture for guests is missing on this Mac. Open the preview again.")
            }
            Self::Kept(error) => error.fmt(f),
        }
    }
}

impl std::error::Error for ShareError {}

impl From<CatalogError> for ShareError {
    fn from(error: CatalogError) -> Self {
        Self::Kept(error)
    }
}

type Shared<T> = std::result::Result<T, ShareError>;

/// The pictures that guests would get of a photo.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GuestCopies {
    /// Names them in a [`Draft`].
    pub id: i64,
    /// The one for the wall.
    pub small: ContentDigest,
    /// The one that fills the screen.
    pub large: ContentDigest,
    /// Width and height of the large one.
    pub size: (u32, u32),
}

/// A photo of an album that somebody is about to approve.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DraftPhoto {
    /// The file that the photo is.
    pub original: ContentDigest,
    /// The pictures of it that were shown for approval.
    pub copies: i64,
}

/// An album as it was shown for approval.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Draft {
    /// One line.
    pub title: String,
    /// Plain text, or nothing.
    pub introduction: String,
    /// The photos in their order.
    pub photos: Vec<DraftPhoto>,
    /// Which of them is at the top.
    pub cover: usize,
    /// The identity of the catalog that they are from.
    pub catalog: String,
    /// The album or Smart Album there, if one was shared and not a selection.
    pub collection: Option<i64>,
}

/// A photo as the Catalog shows it now.
pub struct ToShare {
    /// The file that stands for it.
    pub original: ContentDigest,
    /// What its picture is made from.
    pub from: ShareFrom,
}

/// What the picture of a photo for guests is made from.
pub enum ShareFrom {
    /// The file itself.
    Original,
    /// The finished picture of the version that was chosen, and what that picture is.
    Version(Finished, ContentDigest),
    /// The version that was chosen has no picture now. The original would show guests what somebody has edited away.
    Unfinished,
}

impl SqliteCatalog {
    /// Those of these photos that have a picture that stands still, in the same order.
    pub fn stills(&self, photos: &[i64]) -> Result<Vec<i64>> {
        let mut found = Vec::with_capacity(photos.len());
        let mut look = self
            .db
            .prepare_cached(
                "SELECT EXISTS (SELECT 1 FROM assets WHERE photo_id = ?1 AND kind IN (1, 2))",
            )
            .map_err(failed)?;
        for photo in photos {
            if look.query_row([photo], |r| r.get(0)).map_err(failed)? {
                found.push(*photo);
            }
        }
        Ok(found)
    }

    /// What guests would get of a photo. Nothing if it has no picture that stands still, such as a video.
    pub fn to_share(&self, photo: i64) -> Result<Option<ToShare>> {
        let read = |sql: &str, id: i64| -> Result<Option<ContentDigest>> {
            self.db
                .prepare_cached(sql)
                .and_then(|mut s| s.query_row([id], |r| digest(r, 0)).optional())
                .map_err(failed)
        };
        if let Some(chosen) = self.preferred(photo)? {
            let original = read("SELECT sha256 FROM assets WHERE id = ?1", chosen.asset)?;
            let finished = self.finished(chosen.id)?;
            let from =
                match finished.digest().filter(|_| self.is_finished(chosen.id).unwrap_or(false)) {
                    Some(picture) => ShareFrom::Version(finished, picture),
                    None => ShareFrom::Unfinished,
                };
            return Ok(original.map(|original| ToShare { original, from }));
        }
        let original = "SELECT sha256 FROM assets WHERE photo_id = ?1 AND kind IN (1, 2)
             ORDER BY kind DESC, id LIMIT 1";
        Ok(read(original, photo)?.map(|original| ToShare { original, from: ShareFrom::Original }))
    }
}

/// All shared albums. Only one program may have them open.
pub struct SharedAlbums {
    db: Connection,
    pictures: Store,
    session: Session,
}

impl SharedAlbums {
    /// The file in use in a folder, if there is one, and the name for a new one. One that nobody got to write into does
    /// not count, such as after a restore that broke off.
    #[must_use]
    pub fn file_in(folder: &Path) -> (Option<PathBuf>, PathBuf) {
        recovery::latest_of(folder, FILE, |file| SqliteCatalog::condition(file) != Condition::Blank)
    }

    /// Whether there were shared albums here and their file is gone. Guests may still see them.
    #[must_use]
    pub fn is_lost(folder: &Path) -> bool {
        Self::file_in(folder).0.is_none()
            && (folder.join(PICTURES).exists()
                || recovery::latest_of(folder, CODES, |_| true).0.is_some()
                || Self::recovery_points(folder).is_ok_and(|points| !points.is_empty()))
    }

    /// Opens the shared albums of this folder, or begins with none. A damaged file is an error and stays as it is, and so is
    /// one that is gone: then [`SharedAlbums::restore`] or [`SharedAlbums::begin_anew`] goes on beside it.
    pub fn open(folder: &Path) -> Result<Self> {
        if Self::is_lost(folder) {
            return Err(failed("the file with the shared albums is gone"));
        }
        let (current, first) = Self::file_in(folder);
        let is_first = current.is_none();
        Self::at(Some(&current.unwrap_or(first)), is_first)
    }

    /// Shared albums that disappear with the process.
    pub fn in_memory() -> Result<Self> {
        Self::at(None, true)
    }

    /// Begins an empty file beside one that is lost, or on a new Mac. What the site shows comes back from there.
    pub fn begin_anew(folder: &Path) -> Result<Self> {
        Self::at(Some(&Self::file_in(folder).1), false)
    }

    /// `is_first` says of a new file that nobody can have shared anything before.
    fn at(file: Option<&Path>, is_first: bool) -> Result<Self> {
        let folder = file.and_then(Path::parent);
        let mut db =
            file.map_or_else(Connection::open_in_memory, Connection::open).map_err(failed)?;
        set_up(&db)?;
        // What is erased is overwritten in the file as well.
        db.execute_batch("PRAGMA secure_delete = ON").map_err(failed)?;
        let version = version_of(&db, MIGRATIONS.len())?;
        if let Some(folder) = folder
            && (1..MIGRATIONS.len()).contains(&version)
        {
            Self::check_recovery_point(&recovery::save_as(&db, folder, &KIND)?)?;
        }
        bring_up_to_date(&mut db, MIGRATIONS, version)?;
        attach_codes(&db, folder)?;
        let mut new =
            Self { db, pictures: Store::called(PICTURES, file), session: Session::default() };
        if let Some(file) = file {
            new.come_home(file, is_first && version == 0)?;
        }
        // Somebody may have used another Mac meanwhile, or this file may be an older copy.
        if new.exists("SELECT 1 FROM albums", [])? || new.is_unsure()? {
            new.look_again();
        }
        Ok(new)
    }

    /// A file that was copied is an older state of another one, however it was copied. What was approved and not yet sent
    /// needs a new yes then, because nobody knows what became of it since. What was taken back is still sent.
    fn come_home(&self, file: &Path, is_first: bool) -> Result<()> {
        // SQLite never puts another file in the place of this one.
        let here = std::fs::metadata(file).map_err(failed)?.ino() as i64;
        let before: Option<i64> =
            self.maybe("SELECT file FROM homes ORDER BY id DESC LIMIT 1", [])?;
        // The file with the codes knows it as well. So this one is noticed too if it is used again after a later one is gone.
        let beside: Option<i64> =
            self.maybe("SELECT file FROM codes.homes ORDER BY id DESC LIMIT 1", [])?;
        if before == Some(here) && beside == Some(here) {
            return Ok(());
        }
        let is_other = |file: Option<i64>| file.is_some_and(|file| file != here);
        let is_copy = is_other(before) || is_other(beside);
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        if is_copy {
            self.end_what_adds("restored", None)?;
        }
        if is_copy || before.is_none() {
            self.run("INSERT INTO homes (file) VALUES (?1)", [here])?;
        }
        if is_first {
            // Nobody has shared anything yet, so there is nothing to ask.
            self.note_look()?;
            self.note_review()?;
        }
        tx.commit().map_err(failed)?;
        // If it breaks off before this, the same happens once more.
        if beside != Some(here) {
            self.run("INSERT INTO codes.homes (file) VALUES (?1)", [here])?;
        }
        Ok(())
    }

    /// Whether the site may know more than this file, such as after a restore, because nobody has asked it yet.
    pub fn is_unsure(&self) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM homes WHERE id = (SELECT max(id) FROM homes)
             AND id NOT IN (SELECT home_id FROM looks)",
            [],
        )
    }

    fn note_look(&self) -> Result<()> {
        self.run(
            "INSERT INTO looks (home_id) SELECT id FROM homes
             WHERE id = (SELECT max(id) FROM homes) AND id NOT IN (SELECT home_id FROM looks)",
            [],
        )
        .map(drop)
    }

    /// Whether somebody should look through the albums that guests can see. After a restore, one that was closed or a code
    /// that was revoked may be good again, because only this file knew of it.
    pub fn needs_review(&self) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM homes WHERE id = (SELECT max(id) FROM homes)
             AND id IN (SELECT home_id FROM looks) AND id NOT IN (SELECT home_id FROM reviews)
             AND EXISTS (SELECT 1 FROM albums a WHERE (
                 SELECT kind FROM journal WHERE album_id = a.id AND kind IN ('live', 'closed', 'unknown')
                 ORDER BY number DESC LIMIT 1) IN ('live', 'unknown'))",
            [],
        )
    }

    /// Whether the site has entries that this Mac has not signed. What they share can be neither shown nor closed here.
    pub fn has_others(&self) -> Result<bool> {
        self.exists("SELECT 1 FROM journal WHERE kind = 'foreign'", [])
    }

    /// The site knows something that this file never sent. So the file is an older state of itself, although it looks the
    /// same from outside, and that counts as a restore.
    fn note_older(&self) -> Result<()> {
        self.run(
            "INSERT INTO homes (file) SELECT file FROM homes
             WHERE id = (SELECT max(id) FROM homes) AND id IN (SELECT home_id FROM looks)",
            [],
        )?;
        self.end_what_adds("restored", None).map(drop)
    }

    /// Somebody has looked through them.
    pub fn note_review(&self) -> Result<()> {
        self.run(
            "INSERT INTO reviews (home_id) SELECT id FROM homes
             WHERE id = (SELECT max(id) FROM homes) AND id NOT IN (SELECT home_id FROM reviews)",
            [],
        )
        .map(drop)
    }

    /// The recovery points in a folder, the newest first.
    pub fn recovery_points(folder: &Path) -> Result<Vec<PossiblePoint>> {
        recovery::points(folder, &KIND)
    }

    /// Saves one if the last whole one is a day old. `free` is the space on the disk, if that is known.
    pub fn save_recovery_point_if_due(
        &self,
        folder: &Path,
        free: Option<u64>,
    ) -> Result<Option<PathBuf>> {
        let saved = recovery::save_if_due(&self.db, folder, free, &KIND)?;
        saved.map(|path| Self::check_recovery_point(&path).map(|_| path)).transpose()
    }

    /// Reads a recovery point in full. Returns when it was taken, in seconds since 1970.
    pub fn check_recovery_point(point: &Path) -> Result<i64> {
        recovery::check_file(&recovery::open_read_only(point)?, &KIND).map(|(taken, _)| taken)
    }

    /// Goes on from a recovery point, in a new file. As with every copy, what was approved and not yet sent needs a new yes.
    pub fn restore(point: &Path, folder: &Path) -> Result<Self> {
        let to = Self::file_in(folder).1;
        recovery::restore_file(point, &to, &KIND)?;
        let new = Self::at(Some(&to), false)?;
        // `VACUUM INTO` leaves it to the system when the copy reaches the disk. This waits for all of it.
        let schema = MIGRATIONS.len();
        new.db
            .execute_batch(&format!("PRAGMA user_version = {schema}; PRAGMA wal_checkpoint(FULL);"))
            .map_err(failed)?;
        Ok(new)
    }

    /// The pictures that were made for guests of the picture with this checksum, if they are still there.
    pub fn copies_of(&self, source: ContentDigest) -> Result<Option<GuestCopies>> {
        let made = self.all(
            "SELECT id, small, large, width, height FROM copies
             WHERE source = ?1 AND recipe = ?2 ORDER BY id DESC",
            params![source.to_string(), RECIPE],
            |r| {
                Ok(GuestCopies {
                    id: r.get(0)?,
                    small: digest(r, 1)?,
                    large: digest(r, 2)?,
                    size: (r.get(3)?, r.get(4)?),
                })
            },
        )?;
        for copies in made {
            if self.guest_picture(copies.small)?.is_some()
                && self.guest_picture(copies.large)?.is_some()
            {
                return Ok(Some(copies));
            }
        }
        Ok(None)
    }

    /// Keeps two pictures for guests, made from the picture with the checksum `source`. Everything but the picture itself
    /// is left out of them.
    pub fn keep_copies(
        &mut self,
        source: ContentDigest,
        small: &[u8],
        large: &[u8],
    ) -> Shared<GuestCopies> {
        let large = GuestPicture::from_jpeg(large, LARGE_SIDE).map_err(ShareError::Picture)?;
        let small = GuestPicture::from_jpeg(small, SMALL_SIDE).map_err(ShareError::Picture)?;
        small.is_small_one_of(&large).map_err(ShareError::Picture)?;
        let kept = [self.keep(&small)?, self.keep(&large)?];
        let size = large.size();
        self.run(
            "INSERT INTO copies (source, recipe, width, height, small, large)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![
                source.to_string(),
                RECIPE,
                size.0,
                size.1,
                kept[0].to_string(),
                kept[1].to_string()
            ],
        )?;
        Ok(GuestCopies { id: self.db.last_insert_rowid(), small: kept[0], large: kept[1], size })
    }

    /// A picture as guests get it, if it is on this Mac and still what it was.
    pub fn guest_picture(&self, picture: ContentDigest) -> Result<Option<Vec<u8>>> {
        let files: Vec<String> = self.all(
            "SELECT file FROM files WHERE sha256 = ?1 ORDER BY id DESC",
            [picture.to_string()],
            |r| r.get(0),
        )?;
        let is_whole = |bytes: &Vec<u8>| ContentDigest::of(bytes) == picture;
        Ok(files.iter().find_map(|file| self.pictures.read(file).filter(is_whole)))
    }

    /// Approves an edition: exactly these pictures and words, for everybody who has a code of this album. It takes the
    /// place of one that is still waiting. Without `album` it begins a new one. Returns the album.
    pub fn approve(&mut self, album: Option<i64>, draft: &Draft) -> Shared<i64> {
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        let album = match album {
            Some(album) if self.exists("SELECT 1 FROM albums WHERE id = ?1", [album])? => album,
            Some(_) => return Err(ShareError::NotShared),
            None => {
                self.run("INSERT INTO albums (address) VALUES (lower(hex(randomblob(16))))", [])?;
                self.db.last_insert_rowid()
            }
        };
        if self.is_puzzling(album)? {
            return Err(ShareError::TooNew);
        }
        let mut photos = Vec::with_capacity(draft.photos.len());
        for photo in &draft.photos {
            photos.push(self.draft_photo(album, *photo, &draft.catalog)?);
        }
        let edition = Edition {
            title: tidy_title(&draft.title),
            introduction: tidy_introduction(&draft.introduction),
            cover: photos.get(draft.cover).map_or(String::new(), |photo| photo.address.clone()),
            photos,
        };
        let from = (Some(draft.catalog.as_str()), draft.collection);
        self.approve_edition(album, &edition, from)?;
        tx.commit().map_err(failed)?;
        self.session.was_asked();
        Ok(album)
    }

    /// Approves once more exactly what was approved last, such as after the album was closed. It needs new codes.
    pub fn approve_again(&mut self, album: i64) -> Shared<()> {
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        let last = "SELECT max(id) FROM editions WHERE album_id = ?1 HAVING max(id) IS NOT NULL";
        let Some(last) = self.maybe(last, [album])? else { return Err(ShareError::NotShared) };
        if self.is_puzzling(album)? {
            return Err(ShareError::TooNew);
        }
        let edition = self.edition(last)?;
        for photo in &edition.photos {
            if !self.is_kept(photo.small)? || !self.is_kept(photo.large)? {
                return Err(ShareError::PictureGone);
            }
        }
        let from: Option<(Option<String>, Option<i64>)> = self.maybe_row(
            "SELECT catalog, collection FROM editions WHERE id = ?1",
            [last],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let (catalog, collection) = from.unwrap_or_default();
        self.approve_edition(album, &edition, (catalog.as_deref(), collection))?;
        tx.commit().map_err(failed)?;
        self.session.was_asked();
        Ok(())
    }

    fn approve_edition(
        &self,
        album: i64,
        edition: &Edition,
        from: (Option<&str>, Option<i64>),
    ) -> Shared<()> {
        edition.check().map_err(ShareError::Unfit)?;
        let edition = self.add_edition(album, edition, from)?;
        self.end(&format!("l.album_id = ?1 AND l.kind = 'live' AND {WAITS}"), [album], "replaced")?;
        self.add_line(album, "live", Some(edition), None)?;
        Ok(())
    }

    /// Lets everybody with a new code see the album. `chance` is what makes the code, and nobody may foresee it.
    pub fn invite(&mut self, album: i64, chance: &[u8; InviteCode::CHANCE]) -> Shared<InviteCode> {
        let is_shared = self.exists(
            &format!(
                "SELECT 1 FROM line l WHERE l.album_id = ?1 AND l.kind = 'live' AND ({WAITS})"
            ),
            [album],
        )? || (self.last_said(album)?.is_some_and(|(kind, _)| kind == "live")
            && !self.is_closing(album)?);
        let code = InviteCode::from_chance(chance).filter(|_| is_shared);
        let Some(code) = code else { return Err(ShareError::NotShared) };
        let address: String = self.one("SELECT lower(hex(randomblob(16)))", [])?;
        // The code comes first and alone. If the rest fails, it opens nothing.
        self.run(
            "INSERT INTO codes.codes (invitation, code, hash) VALUES (?1, ?2, ?3)",
            params![address, code.as_str(), code.hash().to_string()],
        )?;
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        let invitation = self.add_invitation(album, &address)?;
        self.add_line(album, "invited", None, Some(invitation))?;
        tx.commit().map_err(failed)?;
        self.session.was_asked();
        Ok(code)
    }

    /// Does not send what was approved last, as long as the site does not have it. An album that guests have never seen
    /// has no use for its waiting invitations then, so they end as well. Returns whether something was stopped.
    pub fn stop(&mut self, album: i64) -> Result<bool> {
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        // Guests who see an earlier edition keep their codes.
        let is_live = self.last_said(album)?.is_some_and(|(kind, _)| kind == "live")
            && !self.is_closing(album)?;
        let stopped = self.end(
            &format!("l.album_id = ?1 AND l.kind = 'live' AND {WAITS}"),
            [album],
            "stopped",
        )?;
        if stopped && !is_live {
            self.end(
                &format!("l.album_id = ?1 AND l.kind = 'invited' AND {WAITS}"),
                [album],
                "stopped",
            )?;
        }
        tx.commit().map_err(failed)?;
        Ok(stopped)
    }

    /// Closes an album for everybody. What still waits for it ends in the same step.
    pub fn close(&mut self, album: i64) -> Shared<()> {
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        if !self.exists("SELECT 1 FROM albums WHERE id = ?1", [album])? {
            return Err(ShareError::NotShared);
        }
        self.end_what_adds("taken back", Some(album))?;
        if !self.is_closing(album)? {
            self.add_line(album, "closed", None, None)?;
        }
        tx.commit().map_err(failed)?;
        self.session.was_asked();
        Ok(())
    }

    /// Erases every title and introduction of an album that nobody can see any more, from this file. The photos, the pictures
    /// and everything else stay. Older recovery points and the site keep the words. `now` is in seconds since 1970.
    pub fn erase_words(&mut self, album: i64, now: i64) -> Shared<()> {
        if !self.exists("SELECT 1 FROM albums WHERE id = ?1", [album])? {
            return Err(ShareError::NotShared);
        }
        if !matches!(
            self.album_state(album, now)?,
            view::AlbumState::Closed | view::AlbumState::Stopped
        ) {
            return Err(ShareError::StillShared);
        }
        self.run(
            "UPDATE words SET title = '', introduction = '', erased_at = unixepoch()
             WHERE erased_at IS NULL
             AND edition_id IN (SELECT id FROM editions WHERE album_id = ?1)",
            [album],
        )?;
        // The file beside this one, in which changes wait, holds them too until it is emptied.
        self.db
            .query_row("PRAGMA main.wal_checkpoint(TRUNCATE)", [], |r| r.get::<_, i64>(0))
            .map_err(failed)?;
        Ok(())
    }

    /// Takes one invitation back. Its code never opens anything again.
    pub fn revoke(&mut self, invitation: i64) -> Shared<()> {
        let tx = self.db.unchecked_transaction().map_err(failed)?;
        let album = "SELECT album_id FROM invitations WHERE id = ?1";
        let Some(album) = self.maybe(album, [invitation])? else {
            return Err(ShareError::NotShared);
        };
        self.end(
            &format!("l.invitation_id = ?1 AND l.kind = 'invited' AND {WAITS}"),
            [invitation],
            "taken back",
        )?;
        let is_asked = self.exists(
            &format!(
                "SELECT 1 FROM line l WHERE l.invitation_id = ?1 AND l.kind = 'revoked' AND {WAITS}"
            ),
            [invitation],
        )?;
        if !is_asked {
            self.add_line(album, "revoked", None, Some(invitation))?;
        }
        tx.commit().map_err(failed)?;
        self.session.was_asked();
        Ok(())
    }

    // What the parts of this module have in common.

    fn draft_photo(&self, album: i64, photo: DraftPhoto, catalog: &str) -> Shared<SharedPhoto> {
        let copies = self
            .maybe_row(
                "SELECT small, large, width, height FROM copies WHERE id = ?1",
                [photo.copies],
                |r| Ok((digest(r, 0)?, digest(r, 1)?, (r.get(2)?, r.get(3)?))),
            )?
            .ok_or(ShareError::PictureGone)?;
        let (small, large, size) = copies;
        if !self.is_kept(small)? || !self.is_kept(large)? {
            return Err(ShareError::PictureGone);
        }
        let original = photo.original.to_string();
        // One that came back from the site is known by its pictures.
        let known: Option<(i64, String)> = self.maybe_row(
            "SELECT p.id, p.address FROM photos p WHERE p.album_id = ?1 AND (
                 EXISTS (SELECT 1 FROM origins o WHERE o.photo_id = p.id AND o.original = ?2)
                 OR NOT EXISTS (SELECT 1 FROM origins o WHERE o.photo_id = p.id)
                     AND EXISTS (SELECT 1 FROM edition_photos e WHERE e.photo_id = p.id AND e.large = ?3))
             ORDER BY NOT EXISTS (SELECT 1 FROM origins o WHERE o.photo_id = p.id AND o.original = ?2), p.id
             LIMIT 1",
            params![album, original, large.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let (id, address) = match known {
            Some(known) => known,
            None => {
                let address: String = self.one("SELECT lower(hex(randomblob(16)))", [])?;
                self.run(
                    "INSERT INTO photos (album_id, address) VALUES (?1, ?2)",
                    params![album, address],
                )?;
                (self.db.last_insert_rowid(), address)
            }
        };
        self.run(
            "INSERT INTO origins (photo_id, original, catalog) VALUES (?1, ?2, ?3)
             ON CONFLICT (photo_id, original, catalog) DO NOTHING",
            params![id, original, catalog],
        )?;
        Ok(SharedPhoto { address, size, small, large })
    }

    /// `from` is the catalog and the collection there, if they are known.
    fn add_edition(
        &self,
        album: i64,
        edition: &Edition,
        from: (Option<&str>, Option<i64>),
    ) -> Result<i64> {
        self.run(
            "INSERT INTO editions (album_id, cover_id, catalog, collection)
             VALUES (?1, (SELECT id FROM photos WHERE album_id = ?1 AND address = ?2), ?3, ?4)",
            params![album, edition.cover, from.0, from.1],
        )?;
        let id = self.db.last_insert_rowid();
        self.run(
            "INSERT INTO words (edition_id, title, introduction) VALUES (?1, ?2, ?3)",
            params![id, edition.title, edition.introduction],
        )?;
        for (place, photo) in edition.photos.iter().enumerate() {
            self.run(
                "INSERT INTO edition_photos
                     (edition_id, place, photo_id, width, height, small, large)
                 VALUES (?1, ?2, (SELECT id FROM photos WHERE album_id = ?3 AND address = ?4),
                     ?5, ?6, ?7, ?8)",
                params![
                    id,
                    place,
                    album,
                    photo.address,
                    photo.size.0,
                    photo.size.1,
                    photo.small.to_string(),
                    photo.large.to_string()
                ],
            )?;
        }
        Ok(id)
    }

    fn edition(&self, id: i64) -> Result<Edition> {
        let photos = self.all(
            "SELECT p.address, e.width, e.height, e.small, e.large FROM edition_photos e
             JOIN photos p ON p.id = e.photo_id WHERE e.edition_id = ?1 ORDER BY e.place",
            [id],
            |r| {
                Ok(SharedPhoto {
                    address: r.get(0)?,
                    size: (r.get(1)?, r.get(2)?),
                    small: digest(r, 3)?,
                    large: digest(r, 4)?,
                })
            },
        )?;
        self.db
            .prepare_cached(
                "SELECT w.title, w.introduction, p.address FROM editions e
                 JOIN words w ON w.edition_id = e.id
                 JOIN photos p ON p.id = e.cover_id WHERE e.id = ?1",
            )
            .and_then(|mut s| {
                s.query_row([id], |r| {
                    let (title, introduction, cover) = (r.get(0)?, r.get(1)?, r.get(2)?);
                    Ok(Edition { title, introduction, cover, photos })
                })
            })
            .map_err(failed)
    }

    fn add_invitation(&self, album: i64, address: &str) -> Result<i64> {
        self.run(
            "INSERT INTO invitations (album_id, address) VALUES (?1, ?2)",
            params![album, address],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    fn add_line(
        &self,
        album: i64,
        kind: &str,
        edition: Option<i64>,
        invitation: Option<i64>,
    ) -> Result<i64> {
        self.run(
            "INSERT INTO line (album_id, kind, edition_id, invitation_id) VALUES (?1, ?2, ?3, ?4)",
            params![album, kind, edition, invitation],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    /// Ends the entries of the line that meet a condition. Returns whether there was one.
    fn end(&self, condition: &str, params: impl Params, why: &str) -> Result<bool> {
        let ids: Vec<i64> =
            self.all(&format!("SELECT l.id FROM line l WHERE {condition}"), params, |r| r.get(0))?;
        for id in &ids {
            self.run("INSERT INTO ended (line_id, why) VALUES (?1, ?2)", params![id, why])?;
        }
        Ok(!ids.is_empty())
    }

    /// Ends every waiting edition and invitation, of one album or of all. What takes something back goes on waiting.
    fn end_what_adds(&self, why: &str, album: Option<i64>) -> Result<bool> {
        self.end(
            &format!(
                "(?1 IS NULL OR l.album_id = ?1) AND l.kind IN ('live', 'invited') AND {WAITS}"
            ),
            [album],
            why,
        )
    }

    /// Whether somebody has closed the album and the site is not known to have done it.
    fn is_closing(&self, album: i64) -> Result<bool> {
        let closing =
            format!("SELECT 1 FROM line l WHERE l.album_id = ?1 AND l.kind = 'closed' AND {WAITS}");
        self.exists(&closing, [album])
    }

    /// What the journal of the site says last about whether guests see an album, and since when that is known. Once there
    /// was an entry that this Folium does not know, only *closed* is certain.
    fn last_said(&self, album: i64) -> Result<Option<(String, i64)>> {
        let is_puzzling = self.is_puzzling(album)?;
        let last: Option<(String, i64)> = self.maybe_row(
            "SELECT kind, known_at FROM journal WHERE album_id = ?1
             AND kind IN ('live', 'closed', 'unknown') ORDER BY number DESC LIMIT 1",
            [album],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        Ok(last.map(|(kind, known)| {
            (if is_puzzling && kind == "live" { "unknown".into() } else { kind }, known)
        }))
    }

    /// Whether the site was told something about the album that this Folium does not know.
    fn is_puzzling(&self, album: i64) -> Result<bool> {
        self.exists("SELECT 1 FROM journal WHERE album_id = ?1 AND kind = 'unknown'", [album])
    }

    /// Whether a picture is in the folder. It is not read for it.
    fn is_kept(&self, picture: ContentDigest) -> Result<bool> {
        let files: Vec<(String, u64)> = self.all(
            "SELECT file, size FROM files WHERE sha256 = ?1",
            [picture.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        Ok(files.iter().any(|(file, size)| self.pictures.size(file) == Some(*size)))
    }

    /// The file comes first and its row after it.
    fn keep(&self, picture: &GuestPicture) -> Result<ContentDigest> {
        let kept = self.pictures.keep(picture.bytes())?;
        self.run(
            "INSERT INTO files (sha256, size, file) VALUES (?1, ?2, ?3) ON CONFLICT DO NOTHING",
            params![kept.digest.to_string(), kept.size, kept.file],
        )?;
        Ok(kept.digest)
    }

    fn run(&self, sql: &str, params: impl Params) -> Result<usize> {
        self.db.prepare_cached(sql).and_then(|mut s| s.execute(params)).map_err(failed)
    }

    fn exists(&self, sql: &str, params: impl Params) -> Result<bool> {
        self.db.prepare_cached(sql).and_then(|mut s| s.exists(params)).map_err(failed)
    }

    fn one<T: FromSql>(&self, sql: &str, params: impl Params) -> Result<T> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_row(params, |r| r.get(0)))
            .map_err(failed)
    }

    fn maybe<T: FromSql>(&self, sql: &str, params: impl Params) -> Result<Option<T>> {
        self.maybe_row(sql, params, |r| r.get(0))
    }

    fn maybe_row<T>(
        &self,
        sql: &str,
        params: impl Params,
        read: impl FnOnce(&Row<'_>) -> rusqlite::Result<T>,
    ) -> Result<Option<T>> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_row(params, read).optional())
            .map_err(failed)
    }

    fn all<T>(
        &self,
        sql: &str,
        params: impl Params,
        read: impl Fn(&Row<'_>) -> rusqlite::Result<T>,
    ) -> Result<Vec<T>> {
        self.db
            .prepare_cached(sql)
            .and_then(|mut s| s.query_map(params, |row| read(row))?.collect())
            .map_err(failed)
    }
}

fn digest(row: &Row<'_>, column: usize) -> rusqlite::Result<ContentDigest> {
    row.get::<_, String>(column)?.parse().map_err(|error| {
        rusqlite::Error::FromSqlConversionFailure(
            column,
            rusqlite::types::Type::Text,
            Box::new(error),
        )
    })
}

/// Opens the codes beside the shared albums. If their file is damaged it stays, and the next one begins empty: the codes
/// still work, and Folium cannot show them any more.
fn attach_codes(db: &Connection, folder: Option<&Path>) -> Result<()> {
    let open = |place: &str| -> rusqlite::Result<bool> {
        db.execute("ATTACH ?1 AS codes", [place])?;
        let is_whole: String = db.query_row("PRAGMA codes.quick_check(1)", [], |r| r.get(0))?;
        if is_whole != "ok" {
            return Ok(false);
        }
        db.execute_batch(
            "PRAGMA codes.journal_mode = WAL;
             PRAGMA codes.synchronous = FULL;
             CREATE TABLE IF NOT EXISTS codes.codes (
                 invitation TEXT PRIMARY KEY,
                 code       TEXT,
                 hash       TEXT NOT NULL,
                 made_at    INTEGER NOT NULL DEFAULT (unixepoch())
             ) STRICT;
             CREATE TRIGGER IF NOT EXISTS codes.keep_codes BEFORE DELETE ON codes
                 BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
             CREATE TRIGGER IF NOT EXISTS codes.fix_codes BEFORE UPDATE ON codes
                 BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
             CREATE TABLE IF NOT EXISTS codes.homes (
                 id    INTEGER PRIMARY KEY,
                 file  INTEGER NOT NULL,
                 since INTEGER NOT NULL DEFAULT (unixepoch())
             ) STRICT;
             CREATE TRIGGER IF NOT EXISTS codes.keep_homes BEFORE DELETE ON homes
                 BEGIN SELECT RAISE(ABORT, 'history is kept'); END;
             CREATE TRIGGER IF NOT EXISTS codes.fix_homes BEFORE UPDATE ON homes
                 BEGIN SELECT RAISE(ABORT, 'history stays as it is'); END;
             PRAGMA codes.user_version = 1;",
        )?;
        Ok(true)
    };
    let Some(folder) = folder else { return open(":memory:").map(drop).map_err(failed) };
    let (current, next) = recovery::latest_of(folder, CODES, |_| true);
    for file in current.iter().chain([&next]) {
        let place = file.to_str().ok_or_else(|| failed("the path is not readable text"))?;
        match open(place).map_err(failed) {
            Ok(true) => return Ok(()),
            Ok(false) => {}
            Err(error) if recovery::is_damage(&error) && *file != next => {}
            // Such as a full disk, or another program that has it open. It passes, and the codes are all there.
            Err(error) => return Err(error),
        }
        // It may not even have been attached.
        drop(db.execute_batch("DETACH codes"));
    }
    Err(failed("the file for the codes could not be begun"))
}
