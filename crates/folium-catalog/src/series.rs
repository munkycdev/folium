//! Photos in a row that look alike (ADR 042). Worked out when asked, so that nothing goes stale.

use crate::trips::number;
use crate::{Result, SqliteCatalog};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

/// Which fields of a picture are brighter than their neighbours.
pub type Likeness = [u8; 16];

/// How many fields a picture has each way.
const FIELDS: usize = 9;
/// Neighbours at most so many seconds apart may differ in so many answers.
const LIMITS: [(i64, u32); 3] = [(1, 44), (5, 32), (120, 12)];
const ENOUGH: usize = 3;

/// Where a photo is in its series.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InSeries {
    /// 1 for the first.
    pub place: u32,
    /// How many photos it has.
    pub of: u32,
}

/// What was found for some days, as long as nothing in the catalog changed.
#[derive(Default)]
pub(crate) struct Known {
    changes: u64,
    days: Vec<i64>,
    rows: Vec<Vec<i64>>,
}

/// A photo that can be in a series.
struct Shot {
    capture: i64,
    second: i64,
    /// Its name without folder and ending. Files of one shot share it.
    stem: String,
    likeness: u128,
}

/// The answers for a small picture with four bytes for each pixel. Nothing if it is too small.
pub(crate) fn likeness(pixels: &[u8], width: usize) -> Option<Likeness> {
    let (pixels, _) = pixels.as_chunks::<4>();
    let height = pixels.len().checked_div(width)?;
    if width < FIELDS || height < FIELDS {
        return None;
    }
    let mut fields = [[(0_u64, 0_u64); FIELDS]; FIELDS];
    for (y, row) in pixels.chunks_exact(width).enumerate() {
        for (x, [red, green, blue, _]) in row.iter().enumerate() {
            let light = u64::from(*red) * 54 + u64::from(*green) * 183 + u64::from(*blue) * 19;
            let (sum, count) = &mut fields[y * FIELDS / height][x * FIELDS / width];
            (*sum, *count) = (*sum + light, *count + 1);
        }
    }
    // In 256ths of a step of 255.
    let light = |y: usize, x: usize| fields[y][x].0 / fields[y][x].1;
    let mut answers = 0_u128;
    for y in 0..FIELDS - 1 {
        for x in 0..FIELDS - 1 {
            for other in [light(y, x + 1), light(y + 1, x)] {
                answers = answers << 1 | u128::from(light(y, x) > other + 256);
            }
        }
    }
    Some(answers.to_be_bytes())
}

/// The series in the shots of one camera, which come by time and then by name.
fn series(shots: &[Shot]) -> impl Iterator<Item = &[Shot]> {
    let alike = |a: &Shot, b: &Shot| {
        let (pause, differ) = (b.second - a.second, (a.likeness ^ b.likeness).count_ones());
        LIMITS.iter().any(|(longest, most)| pause <= *longest && differ <= *most)
    };
    shots.chunk_by(alike).filter(|row| {
        let shots: HashSet<_> = row.iter().map(|shot| (shot.second, &shot.stem)).collect();
        shots.len() >= ENOUGH
    })
}

impl SqliteCatalog {
    /// Where photos of these days are in their series, for those that are in one. A day is
    /// `YYYY-MM-DD`, and may have a time behind it.
    pub fn in_series<'a>(
        &self,
        days: impl IntoIterator<Item = &'a str>,
    ) -> Result<HashMap<i64, InSeries>> {
        let mut found = HashMap::new();
        for row in self.series_near(days)? {
            let of = u32::try_from(row.len()).unwrap_or(u32::MAX);
            found.extend((1..).zip(row).map(|(place, photo)| (photo, InSeries { place, of })));
        }
        Ok(found)
    }

    /// The photos of the series that a photo is in, by time, or nothing.
    pub fn series_of(&self, capture: i64) -> Result<Vec<i64>> {
        let taken: Vec<String> =
            self.all("SELECT captured FROM captures WHERE id = ?1", [capture], |r| r.get(0))?;
        let rows = self.series_near(taken.iter().map(String::as_str))?;
        Ok(rows.into_iter().find(|row| row.contains(&capture)).unwrap_or_default())
    }

    /// Every series that has a photo on one of these days or on one beside it. The grid asks for the same
    /// days again and again while it scrolls through a day with many photos.
    fn series_near<'a>(&self, days: impl IntoIterator<Item = &'a str>) -> Result<Vec<Vec<i64>>> {
        let days: BTreeSet<i64> =
            days.into_iter().filter_map(|day| number(day.get(..10)?)).collect();
        let days: Vec<i64> = days.into_iter().collect();
        let changes = self.db.total_changes();
        let mut known = self.series.borrow_mut();
        if (known.changes, &known.days) != (changes, &days) {
            *known = Known { changes, rows: self.find_series(&days)?, days };
        }
        Ok(known.rows.clone())
    }

    fn find_series(&self, days: &[i64]) -> Result<Vec<Vec<i64>>> {
        let mut cameras: BTreeMap<String, BTreeMap<(i64, String, i64), Shot>> = BTreeMap::new();
        // Days beside each other are asked for at once, and the day before and after too.
        for days in days.chunk_by(|a, b| b - a <= 2) {
            let files = self.all(
                // The best file of a photo comes last and takes the place of the others.
                "SELECT c.id, c.captured, a.name, a.likeness,
                     coalesce(a.camera, (SELECT max(b.camera) FROM assets b WHERE b.photo_id = c.id))
                 FROM captures c JOIN assets a ON a.photo_id = c.id
                 WHERE c.captured >= date(?1 * 86400, 'unixepoch')
                     AND c.captured < date(?2 * 86400, 'unixepoch')
                     AND length(c.captured) = 19 AND c.lead_id IS NULL AND c.departed IS NULL
                     AND a.kind IN (1, 2) AND a.likeness IS NOT NULL
                     AND NOT EXISTS (SELECT 1 FROM assets b WHERE b.photo_id = c.id AND b.kind IN (1, 2)
                         AND b.likeness IS NOT NULL AND (b.kind, -b.id) > (a.kind, -a.id))",
                [days[0] - 1, days[days.len() - 1] + 2],
                |r| {
                    let (capture, taken, name): (i64, String, String) =
                        (r.get(0)?, r.get(1)?, r.get(2)?);
                    Ok((capture, taken, name, r.get::<_, Likeness>(3)?, r.get::<_, Option<String>>(4)?))
                },
            )?;
            for (capture, taken, name, likeness, camera) in files {
                let (Some(second), Some(camera)) = (second(&taken), camera) else { continue };
                let name = name.rsplit('/').next().unwrap_or_default().to_uppercase();
                let stem = name.rsplit_once('.').map_or(&*name, |(stem, _)| stem).to_owned();
                let likeness = u128::from_be_bytes(likeness);
                let shot = Shot { capture, second, stem, likeness };
                cameras.entry(camera).or_default().insert((second, name, capture), shot);
            }
        }
        let rows = cameras.into_values().flat_map(|shots| {
            let shots: Vec<Shot> = shots.into_values().collect();
            let in_grid = |row: &[Shot]| {
                // The grid has photos of one second in the order in which they became known.
                let mut row: Vec<_> = row.iter().map(|shot| (shot.second, shot.capture)).collect();
                row.sort_unstable();
                row.into_iter().map(|(_, capture)| capture).collect()
            };
            series(&shots).map(in_grid).collect::<Vec<_>>()
        });
        Ok(rows.collect())
    }
}

/// The seconds of `YYYY-MM-DDTHH:MM:SS`.
fn second(taken: &str) -> Option<i64> {
    let part = |from: usize| taken.get(from..from + 2)?.parse::<i64>().ok();
    Some(((number(taken.get(..10)?)? * 24 + part(11)?) * 60 + part(14)?) * 60 + part(17)?)
}
