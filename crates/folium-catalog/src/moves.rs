//! What may move on the archive drive, what did, and what is only among the duplicates (ADR 020).

use crate::{Result, SqliteCatalog, failed, scans};
use folium_domain::{
    ASIDE, ArchivePath, CaptureTime, Day, MediaKind, VolumeId, aside_place, date_in_name,
    dated_place, is_aside, is_beside, stem,
};
use folium_engine::moves::{Known, MoveEnd, MoveFile, MoveKind, MoveStore, MoveUnit, PlannedMove};
use folium_engine::ports::{CatalogError, Revision};
use rusqlite::{Connection, OptionalExtension, Row, Transaction, params};
use std::collections::{BTreeMap, BTreeSet};

/// macOS takes no longer path. The drive's own name needs some of it.
const LONGEST: usize = 900;

/// A file on the drive that a list shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Listed {
    /// The copy in the catalog.
    pub copy: i64,
    /// Where it is.
    pub path: String,
    /// Its date on the drive, in seconds since 1970.
    pub modified: i64,
}

/// Files with the same content.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DuplicateGroup {
    /// The content.
    pub asset: i64,
    /// The photo that it is.
    pub capture: i64,
    /// Length of each of them.
    pub size: u64,
    /// The one that stays.
    pub stays: Listed,
    /// Those that would move.
    pub others: Vec<Listed>,
    /// The photographer wants all of them to stay where they are.
    pub keep_all: bool,
}

/// Why an identical file is not offered.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum NotOffered {
    /// It is part of a Live Photo, or has a video of its name beside it.
    LivePhoto,
    /// Settings or a voice note lie beside it and would stay behind.
    Companions,
    /// Another file of the same photo is beside it and would not go to the same place.
    Apart,
    /// Its path cannot be written once more below the folder for duplicates.
    Name,
    /// It is in the library of another program.
    Library,
}

/// What *Identical pictures* shows.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Duplicates {
    /// What can be moved.
    pub groups: Vec<DuplicateGroup>,
    /// Identical files that are not offered, with the reason.
    pub not_offered: Vec<(String, NotOffered)>,
}

/// A file that is in the folder for duplicates and nowhere else on the drive.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OnlyAside {
    /// Where it is.
    pub path: String,
    /// The move that brought it there, if Folium did.
    pub moved: Option<i64>,
}

/// What is known about the folder for duplicates.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AsideReport {
    /// Files in it whose content is known.
    pub files: u64,
    /// Those for which an identical file outside was read within the last day.
    pub proven: u64,
    /// Those for which there is no identical file outside.
    pub only: Vec<OnlyAside>,
    /// What is in it and nobody has read, with what is in the way, if anything is.
    pub unread: Vec<(String, Option<String>)>,
}

/// Where a date comes from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DateOrigin {
    /// The photographer typed it.
    Typed,
    /// It is in the file, and was not known when the file was stored.
    File,
    /// It is in the name of the file.
    Name,
}

/// A photo in the folder for undated ones.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Undated {
    /// The photo.
    pub capture: i64,
    /// Its files there, with the settings that go with them.
    pub paths: Vec<String>,
    /// The day, if Folium knows one, and where it is from.
    pub found: Option<(Day, DateOrigin)>,
    /// The photographer typed it, and nobody has tried to move the files since the drive was here.
    pub waits: bool,
    /// The photographer does not want this date.
    pub left_out: bool,
    /// The Catalog shows it on that day already.
    pub is_shown: bool,
    /// Another photo there has the same name and the same settings, so they cannot move alone.
    pub shares_settings: bool,
}

/// A move that was made.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MadeMove {
    /// Identifies it.
    pub id: i64,
    /// What was asked for at once has the same number.
    pub request: i64,
    /// Which of the moves it was.
    pub kind: MoveKind,
    /// Where the file was.
    pub from: String,
    /// Where it went.
    pub to: String,
    /// For a duplicate, where the identical file was that stayed.
    pub stays: Option<String>,
    /// When, in seconds since 1970.
    pub at: i64,
    /// Whether it did not hold any more what it held before. Then it is no duplicate.
    pub damaged: bool,
}

/// A media file that the last look showed, and what is known about it.
struct There {
    path: String,
    kind: MediaKind,
    photo: Option<i64>,
}

fn kind_of(text: &str) -> MoveKind {
    match text {
        "aside" => MoveKind::Aside,
        "dated" => MoveKind::Dated,
        _ => MoveKind::Back,
    }
}

fn text_of(kind: MoveKind) -> &'static str {
    match kind {
        MoveKind::Aside => "aside",
        MoveKind::Dated => "dated",
        MoveKind::Back => "back",
    }
}

fn folder(path: &str) -> &str {
    path.rsplit_once('/').map_or("", |(folder, _)| folder)
}

/// A verified copy with the file as the last look saw it. A file whose date nobody has seen is
/// none of these.
const COPIES: &str = "archive_copies c
     JOIN drive_files f ON f.volume = c.volume AND f.path = c.path AND f.asset_id = c.asset_id
         AND f.problem IS NULL AND f.modified > -9223372036854775808
         AND f.look >= (SELECT max(id) FROM scans WHERE volume = c.volume AND ended IS NOT NULL)
     JOIN assets a ON a.id = c.asset_id
     WHERE c.volume = ?1";
const COUNTS: &str = "c.state IN ('verified', 'found-identical')";
const NOT_MOVING: &str =
    "NOT EXISTS (SELECT 1 FROM moves m WHERE m.copy_id = c.id AND m.state = 'planned')";

/// `c.id, c.path, f.size, f.modified, a.sha256`, from the column `at` on.
fn move_file(row: &Row<'_>, at: usize) -> rusqlite::Result<MoveFile> {
    Ok(MoveFile {
        copy: row.get(at)?,
        file: Known {
            path: crate::archive_path(row, at + 1)?,
            revision: Revision { size: row.get(at + 2)?, modified: row.get(at + 3)? },
            digest: crate::parsed(row, at + 4)?,
        },
        stays: None,
        back_to: None,
    })
}

struct Same {
    listed: Listed,
    size: u64,
    asset: i64,
    capture: i64,
    live: bool,
    keep_all: bool,
    day: Option<Day>,
}

impl SqliteCatalog {
    /// What lies in the same folder under the same name, apart from the ending, with that file
    /// itself.
    fn beside_on(&self, volume: &VolumeId, path: &str) -> Result<Vec<There>> {
        self.all(
            "SELECT f.path, a.photo_id FROM drive_files f LEFT JOIN assets a ON a.id = f.asset_id
             WHERE f.volume = ?1 AND lower(f.path) > lower(?2)
             AND lower(f.path) < lower(?2) || '~' AND NOT f.incomplete
             AND f.look >= (SELECT max(id) FROM scans WHERE volume = ?1 AND ended IS NOT NULL)",
            params![volume.as_str(), stem(path)],
            |r| {
                let path: String = r.get(0)?;
                Ok(There { kind: MediaKind::of(&path), path, photo: r.get(1)? })
            },
        )
    }

    /// Identical pictures on a drive, which one stays, and what is not offered.
    pub fn duplicates(&self, volume: &VolumeId) -> Result<Duplicates> {
        let same = self.all(
            &format!(
                "SELECT c.id, c.path, f.modified, f.size, a.id, a.photo_id, a.keep_all,
                     a.live_photo IS NOT NULL OR k.kinds & 4, substr(k.captured, 1, 10)
                 FROM {COPIES} AND {COUNTS} AND {NOT_MOVING} AND a.kind IN (1, 2)
                 AND a.id IN (SELECT asset_id FROM archive_copies WHERE volume = ?1
                     AND state IN ('verified', 'found-identical')
                     GROUP BY asset_id HAVING count(*) > 1)
                 ORDER BY a.id",
            )
            .replace("WHERE c.volume", "JOIN captures k ON k.id = a.photo_id WHERE c.volume"),
            [volume.as_str()],
            |r| {
                Ok(Same {
                    listed: Listed { copy: r.get(0)?, path: r.get(1)?, modified: r.get(2)? },
                    size: r.get(3)?,
                    asset: r.get(4)?,
                    capture: r.get(5)?,
                    keep_all: r.get(6)?,
                    live: r.get(7)?,
                    day: r.get::<_, String>(8)?.parse().ok(),
                })
            },
        )?;
        let mut found = Duplicates::default();
        for same in same.chunk_by(|a, b| a.asset == b.asset) {
            let (mut usable, not): (Vec<_>, Vec<_>) = same.iter().partition(|file| {
                let path = file.listed.path.as_str();
                let picture = matches!(MediaKind::of(path), MediaKind::Raw | MediaKind::Image);
                picture && !scans::in_library(path)
            });
            let library = not.iter().filter(|file| scans::in_library(&file.listed.path));
            found.not_offered.extend(library.map(|f| (f.listed.path.clone(), NotOffered::Library)));
            usable.sort_by_key(|file| {
                let path = file.listed.path.as_str();
                let dated = file.day.and_then(|day| dated_place(path, day, 0).ok());
                let there = dated.is_some_and(|place| folder(place.as_str()) == folder(path));
                (file.listed.modified, !there, path.len(), path)
            });
            if let [stays, others @ ..] = &usable[..]
                && !others.is_empty()
            {
                found.groups.push(DuplicateGroup {
                    asset: stays.asset,
                    capture: stays.capture,
                    size: stays.size,
                    stays: stays.listed.clone(),
                    others: others.iter().map(|file| file.listed.clone()).collect(),
                    keep_all: stays.keep_all,
                });
                if stays.live {
                    self.leave_out(&mut found, |_| Some(NotOffered::LivePhoto), stays.asset);
                }
            }
        }
        self.leave_out_what_belongs_together(volume, &mut found)?;
        found.groups.retain(|group| !group.others.is_empty());
        found.not_offered.sort();
        Ok(found)
    }

    fn leave_out(
        &self,
        found: &mut Duplicates,
        why: impl Fn(&str) -> Option<NotOffered>,
        asset: i64,
    ) {
        for group in found.groups.iter_mut().filter(|group| group.asset == asset) {
            group.others.retain(|file| match why(&file.path) {
                Some(why) => {
                    found.not_offered.push((file.path.clone(), why));
                    false
                }
                None => true,
            });
        }
    }

    /// A picture moves only if everything of its photo that lies beside it moves too, and what
    /// stays of it is in one folder.
    fn leave_out_what_belongs_together(
        &self,
        volume: &VolumeId,
        found: &mut Duplicates,
    ) -> Result<()> {
        // Where the file that stays is, for each one that moves.
        let mut moving: BTreeMap<String, String> = BTreeMap::new();
        for group in found.groups.iter().filter(|group| !group.keep_all) {
            for file in &group.others {
                moving.insert(file.path.clone(), folder(&group.stays.path).to_owned());
            }
        }
        let mut beside = BTreeMap::new();
        for path in moving.keys() {
            beside.insert(path.clone(), self.beside_on(volume, path)?);
        }
        let mut stay: BTreeMap<String, NotOffered> = BTreeMap::new();
        loop {
            let mut more = Vec::new();
            for (path, stays) in &moving {
                let mut others = beside[path].iter().filter(|other| other.path != *path);
                let why = others.find_map(|other| match other.kind {
                    MediaKind::Sidecar if is_beside(&other.path, path) => {
                        Some(NotOffered::Companions)
                    }
                    _ if !stem(&other.path).eq_ignore_ascii_case(stem(path)) => None,
                    MediaKind::Video => Some(NotOffered::LivePhoto),
                    MediaKind::Raw | MediaKind::Image => {
                        (moving.get(&other.path) != Some(stays)).then_some(NotOffered::Apart)
                    }
                    _ => None,
                });
                let fits = aside_place(path, 0).is_ok_and(|place| place.as_str().len() <= LONGEST)
                    && ArchivePath::new(&**path).is_ok();
                if let Some(why) = why.or((!fits).then_some(NotOffered::Name)) {
                    more.push((path.clone(), why));
                }
            }
            if more.is_empty() {
                break;
            }
            for (path, why) in more {
                moving.remove(&path);
                stay.insert(path, why);
            }
        }
        for group in &mut found.groups {
            group.others.retain(|file| !stay.contains_key(&file.path));
        }
        found.not_offered.extend(stay);
        Ok(())
    }

    /// The photographer asked to move exactly these files aside. What has become impossible
    /// since the list was shown is left out.
    pub fn aside_units(&self, volume: &VolumeId, copies: &[i64]) -> Result<Vec<MoveUnit>> {
        let asked: BTreeSet<_> = copies.iter().collect();
        let mut units: BTreeMap<String, MoveUnit> = BTreeMap::new();
        for group in self.duplicates(volume)?.groups.into_iter().filter(|group| !group.keep_all) {
            let stays = self.known_file(volume, group.stays.copy)?;
            for file in group.others {
                let Some(mut moving) = self.known_file(volume, file.copy)? else { continue };
                moving.stays = stays.clone().map(|stays| stays.file);
                units
                    .entry(stem(&file.path).to_ascii_lowercase())
                    .or_insert_with(|| unit_of(MoveKind::Aside, None))
                    .files
                    .push(moving);
            }
        }
        let mut units: Vec<_> = units.into_values().collect();
        units.retain(|unit| {
            unit.files.iter().all(|file| asked.contains(&file.copy) && file.stays.is_some())
        });
        self.numbered(MoveKind::Aside, units)
    }

    /// Remembers that these were asked for at once.
    fn numbered(&self, kind: MoveKind, mut units: Vec<MoveUnit>) -> Result<Vec<MoveUnit>> {
        if !units.is_empty() {
            let request = new_request(&self.db, kind)?;
            units.iter_mut().for_each(|unit| unit.request = request);
        }
        Ok(units)
    }

    fn known_file(&self, volume: &VolumeId, copy: i64) -> Result<Option<MoveFile>> {
        let found = self.all(
            &format!(
                "SELECT c.id, c.path, f.size, f.modified, a.sha256 FROM {COPIES} AND c.id = ?2"
            ),
            params![volume.as_str(), copy],
            |r| move_file(r, 0),
        )?;
        Ok(found.into_iter().next())
    }

    /// Whether all files with this content stay where they are, from now on.
    pub fn keep_all(&mut self, asset: i64, keep: bool) -> Result<()> {
        self.run("UPDATE assets SET keep_all = ?2 WHERE id = ?1", params![asset, keep]).map(drop)
    }

    /// What is in the folder for duplicates, and what is nowhere else.
    pub fn aside_report(&self, volume: &VolumeId) -> Result<AsideReport> {
        const OUTSIDE: &str = "SELECT 1 FROM archive_copies v WHERE v.volume = c.volume
             AND v.asset_id = c.asset_id AND v.state IN ('verified', 'found-identical')";
        let (files, proven) = self
            .db
            .prepare_cached(&format!(
                "SELECT count(*), coalesce(sum(EXISTS ({OUTSIDE}
                     AND v.verified_at > unixepoch() - 86400)), 0)
                 FROM archive_copies c WHERE c.volume = ?1 AND c.state = 'aside'"
            ))
            .and_then(|mut s| s.query_row([volume.as_str()], |r| Ok((r.get(0)?, r.get(1)?))))
            .map_err(failed)?;
        let only = self.all(
            &format!(
                "SELECT c.path, (SELECT max(m.id) FROM moves m WHERE m.copy_id = c.id
                     AND m.state = 'moved' AND m.to_path = c.path AND m.kind = 'aside')
                 FROM archive_copies c WHERE c.volume = ?1 AND c.state = 'aside'
                 AND NOT EXISTS ({OUTSIDE}) ORDER BY c.path"
            ),
            [volume.as_str()],
            |r| Ok(OnlyAside { path: r.get(0)?, moved: r.get(1)? }),
        )?;
        // What a look could not open is no file for it, and may hold some.
        let unread = self.all(
            "WITH latest AS (SELECT max(id) AS id FROM scans WHERE volume = ?1 AND ended IS NOT NULL)
             SELECT path, max(why) FROM (
                 SELECT f.path, CASE WHEN f.incomplete THEN 'it is not complete' ELSE f.problem END
                     AS why
                 FROM drive_files f, latest WHERE f.volume = ?1 AND f.look >= latest.id
                 AND lower(f.path) > lower(?2) || '/' AND lower(f.path) < lower(?2) || '0'
                 AND f.asset_id IS NULL
                 UNION ALL SELECT p.path, p.reason FROM scan_problems p, latest
                 WHERE p.scan_id = latest.id AND (folium_aside(p.path) OR lower(p.path) = lower(?2)))
             GROUP BY path ORDER BY path",
            [volume.as_str(), ASIDE],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        Ok(AsideReport { files, proven, only, unread })
    }

    /// One file outside for each content in the folder for duplicates that was not read within
    /// the last day.
    pub fn unproven_outside(
        &self,
        volume: &VolumeId,
    ) -> Result<Vec<folium_engine::inventory::DriveFile>> {
        self.all(
            &format!(
                "SELECT path, size, modified FROM (SELECT f.path, f.size, f.modified,
                     row_number() OVER (PARTITION BY a.id ORDER BY f.path) AS place,
                     max(c.verified_at) OVER (PARTITION BY a.id) AS verified_at
                     FROM {COPIES} AND {COUNTS} AND a.id IN (SELECT asset_id FROM archive_copies
                         WHERE volume = ?1 AND state = 'aside'))
                 WHERE place = 1 AND verified_at <= unixepoch() - 86400 ORDER BY path"
            ),
            [volume.as_str()],
            |r| {
                Ok(folium_engine::inventory::DriveFile {
                    path: r.get(0)?,
                    revision: Revision { size: r.get(1)?, modified: r.get(2)? },
                })
            },
        )
    }

    /// The photos in the folder for undated ones.
    pub fn undated(&self, volume: &VolumeId) -> Result<Vec<Undated>> {
        let photos = self.all(
            &format!(
                "SELECT DISTINCT a.photo_id, k.captured, k.keep_undated, g.origin,
                     coalesce(g.open, 0)
                 FROM {COPIES} AND {COUNTS} AND a.kind IN (1, 2, 4)
                 AND c.path > 'Undated/' AND c.path < 'Undated0' ORDER BY a.photo_id"
            )
            .replace(
                "WHERE c.volume",
                "JOIN captures k ON k.id = a.photo_id
                 LEFT JOIN given_dates g ON g.capture_id = k.id AND g.day IS NOT NULL
                 WHERE c.volume",
            ),
            [volume.as_str()],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, bool>(2)?,
                    r.get::<_, Option<String>>(3)?,
                    r.get::<_, bool>(4)?,
                ))
            },
        )?;
        let today = self.today()?;
        let mut seen = BTreeSet::new();
        let mut undated = Vec::new();
        for (capture, captured, left_out, origin, waits) in photos {
            if seen.contains(&capture) {
                continue;
            }
            let (files, shares_settings) = self.undated_files(volume, capture)?;
            seen.extend(self.mates(volume, capture)?);
            let paths: Vec<_> = files.iter().map(|f| f.file.path.to_string()).collect();
            let known = captured.get(..10).and_then(|day| day.parse::<Day>().ok());
            let origin = match origin.as_deref() {
                Some("typed") => DateOrigin::Typed,
                Some(_) => DateOrigin::Name,
                None => DateOrigin::File,
            };
            let in_name = || paths.iter().find_map(|path| date_in_name(path));
            let found = known
                .map(|day| (day, origin))
                .or_else(|| in_name().map(|(day, _)| (day, DateOrigin::Name)))
                .filter(|(day, origin)| {
                    let day = day.to_string();
                    day <= today && (*origin != DateOrigin::Name || day.as_str() >= "1990-01-01")
                });
            let waits = waits && !left_out;
            let is_shown = known.is_some();
            undated.push(Undated {
                capture,
                paths,
                found,
                waits,
                left_out,
                is_shown,
                shares_settings,
            });
        }
        Ok(undated)
    }

    /// The day that it is by now in some place on earth. The local one would need a file of the
    /// system.
    fn today(&self) -> Result<String> {
        self.db.query_row("SELECT date('now', '+14 hours')", [], |r| r.get(0)).map_err(failed)
    }

    /// The photo, and others in the folder for undated ones that had the same folder and name at
    /// one source at the same time. A RAW and its JPEG without a date are never joined, and
    /// belong together. A camera uses its card and its names again, so on a card only what was
    /// imported together counts.
    fn mates(&self, volume: &VolumeId, capture: i64) -> Result<Vec<i64>> {
        const BESIDE: &str = "t.path > folium_stem(s.path) AND t.path < folium_stem(s.path) || '~'
             AND folium_stem(t.path) = folium_stem(s.path)";
        // CROSS JOIN keeps this order. Otherwise SQLite may compare a whole import with itself.
        const THERE: &str =
            "CROSS JOIN captures k ON k.id = b.photo_id AND (k.captured = '' OR EXISTS
                 (SELECT 1 FROM given_dates g WHERE g.capture_id = k.id AND g.day IS NOT NULL))
             CROSS JOIN archive_copies c ON c.asset_id = b.id AND c.volume = ?2
                 AND c.state IN ('verified', 'found-identical')
                 AND c.path > 'Undated/' AND c.path < 'Undated0'
             WHERE a.photo_id = ?1 AND a.kind IN (1, 2) AND a.kind <> b.kind
             AND b.kind IN (1, 2) AND b.photo_id <> a.photo_id";
        let mut mates = self.all(
            &format!(
                "SELECT b.photo_id FROM assets a
                 CROSS JOIN batch_items s ON s.asset_id = a.id
                 CROSS JOIN batches o ON o.id = s.batch_id
                     AND o.source_id NOT IN (SELECT source_id FROM feeds)
                 CROSS JOIN batch_items t ON t.batch_id = s.batch_id AND {BESIDE}
                 CROSS JOIN assets b ON b.id = t.asset_id {THERE}
                 UNION SELECT b.photo_id FROM assets a
                 CROSS JOIN source_copies s ON s.asset_id = a.id AND s.available
                     AND s.source_id IN (SELECT source_id FROM feeds)
                 CROSS JOIN source_copies t ON t.source_id = s.source_id AND t.available
                     AND {BESIDE}
                 CROSS JOIN assets b ON b.id = t.asset_id {THERE}"
            ),
            params![capture, volume.as_str()],
            |r| r.get(0),
        )?;
        mates.insert(0, capture);
        Ok(mates)
    }

    /// What moves together with a photo in the folder for undated ones, photos first, and
    /// whether another photo there would lose settings by it.
    fn undated_files(&self, volume: &VolumeId, capture: i64) -> Result<(Vec<MoveFile>, bool)> {
        self.moving_with(volume, capture, |other| self.have_one_day(capture, other))
    }

    /// The same, if `also` says which other photos move too.
    fn moving_with(
        &self,
        volume: &VolumeId,
        capture: i64,
        also: impl Fn(i64) -> Result<bool>,
    ) -> Result<(Vec<MoveFile>, bool)> {
        let mut photos = self.mates(volume, capture)?;
        loop {
            let mut files = self.files_in_undated(volume, &photos)?;
            let (settings, theirs) = self.settings_in_undated(volume, &files, &photos)?;
            files.extend(settings);
            match theirs {
                // Somebody gave the other photo the same day, so both go.
                Some(Some(other)) if also(other)? => photos.push(other),
                other => return Ok((files, other.is_some())),
            }
        }
    }

    fn files_in_undated(&self, volume: &VolumeId, photos: &[i64]) -> Result<Vec<MoveFile>> {
        self.all(
            &format!(
                "SELECT c.id, c.path, f.size, f.modified, a.sha256 FROM {COPIES} AND {COUNTS}
                 AND {NOT_MOVING} AND a.photo_id IN (SELECT value FROM json_each(?2))
                 AND a.kind IN (1, 2, 4) AND c.path > 'Undated/' AND c.path < 'Undated0'
                 ORDER BY a.kind, c.path"
            ),
            params![volume.as_str(), format!("{photos:?}")],
            |r| move_file(r, 0),
        )
    }

    /// The settings beside these files, and the first photo that is not one of `photos` and has
    /// them too. That photo is unknown if nobody has read it, or the settings, yet.
    #[allow(clippy::type_complexity, reason = "a named struct would be used once")]
    fn settings_in_undated(
        &self,
        volume: &VolumeId,
        files: &[MoveFile],
        photos: &[i64],
    ) -> Result<(Vec<MoveFile>, Option<Option<i64>>)> {
        let mut settings: Vec<MoveFile> = Vec::new();
        let mut shared = None;
        for photo in files.iter().map(|file| file.file.path.as_str()) {
            for there in self.beside_on(volume, photo)? {
                if there.kind != MediaKind::Sidecar
                    || !is_beside(&there.path, photo)
                    || settings.iter().any(|known| known.file.path.as_str() == there.path)
                {
                    continue;
                }
                let others = self.beside_on(volume, &there.path)?;
                shared = shared.or_else(|| {
                    let other = others.iter().find(|other| {
                        other.kind != MediaKind::Sidecar
                            && is_beside(&there.path, &other.path)
                            && other.photo.is_none_or(|photo| !photos.contains(&photo))
                    });
                    other.map(|other| other.photo)
                });
                let copy = self.all(
                    &format!(
                        "SELECT c.id, c.path, f.size, f.modified, a.sha256
                         FROM {COPIES} AND {COUNTS} AND {NOT_MOVING} AND c.path = ?2"
                    ),
                    params![volume.as_str(), there.path],
                    |r| move_file(r, 0),
                )?;
                if copy.is_empty() {
                    shared = shared.or(Some(None));
                }
                settings.extend(copy);
            }
        }
        Ok((settings, shared))
    }

    fn have_one_day(&self, one: i64, other: i64) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM given_dates g JOIN given_dates h ON h.day = g.day
             JOIN captures k ON k.id = h.capture_id AND NOT k.keep_undated
             WHERE g.capture_id = ?1 AND h.capture_id = ?2",
            [one, other],
        )
    }

    /// The photographer asked to move these photos to the day that the list shows for each.
    pub fn dated_units(
        &mut self,
        volume: &VolumeId,
        asked: &[(i64, Day)],
    ) -> Result<Vec<MoveUnit>> {
        let request = new_request(&self.db, MoveKind::Dated)?;
        let mut taken = BTreeSet::new();
        let mut units = Vec::new();
        for undated in self.undated(volume)? {
            let Some((day, origin)) = undated.found else { continue };
            let wanted = asked.contains(&(undated.capture, day)) && !undated.left_out;
            if !wanted || undated.shares_settings {
                continue;
            }
            if origin == DateOrigin::Name {
                let time = undated.paths.iter().find_map(|path| date_in_name(path)?.1);
                self.give(volume, undated.capture, day, time, "name", request)?;
            }
            let (files, _) = self.undated_files(volume, undated.capture)?;
            // Two photos with the same settings go together, and each of them is on the list.
            if files.iter().all(|file| taken.insert(file.copy)) {
                units.push(MoveUnit { files, request, ..unit_of(MoveKind::Dated, Some(day)) });
            }
        }
        Ok(units)
    }

    /// Whether the date that Folium found for a photo is wrong.
    pub fn keep_undated(&mut self, capture: i64, keep: bool) -> Result<()> {
        self.run("UPDATE captures SET keep_undated = ?2 WHERE id = ?1", params![capture, keep])
            .map(drop)
    }

    /// Which of these photos do not say themselves when they were taken.
    pub fn can_be_dated(&self, captures: &[i64]) -> Result<Vec<i64>> {
        self.all(
            "SELECT id FROM captures WHERE id IN (SELECT value FROM json_each(?1))
             AND (captured = '' OR EXISTS (SELECT 1 FROM given_dates g
                 WHERE g.capture_id = captures.id AND g.day IS NOT NULL)) ORDER BY id",
            [format!("{captures:?}")],
            |r| r.get(0),
        )
    }

    /// Which of these photos have no date at all.
    pub fn without_date(&self, captures: &[i64]) -> Result<Vec<i64>> {
        self.all(
            "SELECT id FROM captures WHERE id IN (SELECT value FROM json_each(?1))
             AND captured = '' ORDER BY id",
            [format!("{captures:?}")],
            |r| r.get(0),
        )
    }

    /// The files that a date for these photos takes out of the folder for undated ones, and
    /// whether some stay there because another photo has the same settings.
    pub fn files_to_date(
        &self,
        volume: &VolumeId,
        captures: &[i64],
    ) -> Result<(BTreeSet<String>, bool)> {
        let (mut paths, mut some_stay) = (BTreeSet::new(), false);
        for &capture in captures {
            let (files, theirs) =
                self.moving_with(volume, capture, |other| Ok(captures.contains(&other)))?;
            some_stay |= theirs;
            if !theirs {
                paths.extend(files.iter().map(|file| file.file.path.to_string()));
            }
        }
        Ok((paths, some_stay))
    }

    /// The date that somebody gave these photos was wrong, and nobody knows a better one. Their
    /// files stay where they are.
    pub fn take_dates_back(&mut self, volume: &VolumeId, captures: &[i64]) -> Result<()> {
        for &capture in captures {
            let mates = format!("{:?}", self.mates(volume, capture)?);
            let tx = self.db.transaction().map_err(failed)?;
            tx.execute(
                "UPDATE captures SET captured = '' WHERE coalesce(lead_id, id) IN (
                     SELECT capture_id FROM given_dates
                     WHERE capture_id IN (SELECT value FROM json_each(?1)) AND day IS NOT NULL)",
                [&mates],
            )
            .map_err(failed)?;
            tx.execute(
                "UPDATE given_dates SET day = NULL, time = NULL, open = 0, given_at = unixepoch()
                 WHERE capture_id IN (SELECT value FROM json_each(?1))",
                [&mates],
            )
            .map_err(failed)?;
            tx.commit().map_err(failed)?;
        }
        Ok(())
    }

    /// The photographer typed when these photos were taken. Each of them, and what belongs to it,
    /// leaves the folder for undated photos as soon as the drive is there. A photo whose file
    /// says when it was taken keeps that.
    pub fn date_photos(
        &mut self,
        volume: &VolumeId,
        captures: &[i64],
        day: Day,
        time: Option<CaptureTime>,
    ) -> Result<()> {
        if day.to_string() > self.today()? {
            return Err(CatalogError("this day is in the future".into()));
        }
        let request = new_request(&self.db, MoveKind::Dated)?;
        for &capture in captures {
            self.give(volume, capture, day, time, "typed", request)?;
        }
        Ok(())
    }

    fn give(
        &mut self,
        volume: &VolumeId,
        capture: i64,
        day: Day,
        time: Option<CaptureTime>,
        origin: &str,
        request: i64,
    ) -> Result<()> {
        let mates = self.mates(volume, capture)?;
        let tx = self.db.transaction().map_err(failed)?;
        for photo in mates {
            let given = tx
                .execute(
                    "INSERT INTO given_dates (capture_id, day, time, origin, open, request_id)
                     SELECT id, ?2, ?3, ?4, ?4 = 'typed', ?5 FROM captures WHERE id = ?1
                         AND (captured = '' OR EXISTS (SELECT 1 FROM given_dates g
                             WHERE g.capture_id = captures.id AND g.day IS NOT NULL))
                     ON CONFLICT DO UPDATE SET day = excluded.day, time = excluded.time,
                         origin = excluded.origin, open = excluded.open, tried_in = NULL,
                         request_id = excluded.request_id, given_at = unixepoch()",
                    params![photo, day.to_string(), time.map(|t| t.to_string()), origin, request],
                )
                .map_err(failed)?;
            if given == 1 {
                let captured = time.map_or_else(|| day.to_string(), |time| time.to_string());
                tx.execute(
                    "UPDATE captures SET captured = ?2, keep_undated = 0 WHERE id = ?1 OR lead_id = ?1",
                    params![photo, captured],
                )
                .map_err(failed)?;
            }
        }
        tx.commit().map_err(failed)
    }

    /// Moves that can be put back, and files that are not what they were, the latest first.
    pub fn made_moves(&self, volume: &VolumeId) -> Result<Vec<MadeMove>> {
        self.all(
            "SELECT m.id, m.kind, m.from_path, m.to_path, m.ended_at, m.state = 'damaged',
                 m.request_id, m.stays FROM moves m JOIN archive_copies c ON c.id = m.copy_id
             WHERE m.volume = ?1 AND (m.state = 'damaged' OR m.state = 'moved'
                 AND m.kind <> 'back' AND c.path = m.to_path
                 AND c.state IN ('aside', 'verified', 'found-identical'))
             ORDER BY m.id DESC",
            [volume.as_str()],
            |r| {
                Ok(MadeMove {
                    id: r.get(0)?,
                    request: r.get(6)?,
                    kind: kind_of(&r.get::<_, String>(1)?),
                    from: r.get(2)?,
                    to: r.get(3)?,
                    stays: r.get(7)?,
                    at: r.get(4)?,
                    damaged: r.get(5)?,
                })
            },
        )
    }

    /// From now on these files are not suggested again, because the photographer wants them where
    /// they were.
    pub fn stay_back(&mut self, moves: &[i64]) -> Result<()> {
        let moves = format!("{moves:?}");
        let photo = |kind: &str| {
            format!(
                "SELECT a.id AS asset, a.photo_id AS photo FROM moves m
                 JOIN archive_copies c ON c.id = m.copy_id JOIN assets a ON a.id = c.asset_id
                 WHERE m.kind = '{kind}' AND m.id IN (SELECT value FROM json_each(?1))"
            )
        };
        self.run(
            &format!(
                "UPDATE assets SET keep_all = 1 WHERE id IN (SELECT asset FROM ({}))",
                photo("aside")
            ),
            [&moves],
        )?;
        self.run(
            &format!(
                "UPDATE captures SET keep_undated = 1 WHERE id IN (SELECT photo FROM ({}))",
                photo("dated")
            ),
            [&moves],
        )?;
        Ok(())
    }

    /// The photographer asked to put these back. Files that moved together go back together.
    pub fn back_units(&self, volume: &VolumeId, moves: &[i64]) -> Result<Vec<MoveUnit>> {
        let asked: BTreeSet<_> = moves.iter().copied().collect();
        // What moved with a file has the same folder and name at both places.
        let mut photos: BTreeMap<(String, String), Vec<MadeMove>> = BTreeMap::new();
        for made in self.made_moves(volume)?.into_iter().filter(|made| !made.damaged) {
            let photo = (stem_of_photo(&made.from), stem_of_photo(&made.to));
            photos.entry(photo).or_default().push(made);
        }
        let mut units = Vec::new();
        for photo in photos.values().filter(|p| p.iter().any(|made| asked.contains(&made.id))) {
            let mut unit = unit_of(MoveKind::Back, None);
            for made in photo {
                let copy =
                    self.all("SELECT copy_id FROM moves WHERE id = ?1", [made.id], |r| r.get(0))?;
                let Some(mut file) = self.known_file(volume, copy[0])? else { continue };
                file.back_to = ArchivePath::new(&*made.from).ok();
                if file.back_to.is_some() && !unit.files.iter().any(|f| f.copy == file.copy) {
                    unit.files.push(file);
                }
            }
            if !unit.files.is_empty() {
                units.push(unit);
            }
        }
        self.numbered(MoveKind::Back, units)
    }
}

fn unit_of(kind: MoveKind, day: Option<Day>) -> MoveUnit {
    MoveUnit { kind, request: 0, day, files: Vec::new() }
}

/// The number of something that somebody asks for now.
fn new_request(db: &Connection, kind: MoveKind) -> Result<i64> {
    db.execute("INSERT INTO move_requests (kind) VALUES (?1)", [text_of(kind)]).map_err(failed)?;
    Ok(db.last_insert_rowid())
}

/// The folder and the name of a photo, also for the settings beside it: `a-2` for `A-2.RAF.xmp`.
/// Capitals do not count.
fn stem_of_photo(path: &str) -> String {
    let folder = path.rfind('/').map_or(0, |at| at + 1);
    let end = path[folder..].find('.').map_or(path.len(), |at| folder + at);
    path[..end].to_ascii_lowercase()
}

impl MoveStore for SqliteCatalog {
    fn plan_moves(
        &mut self,
        volume: &VolumeId,
        kind: MoveKind,
        request: i64,
        files: &[(MoveFile, ArchivePath)],
    ) -> Result<Vec<PlannedMove>> {
        let tx = self.db.transaction().map_err(failed)?;
        let mut planned = Vec::new();
        for (file, to) in files {
            tx.execute(
                "INSERT INTO moves (volume, kind, copy_id, from_path, to_path, size, modified,
                     stays, stays_modified, request_id)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                params![
                    volume.as_str(),
                    text_of(kind),
                    file.copy,
                    file.file.path.as_str(),
                    to.as_str(),
                    file.file.revision.size,
                    file.file.revision.modified,
                    file.stays.as_ref().map(|stays| stays.path.as_str()),
                    file.stays.as_ref().map(|stays| stays.revision.modified),
                    request,
                ],
            )
            .map_err(failed)?;
            let id = tx.last_insert_rowid();
            planned.push(PlannedMove { id, kind, file: file.clone(), to: to.clone() });
        }
        tx.commit().map_err(failed)?;
        Ok(planned)
    }

    fn open_move(&self, volume: &VolumeId) -> Result<Option<PlannedMove>> {
        let found = self.all(
            "SELECT m.id, m.kind, m.to_path, m.stays, m.stays_modified,
                 m.copy_id, m.from_path, m.size, m.modified, a.sha256
             FROM moves m JOIN archive_copies c ON c.id = m.copy_id
             JOIN assets a ON a.id = c.asset_id
             WHERE m.volume = ?1 AND m.state = 'planned' ORDER BY m.id LIMIT 1",
            [volume.as_str()],
            |r| {
                let mut file = move_file(r, 5)?;
                if r.get::<_, Option<String>>(3)?.is_some() {
                    file.stays = Some(Known {
                        path: crate::archive_path(r, 3)?,
                        revision: Revision { modified: r.get(4)?, ..file.file.revision },
                        digest: file.file.digest,
                    });
                }
                Ok(PlannedMove {
                    id: r.get(0)?,
                    kind: kind_of(&r.get::<_, String>(1)?),
                    file,
                    to: crate::archive_path(r, 2)?,
                })
            },
        )?;
        Ok(found.into_iter().next())
    }

    fn settle_move(&mut self, planned: &PlannedMove, end: MoveEnd) -> Result<()> {
        self.previews.start_again();
        let tx = self.db.transaction().map_err(failed)?;
        let state = match end {
            MoveEnd::Moved(_) => "moved",
            MoveEnd::Left => "left",
            MoveEnd::Unclear => "unclear",
            MoveEnd::Damaged => "damaged",
        };
        let ended = tx
            .execute(
                "UPDATE moves SET state = ?2, ended_at = unixepoch()
                 WHERE id = ?1 AND state = 'planned'",
                params![planned.id, state],
            )
            .map_err(failed)?;
        if ended != 1 {
            return Err(CatalogError("a move can end once".into()));
        }
        match end {
            MoveEnd::Moved(revision) => follow(&tx, planned, revision)?,
            // What is there now has to be read before anybody can say what it is. The next look
            // finds it, and that the known copy is lost.
            MoveEnd::Damaged | MoveEnd::Unclear => {
                tx.execute(
                    "UPDATE archive_copies SET state = 'changed' WHERE id = ?1
                     AND state IN ('verified', 'found-identical')",
                    [planned.file.copy],
                )
                .map_err(failed)?;
            }
            MoveEnd::Left => {}
        }
        tx.commit().map_err(failed)
    }

    fn next_dated(&mut self, look: i64) -> Result<Option<MoveUnit>> {
        let volume: String = self
            .db
            .query_row("SELECT volume FROM scans WHERE id = ?1", [look], |r| r.get(0))
            .map_err(failed)?;
        let volume = VolumeId::new(volume);
        loop {
            let next = self
                .db
                .prepare_cached(
                    "SELECT g.capture_id, g.day, g.request_id FROM given_dates g WHERE g.open
                     AND g.tried_in IS NOT ?1 AND EXISTS (SELECT 1 FROM assets a
                         JOIN archive_copies c ON c.asset_id = a.id AND c.volume = ?2
                             AND c.state IN ('verified', 'found-identical')
                         WHERE a.photo_id = g.capture_id
                             AND c.path > 'Undated/' AND c.path < 'Undated0')
                     ORDER BY g.capture_id LIMIT 1",
                )
                .and_then(|mut s| {
                    s.query_row(params![look, volume.as_str()], |r| {
                        Ok((r.get::<_, i64>(0)?, crate::parsed::<Day>(r, 1)?, r.get(2)?))
                    })
                    .optional()
                })
                .map_err(failed)?;
            let Some((capture, day, request)) = next else { return Ok(None) };
            for photo in self.mates(&volume, capture)? {
                self.run(
                    "UPDATE given_dates SET tried_in = ?2 WHERE capture_id = ?1 AND day = ?3",
                    params![photo, look, day.to_string()],
                )?;
            }
            let (files, shares_settings) = self.undated_files(&volume, capture)?;
            if !files.is_empty() && !shares_settings {
                return Ok(Some(MoveUnit {
                    files,
                    request,
                    ..unit_of(MoveKind::Dated, Some(day))
                }));
            }
        }
    }

    fn hold_dated(&mut self) -> Result<()> {
        self.run("UPDATE given_dates SET open = 0 WHERE open", []).map(drop)
    }

    fn has_that_day(&self, unit: &MoveUnit) -> Result<bool> {
        let copies: Vec<_> = unit.files.iter().map(|file| file.copy).collect();
        let other = self.exists(
            "SELECT 1 FROM archive_copies c JOIN assets a ON a.id = c.asset_id
             JOIN captures k ON k.id = a.photo_id
             WHERE c.id IN (SELECT value FROM json_each(?1)) AND a.kind IN (1, 2, 4)
             AND (k.keep_undated OR substr(k.captured, 1, 10) IS NOT ?2)",
            params![format!("{copies:?}"), unit.day.map(|day| day.to_string())],
        )?;
        Ok(!other)
    }

    fn is_parted(&self, planned: &PlannedMove) -> Result<bool> {
        let photo = |from: &str, to: &str| (stem_of_photo(from), stem_of_photo(to));
        let this = photo(planned.file.file.path.as_str(), planned.to.as_str());
        let moved = self.all(
            "SELECT m.from_path, m.to_path FROM moves m JOIN moves p ON p.request_id = m.request_id
             WHERE p.id = ?1 AND m.state = 'moved'",
            [planned.id],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
        )?;
        Ok(moved.iter().any(|(from, to)| photo(from, to) == this))
    }

    fn file_differs(&mut self, volume: &VolumeId, path: &ArchivePath) -> Result<()> {
        self.previews.start_again();
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute(
            "UPDATE drive_files SET asset_id = NULL WHERE volume = ?1 AND path = ?2",
            [volume.as_str(), path.as_str()],
        )
        .map_err(failed)?;
        scans::doubt(&tx, volume.as_str(), path.as_str(), None)?;
        tx.commit().map_err(failed)
    }
}

/// The known copy follows its file and stays the same copy, so that settings that come later
/// still find their photo.
fn follow(tx: &Transaction<'_>, planned: &PlannedMove, now: Revision) -> Result<()> {
    let run = |sql: &str, values: &[&dyn rusqlite::ToSql]| tx.execute(sql, values).map_err(failed);
    let (copy, from, to) =
        (planned.file.copy, planned.file.file.path.as_str(), planned.to.as_str());
    let volume: String = tx
        .query_row("SELECT volume FROM archive_copies WHERE id = ?1", [copy], |r| r.get(0))
        .map_err(failed)?;
    // Whatever was known to have been there is history. Nothing is there now but this.
    run(
        "UPDATE archive_copies SET state = 'replaced' WHERE volume = ?1 AND path = ?2 AND id <> ?3
         AND state IN ('verified', 'found-identical', 'missing', 'changed', 'aside', 'gone')",
        &[&volume, &to, &copy],
    )?;
    let state = if is_aside(to) { "aside" } else { "verified" };
    run(
        "UPDATE archive_copies SET path = ?2, state = ?3, modified = ?4, loss = NULL,
             lost_in = NULL, verified_at = unixepoch() WHERE id = ?1",
        &[&copy, &to, &state, &now.modified],
    )?;
    // Two rows change places, so that none is ever deleted. The other one is about a file that
    // is no longer there.
    for (old, new) in [(to, ""), (from, to), ("", from)] {
        run(
            "UPDATE drive_files SET path = ?3 WHERE volume = ?1 AND path = ?2",
            &[&volume, &old, &new],
        )?;
    }
    // A look after an interruption has seen the file at its new place already. That is about
    // this one, and nobody has seen anything at the old place since.
    run(
        "UPDATE drive_files SET look = min(look, (SELECT look FROM drive_files
             WHERE volume = ?1 AND path = ?2)) WHERE volume = ?1 AND path = ?3",
        &[&volume, &to, &from],
    )?;
    run(
        "UPDATE drive_files SET modified = ?3, look = latest, proven = latest
         FROM (SELECT max(id) AS latest FROM scans WHERE volume = ?1 AND ended IS NOT NULL)
         WHERE volume = ?1 AND path = ?2",
        &[&volume, &to, &now.modified],
    )?;
    if let Some(stays) = &planned.file.stays {
        // It was read right before.
        run(
            "UPDATE archive_copies SET verified_at = unixepoch() WHERE volume = ?1 AND path = ?2
             AND state IN ('verified', 'found-identical')",
            &[&volume, &stays.path.as_str()],
        )?;
    }
    const PHOTO: &str =
        "(SELECT a.photo_id FROM archive_copies c JOIN assets a ON a.id = c.asset_id
         WHERE c.id = ?1)";
    match planned.kind {
        MoveKind::Aside => {}
        // The date has done what it was typed for.
        MoveKind::Dated => {
            run(
                &format!(
                    "UPDATE given_dates SET open = 0 WHERE capture_id = {PHOTO}
                     AND NOT EXISTS (SELECT 1 FROM assets a JOIN archive_copies c
                         ON c.asset_id = a.id AND c.volume = ?2
                         AND c.state IN ('verified', 'found-identical')
                         WHERE a.photo_id = given_dates.capture_id
                         AND c.path > 'Undated/' AND c.path < 'Undated0')"
                ),
                &[&copy, &volume],
            )?;
        }
        MoveKind::Back => {
            run(&format!("UPDATE given_dates SET open = 0 WHERE capture_id = {PHOTO}"), &[&copy])?;
            run(
                "UPDATE moves SET state = 'returned' WHERE copy_id = ?1 AND state = 'moved'
                 AND kind <> 'back' AND from_path = ?2 AND to_path = ?3",
                &[&copy, &to, &from],
            )?;
        }
    }
    Ok(())
}
