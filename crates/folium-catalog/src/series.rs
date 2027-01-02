//! Photos in a row that look alike (ADR 042). Worked out when asked, so that nothing goes stale.

use crate::trips::{number, text};
use crate::{Result, SqliteCatalog};
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// Which fields of a picture are brighter than their neighbours.
pub type Likeness = [u8; 16];

/// How many fields a picture has each way.
const FIELDS: usize = 9;
/// Neighbours at most so many seconds apart may differ in so many answers.
const LIMITS: [(i64, u32); 3] = [(1, 44), (5, 32), (PAUSE, 12)];
/// After so many seconds a series is over.
const PAUSE: i64 = 120;
/// So many shots make a series.
const ENOUGH: usize = 3;

/// Where a photo is in its series.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InSeries {
    /// 1 for the first.
    pub place: u32,
    /// How many photos it has.
    pub of: u32,
}

/// One press of the shutter, by one camera: the files of one second that are called alike.
struct Shot {
    second: i64,
    /// The name of its first file without folder and ending.
    stem: String,
    /// Its photos in the catalog, and what each of their files looks like.
    files: Vec<(i64, u128)>,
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

/// The rows of shots of one camera in which each is alike to the next. They come by time and name.
fn rows(shots: &[Shot]) -> impl Iterator<Item = &[Shot]> {
    shots.chunk_by(|a, b| {
        let most = LIMITS.iter().find(|(longest, _)| b.second - a.second <= *longest);
        // An export that was cropped looks like none of the others, but its original does.
        let alike = |most: u32| {
            let pairs =
                a.files.iter().flat_map(|one| b.files.iter().map(move |other| (one, other)));
            pairs.into_iter().any(|(one, other)| (one.1 ^ other.1).count_ones() <= most)
        };
        most.is_some_and(|(_, most)| alike(*most))
    })
}

impl SqliteCatalog {
    /// Where the photos that were taken at these moments are in their series, for those that are in one.
    /// A moment is `YYYY-MM-DDTHH:MM:SS`. Others say too little.
    pub fn in_series<'a>(
        &self,
        moments: impl IntoIterator<Item = &'a str>,
    ) -> Result<HashMap<i64, InSeries>> {
        let mut found = HashMap::new();
        for row in self.series_at(moments)? {
            let of = u32::try_from(row.len()).unwrap_or(u32::MAX);
            found.extend((1..).zip(row).map(|(place, photo)| (photo, InSeries { place, of })));
        }
        Ok(found)
    }

    /// The photos of the series that a photo is in, by time, or nothing.
    pub fn series_of(&self, capture: i64) -> Result<Vec<i64>> {
        let taken: Vec<String> =
            self.all("SELECT captured FROM captures WHERE id = ?1", [capture], |r| r.get(0))?;
        let rows = self.series_at(taken.iter().map(String::as_str))?;
        Ok(rows.into_iter().find(|row| row.contains(&capture)).unwrap_or_default())
    }

    fn series_at<'a>(&self, moments: impl IntoIterator<Item = &'a str>) -> Result<Vec<Vec<i64>>> {
        let moments: BTreeSet<i64> = moments.into_iter().filter_map(second).collect();
        let moments: Vec<i64> = moments.into_iter().collect();
        let mut found = Vec::new();
        let mut rest = &moments[..];
        while let Some(first) = rest.first() {
            let (mut from, mut to, mut more) = (first - PAUSE, first + PAUSE, PAUSE);
            // Only as far as a row goes on, because a day can have thousands of photos. Whoever is
            // passed on the way is asked about too, so that nothing is read twice.
            let (near, cameras) = loop {
                let near = &rest[..rest.partition_point(|moment| *moment <= to)];
                to = to.max(near[near.len() - 1] + PAUSE);
                let cameras = self.shots(from, to)?;
                let asked = || {
                    cameras.iter().flat_map(|shots| rows(shots)).filter(|row| has_any(row, near))
                };
                let begins = asked().map(|row| row[0].second - PAUSE).min().unwrap_or(from);
                let ends = asked().map(|row| row[row.len() - 1].second + PAUSE).max().unwrap_or(to);
                if begins >= from && ends <= to {
                    break (near, cameras);
                }
                more *= 4;
                if begins < from {
                    from = begins - more;
                }
                if ends > to {
                    to = ends + more;
                }
            };
            let rows = cameras.iter().flat_map(|shots| rows(shots));
            found.extend(rows.filter(|row| row.len() >= ENOUGH && has_any(row, near)).map(in_grid));
            rest = &rest[near.len()..];
        }
        Ok(found)
    }

    /// The shots from one second to another, for each camera.
    fn shots(&self, from: i64, to: i64) -> Result<Vec<Vec<Shot>>> {
        let files = self.all(
            "SELECT c.id, c.captured, a.name, a.likeness,
                 coalesce(a.camera, (SELECT max(b.camera) FROM assets b WHERE b.photo_id = c.id))
             FROM captures c JOIN assets a ON a.photo_id = c.id
             WHERE c.captured BETWEEN ?1 AND ?2 AND length(c.captured) = 19
                 AND c.lead_id IS NULL AND c.departed IS NULL
                 AND a.kind IN (1, 2) AND a.likeness IS NOT NULL",
            [moment(from), moment(to)],
            |r| {
                let (capture, taken, name): (i64, String, String) =
                    (r.get(0)?, r.get(1)?, r.get(2)?);
                let likeness = u128::from_be_bytes(r.get::<_, Likeness>(3)?);
                Ok((r.get::<_, Option<String>>(4)?, taken, name, capture, likeness))
            },
        )?;
        let mut cameras: BTreeMap<String, Vec<(i64, String, i64, u128)>> = BTreeMap::new();
        for (camera, taken, name, capture, likeness) in files {
            let (Some(camera), Some(second)) = (camera, second(&taken)) else { continue };
            let name = name.rsplit('/').next().unwrap_or_default().to_uppercase();
            let stem = name.rsplit_once('.').map_or(&*name, |(stem, _)| stem).to_owned();
            cameras.entry(camera).or_default().push((second, stem, capture, likeness));
        }
        Ok(cameras.into_values().map(together).collect())
    }
}

/// Puts the files of each shot together. "A Version 1" and "A 2" are copies of "A" from the same second.
fn together(mut files: Vec<(i64, String, i64, u128)>) -> Vec<Shot> {
    files.sort_unstable();
    let mut shots: Vec<Shot> = Vec::new();
    for (second, stem, capture, likeness) in files {
        let is_copy = |shot: &Shot| {
            let more = stem.strip_prefix(&*shot.stem);
            shot.second == second
                && more.is_some_and(|more| more.is_empty() || more.starts_with(' '))
        };
        match shots.last_mut() {
            Some(shot) if is_copy(shot) => shot.files.push((capture, likeness)),
            _ => shots.push(Shot { second, stem, files: vec![(capture, likeness)] }),
        }
    }
    shots
}

/// Whether a row has a shot of one of these seconds, which are in order.
fn has_any(row: &[Shot], seconds: &[i64]) -> bool {
    row.iter().any(|shot| seconds.binary_search(&shot.second).is_ok())
}

/// The photos of a row in the order of the grid. It has those of one second in the order in which they
/// became known.
fn in_grid(row: &[Shot]) -> Vec<i64> {
    let photos = row.iter().flat_map(|shot| shot.files.iter().map(|file| (shot.second, file.0)));
    let photos: BTreeSet<(i64, i64)> = photos.collect();
    photos.into_iter().map(|(_, capture)| capture).collect()
}

/// The seconds of `YYYY-MM-DDTHH:MM:SS`.
pub(crate) fn second(taken: &str) -> Option<i64> {
    let part = |from: usize| taken.get(from..from + 2)?.parse::<i64>().ok();
    Some(((number(taken.get(..10)?)? * 24 + part(11)?) * 60 + part(14)?) * 60 + part(17)?)
}

fn moment(second: i64) -> String {
    let (day, rest) = (second.div_euclid(86_400), second.rem_euclid(86_400));
    format!("{}T{:02}:{:02}:{:02}", text(day), rest / 3600, rest / 60 % 60, rest % 60)
}
