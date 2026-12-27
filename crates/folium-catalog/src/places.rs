//! Names for places, from a list inside the app (ADR 025).
//!
//! No position leaves the Mac to get a name. `list.bin` is made by `tools/places.py` from
//! GeoNames: a header, the regions with their countries, where each square degree starts, and
//! then the places of each. A place is two parts of a degree, its region, its kind, the length
//! of its name and the name.

use folium_domain::Position;

static LIST: &[u8] = include_bytes!("places/list.bin");

/// Changes with the list or the rule, because either can change a name.
pub(crate) const VERSION: i64 = 1;

/// Kilometres within which a thing gives its name to a photo, by its number in the list.
const REACH: [f64; 16] = [
    0.0, // none
    1.5, // beach
    1.0, // falls
    2.5, // lake
    1.5, // island
    1.0, // cape
    2.0, // bay
    3.0, // fjord
    1.5, // mountain
    1.5, // ridge and pass
    2.0, // glacier and canyon
    10.0, // desert
    3.0, // forest
    2.0, // park and reservation
    0.6, // castle, ruin and monument
    0.8, // zoo and garden
];
/// The same for settlements, from an unknown number of inhabitants to more than a million.
const TOWN_REACH: [f64; 7] = [1.2, 2.0, 3.0, 5.0, 7.0, 9.0, 13.0];
/// Settlements have the numbers from here on.
const SETTLEMENT: u8 = 32;
/// From here on, a town of 50,000, whoever is inside is in the town and nowhere smaller.
const LARGE: u8 = SETTLEMENT + 4;
/// How far a settlement can be for a photo to be near it.
const NEAR: f64 = 25.0;
const KM_PER_DEGREE: f64 = 111.2;

/// A place with a name.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Named {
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
pub(crate) fn name(at: Position) -> Option<Named> {
    let mut large = None;
    let mut within = None;
    let mut near = None;
    for entry in around(at) {
        let distance = entry.distance;
        let reach = match entry.kind.checked_sub(SETTLEMENT) {
            Some(step) => TOWN_REACH.get(usize::from(step)),
            None => REACH.get(usize::from(entry.kind)),
        };
        let Some(&reach) = reach else { continue };
        let share = distance / reach;
        if share < 1.0 {
            closest(&mut within, share, &entry);
            if entry.kind >= LARGE {
                closest(&mut large, share, &entry);
            }
        } else if entry.kind >= SETTLEMENT && distance < NEAR {
            // One whose inhabitants nobody has counted may be a farm.
            let farther = if entry.kind == SETTLEMENT { NEAR } else { 0.0 };
            closest(&mut near, distance + farther, &entry);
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
    let start = squares();
    let body = start + (180 * 360 + 1) * 4;
    rows.flat_map(move |row| columns.clone().map(move |column| (row, column.rem_euclid(360))))
        .flat_map(move |(row, column)| {
            let square = start + (row * 360 + column as usize) * 4;
            let (mut next, end) = (body + number(square), body + number(square + 4));
            std::iter::from_fn(move || {
                let record = LIST.get(next..end).filter(|rest| rest.len() >= 8)?;
                let short = |at: usize| u16::from_le_bytes([record[at], record[at + 1]]);
                let length = usize::from(record[7]);
                next += 8 + length;
                let latitude = row as f64 - 90.0 + f64::from(short(0)) / 65536.0;
                let longitude = f64::from(column) - 180.0 + f64::from(short(2)) / 65536.0;
                Some((latitude, longitude, short(4), record[6], &record[8..8 + length]))
            })
        })
        .map(move |(north, east, area, kind, name)| {
            let across = (east - longitude + 540.0).rem_euclid(360.0) - 180.0;
            Entry {
                latitude: north,
                longitude: east,
                distance: KM_PER_DEGREE * (north - latitude).hypot(across * narrowing),
                kind,
                area,
                name: std::str::from_utf8(name).unwrap_or_default(),
            }
        })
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
        for line in include_str!("places/known.tsv").lines().filter(|l| !l.starts_with('#')) {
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
