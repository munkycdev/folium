//! People by name (ADR 045): what somebody said about faces, and what follows from it. Who is in a photo is worked out by
//! `folium_domain::known_people`. Here it is kept for this session, so that a search need not do it again.

use crate::turns::{SHOWN, Turns, list};
use crate::{CatalogError, Filter, Result, SqliteCatalog, Unit, failed};
use folium_domain::{
    FaceAnswer, FacePlace, FaceWord, KnownFace, KnownPeople, PictureShape, known_people,
    sought_words,
};
use rusqlite::{Connection, OptionalExtension, Params, Row, params};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

/// A group is asked about if its faces come from so many moments, which are an hour apart.
const MOMENTS: usize = 3;
const APART: i64 = 3600;
/// So many refusals end the suggestions of a group, if no fewer were confirmed.
const REFUSALS: usize = 3;
/// The longest name.
const LONGEST: usize = 100;

/// What is known in this session.
#[derive(Default)]
pub(crate) struct State {
    is_read: bool,
    /// Whether the photographer wants suggestions.
    asks: bool,
    /// Changes to the tables of this session, which are no changes of the library.
    pub(crate) own_changes: u64,
    pub(crate) turns: Turns,
    /// What the collection of macOS is called now. Nothing until the program that keeps it has said so.
    pub(crate) mark: Option<String>,
    /// Pictures with faces that were looked at, and those since the last grouping.
    pub(crate) looks: u64,
    pub(crate) ungrouped: u64,
    /// Up to where the changed photos were worked out again.
    handled: i64,
    /// Who each person is now, or nobody if the name was taken off or erased.
    persons: HashMap<i64, Option<i64>>,
    photos: HashMap<i64, Photo>,
    numbers: HashMap<String, u32>,
    groups: HashMap<u32, Group>,
    /// Who is found in a photo, and whether somebody said so.
    found: HashMap<i64, BTreeMap<i64, bool>>,
}

#[derive(Default)]
struct Photo {
    file: i64,
    shape: Option<PictureShape>,
    second: Option<i64>,
    faces: Vec<(FacePlace, Option<u32>)>,
    known: KnownPeople,
}

#[derive(Default)]
struct Group {
    faces: BTreeSet<(i64, usize)>,
    means: Means,
}

/// What a group of faces is good for.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
enum Means {
    /// Its other faces are probably this person.
    Suggests(i64),
    /// Somebody has to say who these are. These people are among them.
    Asks(Vec<i64>),
    /// Nobody to ask about.
    #[default]
    Nothing,
}

/// A name to give.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct NewName {
    /// The name. It need not be the only one.
    pub name: String,
    /// A word that tells this person from others of the name, or nothing.
    pub apart: String,
}

/// Somebody with a name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Person {
    /// The number.
    pub id: i64,
    /// The name, and what tells this one apart.
    pub name: NewName,
    /// Photos that somebody confirmed.
    pub photos: u64,
    /// Photos that are only suggested.
    pub maybe: u64,
    /// The largest confirmed face.
    pub cover: Option<SeenFace>,
    /// Who is the same person, as somebody said, and under which name.
    pub joined: Vec<(i64, NewName)>,
}

/// A face as it was shown, or a whole photo. An answer is given about exactly this.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SeenFace {
    /// The photo.
    pub photo: i64,
    /// The file whose picture was seen.
    pub file: i64,
    /// The size of that picture, and the face in it. Nothing for the whole photo.
    pub face: Option<(PictureShape, FacePlace)>,
}

/// Faces that macOS holds for one person, about which somebody has to be asked.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FaceQuestion {
    /// People who are among them.
    pub about: Vec<i64>,
    /// How many faces wait for an answer, and in how many photos.
    pub faces: u64,
    /// The photos.
    pub photos: u64,
    /// Some of them, from different times.
    pub shown: Vec<SeenFace>,
}

/// A face in a photo, or somebody who is in it without one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FaceInPhoto {
    /// Where.
    pub seen: SeenFace,
    /// Who it is, as somebody said.
    pub person: Option<i64>,
    /// Who it may be.
    pub maybe: Option<i64>,
    /// Nobody to ask about.
    pub is_left_out: bool,
}

/// Who is in a photo.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PeopleInPhoto {
    /// Whether anybody has looked for faces.
    pub is_looked_at: bool,
    /// The faces from left to right, and then people without one.
    pub faces: Vec<FaceInPhoto>,
}

/// The file whose faces count for a photo: the same that is looked at.
pub(crate) const SEEN_FIRST: &str = "a.kind = 4, a.kind DESC, a.departed IS NOT NULL, a.id";

/// What changes a photo is noted by SQLite itself, wherever in Folium it happens.
const WATCH: &str = "
    CREATE TEMP TABLE IF NOT EXISTS people_found (
        person INTEGER NOT NULL, photo_id INTEGER NOT NULL, sure INTEGER NOT NULL, stands INTEGER NOT NULL,
        PRIMARY KEY (person, photo_id)) STRICT, WITHOUT ROWID;
    CREATE TEMP TABLE IF NOT EXISTS people_changed (n INTEGER PRIMARY KEY, photo_id INTEGER) STRICT;
    CREATE TEMP TRIGGER IF NOT EXISTS people_moved AFTER UPDATE OF photo_id ON main.assets BEGIN
        INSERT INTO people_changed (photo_id) VALUES (old.photo_id), (new.photo_id); END;
    CREATE TEMP TRIGGER IF NOT EXISTS people_gone AFTER UPDATE OF departed, captured ON main.captures BEGIN
        INSERT INTO people_changed (photo_id) VALUES (new.id); END;
    CREATE TEMP TRIGGER IF NOT EXISTS people_said AFTER INSERT ON main.face_answers BEGIN
        INSERT INTO people_changed (photo_id) SELECT photo_id FROM assets WHERE id = new.asset_id; END;
    CREATE TEMP TRIGGER IF NOT EXISTS people_said_beside AFTER INSERT ON main.face_answers_beside BEGIN
        INSERT INTO people_changed (photo_id) SELECT photo_id FROM assets WHERE id = new.asset_id; END;
    CREATE TEMP TRIGGER IF NOT EXISTS people_took_back AFTER UPDATE OF taken_back ON main.face_answers BEGIN
        INSERT INTO people_changed (photo_id) SELECT photo_id FROM assets WHERE id = new.asset_id
            OR id IN (SELECT asset_id FROM face_answers_beside WHERE answer_id = new.id); END;";

/// The answers about files, the one about the file itself before the same one from beside it.
fn answers(
    db: &Connection,
    which: &str,
    values: impl Params,
    state: &State,
) -> Result<HashMap<i64, Vec<FaceAnswer>>> {
    let columns =
        "o.id, o.asset_id, o.person_id, o.answer, o.wide, o.high, o.x, o.y, o.width, o.height";
    let mut found: HashMap<i64, Vec<FaceAnswer>> = HashMap::new();
    let mut last = (0, 0);
    let mut rows = db
        .prepare_cached(&format!(
            "SELECT a.photo_id, {columns}, 0 AS earlier FROM face_answers o JOIN assets a ON a.id = o.asset_id
             WHERE NOT o.taken_back {which}
             UNION ALL
             SELECT a.photo_id, {columns}, b.is_earlier FROM assets a
             JOIN face_answers_beside b ON b.asset_id = a.id JOIN face_answers o ON o.id = b.answer_id
             WHERE NOT o.taken_back {which} ORDER BY 1, 2, earlier"
        ))
        .map_err(failed)?;
    let mut rows = rows.query(values).map_err(failed)?;
    while let Some(row) = rows.next().map_err(failed)? {
        let read = |row: &Row<'_>| -> rusqlite::Result<_> {
            let place = match row.get::<_, Option<u32>>(5)? {
                None => None,
                Some(width) => FacePlace::new(row.get(7)?, row.get(8)?, row.get(9)?, row.get(10)?)
                    .map(|place| (Ok::<_, rusqlite::Error>(width), place)),
            };
            let face = match place {
                None => None,
                Some((width, place)) => {
                    Some((PictureShape { width: width?, height: row.get(6)? }, place))
                }
            };
            let person: Option<i64> = row.get(3)?;
            Ok((
                (row.get(0)?, row.get(1)?),
                row.get(2)?,
                person,
                row.get::<_, String>(4)? == "is",
                face,
                row.get(11)?,
            ))
        };
        let (key, file, person, is, face, is_earlier) = read(row).map_err(failed)?;
        if key == last {
            continue;
        }
        last = key;
        let now = person.and_then(|person| state.persons.get(&person).copied().flatten());
        let word = match (now, is) {
            (Some(person), true) => FaceWord::Is(person),
            (Some(person), false) => FaceWord::IsNot(person),
            // Somebody whose name is gone is nobody to ask about.
            (None, _) if person.is_none() || is => FaceWord::LeftOut,
            (None, _) => continue,
        };
        found.entry(key.0).or_default().push(FaceAnswer { file, face, is_earlier, word });
    }
    Ok(found)
}

/// One face on a line: number, group or -, and its place.
pub(crate) fn read_line(line: &str) -> Option<(&str, Option<&str>, FacePlace)> {
    let mut parts = line.split(' ');
    let (number, group) = (parts.next()?, parts.next()?);
    let mut part = || parts.next()?.parse().ok();
    let place = FacePlace::new(part()?, part()?, part()?, part()?)?;
    Some((number, (group != "-").then_some(group), place))
}

impl State {
    /// The faces of photos, as they were found in the picture that counts.
    fn faces(
        &mut self,
        db: &Connection,
        which: &str,
        values: impl Params,
    ) -> Result<Vec<(i64, Photo)>> {
        let mut looks = db
            .prepare_cached(&format!(
                "SELECT a.photo_id, a.id, c.captured, l.wide, l.high, l.mark, l.faces, l.grouped
                 FROM assets a CROSS JOIN thumbnails.face_looks l ON l.asset_id = a.id AND l.sha256 = a.sha256
                 CROSS JOIN captures c ON c.id = a.photo_id
                 WHERE c.departed IS NULL {which} ORDER BY a.photo_id, {SEEN_FIRST}"
            ))
            .map_err(failed)?;
        let mut looks = looks.query(values).map_err(failed)?;
        let mut photos: Vec<(i64, Photo)> = Vec::new();
        while let Some(look) = looks.next().map_err(failed)? {
            let photo = look.get(0).map_err(failed)?;
            if photos.last().is_some_and(|(last, _)| *last == photo) {
                continue;
            }
            let text = |column| look.get::<_, String>(column).map_err(failed);
            let (mark, lines) = (text(5)?, text(6)?);
            let counts = self.mark.as_ref().is_none_or(|now| *now == mark);
            let mut faces: Vec<(FacePlace, Option<u32>)> = Vec::new();
            for (_, group, place) in lines.lines().filter_map(read_line) {
                let group = group.filter(|_| counts).map(|name| {
                    let next = self.numbers.len() as u32;
                    *self.numbers.entry(name.to_owned()).or_insert(next)
                });
                faces.push((place, group));
            }
            let width = look.get(3).map_err(failed)?;
            let shape = PictureShape { width, height: look.get(4).map_err(failed)? };
            let taken: Option<String> = look.get(2).map_err(failed)?;
            let second = taken.as_deref().and_then(crate::series::second);
            let file = look.get(1).map_err(failed)?;
            photos.push((
                photo,
                Photo { file, shape: Some(shape), second, faces, known: KnownPeople::default() },
            ));
        }
        Ok(photos)
    }

    fn read_persons(&mut self, db: &Connection) -> Result<()> {
        let rows: Vec<(i64, Option<i64>, bool)> = db
            .prepare_cached(
                "SELECT id, joined_to, taken_off OR erased_at IS NOT NULL FROM people ORDER BY id",
            )
            .and_then(|mut s| s.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect())
            .map_err(failed)?;
        let to: HashMap<i64, (Option<i64>, bool)> =
            rows.iter().map(|(id, joined, gone)| (*id, (*joined, *gone))).collect();
        self.persons.clear();
        for (id, ..) in &rows {
            let mut last = *id;
            // No circle can be made here. One in a file that somebody changed must not hold Folium up.
            for _ in 0..rows.len() {
                let Some(next) = to.get(&last).and_then(|(joined, _)| *joined) else { break };
                last = next;
            }
            self.persons.insert(*id, to.get(&last).filter(|(_, gone)| !gone).map(|_| last));
        }
        Ok(())
    }

    fn work_out(&mut self, id: i64, mut photo: Photo, answers: &[FaceAnswer]) {
        let places: Vec<FacePlace> = photo.faces.iter().map(|(place, _)| *place).collect();
        let shape = photo.shape.unwrap_or(PictureShape { width: 1, height: 1 });
        photo.known = known_people(photo.file, shape, &places, answers);
        self.photos.insert(id, photo);
    }

    /// What a group means, from what was said about its faces.
    fn meaning(&self, faces: &BTreeSet<(i64, usize)>) -> Means {
        let (mut confirmed, mut refused) = (BTreeMap::new(), BTreeMap::new());
        let (mut all, mut left_out) = (0_usize, 0_usize);
        for (photo, face) in faces {
            let Some(face) = self.photos.get(photo).and_then(|p| p.known.faces.get(*face)) else {
                continue;
            };
            if let Some(person) = face.person {
                *confirmed.entry(person).or_insert(0_usize) += 1;
                all += 1;
            }
            for person in &face.not {
                *refused.entry(*person).or_insert(0_usize) += 1;
            }
            left_out += usize::from(face.is_left_out);
        }
        if left_out > all {
            return Means::Nothing;
        }
        if let (1, Some((person, count))) = (confirmed.len(), confirmed.iter().next()) {
            let refusals = refused.get(person).copied().unwrap_or(0);
            if refusals < REFUSALS || refusals < *count {
                return Means::Suggests(*person);
            }
        }
        Means::Asks(confirmed.into_keys().collect())
    }

    /// Who a face may be.
    fn maybe(&self, photo: &Photo, face: usize) -> Option<i64> {
        let known = photo.known.faces.get(face)?;
        if !self.asks || known.person.is_some() || known.is_left_out {
            return None;
        }
        let group = photo.faces[face].1.and_then(|group| self.groups.get(&group));
        let grouped = group.and_then(|group| match group.means {
            Means::Suggests(person) => Some(person),
            _ => None,
        });
        // Nobody is in a photo twice.
        let can_be = |person: &i64| {
            !known.not.contains(person)
                && !photo.known.never.contains(person)
                && !photo.known.also.contains(person)
                && !photo.known.faces.iter().any(|face| face.person == Some(*person))
        };
        known.maybe.filter(can_be).or(grouped.filter(can_be))
    }

    fn people_of(&self, photo: &Photo) -> BTreeMap<i64, bool> {
        let mut people = BTreeMap::new();
        if self.asks {
            people.extend(photo.known.maybe.iter().map(|person| (*person, false)));
            let faces = (0..photo.faces.len()).filter_map(|face| self.maybe(photo, face));
            people.extend(faces.map(|person| (person, false)));
        }
        people.extend(photo.known.also.iter().map(|person| (*person, true)));
        people.extend(photo.known.faces.iter().filter_map(|f| f.person).map(|p| (p, true)));
        people
    }

    /// Puts who is in a photo where a search finds it.
    fn note(&mut self, db: &Connection, id: i64) -> Result<()> {
        let now = self.photos.get(&id).map(|photo| self.people_of(photo)).unwrap_or_default();
        let before = self.found.remove(&id).unwrap_or_default();
        let mut set = db
            .prepare_cached(
                "INSERT INTO temp.people_found (person, photo_id, sure, stands) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT (person, photo_id) DO UPDATE SET sure = excluded.sure, stands = excluded.stands",
            )
            .map_err(failed)?;
        for person in before.keys().filter(|person| !now.contains_key(person)) {
            set.execute(params![person, id, false, false]).map_err(failed)?;
        }
        for (person, sure) in now.iter().filter(|(person, sure)| before.get(person) != Some(sure)) {
            set.execute(params![person, id, sure, true]).map_err(failed)?;
        }
        if !now.is_empty() {
            self.found.insert(id, now);
        }
        Ok(())
    }

    /// Works everything out.
    fn read(&mut self, db: &Connection) -> Result<()> {
        db.execute_batch(WATCH).map_err(failed)?;
        db.execute("UPDATE temp.people_found SET stands = 0 WHERE stands", []).map_err(failed)?;
        self.handled = db
            .query_row("SELECT coalesce(max(n), 0) FROM temp.people_changed", [], |r| r.get(0))
            .map_err(failed)?;
        (self.looks, self.ungrouped) = db
            .query_row(
                "SELECT count(*), count(*) FILTER (WHERE NOT grouped) FROM thumbnails.face_looks
                 WHERE faces <> '' AND mark = coalesce(?1, mark)",
                [&self.mark],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(failed)?;
        self.photos.clear();
        self.groups.clear();
        self.numbers.clear();
        self.found.clear();
        self.read_persons(db)?;
        let mut said = answers(db, "", [], self)?;
        for (id, photo) in self.faces(db, "", [])? {
            let about = said.remove(&id).unwrap_or_default();
            self.work_out(id, photo, &about);
        }
        for (id, about) in said {
            if let Some(photo) = Self::without_look(db, id)? {
                self.work_out(id, photo, &about);
            }
        }
        for (id, photo) in &self.photos {
            for (index, (_, group)) in photo.faces.iter().enumerate() {
                if let Some(group) = group {
                    self.groups.entry(*group).or_default().faces.insert((*id, index));
                }
            }
        }
        let means: Vec<(u32, Means)> =
            self.groups.iter().map(|(id, group)| (*id, self.meaning(&group.faces))).collect();
        for (id, means) in means {
            self.groups.entry(id).or_default().means = means;
        }
        let photos: Vec<i64> = self.photos.keys().copied().collect();
        photos.into_iter().try_for_each(|id| self.note(db, id))?;
        self.is_read = true;
        Ok(())
    }

    /// A photo in which nobody has looked for faces, or nothing if it is out of view.
    fn without_look(db: &Connection, id: i64) -> Result<Option<Photo>> {
        db.prepare_cached(&format!(
            "SELECT a.id FROM assets a JOIN captures c ON c.id = a.photo_id
             WHERE a.photo_id = ?1 AND c.departed IS NULL ORDER BY {SEEN_FIRST} LIMIT 1"
        ))
        .and_then(|mut s| s.query_row([id], |r| r.get(0)).optional())
        .map(|file: Option<i64>| file.map(|file| Photo { file, ..Photo::default() }))
        .map_err(failed)
    }

    /// Works the photos out again that have changed, and what follows for others.
    fn follow(&mut self, db: &Connection, changed: &BTreeSet<i64>) -> Result<()> {
        self.read_persons(db)?;
        let mut groups: BTreeSet<u32> = BTreeSet::new();
        for id in changed {
            if let Some(old) = self.photos.remove(id) {
                for (index, (_, group)) in old.faces.iter().enumerate() {
                    if let Some(group) = group {
                        self.groups.entry(*group).or_default().faces.remove(&(*id, index));
                        groups.insert(*group);
                    }
                }
            }
            let about =
                answers(db, "AND a.photo_id = ?1", [id], self)?.remove(id).unwrap_or_default();
            let photo = match self.faces(db, "AND a.photo_id = ?1", [id])?.pop() {
                Some((_, photo)) => Some(photo),
                None if about.is_empty() => None,
                None => Self::without_look(db, *id)?,
            };
            let Some(photo) = photo else { continue };
            for (index, (_, group)) in photo.faces.iter().enumerate() {
                if let Some(group) = group {
                    self.groups.entry(*group).or_default().faces.insert((*id, index));
                    groups.insert(*group);
                }
            }
            self.work_out(*id, photo, &about);
        }
        let mut touched = changed.clone();
        for id in groups {
            let Some(group) = self.groups.get(&id) else { continue };
            let means = self.meaning(&group.faces);
            if means != group.means {
                touched.extend(group.faces.iter().map(|(photo, _)| *photo));
                self.groups.entry(id).or_default().means = means;
            }
        }
        touched.into_iter().try_for_each(|id| self.note(db, id))
    }

    /// Brings everything up to date.
    fn catch_up(&mut self, db: &Connection) -> Result<()> {
        let before = db.total_changes();
        let done = if self.is_read {
            let changed: Vec<(i64, Option<i64>)> = db
                .prepare_cached(
                    "SELECT n, photo_id FROM temp.people_changed WHERE n > ?1 ORDER BY n",
                )
                .and_then(|mut s| {
                    s.query_map([self.handled], |r| Ok((r.get(0)?, r.get(1)?)))?.collect()
                })
                .map_err(failed)?;
            let Some((last, _)) = changed.last() else { return Ok(()) };
            self.handled = *last;
            self.follow(db, &changed.iter().filter_map(|(_, photo)| *photo).collect())
        } else {
            self.read(db)
        };
        // Half of it would be worse than to do it all again.
        self.is_read = done.is_ok();
        self.own_changes += db.total_changes() - before;
        done
    }

    /// Whether something was worked out already, so that changes matter.
    pub(crate) fn is_read(&self) -> bool {
        self.is_read
    }

    /// Everything has to be worked out again.
    pub(crate) fn forget(&mut self) {
        self.is_read = false;
    }

    fn seen(&self, id: i64, photo: &Photo, face: usize) -> Option<SeenFace> {
        let (place, _) = photo.faces.get(face)?;
        Some(SeenFace { photo: id, file: photo.file, face: Some((photo.shape?, *place)) })
    }

    /// Whether somebody could still say who this is.
    fn is_open(&self, photo: &Photo, face: usize) -> bool {
        photo
            .known
            .faces
            .get(face)
            .is_some_and(|known| known.person.is_none() && !known.is_left_out)
    }
}

/// Some of these, from different times.
fn spread<T: Copy>(all: &[T], most: usize) -> Vec<T> {
    let count = all.len().min(most);
    (0..count).map(|index| all[index * all.len() / count]).collect()
}

/// How many moments there are, an hour apart. Photos without a time are one.
fn moments(seconds: impl Iterator<Item = Option<i64>>) -> usize {
    let (known, unknown): (Vec<_>, Vec<_>) = seconds.partition(Option::is_some);
    let mut known: Vec<i64> = known.into_iter().flatten().collect();
    known.sort_unstable();
    let pauses = known.windows(2).filter(|pair| pair[1] - pair[0] > APART).count();
    pauses + usize::from(!known.is_empty()) + usize::from(!unknown.is_empty())
}

fn tidy(name: &NewName) -> Result<NewName> {
    let tidy = |text: &str| -> String {
        text.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(LONGEST).collect()
    };
    let name = NewName { name: tidy(&name.name), apart: tidy(&name.apart) };
    if name.name.is_empty() {
        return Err(CatalogError("a person needs a name".into()));
    }
    Ok(name)
}

/// Lets a newer version of a file have what was said about the earlier one up to a time, as a question. Doing it again changes
/// nothing.
pub(crate) fn hand_on(db: &Connection, from: i64, to: i64, until: Option<i64>) -> Result<()> {
    db.prepare_cached(
        "INSERT INTO face_answers_beside (answer_id, asset_id, is_earlier)
         SELECT o.id, t.id, 1 FROM face_answers o JOIN assets t ON t.photo_id = ?2
         WHERE (o.asset_id IN (SELECT id FROM assets WHERE photo_id = ?1)
             OR o.id IN (SELECT b.answer_id FROM face_answers_beside b JOIN assets a ON a.id = b.asset_id
                 WHERE a.photo_id = ?1))
         AND o.asset_id <> t.id AND (?3 IS NULL OR o.said_at <= ?3)
         ON CONFLICT DO NOTHING",
    )
    .and_then(|mut s| s.execute(params![from, to, until]))
    .map(drop)
    .map_err(failed)
}

impl SqliteCatalog {
    pub(crate) fn with_people<T>(&self, work: impl FnOnce(&State) -> T) -> Result<T> {
        let mut state = self.people.borrow_mut();
        state.catch_up(&self.db)?;
        Ok(work(&state))
    }

    /// Shows who people may be, or only what was confirmed.
    pub fn suggest_people(&mut self, on: bool) {
        let state = self.people.get_mut();
        if state.asks != on {
            state.asks = on;
            state.forget();
        }
    }

    /// Everybody with a name who was not taken off, by name.
    pub fn people(&self) -> Result<Vec<Person>> {
        let covers = self.with_people(|state| {
            let mut covers: HashMap<i64, (u64, SeenFace)> = HashMap::new();
            for (id, photo) in &state.photos {
                for (index, face) in photo.known.faces.iter().enumerate() {
                    let (Some(person), Some(seen)) = (face.person, state.seen(*id, photo, index))
                    else {
                        continue;
                    };
                    let Some((_, place)) = seen.face else { continue };
                    let size = u64::from(place.width) * u64::from(place.height);
                    let best = covers.entry(person).or_insert((size, seen));
                    if (size, *id) > (best.0, best.1.photo) {
                        *best = (size, seen);
                    }
                }
            }
            covers
        })?;
        let joined = self.all(
            "WITH RECURSIVE same(root, id) AS (
                 SELECT id, id FROM people WHERE joined_to IS NULL
                 UNION SELECT s.root, p.id FROM same s JOIN people p ON p.joined_to = s.id)
             SELECT s.root, p.id, p.name, p.apart FROM same s JOIN people p ON p.id = s.id
             WHERE s.root <> s.id AND p.erased_at IS NULL ORDER BY folium_base(p.name), p.apart, p.id",
            [],
            |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, NewName { name: r.get(2)?, apart: r.get(3)? })),
        )?;
        self.all(
            &format!(
                "SELECT p.id, p.name, p.apart, count(c.id) FILTER (WHERE f.sure),
                     count(c.id) FILTER (WHERE NOT f.sure)
                 FROM people p LEFT JOIN temp.people_found f ON f.person = p.id AND f.stands
                 LEFT JOIN captures c ON c.id = f.photo_id AND {SHOWN}
                 WHERE p.joined_to IS NULL AND NOT p.taken_off AND p.erased_at IS NULL
                 GROUP BY p.id ORDER BY folium_base(p.name), p.apart, p.id"
            ),
            [],
            |r| {
                let id = r.get(0)?;
                Ok(Person {
                    id,
                    name: NewName { name: r.get(1)?, apart: r.get(2)? },
                    photos: r.get(3)?,
                    maybe: r.get(4)?,
                    cover: covers.get(&id).map(|(_, seen)| *seen),
                    joined: joined
                        .iter()
                        .filter(|(to, ..)| *to == id)
                        .map(|(_, one, name)| (*one, name.clone()))
                        .collect(),
                })
            },
        )
    }

    /// The names that were taken off and not erased.
    pub fn people_off(&self) -> Result<Vec<(i64, NewName)>> {
        self.all(
            "SELECT id, name, apart FROM people WHERE taken_off AND joined_to IS NULL AND erased_at IS NULL
             ORDER BY folium_base(name), apart, id",
            [],
            |r| Ok((r.get(0)?, NewName { name: r.get(1)?, apart: r.get(2)? })),
        )
    }

    /// How many answers count that say who somebody is, who somebody is not, and that somebody does not matter. For checks.
    pub fn count_face_answers(&self) -> Result<[u64; 3]> {
        self.db
            .query_row(
                "SELECT count(*) FILTER (WHERE answer = 'is'), count(*) FILTER (WHERE answer = 'is not'),
                     count(*) FILTER (WHERE answer = 'left out') FROM face_answers WHERE NOT taken_back",
                [],
                |r| Ok([r.get(0)?, r.get(1)?, r.get(2)?]),
            )
            .map_err(failed)
    }

    /// Whether a text has somebody's name in it, also one that was taken off. Guests get no names by themselves.
    pub fn names_somebody(&self, text: &str) -> Result<bool> {
        let words = |text: &str| -> Vec<String> {
            text.split(|c: char| !c.is_alphanumeric())
                .filter(|w| !w.is_empty())
                .map(str::to_lowercase)
                .collect()
        };
        let text = words(text);
        let names = self.all("SELECT name FROM people WHERE erased_at IS NULL", [], |r| {
            r.get::<_, String>(0)
        })?;
        Ok(names.iter().map(|name| words(name)).any(|name| {
            // "Annas" as well, because that is how a name gets its s.
            let is = |(one, other): (&String, &String)| {
                one == other || one.strip_suffix('s') == Some(other)
            };
            !name.is_empty() && text.windows(name.len()).any(|part| part.iter().zip(&name).all(is))
        }))
    }

    /// Whom a word of a search means: everybody with a name that has a word which begins so.
    fn called(&self, word: &str) -> Result<Vec<i64>> {
        let word = word.to_lowercase();
        let mut found = Vec::new();
        for person in self.named_people()? {
            if person
                .1
                .split(|c: char| !c.is_alphanumeric())
                .any(|part| part.to_lowercase().starts_with(&word))
                && !found.contains(&person.0)
            {
                found.push(person.0);
            }
        }
        Ok(found)
    }

    /// Who counts, with each name that leads there.
    fn named_people(&self) -> Result<Vec<(i64, String)>> {
        self.all(
            "WITH RECURSIVE same(root, id) AS (
                 SELECT id, id FROM people WHERE joined_to IS NULL AND NOT taken_off AND erased_at IS NULL
                 UNION SELECT s.root, p.id FROM same s JOIN people p ON p.joined_to = s.id)
             SELECT s.root, p.name || ' ' || p.apart FROM same s JOIN people p ON p.id = s.id WHERE p.erased_at IS NULL",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
    }

    /// The condition under which a word of a search finds a photo because of somebody who is in it.
    pub(crate) fn found_as(&self, word: &str, only_confirmed: bool) -> Result<Option<String>> {
        let people = self.called(word)?;
        if people.is_empty() {
            return Ok(None);
        }
        self.with_people(|_| ())?;
        let people = people.iter().map(i64::to_string).collect::<Vec<_>>().join(", ");
        let sure = if only_confirmed { " AND sure" } else { "" };
        Ok(Some(format!(
            "c.id IN (SELECT photo_id FROM temp.people_found WHERE person IN ({people}) AND stands{sure})"
        )))
    }

    /// Whether a whole word of a search is somebody's name.
    pub(crate) fn is_name(&self, word: &str) -> Result<bool> {
        let is = |name: &String| {
            name.split(|c: char| !c.is_alphanumeric()).any(|part| part.to_lowercase() == word)
        };
        Ok(self.named_people()?.iter().any(|(_, name)| is(name)))
    }

    /// Whom a search is about, and how many of its photos it finds only because macOS holds a face for that person.
    pub fn people_sought(&self, filter: &Filter) -> Result<(Vec<i64>, u64)> {
        let mut people = Vec::new();
        for word in filter.name.iter().flat_map(|text| sought_words(text)) {
            // A single letter begins many names.
            let called = if word.chars().count() > 1 { self.called(word)? } else { Vec::new() };
            people.extend(called.into_iter().filter(|id| !people.contains(id)).collect::<Vec<_>>());
        }
        if people.is_empty() {
            return Ok((people, 0));
        }
        let photos = |only_confirmed| -> Result<u64> {
            let filter = Filter { only_confirmed, ..filter.clone() };
            Ok(self.timeline(&filter, Unit::Year)?.iter().map(|part| part.captures).sum())
        };
        Ok((people, photos(false)? - photos(true)?))
    }

    /// The number under which the photos of a person are found. After joining it is that of the other one.
    pub(crate) fn who_counts(&self, person: i64) -> Result<i64> {
        self.with_people(|_| ())?;
        Ok(self.in_the_end(person).unwrap_or(person))
    }

    /// The picture in which faces of a file were looked for, if Folium still has it in that shape: the large one before the small.
    pub fn picture_with_faces(&self, file: i64) -> Result<Option<Vec<u8>>> {
        self.db
            .prepare_cached(
                "SELECT coalesce(v.jpeg, p.jpeg) FROM assets a
                 JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
                 LEFT JOIN thumbnails.previews v ON v.asset_id = a.id AND v.sha256 = a.sha256
                 WHERE a.id = ?1",
            )
            .and_then(|mut s| s.query_row([file], |r| r.get(0)).optional())
            .map_err(failed)
    }

    /// The groups about which somebody has to be asked, those with the most faces first.
    pub fn face_questions(&self, most: usize, shown: usize) -> Result<Vec<FaceQuestion>> {
        self.with_people(|state| {
            let mut questions = Vec::new();
            if !state.asks {
                return questions;
            }
            for group in state.groups.values() {
                let Means::Asks(about) = &group.means else { continue };
                let mut faces: Vec<(Option<i64>, SeenFace)> = Vec::new();
                for (id, index) in &group.faces {
                    let Some(photo) = state.photos.get(id) else { continue };
                    if state.is_open(photo, *index)
                        && state.maybe(photo, *index).is_none()
                        && let Some(seen) = state.seen(*id, photo, *index)
                    {
                        faces.push((photo.second, seen));
                    }
                }
                if moments(faces.iter().map(|(second, _)| *second)) < MOMENTS {
                    continue;
                }
                faces.sort_by_key(|(second, seen)| (*second, seen.photo));
                let photos: HashSet<i64> = faces.iter().map(|(_, seen)| seen.photo).collect();
                let all: Vec<SeenFace> = faces.iter().map(|(_, seen)| *seen).collect();
                questions.push(FaceQuestion {
                    about: about.clone(),
                    faces: all.len() as u64,
                    photos: photos.len() as u64,
                    shown: spread(&all, shown),
                });
            }
            questions.sort_by_key(|q| {
                (std::cmp::Reverse(q.faces), q.shown.first().map(|seen| seen.photo))
            });
            questions.truncate(most);
            questions
        })
    }

    /// Faces that may be this person, and photos in which the person was in an earlier version. The latest first.
    pub fn maybe_faces(&self, person: i64, most: usize) -> Result<Vec<SeenFace>> {
        self.with_people(|state| {
            let mut found: Vec<(Option<i64>, SeenFace)> = Vec::new();
            for (id, people) in &state.found {
                let Some(photo) = state.photos.get(id) else { continue };
                if people.get(&person) != Some(&false) {
                    continue;
                }
                let mut faces = (0..photo.faces.len())
                    .filter(|face| state.maybe(photo, *face) == Some(person))
                    .filter_map(|face| state.seen(*id, photo, face))
                    .peekable();
                if faces.peek().is_none() {
                    found.push((
                        photo.second,
                        SeenFace { photo: *id, file: photo.file, face: None },
                    ));
                }
                found.extend(faces.map(|seen| (photo.second, seen)));
            }
            found.sort_by_key(|(second, seen)| std::cmp::Reverse((*second, seen.photo)));
            found.into_iter().take(most).map(|(_, seen)| seen).collect()
        })
    }

    /// Who is in a photo.
    pub fn people_in(&self, photo: i64) -> Result<PeopleInPhoto> {
        self.with_people(|state| {
            let Some(known) = state.photos.get(&photo) else { return PeopleInPhoto::default() };
            let mut faces: Vec<FaceInPhoto> = known
                .known
                .faces
                .iter()
                .enumerate()
                .filter_map(|(index, KnownFace { person, is_left_out, .. })| {
                    Some(FaceInPhoto {
                        seen: state.seen(photo, known, index)?,
                        person: *person,
                        maybe: state.maybe(known, index),
                        is_left_out: *is_left_out,
                    })
                })
                .collect();
            faces.sort_by_key(|face| face.seen.face.map(|(_, place)| (place.x, place.y)));
            let whole = SeenFace { photo, file: known.file, face: None };
            let without =
                |person, maybe| FaceInPhoto { seen: whole, person, maybe, is_left_out: false };
            faces.extend(known.known.also.iter().map(|person| without(Some(*person), None)));
            if state.asks {
                faces.extend(known.known.maybe.iter().map(|person| without(None, Some(*person))));
            }
            PeopleInPhoto { is_looked_at: known.shape.is_some(), faces }
        })
    }

    /// Keeps what somebody said about faces that were shown, all of it or nothing. Returns the number of this click.
    pub fn answer_faces(&mut self, said: &[(SeenFace, FaceWord)]) -> Result<i64> {
        let tx = self.db.transaction().map_err(failed)?;
        let click: i64 = tx
            .query_row("SELECT coalesce(max(click), 0) + 1 FROM face_answers", [], |r| r.get(0))
            .map_err(failed)?;
        for (seen, word) in said {
            let (person, answer) = match word {
                FaceWord::Is(person) => (Some(person), "is"),
                FaceWord::IsNot(person) => (Some(person), "is not"),
                FaceWord::LeftOut => (None, "left out"),
            };
            let (shape, place) = (seen.face.map(|(shape, _)| shape), seen.face.map(|(_, p)| p));
            tx.prepare_cached(
                "INSERT INTO face_answers (click, asset_id, person_id, answer, wide, high, x, y, width, height)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
            )
            .and_then(|mut s| {
                s.execute(params![
                    click,
                    seen.file,
                    person,
                    answer,
                    shape.map(|s| s.width),
                    shape.map(|s| s.height),
                    place.map(|p| p.x),
                    place.map(|p| p.y),
                    place.map(|p| p.width),
                    place.map(|p| p.height),
                ])
            })
            .map_err(failed)?;
            tx.prepare_cached(
                "INSERT INTO face_answers_beside (answer_id, asset_id, is_earlier)
                 SELECT ?1, o.id, 0 FROM assets a JOIN assets o ON o.photo_id = a.photo_id AND o.id <> a.id
                 WHERE a.id = ?2",
            )
            .and_then(|mut s| s.execute(params![tx.last_insert_rowid(), seen.file]))
            .map_err(failed)?;
        }
        tx.commit().map_err(failed)?;
        Ok(click)
    }

    /// Takes everything back that one click said, or lets it count again.
    pub fn take_back_faces(&mut self, click: i64, back: bool) -> Result<()> {
        self.run(
            "UPDATE face_answers SET taken_back = ?2 WHERE click = ?1 AND taken_back <> ?2",
            params![click, back],
        )
        .map(drop)
    }

    /// Adds somebody. Two people can have one name.
    pub fn add_person(&mut self, name: &NewName) -> Result<i64> {
        let name = tidy(name)?;
        self.run("INSERT INTO people (name, apart) VALUES (?1, ?2)", [&name.name, &name.apart])?;
        Ok(self.db.last_insert_rowid())
    }

    /// Gives somebody another name. Returns the one before.
    pub fn rename_person(&mut self, person: i64, name: &NewName) -> Result<NewName> {
        let name = tidy(name)?;
        let before = self.named(person)?;
        self.run(
            "UPDATE people SET name = ?2, apart = ?3 WHERE id = ?1",
            params![person, name.name, name.apart],
        )?;
        Ok(before)
    }

    fn named(&self, person: i64) -> Result<NewName> {
        self.all(
            "SELECT name, apart FROM people WHERE id = ?1 AND erased_at IS NULL",
            [person],
            |r| Ok(NewName { name: r.get(0)?, apart: r.get(1)? }),
        )?
        .pop()
        .ok_or_else(|| CatalogError("there is nobody of this number".into()))
    }

    /// Who somebody is joined with in the end.
    fn in_the_end(&self, person: i64) -> Result<i64> {
        let mut last = person;
        let mut passed = HashSet::new();
        while passed.insert(last) {
            self.named(last)?;
            let next = self.all("SELECT joined_to FROM people WHERE id = ?1", [last], |r| {
                r.get::<_, Option<i64>>(0)
            })?;
            match next.into_iter().flatten().next() {
                Some(next) => last = next,
                None => return Ok(last),
            }
        }
        Err(CatalogError("these people are joined in a circle".into()))
    }

    /// Says that one person is the same as another one, whose name stays. Returns the one to part again.
    pub fn join_people(&mut self, one: i64, other: i64) -> Result<i64> {
        let (one, other) = (self.in_the_end(one)?, self.in_the_end(other)?);
        if one == other {
            return Err(CatalogError("this is the same person already".into()));
        }
        self.run("UPDATE people SET joined_to = ?2 WHERE id = ?1", [one, other])?;
        self.people.get_mut().forget();
        Ok(one)
    }

    /// Takes back that somebody is the same as another one.
    pub fn part_people(&mut self, person: i64) -> Result<()> {
        self.run("UPDATE people SET joined_to = NULL WHERE id = ?1", [person])?;
        self.people.get_mut().forget();
        Ok(())
    }

    /// Takes a name off, or brings it back. What was said stays.
    pub fn take_person_off(&mut self, person: i64, off: bool) -> Result<()> {
        let person = self.in_the_end(person)?;
        self.run("UPDATE people SET taken_off = ?2 WHERE id = ?1", params![person, off])?;
        self.people.get_mut().forget();
        Ok(())
    }

    /// Erases a name for good from this file, with those of everybody who was joined with this person. The photos and
    /// what was said stay. Older recovery points keep the name.
    pub fn erase_person(&mut self, person: i64) -> Result<()> {
        let person = self.in_the_end(person)?;
        self.run(
            "WITH RECURSIVE same(id) AS (
                 SELECT ?1 UNION SELECT p.id FROM same JOIN people p ON p.joined_to = same.id)
             UPDATE people SET name = '', apart = '', erased_at = unixepoch()
             WHERE id IN (SELECT id FROM same) AND erased_at IS NULL",
            [person],
        )?;
        self.people.get_mut().forget();
        // The file beside this one, in which changes wait, holds it too until it is emptied.
        self.db
            .query_row("PRAGMA main.wal_checkpoint(TRUNCATE)", [], |r| r.get::<_, i64>(0))
            .map(drop)
            .map_err(failed)
    }

    /// The photos in which somebody is, and whether somebody said so.
    pub fn photos_with(&self, person: i64) -> Result<Vec<(i64, bool)>> {
        self.with_people(|_| ())?;
        self.all(
            &format!(
                "SELECT c.id, f.sure FROM temp.people_found f JOIN captures c ON c.id = f.photo_id
                 WHERE f.person = ?1 AND f.stands AND {SHOWN} ORDER BY c.captured DESC, c.id DESC"
            ),
            [person],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
    }
}

/// The photos of these files.
pub(crate) fn photos_of(db: &Connection, files: &[i64]) -> Result<Vec<i64>> {
    db.prepare_cached(
        "SELECT DISTINCT photo_id FROM assets WHERE id IN (SELECT value FROM json_each(?1))",
    )
    .and_then(|mut s| s.query_map([list(files)], |r| r.get(0))?.collect())
    .map_err(failed)
}
