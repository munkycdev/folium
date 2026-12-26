//! Moves on the archive drive (ADR 020). The lists come from the catalog, so they can be read
//! while the drive is away. What moves is only what the photographer saw and asked for.

use crate::library::file_name;
use crate::{ARCHIVE, Folium, FoliumError, count, refused};
use folium_catalog as catalog;
use folium_domain::{CaptureTime, Day, VolumeId};
use folium_engine::moves::{LeftBecause, MoveKind};
use folium_testkit::library::untidy_files;
use std::sync::atomic::Ordering;

/// One of several identical files on the drive.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct IdenticalFile {
    /// Identifies it, for `move_aside`.
    pub copy: i64,
    /// Where it is.
    pub path: String,
    /// Its date on the drive, in seconds since 1970.
    pub modified: i64,
}

/// Pictures with the same content.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct IdenticalPictures {
    /// Identifies the content.
    pub asset: i64,
    /// The photo that they are.
    pub capture: i64,
    /// Bytes of each of them.
    pub size: u64,
    /// The one that stays.
    pub stays: IdenticalFile,
    /// Those that would move.
    pub others: Vec<IdenticalFile>,
    /// All of them are to stay where they are.
    pub keep_all: bool,
}

/// Why identical files are not offered.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum NotOffered {
    /// Part of a Live Photo, or with a video of the same name beside it.
    LivePhoto,
    /// Settings or a voice note beside it would stay behind.
    Companions,
    /// Another file of the same photo is beside it and would not go to the same place.
    Apart,
    /// Its path would be too long, or cannot be written.
    Name,
    /// In the library of another program.
    Library,
}

/// An identical file that is not offered.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct StayingFile {
    /// Where it is.
    pub path: String,
    /// Why.
    pub why: NotOffered,
}

/// A file in the folder for duplicates that has no identical one outside.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct OnlyInDuplicates {
    /// Where it is.
    pub path: String,
    /// The move that can be put back, if Folium brought it there.
    pub moved: Option<i64>,
}

/// A file in the folder for duplicates that nobody has read.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct UnreadDuplicate {
    /// Where it is.
    pub path: String,
    /// What is in the way of reading it, if anything is.
    pub problem: Option<String>,
}

/// What *Identical pictures* shows.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct IdenticalReport {
    /// What can move.
    pub groups: Vec<IdenticalPictures>,
    /// What is identical and cannot move.
    pub staying: Vec<StayingFile>,
    /// Files in the folder for duplicates, read or not.
    pub in_duplicates: u64,
    /// Those of them for which an identical file outside was read within the last day.
    pub proven: u64,
    /// Those of them that are nowhere else on the drive.
    pub only: Vec<OnlyInDuplicates>,
    /// Those of them that nobody has read, so that nobody knows what they are.
    pub unread: Vec<UnreadDuplicate>,
}

/// What a date for some photos would do to their files.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DateEffect {
    /// Files that it takes out of the folder for undated photos.
    pub files: u32,
    /// Some stay there, because another photo has the same settings beside it.
    pub some_stay: bool,
}

/// Where a date comes from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DateOrigin {
    /// The photographer typed it.
    Typed,
    /// It is in the file.
    File,
    /// It is in the name of the file.
    Name,
    /// It is in a name that WhatsApp gave: the day on which it sent or received the picture.
    Sent,
}

/// A photo in the folder for undated ones.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct UndatedPhoto {
    /// The photo.
    pub capture: i64,
    /// Its files there, and the settings that go with them.
    pub paths: Vec<String>,
    /// `YYYY-MM-DD`, if a date is known.
    pub day: Option<String>,
    /// Where that is from.
    pub origin: Option<DateOrigin>,
    /// The files move by themselves as soon as the drive is here.
    pub waits: bool,
    /// The photographer does not want this date.
    pub left_out: bool,
    /// The Catalog shows it on that day already.
    pub is_shown: bool,
    /// Another photo has the same settings beside it, so it cannot move alone.
    pub shares_settings: bool,
}

/// A photo with the day that the list shows for it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DatedPhoto {
    /// The photo.
    pub capture: i64,
    /// `YYYY-MM-DD`.
    pub day: String,
}

/// A move that Folium made and can put back.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FinishedMove {
    /// Identifies it.
    pub id: i64,
    /// What was asked for at once has the same number, and a later request a higher one.
    pub request: i64,
    /// Whether it went to the folder for duplicates. Otherwise it left the one for undated photos.
    pub is_aside: bool,
    /// Where the file was.
    pub from: String,
    /// Where it went.
    pub to: String,
    /// For a duplicate, where the identical file was that stayed.
    pub stays: Option<String>,
    /// When, in seconds since 1970.
    pub at: i64,
    /// It does not hold any more what it held before. It must not be removed.
    pub damaged: bool,
}

/// Why a file stayed where it was.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum StayedBecause {
    /// It, or the identical one, has changed since the list was made.
    Changed,
    /// Something has its old name.
    NameTaken,
    /// Something took its new name just before it.
    NewNameTaken,
    /// The other files of its photo have moved already.
    Parted,
    /// No name is free, or none can be written.
    NoName,
    /// The drive said this.
    Drive { reason: String },
}

/// A file that stayed where it was.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct StayedFile {
    /// Where it is.
    pub path: String,
    /// Why.
    pub why: StayedBecause,
}

/// What the moves are doing.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MovesState {
    /// Whether the drive can move files safely. `None` if it is away.
    pub can_move: Option<bool>,
    /// Something about the drive has to be answered before anything moves.
    pub asks: bool,
    /// Files that still have to move.
    pub waiting: u32,
    /// Files that have moved since the last request.
    pub moved: u32,
    /// Files that stayed.
    pub stayed: Vec<StayedFile>,
    /// A file that does not hold any more what it held before. Nothing moves after that.
    pub damaged: Option<String>,
}

fn archive() -> VolumeId {
    VolumeId::new(ARCHIVE)
}

fn day_of(text: &str) -> Result<Day, FoliumError> {
    text.parse().map_err(|_| refused("That is no date."))
}

fn identical(listed: catalog::Listed) -> IdenticalFile {
    IdenticalFile { copy: listed.copy, path: listed.path, modified: listed.modified }
}

#[uniffi::export]
impl Folium {
    /// Identical pictures on the drive, and what is in the folder for duplicates.
    pub fn identical_pictures(&self) -> Result<IdenticalReport, FoliumError> {
        let engine = self.engine();
        let found = engine.catalog().duplicates(&archive()).map_err(refused)?;
        let aside = engine.catalog().aside_report(&archive()).map_err(refused)?;
        let group = |group: catalog::DuplicateGroup| IdenticalPictures {
            asset: group.asset,
            capture: group.capture,
            size: group.size,
            stays: identical(group.stays),
            others: group.others.into_iter().map(identical).collect(),
            keep_all: group.keep_all,
        };
        let staying = found.not_offered.into_iter().map(|(path, why)| StayingFile {
            path,
            why: match why {
                catalog::NotOffered::LivePhoto => NotOffered::LivePhoto,
                catalog::NotOffered::Companions => NotOffered::Companions,
                catalog::NotOffered::Apart => NotOffered::Apart,
                catalog::NotOffered::Name => NotOffered::Name,
                catalog::NotOffered::Library => NotOffered::Library,
            },
        });
        let only = aside.only.into_iter();
        Ok(IdenticalReport {
            groups: found.groups.into_iter().map(group).collect(),
            staying: staying.collect(),
            in_duplicates: aside.files + aside.unread.len() as u64,
            proven: aside.proven,
            only: only.map(|o| OnlyInDuplicates { path: o.path, moved: o.moved }).collect(),
            unread: aside
                .unread
                .into_iter()
                .map(|(path, problem)| UnreadDuplicate { path, problem })
                .collect(),
        })
    }

    /// Moves exactly these files to the folder for duplicates. Follow with `work`. Returns how
    /// many of them can still be moved.
    pub fn move_aside(&self, copies: Vec<i64>) -> Result<u32, FoliumError> {
        let mut engine = self.engine();
        let units = engine.catalog().aside_units(&archive(), &copies).map_err(refused)?;
        let files = units.iter().map(|unit| unit.files.len()).sum();
        engine.approve_moves(units);
        Ok(count(files))
    }

    /// Lets all files with this content stay where they are, or offers them again.
    pub fn keep_identical(&self, asset: i64, keep: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().keep_all(asset, keep).map_err(refused)
    }

    /// Has the identical files outside the folder for duplicates read again by `read_drive`,
    /// so that it is certain today that they are there.
    pub fn check_identical(&self) {
        self.checks_identical.store(true, Ordering::SeqCst);
    }

    /// The photos in the folder for undated ones.
    pub fn undated_photos(&self) -> Result<Vec<UndatedPhoto>, FoliumError> {
        let found = self.engine().catalog().undated(&archive()).map_err(refused)?;
        let photo = |photo: catalog::Undated| {
            let is_sent = photo.paths.iter().any(|path| file_name(path).contains("-WA"));
            UndatedPhoto {
                capture: photo.capture,
                day: photo.found.map(|(day, _)| day.to_string()),
                origin: photo.found.map(|(_, origin)| match origin {
                    catalog::DateOrigin::Typed => DateOrigin::Typed,
                    catalog::DateOrigin::File => DateOrigin::File,
                    catalog::DateOrigin::Name if is_sent => DateOrigin::Sent,
                    catalog::DateOrigin::Name => DateOrigin::Name,
                }),
                paths: photo.paths,
                waits: photo.waits,
                left_out: photo.left_out,
                is_shown: photo.is_shown,
                shares_settings: photo.shares_settings,
            }
        };
        Ok(found.into_iter().map(photo).collect())
    }

    /// Moves these photos to the folders of these days, if the list still says the same. Follow
    /// with `work`. Returns how many files can be moved.
    pub fn move_dated(&self, photos: Vec<DatedPhoto>) -> Result<u32, FoliumError> {
        let asked: Vec<_> = photos
            .iter()
            .map(|photo| Ok((photo.capture, day_of(&photo.day)?)))
            .collect::<Result<_, FoliumError>>()?;
        let mut engine = self.engine();
        let units = engine.catalog_mut().dated_units(&archive(), &asked).map_err(refused)?;
        let files = units.iter().map(|unit| unit.files.len()).sum();
        engine.approve_moves(units);
        Ok(count(files))
    }

    /// What a date for these photos would do to their files.
    pub fn date_effect(&self, captures: Vec<i64>) -> Result<DateEffect, FoliumError> {
        let engine = self.engine();
        let (files, some_stay) =
            engine.catalog().files_to_date(&archive(), &captures).map_err(refused)?;
        Ok(DateEffect { files: count(files.len()), some_stay })
    }

    /// Says that the date Folium found for a photo is wrong, or takes that back.
    pub fn refuse_date(&self, capture: i64, refuse: bool) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        engine.catalog_mut().keep_undated(capture, refuse).map_err(refused)?;
        engine.dates_changed().map_err(refused)
    }

    /// Says when photos were taken whose files do not. `day` is `YYYY-MM-DD` and `time` is
    /// `HH:MM`. Files in the folder for undated photos leave it with the next `work`.
    pub fn add_date(
        &self,
        captures: Vec<i64>,
        day: String,
        time: Option<String>,
    ) -> Result<(), FoliumError> {
        let time = time.map(|time| format!("{day}T{time}:00").parse::<CaptureTime>());
        let time = time.transpose().map_err(|_| refused("That is no time."))?;
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        catalog.date_photos(&archive(), &captures, day_of(&day)?, time).map_err(refused)?;
        engine.dates_changed().map_err(refused)?;
        engine.asked_for_moves();
        Ok(())
    }

    /// Takes back the dates that somebody gave these photos. Their files stay where they are.
    pub fn remove_date(&self, captures: Vec<i64>) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        engine.catalog_mut().take_dates_back(&archive(), &captures).map_err(refused)?;
        engine.dates_changed().map_err(refused)
    }

    /// Which of these photos have no date at all.
    pub fn without_date(&self, captures: Vec<i64>) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog().without_date(&captures).map_err(refused)
    }

    /// Which of these photos do not say themselves when they were taken.
    pub fn can_be_dated(&self, captures: Vec<i64>) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog().can_be_dated(&captures).map_err(refused)
    }

    /// The moves that can be put back, the latest first. Files that are not what they were come
    /// with them.
    pub fn finished_moves(&self) -> Result<Vec<FinishedMove>, FoliumError> {
        let made = self.engine().catalog().made_moves(&archive()).map_err(refused)?;
        let finished = |made: catalog::MadeMove| FinishedMove {
            id: made.id,
            request: made.request,
            is_aside: made.kind == MoveKind::Aside,
            from: made.from,
            to: made.to,
            stays: made.stays,
            at: made.at,
            damaged: made.damaged,
        };
        Ok(made.into_iter().map(finished).collect())
    }

    /// Puts files back to where they were, with those that moved together with them. Follow with
    /// `work`. With `stay` they are not suggested again. Returns how many files can go back.
    pub fn put_back(&self, moves: Vec<i64>, stay: bool) -> Result<u32, FoliumError> {
        let mut engine = self.engine();
        if stay {
            engine.catalog_mut().stay_back(&moves).map_err(refused)?;
        }
        let units = engine.catalog().back_units(&archive(), &moves).map_err(refused)?;
        let files = units.iter().map(|unit| unit.files.len()).sum();
        engine.approve_moves(units);
        Ok(count(files))
    }

    /// Stops after the files that are moving now. Days that were typed wait to be asked for.
    pub fn stop_moves(&self) -> Result<(), FoliumError> {
        self.engine().stop_moves().map_err(refused)
    }

    /// What the moves are doing.
    pub fn moves_state(&self) -> MovesState {
        let mut engine = self.engine();
        let (can_move, asks) = (engine.can_move(), engine.question().is_some());
        let (waiting, report) = engine.moves();
        let stayed = |(path, why): &(String, LeftBecause)| StayedFile {
            path: path.clone(),
            why: match why {
                LeftBecause::Changed => StayedBecause::Changed,
                LeftBecause::NameTaken => StayedBecause::NameTaken,
                LeftBecause::NewNameTaken => StayedBecause::NewNameTaken,
                LeftBecause::Parted => StayedBecause::Parted,
                LeftBecause::NoName => StayedBecause::NoName,
                LeftBecause::Drive(reason) => StayedBecause::Drive { reason: reason.clone() },
            },
        };
        MovesState {
            can_move,
            asks,
            waiting: count(waiting),
            moved: count(usize::try_from(report.moved).unwrap_or(usize::MAX)),
            stayed: report.left.iter().map(stayed).collect(),
            damaged: report.damaged.clone(),
        }
    }

    /// Synthetic: puts copies of photos, photos without a date and an old folder `Duplicates` on
    /// the drive.
    pub fn simulate_untidy_drive(&self) {
        for (path, bytes, modified) in untidy_files() {
            self.mac.place_dated(ARCHIVE, &path, bytes, modified);
        }
        self.drive_replaced();
    }

    /// Synthetic: formats the drive so that it cannot move files safely.
    pub fn simulate_drive_without_moves(&self) {
        self.mac.refuse_moves(true);
        self.drive_replaced();
    }

    /// Synthetic: lets the next file that moves be damaged by it.
    pub fn simulate_damaging_move(&self) {
        self.mac.disturb_move(folium_testkit::synthetic::MoveFault::Overwritten);
    }
}
