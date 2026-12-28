//! Names for places, from a list inside the app (ADR 025).
//!
//! No position leaves the Mac to get a name. `names.bin` has a header, the regions with their
//! countries, where each square degree starts, and then the places of each. A place is two parts of
//! a degree, its region, its kind, the length of its name and the name.

use folium_domain::Position;

static LIST: &[u8] = include_bytes!("names.bin");

/// Changes with the list or the rule, because either can change a name.
pub const LIST_VERSION: i64 = 1;

/// Kilometres within which a thing gives its name to a photo, by its number in the list.
const REACH: [f64; 16] = [
    0.0,  // none
    1.5,  // beach
    1.0,  // falls
    2.5,  // lake
    1.5,  // island
    1.0,  // cape
    2.0,  // bay
    3.0,  // fjord
    1.5,  // mountain
    1.5,  // ridge and pass
    2.0,  // glacier and canyon
    10.0, // desert
    3.0,  // forest
    2.0,  // park and reservation
    0.6,  // castle, ruin and monument
    0.8,  // zoo and garden
];
/// The same for settlements, from an unknown number of inhabitants to more than a million.
const TOWN_REACH: [f64; 7] = [1.2, 2.0, 3.0, 5.0, 7.0, 9.0, 13.0];
/// Settlements have the numbers from here on.
const SETTLEMENT: u8 = 32;
/// From here on, a town of 50,000, whoever is inside is in no park and no village.
const LARGE: u8 = SETTLEMENT + 4;
/// A settlement of 1,000 is large enough to say in which country and state its surroundings are.
const TOWN: u8 = SETTLEMENT + 2;
/// How far a settlement can be for a photo to be near it.
const NEAR: f64 = 25.0;
const KM_PER_DEGREE: f64 = 111.2;

/// A place with a name.
#[derive(Clone, Debug, PartialEq)]
pub struct Named {
    /// What it is called.
    pub name: &'static str,
    /// State or province.
    pub region: &'static str,
    /// Its country.
    pub country: &'static str,
    /// Where the list has it.
    pub position: Position,
    /// The photo was taken outside, and nothing is closer.
    pub near: bool,
}

/// What to call the place at this position. `None` where nothing on the list is near.
pub fn name(at: Position) -> Option<Named> {
    let nearby: Vec<Entry> = around(at).filter(|entry| entry.distance < NEAR).collect();
    // The list knows no borders. The town that this is closest to for its size, or a village around
    // it, says in which country and state it is, and no town of another one gives its name.
    let mut home = None;
    let can_say =
        |entry: &&Entry| entry.kind >= TOWN || entry.kind >= SETTLEMENT && entry.share() < 1.0;
    for entry in nearby.iter().filter(can_say) {
        closest(&mut home, entry.share(), entry);
    }
    let is_here = |entry: &&Entry| {
        entry.kind < SETTLEMENT || home.is_none_or(|(_, home)| entry.area == home.area)
    };
    let (mut large, mut within, mut near) = (None, None, None);
    for entry in nearby.iter().filter(is_here) {
        let share = entry.share();
        if share < 1.0 {
            closest(&mut within, share, entry);
            if entry.kind >= LARGE {
                closest(&mut large, share, entry);
            }
        } else if entry.kind >= SETTLEMENT {
            // One whose inhabitants nobody has counted may be a farm.
            let farther = if entry.kind == SETTLEMENT { NEAR } else { 0.0 };
            closest(&mut near, entry.distance + farther, entry);
        }
    }
    if let Some((_, city)) = large {
        // A town beside it that is hardly smaller is no part of it. A park or a village there is.
        let hardly_smaller = |entry: &&Entry| entry.kind + 1 >= city.kind;
        for entry in nearby.iter().filter(is_here).filter(hardly_smaller) {
            closest(&mut large, entry.share(), entry);
        }
    }
    let (entry, near) = match (large.or(within), near) {
        (Some((_, entry)), _) => (entry, false),
        (None, Some((_, entry))) => (entry, true),
        (None, None) => return None,
    };
    let (region, country) = area(entry.area);
    let position = Position::new(entry.latitude, entry.longitude)?;
    Some(Named { name: entry.name, region, country, position, near })
}

fn closest(best: &mut Option<(f64, Entry)>, measure: f64, entry: &Entry) {
    if best.as_ref().is_none_or(|(least, _)| measure < *least) {
        *best = Some((measure, *entry));
    }
}

#[derive(Clone, Copy)]
struct Entry {
    latitude: f64,
    longitude: f64,
    distance: f64,
    kind: u8,
    area: u16,
    name: &'static str,
}

impl Entry {
    /// How far away it is, where 1 is as far as its name reaches.
    fn share(&self) -> f64 {
        let reach = match self.kind.checked_sub(SETTLEMENT) {
            Some(step) => TOWN_REACH.get(usize::from(step)),
            None => REACH.get(usize::from(self.kind)),
        };
        reach.map_or(f64::INFINITY, |reach| self.distance / reach)
    }
}

fn number(at: usize) -> usize {
    LIST[at..at + 4].iter().rev().fold(0, |n, &byte| n << 8 | usize::from(byte))
}

/// Where the squares start, after the header and the areas.
fn squares() -> usize {
    12 + number(8)
}

/// Every place of the list within `NEAR`, and some beyond.
fn around(at: Position) -> impl Iterator<Item = Entry> {
    let (latitude, longitude) = at.degrees();
    let narrowing = latitude.to_radians().cos().max(0.02);
    let tall = NEAR / KM_PER_DEGREE;
    let wide = (tall / narrowing).min(179.0);
    let rows = ((latitude - tall + 90.0).floor().max(0.0) as usize)
        ..=((latitude + tall + 90.0).floor().min(179.0) as usize);
    let columns =
        ((longitude - wide + 180.0).floor() as i32)..=((longitude + wide + 180.0).floor() as i32);
    rows.flat_map(move |row| columns.clone().map(move |column| (row, column.rem_euclid(360))))
        .flat_map(|(row, column)| square(row, column))
        .map(move |entry| {
            let across = (entry.longitude - longitude + 540.0).rem_euclid(360.0) - 180.0;
            let distance = KM_PER_DEGREE * (entry.latitude - latitude).hypot(across * narrowing);
            Entry { distance, ..entry }
        })
}

/// The places of a square degree, counted from the south pole and the date line. Their distance
/// is not known yet.
fn square(row: usize, column: i32) -> impl Iterator<Item = Entry> {
    let start = squares();
    let body = start + (180 * 360 + 1) * 4;
    let square = start + (row * 360 + column as usize) * 4;
    let (mut next, end) = (body + number(square), body + number(square + 4));
    std::iter::from_fn(move || {
        let record = LIST.get(next..end).filter(|rest| rest.len() >= 8)?;
        let short = |at: usize| u16::from_le_bytes([record[at], record[at + 1]]);
        let length = usize::from(record[7]);
        next += 8 + length;
        Some(Entry {
            latitude: row as f64 - 90.0 + f64::from(short(0)) / 65536.0,
            longitude: f64::from(column) - 180.0 + f64::from(short(2)) / 65536.0,
            distance: 0.0,
            kind: record[6],
            area: short(4),
            name: std::str::from_utf8(&record[8..8 + length]).unwrap_or_default(),
        })
    })
}

/// A settlement to write on the map.
#[derive(Clone, Debug, PartialEq)]
pub struct Town {
    /// What it is called.
    pub name: &'static str,
    /// Where it is.
    pub position: Position,
    /// 1 for few inhabitants up to 6 for more than a million.
    pub size: u8,
}

/// The largest settlements between two latitudes and two longitudes, the largest first. The west
/// may be greater than the east, across the date line.
pub fn towns(south: f64, west: f64, north: f64, east: f64, limit: usize) -> Vec<Town> {
    let row = |latitude: f64| (latitude + 90.0).floor().clamp(0.0, 179.0) as usize;
    let column = |longitude: f64| (longitude + 180.0).floor() as i32;
    let last = column(if west > east { east + 360.0 } else { east }).min(column(west) + 359);
    let mut found: Vec<Vec<Town>> = vec![Vec::new(); 7];
    for row in row(south)..=row(north) {
        for column in column(west)..=last {
            for entry in square(row, column.rem_euclid(360)) {
                let size = entry.kind.saturating_sub(SETTLEMENT);
                let is_across = if west > east {
                    entry.longitude >= west || entry.longitude <= east
                } else {
                    (west..=east).contains(&entry.longitude)
                };
                if size == 0 || !is_across || !(south..=north).contains(&entry.latitude) {
                    continue;
                }
                if let Some(position) = Position::new(entry.latitude, entry.longitude) {
                    found[usize::from(size).min(6)].push(Town { name: entry.name, position, size });
                }
            }
        }
    }
    found.into_iter().rev().flatten().take(limit).collect()
}

/// Region and country by their number.
fn area(wanted: u16) -> (&'static str, &'static str) {
    let mut at = 12;
    let mut text = || {
        let length = usize::from(LIST[at]);
        at += 1 + length;
        std::str::from_utf8(&LIST[at - length..at]).unwrap_or_default()
    };
    for _ in 0..wanted {
        text();
        text();
    }
    (text(), text())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_places_get_the_names_that_were_written_down_first() {
        let mut wrong = Vec::new();
        for line in include_str!("known.tsv").lines().filter(|l| !l.starts_with('#')) {
            let parts: Vec<_> = line.split('\t').collect();
            let at = Position::new(parts[0].parse().unwrap(), parts[1].parse().unwrap()).unwrap();
            let found = name(at);
            let said = found.as_ref().map_or("", |n| n.name);
            let wanted = parts.get(3).unwrap_or(&parts[2]);
            if said != *wanted || found.as_ref().is_some_and(|n| n.near) {
                wrong.push(format!("{} is called {found:?}", parts[2]));
            }
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    #[test]
    fn the_largest_towns_come_first_and_only_from_the_area() {
        let names = |towns: Vec<Town>| towns.into_iter().map(|t| t.name).collect::<Vec<_>>();
        let all = towns(47.0, -125.0, 48.5, -122.0, 1000);
        assert_eq!(all[0].name, "Seattle");
        assert!(all.is_sorted_by(|a, b| a.size >= b.size));
        for town in &all {
            let (latitude, longitude) = town.position.degrees();
            assert!((47.0..=48.5).contains(&latitude) && (-125.0..=-122.0).contains(&longitude));
        }
        assert!(names(all).contains(&"Forks"));
        assert_eq!(towns(47.0, -125.0, 48.5, -122.0, 3).len(), 3);
        // Fiji has towns on both sides of the date line.
        let fiji = names(towns(-19.0, 177.0, -16.0, -179.0, 1000));
        assert!(fiji.contains(&"Suva"), "{fiji:?}");
        assert_eq!(towns(-90.0, -180.0, 90.0, 180.0, 5).len(), 5);
    }

    #[test]
    fn a_place_between_towns_is_near_one_and_the_open_sea_has_no_name() {
        let near = name(Position::new(47.86, -124.25).unwrap()).unwrap();
        assert!(near.near, "{near:?}");
        assert_eq!((near.region, near.country), ("Washington", "United States"));
        assert_eq!(name(Position::new(-89.9, 10.0).unwrap()).map(|n| n.near), None);
        // Both sides of the date line.
        for longitude in [180.0, -180.0, 179.99, -179.99] {
            let taveuni = name(Position::new(-16.8, longitude).unwrap());
            assert_eq!(taveuni.map(|n| n.country), Some("Fiji"), "{longitude}");
        }
    }
}
