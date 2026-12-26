//! The two moves on the archive drive that Dave confirmed, and putting back (ADR 020).
//!
//! A file is moved only after it was read in full, and read again where it is now. Everything
//! that is about to happen is written down first, so that whatever interrupts it can be told
//! apart later from a loss.

use crate::inventory::{DriveReader, DriveStore, is_there};
use crate::ports::*;
use crate::{Engine, EngineError, Look, Step};
use alloc::collections::{BTreeSet, VecDeque};
use alloc::string::{String, ToString};
use alloc::vec::Vec;
use folium_domain::{
    ArchivePath, ContentDigest, Day, MediaKind, VolumeId, aside_place, beside, dated_place,
    is_beside,
};

/// How many names are tried before a file is left where it is.
const NAMES: u32 = 1000;

/// Why a file has a new place.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoveKind {
    /// It is a duplicate, and goes to the folder for duplicates.
    Aside,
    /// Its day is known now, so it leaves the folder for undated photos.
    Dated,
    /// It goes back to where it was.
    Back,
}

/// What the adapter needs to know about one move.
#[derive(Clone, Copy, Debug)]
pub struct Relocation<'a> {
    /// Which of the moves it is.
    pub kind: MoveKind,
    /// Where the file is.
    pub from: &'a ArchivePath,
    /// Where it goes.
    pub to: &'a ArchivePath,
    /// For a duplicate, the identical file that stays.
    pub stays: Option<&'a ArchivePath>,
}

/// Gives a file another place on the same drive. Nothing else can.
pub trait DriveMover {
    /// Whether the format of the drive renames without overwriting, and keeps a journal, so that
    /// an interruption cannot damage an entry.
    fn can_move(&mut self, volume: &VolumeId) -> Result<bool, ArchiveError>;
    /// Renames one ordinary file and makes that durable. Fails with `Exists` if anything has the
    /// new name, whatever its capitals. For a duplicate it refuses if both names lead to one
    /// file. It never copies, follows a link or leaves the drive.
    fn relocate(&mut self, volume: &VolumeId, to: Relocation<'_>)
    -> Result<Revision, ArchiveError>;
}

/// A file as the catalog knows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Known {
    /// Where it is.
    pub path: ArchivePath,
    /// Its size and date.
    pub revision: Revision,
    /// Its content.
    pub digest: ContentDigest,
}

/// One file of a move.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MoveFile {
    /// The copy in the catalog.
    pub copy: i64,
    /// The file.
    pub file: Known,
    /// For a duplicate, the identical file that stays.
    pub stays: Option<Known>,
    /// For a file that goes back, where to.
    pub back_to: Option<ArchivePath>,
}

/// Files that move together or not at all.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MoveUnit {
    /// Which of the moves it is.
    pub kind: MoveKind,
    /// The request that it was asked for with, so that all of that can be put back at once.
    pub request: i64,
    /// The day, for files that leave the folder for undated photos.
    pub day: Option<Day>,
    /// What moves. Photos come before the settings beside them.
    pub files: Vec<MoveFile>,
}

/// One file with its new place, as it is written down before it moves.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlannedMove {
    /// Catalog identifier.
    pub id: i64,
    /// Which of the moves it is.
    pub kind: MoveKind,
    /// The file.
    pub file: MoveFile,
    /// Its new place.
    pub to: ArchivePath,
}

/// What became of a planned move.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoveEnd {
    /// It is at its new place, and was read there.
    Moved(Revision),
    /// It is where it was.
    Left,
    /// Something else is at one of the two places, so nothing is concluded.
    Unclear,
    /// It is at its new place and does not hold what it held before.
    Damaged,
}

/// Why a file stays where it is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LeftBecause {
    /// It, or the file that would stay, is not the one that was listed.
    Changed,
    /// Its old place is taken.
    NameTaken,
    /// Something took its new place just before it.
    NewNameTaken,
    /// Other files of its photo have moved already, and then something came in between.
    Parted,
    /// No name is free, or none can be written.
    NoName,
    /// The drive gave this reason.
    Drive(String),
}

/// What the moves did since they were last asked for.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MoveReport {
    /// Files that are at their new place.
    pub moved: u64,
    /// Files that stayed, with the reason.
    pub left: Vec<(String, LeftBecause)>,
    /// A file that does not hold any more what it held before it moved. Nothing moves after that.
    pub damaged: Option<String>,
}

/// Durable memory of the moves. Every method commits before it returns.
pub trait MoveStore {
    /// Writes down where files are about to go.
    fn plan_moves(
        &mut self,
        volume: &VolumeId,
        kind: MoveKind,
        request: i64,
        files: &[(MoveFile, ArchivePath)],
    ) -> Result<Vec<PlannedMove>, CatalogError>;
    /// The first planned move of a drive whose end nobody has written down.
    fn open_move(&self, volume: &VolumeId) -> Result<Option<PlannedMove>, CatalogError>;
    /// Writes down what became of a move. The known copy follows its file.
    fn settle_move(&mut self, planned: &PlannedMove, end: MoveEnd) -> Result<(), CatalogError>;
    /// A photo in the folder for undated ones whose day the photographer typed, and that was not
    /// tried since the look began.
    fn next_dated(&mut self, look: i64) -> Result<Option<MoveUnit>, CatalogError>;
    /// Days that were typed do not move anything by themselves any more. They stay known, and
    /// wait to be asked for like those that Folium found.
    fn hold_dated(&mut self) -> Result<(), CatalogError>;
    /// Whether every photo of these files still has the day of the unit. Somebody may have
    /// changed it, taken it back or refused it since the files were asked for.
    fn has_that_day(&self, unit: &MoveUnit) -> Result<bool, CatalogError>;
    /// Whether other files of the same photo have moved with the same request.
    fn is_parted(&self, planned: &PlannedMove) -> Result<bool, CatalogError>;
    /// This file does not hold what is known about it, or cannot be read. It is no copy of
    /// anything until somebody has read it.
    fn file_differs(&mut self, volume: &VolumeId, path: &ArchivePath) -> Result<(), CatalogError>;
}

/// Where one unit stands.
enum Stage {
    /// Nobody knows where this file of an earlier connection is.
    Find,
    /// This one is read before any of them moves.
    Check(usize),
    /// The same for the one that stays.
    CheckStay(usize),
    /// This one gets its new name.
    Rename(usize),
    /// This one is read at its new place.
    ReadAgain(usize, Revision),
}

struct Active {
    unit: MoveUnit,
    /// Empty until everything was read.
    planned: Vec<PlannedMove>,
    stage: Stage,
}

#[derive(Default)]
pub(crate) struct Moves {
    waiting: VecDeque<MoveUnit>,
    active: Option<Active>,
    report: MoveReport,
    /// Set once every planned move has an end. A crash may have left one without.
    settled: bool,
    /// Somebody else lists the drive. A file that moves meanwhile would look like a lost one.
    held: bool,
    /// Whether this drive can move files, once it was asked.
    pub(crate) possible: Option<bool>,
}

/// What a look at one file showed.
enum Seen {
    Right,
    Changed,
    Away,
    Unreadable(String),
}

fn away(error: &ArchiveError) -> bool {
    matches!(error, ArchiveError::Unavailable | ArchiveError::WrongVolume)
}

impl<S, A, C, F> Engine<S, A, C, F>
where
    S: CardSource,
    A: ArchiveVolume + DriveReader + DriveMover,
    C: Catalog + crate::FeedStore + DriveStore + MoveStore,
    F: crate::FeedSource,
{
    /// The photographer asked for these moves. They begin once nothing else has to be done, and
    /// wait for the drive if it leaves. After a restart they have to be asked for again.
    pub fn approve_moves(&mut self, mut units: Vec<MoveUnit>) {
        self.asked_for_moves();
        let active = self.moves.active.iter().map(|active| &active.unit);
        let queued: BTreeSet<_> =
            self.moves.waiting.iter().chain(active).flat_map(copies).collect();
        units.retain(|unit| !copies(unit).any(|copy| queued.contains(&copy)));
        self.moves.waiting.extend(units);
    }

    /// A new request begins, so the report about the last one ends. `approve_moves` does this
    /// itself. A day that was typed needs it.
    pub fn asked_for_moves(&mut self) {
        if self.moves.waiting.is_empty() && self.moves.active.is_none() {
            self.moves.report = MoveReport::default();
        }
    }

    /// Somebody changed, took back or refused the date of photos. Files that wait to go to
    /// another day do not go there.
    pub fn dates_changed(&mut self) -> Result<(), EngineError> {
        for unit in core::mem::take(&mut self.moves.waiting) {
            if self.is_still_wanted(&unit)? {
                self.moves.waiting.push_back(unit);
            }
        }
        Ok(())
    }

    fn is_still_wanted(&self, unit: &MoveUnit) -> Result<bool, EngineError> {
        Ok(unit.kind != MoveKind::Dated || self.catalog.has_that_day(unit)?)
    }

    /// Stops after the files that are moving now. Nothing begins again by itself.
    pub fn stop_moves(&mut self) -> Result<(), EngineError> {
        // Files that are only being read are not moving yet.
        self.moves.active.take_if(|active| active.planned.is_empty());
        self.stop_waiting()
    }

    fn stop_waiting(&mut self) -> Result<(), EngineError> {
        self.moves.waiting.clear();
        Ok(self.catalog.hold_dated()?)
    }

    /// Somebody is about to list the drive apart from this. No file begins to move until
    /// `scan_ended`. Returns `false` if some are moving now: then the drive cannot be listed.
    pub fn scan_begins(&mut self) -> Result<bool, EngineError> {
        let moving = self.moves.active.is_some()
            || self.question.is_none() && self.catalog.open_move(&self.designated)?.is_some();
        self.moves.held = !moving;
        Ok(!moving)
    }

    /// That listing has ended, however it did.
    pub fn scan_ended(&mut self) {
        self.moves.held = false;
    }

    /// How many files still have to move, and what became of the others.
    pub fn moves(&self) -> (usize, &MoveReport) {
        let waiting = self.moves.waiting.iter().map(|unit| unit.files.len()).sum::<usize>();
        let active = self.moves.active.as_ref().map_or(0, |active| match active.stage {
            Stage::Rename(at) | Stage::ReadAgain(at, _) => active.planned.len() - at,
            _ => active.unit.files.len(),
        });
        (waiting + active, &self.moves.report)
    }

    /// Whether this drive can move files. `None` if it is not there.
    pub fn can_move(&mut self) -> Option<bool> {
        if self.moves.possible.is_none() {
            self.moves.possible = self.archive.can_move(&self.designated).ok();
        }
        self.moves.possible
    }

    /// The drive left. What was planned is looked for when it is back.
    pub(crate) fn moves_interrupted(&mut self) {
        if let Some(active) = self.moves.active.take()
            && active.planned.is_empty()
        {
            self.moves.waiting.push_front(active.unit);
        }
        self.moves.settled = false;
        self.moves.possible = None;
    }

    /// Finds out what became of moves that were interrupted, and ends them. That goes before
    /// anything else, because until then nobody knows where these files are.
    pub(crate) fn finish_moves(&mut self) -> Result<Option<Step>, EngineError> {
        if self.moves.active.is_some() {
            return self.move_on().map(Some);
        }
        if self.moves.settled || self.moves.held {
            return Ok(None);
        }
        let Some(planned) = self.catalog.open_move(&self.designated)? else {
            self.moves.settled = true;
            return Ok(None);
        };
        let unit = MoveUnit { kind: planned.kind, request: 0, day: None, files: Vec::new() };
        self.moves.active =
            Some(Active { unit, planned: alloc::vec![planned], stage: Stage::Find });
        Ok(Some(Step::Worked))
    }

    /// Begins with the next files, if there are any. Nothing else is to be done.
    pub(crate) fn begin_moves(&mut self) -> Result<Option<Step>, EngineError> {
        let Look::Done(look) = self.look else { return Ok(None) };
        if self.moves.held || self.moves.report.damaged.is_some() || self.can_move() != Some(true) {
            return Ok(None);
        }
        let unit = match self.moves.waiting.pop_front() {
            Some(unit) => unit,
            None => match self.catalog.next_dated(look)? {
                Some(unit) => unit,
                None => return Ok(None),
            },
        };
        if !unit.files.is_empty() {
            self.moves.active = Some(Active { unit, planned: Vec::new(), stage: Stage::Check(0) });
        }
        Ok(Some(Step::Worked))
    }

    /// Reads or renames one file.
    fn move_on(&mut self) -> Result<Step, EngineError> {
        let Some(mut active) = self.moves.active.take() else { return Ok(Step::Worked) };
        let next = match active.stage {
            Stage::Find => self.find(&mut active)?,
            Stage::Check(at) => match self.read_file(&active, at, false) {
                Seen::Right => Some(Stage::CheckStay(at)),
                other => self.not_right(&active, at, false, other)?,
            },
            Stage::CheckStay(at) => match self.read_file(&active, at, true) {
                Seen::Right if !active.planned.is_empty() => Some(Stage::Rename(at)),
                Seen::Right if at + 1 < active.unit.files.len() => Some(Stage::Check(at + 1)),
                Seen::Right => {
                    active.planned = self.plan(&active.unit)?;
                    (!active.planned.is_empty()).then_some(Stage::Rename(0))
                }
                other => self.not_right(&active, at, true, other)?,
            },
            Stage::Rename(at) => self.rename(&active, at)?,
            Stage::ReadAgain(at, revision) => self.read_again(&active, at, revision)?,
        };
        if let Some(stage) = next {
            active.stage = stage;
            self.moves.active = Some(active);
        }
        Ok(Step::Worked)
    }

    fn file_of(active: &Active, at: usize) -> &MoveFile {
        active.planned.get(at).map_or_else(|| &active.unit.files[at], |planned| &planned.file)
    }

    /// Reads a file in full, or the one that stays for it.
    fn read_file(&mut self, active: &Active, at: usize, stays: bool) -> Seen {
        let file = Self::file_of(active, at);
        match if stays { file.stays.as_ref() } else { Some(&file.file) } {
            Some(known) => self.is_right(&known.path, known.revision, known.digest),
            None => Seen::Right,
        }
    }

    fn is_right(&mut self, path: &ArchivePath, revision: Revision, digest: ContentDigest) -> Seen {
        let volume = &self.designated;
        let archive = &mut self.archive;
        let mut same = || match archive.revision(volume, path.as_str()) {
            Ok(now) if now == revision => Seen::Right,
            Err(error) if away(&error) => Seen::Away,
            Err(ArchiveError::Failed(why)) => Seen::Unreadable(why),
            _ => Seen::Changed,
        };
        match same() {
            Seen::Right => {}
            other => return other,
        }
        match self.archive.read_back(volume, path) {
            Ok(found) if found == digest => {}
            Ok(_) | Err(ArchiveError::NotFound) => return Seen::Changed,
            Err(error) if away(&error) => return Seen::Away,
            Err(ArchiveError::Failed(why)) => return Seen::Unreadable(why),
            Err(_) => return Seen::Unreadable("it could not be read".into()),
        }
        // Reading can take long. Somebody may have written into it meanwhile.
        match self.archive.revision(volume, path.as_str()) {
            Ok(now) if now == revision => Seen::Right,
            Err(error) if away(&error) => Seen::Away,
            _ => Seen::Changed,
        }
    }

    /// Nothing of a unit moves if one of its files, or one that stays, is not as it was listed.
    fn not_right(
        &mut self,
        active: &Active,
        at: usize,
        stays: bool,
        seen: Seen,
    ) -> Result<Option<Stage>, EngineError> {
        let why = match seen {
            Seen::Away => {
                self.drive_went_while_moving(active);
                return Ok(None);
            }
            Seen::Unreadable(why) => LeftBecause::Drive(why),
            _ => {
                self.went();
                LeftBecause::Changed
            }
        };
        let file = Self::file_of(active, at);
        let different = if stays { file.stays.as_ref() } else { None }.unwrap_or(&file.file);
        self.catalog.file_differs(&self.designated, &different.path)?;
        self.leave(active, at, why)?;
        Ok(None)
    }

    fn drive_went_while_moving(&mut self, active: &Active) {
        if active.planned.is_empty() {
            self.moves.waiting.push_front(active.unit.clone());
        }
        self.lost = true;
        self.moves.settled = false;
    }

    /// Leaves this file and those after it where they are, and says why.
    fn leave(&mut self, active: &Active, at: usize, why: LeftBecause) -> Result<(), EngineError> {
        for planned in active.planned.iter().skip(at) {
            self.catalog.settle_move(planned, MoveEnd::Left)?;
        }
        let path = Self::file_of(active, at).file.path.to_string();
        self.say_left(active.planned.get(at), path, why)
    }

    fn say_left(
        &mut self,
        planned: Option<&PlannedMove>,
        path: String,
        why: LeftBecause,
    ) -> Result<(), EngineError> {
        let parted = planned.map(|planned| self.catalog.is_parted(planned)).transpose()?;
        let why = if parted == Some(true) { LeftBecause::Parted } else { why };
        self.moves.report.left.push((path, why));
        Ok(())
    }

    /// Finds the first number under which every file of a unit has a free name, and writes the
    /// names down. Returns nothing if there is none.
    fn plan(&mut self, unit: &MoveUnit) -> Result<Vec<PlannedMove>, EngineError> {
        // It may be long ago that somebody asked for it.
        if !self.is_still_wanted(unit)? {
            return Ok(Vec::new());
        }
        for attempt in 0..NAMES {
            let Some(places) = places(unit, attempt) else { break };
            match self.are_free(unit, &places)? {
                Some(true) => {
                    let files: Vec<_> = unit.files.iter().cloned().zip(places).collect();
                    let (volume, request) = (&self.designated, unit.request);
                    return Ok(self.catalog.plan_moves(volume, unit.kind, request, &files)?);
                }
                Some(false) if unit.kind == MoveKind::Back => {
                    let path = unit.files[0].file.path.to_string();
                    self.moves.report.left.push((path, LeftBecause::NameTaken));
                    return Ok(Vec::new());
                }
                Some(false) => {}
                None => {
                    self.moves.waiting.push_front(unit.clone());
                    self.lost = true;
                    return Ok(Vec::new());
                }
            }
        }
        let path = unit.files[0].file.path.to_string();
        self.moves.report.left.push((path, LeftBecause::NoName));
        Ok(Vec::new())
    }

    /// Whether nothing has these names. `None` if the drive went away.
    fn are_free(
        &mut self,
        unit: &MoveUnit,
        places: &[ArchivePath],
    ) -> Result<Option<bool>, EngineError> {
        for place in places {
            if self.catalog.path_known(&self.designated, place)?
                || unit.kind == MoveKind::Dated
                    && MediaKind::of(place.as_str()) != MediaKind::Sidecar
                    && self.catalog.has_other_companions(&self.designated, place)?
            {
                return Ok(Some(false));
            }
            match self.archive.revision(&self.designated, place.as_str()) {
                Err(ArchiveError::NotFound) => {}
                Err(error) if away(&error) => return Ok(None),
                _ => return Ok(Some(false)),
            }
        }
        Ok(Some(true))
    }

    fn rename(&mut self, active: &Active, at: usize) -> Result<Option<Stage>, EngineError> {
        let planned = &active.planned[at];
        let relocation = Relocation {
            kind: planned.kind,
            from: &planned.file.file.path,
            to: &planned.to,
            stays: planned.file.stays.as_ref().map(|known| &known.path),
        };
        match self.archive.relocate(&self.designated, relocation) {
            Ok(revision) => Ok(Some(Stage::ReadAgain(at, revision))),
            Err(error) if away(&error) => {
                self.lost = true;
                self.moves.settled = false;
                Ok(None)
            }
            Err(error) => {
                // The drive may have failed after it gave the file its new name.
                match self.where_is(planned) {
                    (Ok(None), Ok(Some(revision))) => {
                        return Ok(Some(Stage::ReadAgain(at, revision)));
                    }
                    // Nobody knows where the file is until the drive answers again.
                    (Err(error), _) | (_, Err(error)) => {
                        self.lost |= away(&error);
                        self.moves.settled = false;
                        return Ok(None);
                    }
                    _ => {}
                }
                let why = match error {
                    ArchiveError::Exists if planned.kind == MoveKind::Back => {
                        LeftBecause::NameTaken
                    }
                    ArchiveError::Exists => LeftBecause::NewNameTaken,
                    ArchiveError::Failed(why) => LeftBecause::Drive(why),
                    _ => LeftBecause::Changed,
                };
                self.leave(active, at, why)?;
                // It says what is there now.
                self.went();
                Ok(None)
            }
        }
    }

    fn read_again(
        &mut self,
        active: &Active,
        at: usize,
        revision: Revision,
    ) -> Result<Option<Stage>, EngineError> {
        let planned = &active.planned[at];
        match self.is_right(&planned.to, revision, planned.file.file.digest) {
            Seen::Right => {}
            Seen::Away => {
                self.lost = true;
                self.moves.settled = false;
                return Ok(None);
            }
            Seen::Changed | Seen::Unreadable(_) => {
                self.catalog.settle_move(planned, MoveEnd::Damaged)?;
                for later in &active.planned[at + 1..] {
                    self.catalog.settle_move(later, MoveEnd::Left)?;
                }
                self.moves.report.damaged = Some(planned.to.to_string());
                self.stop_waiting()?;
                self.went();
                return Ok(None);
            }
        }
        self.catalog.settle_move(planned, MoveEnd::Moved(revision))?;
        self.moves.report.moved += 1;
        self.lost_copies = true;
        if let Some(stays) = &planned.file.stays {
            let file = crate::inventory::DriveFile {
                path: stays.path.to_string(),
                revision: stays.revision,
            };
            if let Ok(false) = is_there(&mut self.archive, &self.designated, &file) {
                // Somebody took it away in this moment. The next look says what is missing.
                self.moves.waiting.clear();
                self.went();
            }
        }
        let Some(next) = active.planned.get(at + 1) else { return Ok(None) };
        // One reading of the file that stays is good for one move.
        let stays = |planned: &PlannedMove| planned.file.stays.as_ref().map(|s| s.path.clone());
        let again = stays(next).is_some()
            && active.planned[..=at].iter().any(|earlier| stays(earlier) == stays(next));
        Ok(Some(if again { Stage::CheckStay(at + 1) } else { Stage::Rename(at + 1) }))
    }

    /// What is at the old place and at the new one.
    #[allow(clippy::type_complexity, reason = "a named struct would be used once")]
    fn where_is(
        &mut self,
        planned: &PlannedMove,
    ) -> (Result<Option<Revision>, ArchiveError>, Result<Option<Revision>, ArchiveError>) {
        let mut there =
            |path: &ArchivePath| match self.archive.revision(&self.designated, path.as_str()) {
                Ok(revision) => Ok(Some(revision)),
                Err(ArchiveError::NotFound) => Ok(None),
                Err(error) => Err(error),
            };
        (there(&planned.file.file.path), there(&planned.to))
    }

    /// Where a file is whose move was interrupted.
    fn find(&mut self, active: &mut Active) -> Result<Option<Stage>, EngineError> {
        let planned = &mut active.planned[0];
        match self.where_is(planned) {
            (Ok(None), Ok(Some(revision))) => {
                // It has moved, perhaps long ago. Nobody knows what became of the one that
                // stays since then, and it proves something only if it is read now.
                if let Some(stays) = planned.file.stays.take() {
                    match self.is_right(&stays.path, stays.revision, stays.digest) {
                        Seen::Right => planned.file.stays = Some(stays),
                        Seen::Away => {
                            self.lost = true;
                            self.moves.settled = false;
                            return Ok(None);
                        }
                        Seen::Changed | Seen::Unreadable(_) => {
                            self.catalog.file_differs(&self.designated, &stays.path)?;
                            self.went();
                        }
                    }
                }
                Ok(Some(Stage::ReadAgain(0, revision)))
            }
            // It is checked again and then goes on, because half a photo is worse than either.
            (Ok(Some(_)), Ok(None)) => Ok(Some(Stage::Check(0))),
            (Err(error), _) | (_, Err(error)) if away(&error) => {
                self.lost = true;
                self.moves.settled = false;
                Ok(None)
            }
            _ => {
                self.catalog.settle_move(planned, MoveEnd::Unclear)?;
                let path = planned.file.file.path.to_string();
                self.say_left(Some(&*planned), path, LeftBecause::Changed)?;
                self.went();
                Ok(None)
            }
        }
    }
}

fn copies(unit: &MoveUnit) -> impl Iterator<Item = i64> + '_ {
    unit.files.iter().map(|file| file.copy)
}

/// The `attempt`-th names for the files of a unit, or `None` if they cannot be written.
fn places(unit: &MoveUnit, attempt: u32) -> Option<Vec<ArchivePath>> {
    let mut places: Vec<ArchivePath> = Vec::new();
    for file in &unit.files {
        let path = file.file.path.as_str();
        let place = match unit.kind {
            MoveKind::Back => (attempt == 0).then(|| file.back_to.clone())??,
            MoveKind::Aside => aside_place(path, attempt).ok()?,
            MoveKind::Dated => {
                let photo = unit.files[..places.len()]
                    .iter()
                    .zip(&places)
                    .find(|(photo, _)| is_beside(path, photo.file.path.as_str()));
                match photo {
                    Some((photo, there)) if MediaKind::of(path) == MediaKind::Sidecar => {
                        beside(path, photo.file.path.as_str(), there, 0)?
                    }
                    _ => dated_place(path, unit.day?, attempt).ok()?,
                }
            }
        };
        places.push(place);
    }
    let distinct: BTreeSet<_> =
        places.iter().map(|place| place.as_str().to_ascii_lowercase()).collect();
    (distinct.len() == places.len()).then_some(places)
}
