//! Stretches of days away from home (ADR 041), worked out from the days and places of photos.

use crate::browse::{Conditions, Filter, PHOTO};
use crate::{Result, SqliteCatalog};
use folium_domain::Position;
use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// Places within this many kilometres of it are home too.
const AREA: f64 = 60.0;
/// A second home is a narrower spot, or outings in all directions would add up to one.
const SPOT: f64 = 15.0;
/// Further from home than this is away.
const AWAY: f64 = 75.0;
/// A trip that goes on within this distance may pause for longer.
const SAME_REGION: f64 = 100.0;
/// This many days to each side say where home was.
const AROUND: i64 = 182;
/// Somebody has photos at home in at least this many months.
const MONTHS: usize = 4;
/// And stays overnight in a second home at least this often.
const STAYS: usize = 4;
/// Days without a photo that has a place, which a trip survives, and if it goes on nearby.
const PAUSE: i64 = 2;
const LONG_PAUSE: i64 = 4;
/// A trip has at least this many photos, and so many that say they were taken away from home. One
/// alone can be a picture that somebody sent.
const ENOUGH: u64 = 10;
const ENOUGH_AWAY: u64 = 3;
/// A home is among the places with photos on the most days.
const CANDIDATES: usize = 40;

struct TripPlace {
    point: [f64; 3],
    /// What it is called, or empty.
    name: String,
    region: String,
    country: String,
}

/// The photos of one day at one place, or those of the day that do not say where they were taken.
struct DayAtPlace {
    /// As `2025-10-08`.
    day: String,
    place: Option<i64>,
    photos: u64,
}

/// A stretch of days away from home.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Trip {
    /// What it is called.
    pub name: String,
    /// The first day, as `2025-10-08`.
    pub first: String,
    /// The last one.
    pub last: String,
    /// What the home is called that it was away from, if there is one.
    pub home: Option<String>,
    /// How many photos of the view are from these days.
    pub photos: u64,
    /// The one that stands for them: the latest of those with the most stars, and a rejected one only
    /// if all are. If the view has none of these days, it is from outside of the view.
    pub capture: i64,
}

/// For each day how many photos it has, the one that stands for it, and the rank of that.
type BestOfDays = BTreeMap<String, (u64, i64, String)>;

impl SqliteCatalog {
    /// Every trip that the library shows, the latest first, and how many of its photos a view has.
    pub fn trips(&self, filter: &Filter) -> Result<Vec<Trip>> {
        let places = self.all(
            "SELECT id, latitude, longitude, name, region, country FROM places",
            [],
            |r| {
                let point = Position::from_fine(r.get(1)?, r.get(2)?).map(point);
                let (name, region, country) = (r.get(3)?, r.get(4)?, r.get(5)?);
                let id = r.get::<_, i64>(0)?;
                Ok(point.map(|point| (id, TripPlace { point, name, region, country })))
            },
        )?;
        let places = places.into_iter().flatten().collect();
        let days = self.all(
            &format!("SELECT substr(c.captured, 1, 10) AS day, c.place_id, count(*) FROM captures c
             WHERE c.lead_id IS NULL AND c.departed IS NULL AND NOT c.rejected AND length(c.captured) >= 10 AND {PHOTO}
             GROUP BY day, c.place_id"),
            [],
            |r| Ok(DayAtPlace { day: r.get(0)?, place: r.get(1)?, photos: r.get(2)? }),
        )?;
        let mut trips = trips(&days, &places);
        let within = |days: &BestOfDays, trip: &Trip| {
            let days = days.range(trip.first.clone()..=trip.last.clone()).map(|(_, day)| day);
            let best = days.clone().max_by(|a, b| a.2.cmp(&b.2)).map(|day| day.1);
            (days.map(|day| day.0).sum(), best)
        };
        let view = self.best_of_days(filter)?;
        for trip in &mut trips {
            let (photos, best) = within(&view, trip);
            (trip.photos, trip.capture) = (photos, best.unwrap_or_default());
        }
        if trips.iter().any(|trip| trip.photos == 0) {
            let whole = self.best_of_days(&Filter::default())?;
            for trip in trips.iter_mut().filter(|trip| trip.photos == 0) {
                trip.capture = within(&whole, trip).1.unwrap_or_default();
            }
        }
        Ok(trips)
    }

    /// For each day of a view how many photos it has, and the one that stands for it with its rank.
    fn best_of_days(&self, filter: &Filter) -> Result<BestOfDays> {
        let conditions = Conditions::new(self, filter, true)?;
        let sql = format!(
            "SELECT substr(c.captured, 1, 10) AS day, count(*), c.id,
                 max((NOT c.rejected) || c.rating || c.captured)
             FROM captures c WHERE {} GROUP BY day",
            conditions.sql
        );
        let days =
            conditions.fetch(self, &sql, |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?, r.get(3)?))))?;
        Ok(days.into_iter().collect())
    }
}

/// The trips in these days, the latest first.
fn trips(days: &[DayAtPlace], places: &HashMap<i64, TripPlace>) -> Vec<Trip> {
    let mut calendar: BTreeMap<i64, Day> = BTreeMap::new();
    for entry in days {
        let Some(number) = number(&entry.day) else { continue };
        let day = calendar.entry(number).or_default();
        match entry.place.filter(|id| places.contains_key(id)) {
            Some(id) => *day.placed.entry(id).or_default() += entry.photos,
            None => day.elsewhere += entry.photos,
        }
    }
    let homes = Homes::new(&calendar, places);
    let mut stretches: Vec<Stretch> = Vec::new();
    let mut is_open = false;
    for (&number, day) in &calendar {
        if day.placed.is_empty() {
            continue;
        }
        let at_home = homes.at(number);
        let far: BTreeMap<i64, u64> = day
            .placed
            .iter()
            .filter(|(id, _)| at_home.iter().all(|home| apart(places, **id, *home) > AWAY))
            .map(|(id, photos)| (*id, *photos))
            .collect();
        let (away, all) = (far.values().sum::<u64>(), day.placed.values().sum::<u64>());
        if away == 0 || away * 4 < all {
            is_open = false;
            continue;
        }
        let goes_on = |stretch: &Stretch| {
            let pause = number - stretch.last - 1;
            let is_near = || {
                stretch
                    .latest
                    .keys()
                    .any(|a| far.keys().any(|b| apart(places, *a, *b) <= SAME_REGION))
            };
            pause <= PAUSE || pause <= LONG_PAUSE && is_near()
        };
        match stretches.last_mut().filter(|stretch| is_open && goes_on(stretch)) {
            Some(stretch) => {
                stretch.last = number;
                far.iter().for_each(|(id, n)| *stretch.far.entry(*id).or_default() += n);
                stretch.latest = far;
            }
            None => stretches.push(Stretch {
                first: number,
                last: number,
                far: far.clone(),
                latest: far,
                home: at_home.first().copied(),
            }),
        }
        is_open = true;
    }
    let enough = |stretch: &Stretch| {
        let photos = calendar
            .range(stretch.first..=stretch.last)
            .map(|(_, day)| day.elsewhere + day.placed.values().sum::<u64>());
        // Without a home, one day somewhere says nothing.
        photos.sum::<u64>() >= ENOUGH
            && stretch.far.values().sum::<u64>() >= ENOUGH_AWAY
            && (stretch.home.is_some() || stretch.first < stretch.last)
    };
    let told = |stretch: &Stretch| Trip {
        name: name(&stretch.far, places),
        first: text(stretch.first),
        last: text(stretch.last),
        home: stretch.home.and_then(|id| homes.name(id, places)),
        photos: 0,
        capture: 0,
    };
    stretches.iter().rev().filter(|stretch| enough(stretch)).map(told).collect()
}

#[derive(Default)]
struct Day {
    placed: BTreeMap<i64, u64>,
    elsewhere: u64,
}

struct Stretch {
    first: i64,
    last: i64,
    /// Photos away from home, by place.
    far: BTreeMap<i64, u64>,
    /// Those of its last day.
    latest: BTreeMap<i64, u64>,
    home: Option<i64>,
}

/// Where home was in each month. The first one is where most of that time was spent.
struct Homes {
    by_month: HashMap<i64, Vec<i64>>,
    /// The days of each place, in order.
    days: BTreeMap<i64, Vec<i64>>,
}

impl Homes {
    fn new(calendar: &BTreeMap<i64, Day>, places: &HashMap<i64, TripPlace>) -> Self {
        let mut days: BTreeMap<i64, Vec<i64>> = BTreeMap::new();
        for (number, day) in calendar {
            for id in day.placed.keys() {
                days.entry(*id).or_default().push(*number);
            }
        }
        let mut near = HashMap::new();
        let whole = found(calendar, &days, &(i64::MIN..=i64::MAX), &mut near, places);
        // Over a whole library also friends are visited often enough. Only the first is a home.
        let whole = whole.into_iter().take(1).collect::<Vec<_>>();
        let by_month = calendar.keys().map(|day| month(*day)).collect::<BTreeSet<_>>();
        let by_month = by_month.into_iter().map(|month| {
            let middle = middle(month);
            let time = middle - AROUND..=middle + AROUND;
            let here = found(calendar, &days, &time, &mut near, places);
            (month, if here.is_empty() { whole.clone() } else { here })
        });
        Self { by_month: by_month.collect(), days }
    }

    fn at(&self, day: i64) -> &[i64] {
        self.by_month.get(&month(day)).map_or(&[], Vec::as_slice)
    }

    /// The name in the area of a home that has photos on the most days.
    fn name(&self, home: i64, places: &HashMap<i64, TripPlace>) -> Option<String> {
        let near = self.days.iter().filter(|(id, _)| apart(places, **id, home) <= AREA);
        let named = near.filter(|(id, _)| !places[id].name.is_empty());
        let most = named.max_by_key(|(id, days)| (days.len(), Reverse(**id)))?;
        Some(places[most.0].name.clone())
    }
}

/// The homes that the days of this time show. `near` remembers what is near a place.
fn found(
    calendar: &BTreeMap<i64, Day>,
    days: &BTreeMap<i64, Vec<i64>>,
    time: &std::ops::RangeInclusive<i64>,
    near: &mut HashMap<(i64, bool), Vec<i64>>,
    places: &HashMap<i64, TripPlace>,
) -> Vec<i64> {
    let of = |days: &[i64]| {
        let from = days.partition_point(|day| day < time.start());
        from..days.partition_point(|day| day <= time.end())
    };
    let within = days.iter().map(|(id, days)| (of(days).len(), *id));
    let mut within = within.filter(|(days, _)| *days > 0).collect::<Vec<_>>();
    within.sort_by_key(|(days, id)| (Reverse(*days), *id));
    let every = calendar.range(time.clone()).filter(|(_, day)| !day.placed.is_empty());
    let every = every.map(|(day, _)| (*day, month(*day))).collect::<Vec<_>>();
    let (Some((start, _)), Some((end, _))) = (every.first(), every.last()) else {
        return Vec::new();
    };
    let since = |day: i64| usize::try_from(day - start).unwrap_or_default();
    let mut days_around = |center: i64, reach: f64| {
        let near = near.entry((center, reach < AREA)).or_insert_with(|| {
            days.keys().filter(|id| apart(places, **id, center) <= reach).copied().collect()
        });
        let mut is_here = vec![false; since(*end) + 1];
        for day in near.iter().flat_map(|id| &days[id][of(&days[id])]) {
            is_here[since(*day)] = true;
        }
        is_here
    };
    // In how many months and on how many days somebody was there.
    let often = |is_here: &[bool]| {
        let here = every.iter().filter(|(day, _)| is_here[since(*day)]);
        (here.clone().map(|(_, month)| month).collect::<BTreeSet<_>>().len(), here.count())
    };
    let areas = within.iter().take(CANDIDATES);
    let areas = areas.map(|(_, id)| (often(&days_around(*id, AREA)), Reverse(*id)));
    let areas = areas.filter(|((months, _), _)| *months >= MONTHS);
    let Some(((regular, most), Reverse(area))) = areas.max() else { return Vec::new() };
    // Its middle is where most of it happened, and not where the most outings are near.
    let middle = within.iter().take(CANDIDATES).filter(|(_, id)| apart(places, *id, area) <= AREA);
    let middle = middle.map(|(_, id)| (often(&days_around(*id, SPOT)).1, Reverse(*id))).max();
    let first = middle.map_or(area, |(_, Reverse(id))| id);
    let at_home = days_around(first, AREA);
    let mut homes = vec![first];
    let others = within.iter().filter(|(_, id)| apart(places, *id, first) > AREA);
    for (_, center) in others.take(CANDIDATES) {
        let is_here = days_around(*center, SPOT);
        // A visit goes on until somebody is at home again. One that lasts for months is one.
        let (mut visits, mut stays) = (BTreeSet::new(), 0);
        let (mut is_visiting, mut is_staying, mut before) = (false, false, None);
        for (day, month) in &every {
            if is_here[since(*day)] {
                if !is_visiting {
                    visits.insert(month);
                    (is_visiting, is_staying) = (true, false);
                }
                if before == Some(day - 1) && !is_staying {
                    (stays, is_staying) = (stays + 1, true);
                }
                before = Some(*day);
            } else if at_home[since(*day)] && before.is_none_or(|last| day - last > PAUSE) {
                (is_visiting, before) = (false, None);
            }
        }
        // Who takes more photos at the cottage is at home in town too, even if no night shows it.
        let is_usual = visits.len() >= regular || often(&is_here).1 >= most;
        if visits.len() >= MONTHS && (stays >= STAYS || is_usual) {
            homes.push(*center);
        }
    }
    homes
}

/// What a trip is called, after the places with the most photos away from home.
fn name(far: &BTreeMap<i64, u64>, places: &HashMap<i64, TripPlace>) -> String {
    let all = far.values().sum::<u64>();
    let ranked = |of: fn(&TripPlace) -> &str| {
        let mut sums: BTreeMap<&str, u64> = BTreeMap::new();
        for (id, photos) in far {
            *sums.entry(of(&places[id])).or_default() += photos;
        }
        let mut sums = sums.into_iter().filter(|(name, _)| !name.is_empty()).collect::<Vec<_>>();
        sums.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
        sums
    };
    let names = ranked(|place| &place.name);
    let half = |sum: u64| 2 * sum >= all;
    let both = || match names[..] {
        [(first, _), (second, _), ..] => format!("{first} & {second}"),
        [(only, _)] => only.to_owned(),
        [] => "Away from home".to_owned(),
    };
    if names.first().is_some_and(|(_, sum)| half(*sum)) {
        return names[0].0.to_owned();
    }
    if names.len() > 1 && half(names[0].1 + names[1].1) {
        return both();
    }
    let wider = [ranked(|place| &place.region), ranked(|place| &place.country)];
    let wider = wider.iter().filter_map(|sums| sums.first()).find(|(_, sum)| half(*sum));
    wider.map_or_else(both, |(name, _)| (*name).to_owned())
}

fn apart(places: &HashMap<i64, TripPlace>, a: i64, b: i64) -> f64 {
    if a == b { 0.0 } else { kilometres(&places[&a].point, &places[&b].point) }
}

/// Where a position is in space, with the middle of the earth at zero and its surface at one.
fn point(position: Position) -> [f64; 3] {
    let (latitude, longitude) = position.degrees();
    let ((up, out), (east, toward)) =
        (latitude.to_radians().sin_cos(), longitude.to_radians().sin_cos());
    [out * toward, out * east, up]
}

/// How far one point is from another, along the ground.
fn kilometres(from: &[f64; 3], to: &[f64; 3]) -> f64 {
    let straight = from.iter().zip(to).map(|(a, b)| (a - b).powi(2)).sum::<f64>().sqrt();
    2.0 * 6371.0 * (straight / 2.0).min(1.0).asin()
}

/// The number of a day, counted from 1 January 1970.
pub(crate) fn number(day: &str) -> Option<i64> {
    let mut parts = day.splitn(3, '-').map(|part| part.parse::<i64>().ok());
    let (year, month, day) = (parts.next()??, parts.next()??, parts.next()??);
    let is_day = (1..=9999).contains(&year) && (1..=12).contains(&month) && (1..=31).contains(&day);
    is_day.then(|| days_before(year, month) + day - 1)
}

/// The days before a month. A year begins in March here, so that the leap day is its last.
fn days_before(year: i64, month: i64) -> i64 {
    let (year, month) = if month > 2 { (year, month - 3) } else { (year - 1, month + 9) };
    365 * year + year.div_euclid(4) - year.div_euclid(100)
        + year.div_euclid(400)
        + (153 * month + 2) / 5
        - 719_468
}

/// The year and the month of a day, and the day in it.
fn date(number: i64) -> (i64, i64, i64) {
    let mut year = 1970 + (number * 400).div_euclid(146_097) - 1;
    while days_before(year + 1, 1) <= number {
        year += 1;
    }
    let month = (1..=12).rev().find(|month| days_before(year, *month) <= number).unwrap_or(1);
    (year, month, number - days_before(year, month) + 1)
}

pub(crate) fn text(number: i64) -> String {
    let (year, month, day) = date(number);
    format!("{year:04}-{month:02}-{day:02}")
}

fn month(number: i64) -> i64 {
    let (year, month, _) = date(number);
    year * 12 + month - 1
}

fn middle(month: i64) -> i64 {
    days_before(month.div_euclid(12), month.rem_euclid(12) + 1) + 14
}

#[cfg(test)]
#[path = "trips_tests.rs"]
mod tests;
