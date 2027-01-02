//! Where photos were taken, and the places that have photos (ADR 025).

use crate::atlas::{LIST_VERSION, Named};
use crate::browse::{Conditions, Filter};
use crate::{Result, SqliteCatalog, failed};
use folium_domain::{
    Located, POSITION_READER, PlaceFacts, Position, name_words, plain_words, wanted_words,
};
use folium_engine::inventory::{DriveFile, PositionStore, UnplacedFile};
use folium_engine::ports::Revision;
use rusqlite::{Connection, OptionalExtension, Row, params};

/// How many files are read for their position before that is written down.
const TOGETHER: u32 = 64;

/// The photo `c` says no place, and was taken within an hour of one at `:place`. Without a time
/// of the day nobody knows that. The clocks may disagree, so this is a suggestion.
pub(crate) const BY_TIME: &str = "(c.located = 1 AND length(c.captured) = 19
     AND EXISTS (SELECT 1 FROM captures n WHERE n.place_id = :place AND n.lead_id IS NULL
         AND n.departed IS NULL AND length(n.captured) = 19
         AND n.captured >= strftime('%Y-%m-%dT%H:%M:%S', c.captured, '-1 hour')
         AND n.captured <= strftime('%Y-%m-%dT%H:%M:%S', c.captured, '+1 hour')))";

/// A place that has photos.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    /// Identifies it.
    pub id: i64,
    /// What it is called, or empty where nothing on the list is near.
    pub name: String,
    /// State or province.
    pub region: String,
    /// Its country.
    pub country: String,
    /// Where it is. No photo needs to have been taken exactly there.
    pub position: Position,
    /// Its photos were taken outside, and nothing is closer.
    pub near: bool,
}

/// A place and how many photos it has.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlaceCount {
    /// Where.
    pub place: Place,
    /// How many were taken there.
    pub photos: u64,
    /// The one that stands for them: the latest of those with the most stars, and a rejected one
    /// only if all are.
    pub capture: i64,
}

/// Where the photos of a view were taken.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Places {
    /// Every place, that with the most photos first.
    pub places: Vec<PlaceCount>,
    /// Photos that do not say where they were taken.
    pub without: u64,
    /// Photos of which nobody knows whether they do.
    pub unknown: u64,
}

/// Where a photo was taken.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Whereabouts {
    /// It was not read for this, or could not be.
    Unknown,
    /// It was read and does not say.
    Nowhere,
    /// Here, and this is what that is called.
    At(Position, Place),
}

/// Notes what a file says about where it was taken. A reader that cannot tell takes nothing back.
pub(crate) fn record(db: &Connection, asset: i64, located: Located) -> Result<()> {
    if located == Located::Unclear {
        return db
            .prepare_cached(
                "UPDATE assets SET located = coalesce(located, 0), located_by = ?2
                 WHERE id = ?1 AND located_by < ?2",
            )
            .and_then(|mut s| s.execute([asset, POSITION_READER.into()]))
            .map(drop)
            .map_err(failed);
    }
    let known = db
        .prepare_cached("SELECT located_by >= ?2 AND located > 0 FROM assets WHERE id = ?1")
        .and_then(|mut s| {
            s.query_row([asset, POSITION_READER.into()], |r| r.get::<_, Option<bool>>(0))
        })
        .map_err(failed)?;
    if known == Some(true) {
        return Ok(());
    }
    let (at, place) = match located {
        Located::At(position) => (Some(position.fine()), Some(place_of(db, position)?)),
        _ => (None, None),
    };
    db.prepare_cached(
        "UPDATE assets SET located = ?2, located_by = ?3, latitude = ?4, longitude = ?5,
             place_id = ?6 WHERE id = ?1",
    )
    .and_then(|mut s| {
        s.execute(params![
            asset,
            1 + i64::from(at.is_some()),
            POSITION_READER,
            at.map(|at| at.0),
            at.map(|at| at.1),
            place
        ])
    })
    .map(drop)
    .map_err(failed)
}

/// The place of a position, which is new if no photo was taken there yet.
fn place_of(db: &Connection, position: Position) -> Result<i64> {
    let named = crate::atlas::name(position).unwrap_or_else(|| unnamed(position));
    let Named { name, region, country, near, .. } = named;
    let (latitude, longitude) = named.position.fine();
    let known = db
        .prepare_cached(
            "SELECT id FROM places WHERE latitude = ?1 AND longitude = ?2 AND near = ?3
             AND name = ?4 AND region = ?5 AND country = ?6",
        )
        .and_then(|mut s| {
            s.query_row(params![latitude, longitude, near, name, region, country], |r| r.get(0))
                .optional()
        })
        .map_err(failed)?;
    if let Some(known) = known {
        return Ok(known);
    }
    let words = name_words(&[name, region, country, if near { "near" } else { "" }].join(" "));
    db.execute(
        "INSERT INTO places (latitude, longitude, near, name, region, country, version, words)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![latitude, longitude, near, name, region, country, LIST_VERSION, words],
    )
    .map_err(failed)?;
    Ok(db.last_insert_rowid())
}

/// The middle of a square of a tenth of a degree, which stands for a place that has no name.
fn unnamed(position: Position) -> Named {
    let (latitude, longitude) = position.degrees();
    let middle = |degrees: f64, most: f64| ((degrees * 10.0).floor() / 10.0).min(most - 0.1) + 0.05;
    let position = Position::new(middle(latitude, 90.0), middle(longitude, 180.0));
    // Neither can be beyond the edge, nor on 0/0.
    let position = position.expect("the middle of a square is on the earth");
    Named { name: "", region: "", country: "", position, near: false }
}

const PLACE: &str = "p.id, p.name, p.region, p.country, p.latitude, p.longitude, p.near";

/// The place `p` has a photo that a view can show.
const IN_USE: &str = "EXISTS (SELECT 1 FROM captures c WHERE c.place_id = p.id
     AND c.lead_id IS NULL AND c.departed IS NULL)";

fn place(row: &Row<'_>) -> rusqlite::Result<Place> {
    Ok(Place {
        id: row.get(0)?,
        name: row.get(1)?,
        region: row.get(2)?,
        country: row.get(3)?,
        position: position(row, 4)?,
        near: row.get(6)?,
    })
}

fn position(row: &Row<'_>, column: usize) -> rusqlite::Result<Position> {
    let (latitude, longitude) = (row.get(column)?, row.get(column + 1)?);
    Position::from_fine(latitude, longitude)
        .ok_or(rusqlite::Error::IntegralValueOutOfRange(column, latitude.into()))
}

impl SqliteCatalog {
    /// Where the photos of a view were taken.
    pub fn places(&self, filter: &Filter) -> Result<Places> {
        let conditions = Conditions::new(self, filter, true)?;
        let sql = format!(
            "SELECT {PLACE}, g.photos, g.capture, g.located FROM (
                 SELECT c.place_id AS place, c.located AS located, count(*) AS photos,
                     c.id AS capture, max((NOT c.rejected) || c.rating || c.captured)
                 FROM captures c WHERE {} GROUP BY c.place_id, c.located) g
             LEFT JOIN places p ON p.id = g.place ORDER BY g.photos DESC, p.id",
            conditions.sql
        );
        let groups = conditions.fetch(self, &sql, |r| {
            let (photos, state) = (r.get(7)?, r.get::<_, Option<i64>>(9)?);
            let place = match state {
                Some(2) => Some(PlaceCount { place: place(r)?, photos, capture: r.get(8)? }),
                _ => None,
            };
            Ok((state, place, photos))
        })?;
        let mut found = Places::default();
        for (state, place, photos) in groups {
            match (state, place) {
                (_, Some(place)) => found.places.push(place),
                (Some(_), None) => found.without += photos,
                (None, None) => found.unknown += photos,
            }
        }
        Ok(found)
    }

    /// How many photos of a view, which is not narrowed to a place, say none and were taken within an hour of one at `place`.
    pub fn count_by_time(&self, filter: &Filter, place: i64) -> Result<u64> {
        let mut conditions = Conditions::new(self, filter, true)?;
        conditions.and(BY_TIME, ":place", place);
        let sql = format!("SELECT count(*) FROM captures c WHERE {}", conditions.sql);
        Ok(conditions.fetch(self, &sql, |r| r.get(0))?.into_iter().next().unwrap_or_default())
    }

    /// Where a photo was taken.
    pub fn whereabouts(&self, capture: i64) -> Result<Whereabouts> {
        let sql = format!(
            "SELECT {PLACE}, c.latitude, c.longitude, c.located FROM captures m
             JOIN captures c ON c.id = coalesce(m.lead_id, m.id)
             LEFT JOIN places p ON p.id = c.place_id WHERE m.id = ?1"
        );
        let found = self.all(&sql, [capture], |r| {
            Ok(match r.get::<_, Option<i64>>(9)? {
                Some(2) => Whereabouts::At(position(r, 7)?, place(r)?),
                Some(_) => Whereabouts::Nowhere,
                None => Whereabouts::Unknown,
            })
        })?;
        Ok(found.into_iter().next().unwrap_or(Whereabouts::Unknown))
    }

    /// A place by its identifier.
    pub fn place_named(&self, id: i64) -> Result<Option<Place>> {
        let sql = format!("SELECT {PLACE} FROM places p WHERE p.id = ?1");
        Ok(self.all(&sql, [id], place)?.into_iter().next())
    }

    /// The places that have photos or that a rule is about, by name.
    pub fn known_places(&self) -> Result<Vec<Place>> {
        let sql = format!(
            "SELECT {PLACE} FROM places p WHERE {IN_USE} OR p.id IN
                 (SELECT CAST(text AS INTEGER) FROM rule_parts WHERE part = 'place')
             ORDER BY p.words, p.id"
        );
        self.all(&sql, [], place)
    }

    pub(crate) fn place_facts(&self, capture: i64) -> Result<(Option<bool>, Option<PlaceFacts>)> {
        self.db
            .prepare_cached(
                "SELECT c.located = 2, p.id, p.words FROM captures c
                 LEFT JOIN places p ON p.id = c.place_id WHERE c.id = ?1",
            )
            .and_then(|mut s| {
                s.query_row([capture], |r| {
                    let place = r.get::<_, Option<i64>>(1)?.zip(r.get(2)?);
                    Ok((r.get(0)?, place.map(|(id, words)| PlaceFacts { id, words })))
                })
            })
            .map_err(failed)
    }

    /// The places, regions and countries whose whole name stands in a text, as `plain_words`, one after the other. "Ocean
    /// Shores" does not make a place of "ocean".
    pub(crate) fn places_named(&self, text: &str) -> Result<String> {
        let text = plain_words(text);
        let sql = format!(
            "SELECT name FROM places p WHERE {IN_USE} UNION SELECT region FROM places p WHERE {IN_USE}
             UNION SELECT country FROM places p WHERE {IN_USE}"
        );
        let names: Vec<String> = self.all(&sql, [], |r| r.get(0))?;
        let whole = names.iter().map(|name| plain_words(name));
        Ok(whole.filter(|name| !name.trim().is_empty() && text.contains(name.as_str())).collect())
    }

    /// Whether a place that has photos has this word in its names, or one that begins so if it
    /// ends in `*`.
    pub(crate) fn knows_place(&self, word: &str) -> Result<bool> {
        let Some(word) = wanted_words(word).pop() else { return Ok(false) };
        let sql = format!("SELECT 1 FROM places p WHERE instr(p.words, ?1) > 0 AND {IN_USE}");
        self.exists(&sql, [word])
    }
}

/// `CROSS JOIN` keeps the order of the two. Without statistics SQLite would begin with every file of
/// the drive, for each batch again.
pub(crate) const UNPLACED: &str =
    "SELECT a.id, a.located_by, f.path, f.size, f.modified FROM assets a
     CROSS JOIN drive_files f ON f.asset_id = a.id AND f.path =
         (SELECT o.path FROM drive_files o WHERE o.asset_id = a.id AND o.look >= ?1
              AND o.volume = (SELECT volume FROM scans WHERE id = ?1)
              AND o.problem IS NULL AND NOT o.incomplete LIMIT 1)
     WHERE a.located_by < ?4 AND (a.located_by, a.id) > (?2, ?3) AND a.kind & 7
         AND f.volume = (SELECT volume FROM scans WHERE id = ?1)
     ORDER BY a.located_by, a.id LIMIT ?5";

impl PositionStore for SqliteCatalog {
    fn next_unplaced(&self, look: i64, after: Option<&UnplacedFile>) -> Result<Vec<UnplacedFile>> {
        let (reader, asset) = after.map_or((0, 0), |f| (f.reader, f.asset));
        self.all(UNPLACED, params![look, reader, asset, POSITION_READER, TOGETHER], |r| {
            let revision = Revision { size: r.get(3)?, modified: r.get(4)? };
            let file = DriveFile { path: r.get(2)?, revision };
            Ok(UnplacedFile { asset: r.get(0)?, reader: r.get(1)?, file })
        })
    }

    fn record_located(&mut self, files: &[(UnplacedFile, Located)]) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        for (file, located) in files {
            record(&tx, file.asset, *located)?;
        }
        tx.commit().map_err(failed)
    }
}
