//! What a camera wrote into its RAW file about the lens, and the curves that take its faults away (ADR 040).
//!
//! Sony and Fujifilm note how far the lens bends at some distances from the middle and how dark it gets there.
//! The distance is 1 at the corner of the picture. Nothing in here knows the engine.

use serde::{Deserialize, Serialize};

/// The version of this reader. It is stored with what it found.
pub const READER: u32 = 1;

/// The numbers as the camera wrote them. They are kept so that a fault of this reader can be found later.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Notes {
    /// A count, and then as many numbers.
    Sony {
        /// How far it bends.
        bending: Vec<i16>,
        /// How dark it gets.
        corners: Vec<i16>,
    },
    /// Fractions: one of unknown meaning, the distances, and as many numbers.
    Fujifilm {
        /// How far it bends.
        bending: Vec<[i32; 2]>,
        /// How dark it gets.
        corners: Vec<[i32; 2]>,
    },
}

/// The curves through these numbers, as factors `a`, `b` and `c` of the distance squared, to the fourth and to
/// the sixth.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Curves {
    /// A place at the distance `r` in the corrected picture is in the file at `r * (1 + a r² + b r⁴ + c r⁶)`,
    /// apart from how much larger the picture is made.
    pub bending: Option<[f64; 3]>,
    /// What is left of the light at the distance `r` in the file: `1 + a r² + b r⁴ + c r⁶`.
    pub corners: Option<[f64; 3]>,
}

/// A point of a curve: a distance, and the number there.
pub type Point = (f64, f64);

/// How far a curve may be off: 2 pixels of a photo with 24 megapixels, in half diagonals, and 3 percent of the light.
const OFF: f64 = 2.0 / 3606.0;
const OFF_LIGHT: f64 = 0.03;
/// The corrected picture can show a little more than the file at the corners.
const BEYOND: f64 = 1.05;
/// No lens that a camera corrects bends more than this or loses more light.
const MOST_BENDING: f64 = 0.35;
const LEAST_LIGHT: f64 = 0.08;
const MOST_LIGHT: f64 = 1.1;

/// What the camera wrote, if this is a RAW file of a maker that does.
pub fn read(file: &[u8]) -> Option<Notes> {
    if file.starts_with(b"FUJIFILM") {
        if !is_whole(file)? {
            return None;
        }
        let start = u32::from_be_bytes(file.get(100..104)?.try_into().ok()?);
        let tiff = Tiff::new(file.get(start as usize..)?)?;
        let own = tiff.below(tiff.first()?, 0xf000)?;
        let of = |tag| tiff.fractions(own, tag).unwrap_or_default();
        let (bending, corners) = (of(0xf00b), of(0xf010));
        return (bending.len() + corners.len() > 0).then_some(Notes::Fujifilm { bending, corners });
    }
    let tiff = Tiff::new(file)?;
    let first = tiff.first()?;
    if !tiff.text(first, 0x010f)?.starts_with(b"SONY") {
        return None;
    }
    let own = tiff.below(first, 0x014a)?;
    let of = |tag| tiff.shorts(own, tag).unwrap_or_default();
    let (bending, corners) = (of(0x7037), of(0x7032));
    (bending.len() + corners.len() > 0).then_some(Notes::Sony { bending, corners })
}

/// Whether a Fujifilm camera used all of its sensor. In its other modes the distances are measured otherwise.
fn is_whole(file: &[u8]) -> Option<bool> {
    let jpeg = u32::from_be_bytes(file.get(84..88)?.try_into().ok()?) as usize;
    let tiff = Tiff::new(file.get(jpeg.checked_add(12)?..)?)?;
    let exif = tiff.below(tiff.first()?, 0x8769)?;
    let (_, _, note) = tiff.found(exif, 0x927c)?;
    // The note is a directory of its own, and counts from where it begins.
    let note = tiff.bytes.get(note..).filter(|note| note.starts_with(b"FUJIFILM"))?;
    let note = Tiff { bytes: note, is_little: true };
    let mode = note.shorts(note.long(8)? as usize, 0x104d).unwrap_or_default();
    Some(mode.iter().all(|mode| *mode == 0))
}

/// Whether the camera corrected the JPEG it made of the same moment: how the lens bends, and its corners. None if
/// it does not say so.
pub fn says(file: &[u8]) -> Option<(bool, bool)> {
    let tiff = Tiff::new(file)?;
    let own = tiff.below(tiff.first()?, 0x014a)?;
    let of = |tag| tiff.shorts(own, tag)?.first().copied();
    Some((matches!(of(0x7036)?, 1 | 17), matches!(of(0x7031)?, 257 | 272)))
}

impl Notes {
    /// The points for how the lens bends. For Fujifilm they are at distances in the file, and here the other way
    /// around, as Sony has them: at distances in the corrected picture.
    pub fn bending(&self) -> Option<Vec<Point>> {
        match self {
            Self::Sony { bending, .. } => sony(bending, |v| 1.0 + v / 16384.0),
            Self::Fujifilm { bending, .. } => {
                let points = from_the_middle(fujifilm(bending)?, 0.0);
                let bent = points.iter().map(|&(r, v)| (r, 1.0 + v / 100.0));
                let turned = bent.map(|(r, m)| (r / m, m)).collect::<Vec<_>>();
                rises(&turned).then_some(turned)
            }
        }
        .filter(|points| points.iter().all(|(_, m)| (m - 1.0).abs() <= MOST_BENDING))
    }

    /// The points for what is left of the light, at distances in the file.
    pub fn corners(&self) -> Option<Vec<Point>> {
        match self {
            Self::Sony { corners, .. } => {
                sony(corners, |v| (0.5 - (v / 8192.0 - 1.0).exp2()).exp2())
            }
            Self::Fujifilm { corners, .. } => {
                let points = from_the_middle(fujifilm(corners)?, 100.0);
                Some(points.into_iter().map(|(r, v)| (r, v / 100.0)).collect())
            }
        }
        .filter(|points| points.iter().all(|(_, v)| (LEAST_LIGHT..=MOST_LIGHT).contains(v)))
    }

    /// The curves that go through the points closely enough. Each of the two can be missing.
    pub fn curves(&self) -> Curves {
        let bending = self.bending().and_then(|points| {
            // Where the middle lies is no matter of the lens: the picture can be made larger.
            let (size, curve) = fitted(&points, |r| r)?;
            let off = |r: f64| (size * bent(&curve, r) - between(&points, r) * r).abs();
            known(&points).all(|r| off(r) <= OFF).then_some(curve)
        });
        let corners = self.corners().and_then(|points| {
            let (middle, curve) = fitted(&points, |_| 1.0)?;
            let off = |r: f64| (light(&curve, r) - between(&points, r) / middle).abs();
            known(&points).all(|r| off(r) <= OFF_LIGHT).then_some(curve)
        });
        Curves { bending, corners }.sound()
    }
}

impl Curves {
    /// Only what can be drawn: a curve that does not fold the picture, and light that is left.
    pub fn sound(self) -> Self {
        let draws = |c: &[f64; 3]| {
            let rises = |r: f64| bent(c, r + 0.01) > bent(c, r);
            let is_near = |r: f64| (bent(c, r) - r).abs() <= 2.0 * MOST_BENDING * r + 1e-9;
            steps().all(|r| rises(r) && is_near(r))
        };
        let leaves = |c: &[f64; 3]| {
            let holds = |r| (LEAST_LIGHT / 2.0..=MOST_LIGHT * 1.2).contains(&light(c, r));
            steps().take_while(|r| *r <= 1.0).all(holds)
        };
        Self { bending: self.bending.filter(draws), corners: self.corners.filter(leaves) }
    }
}

/// Where a place of the corrected picture is in the file.
pub fn bent([a, b, c]: &[f64; 3], r: f64) -> f64 {
    let s = r * r;
    r * (1.0 + s * (a + s * (b + s * c)))
}

/// What is left of the light.
pub fn light([a, b, c]: &[f64; 3], r: f64) -> f64 {
    let s = r * r;
    1.0 + s * (a + s * (b + s * c))
}

fn steps() -> impl Iterator<Item = f64> {
    (0..=210).map(|i| f64::from(i) * BEYOND / 210.0)
}

/// Only as far as the camera says something. A level line after its last point would be a bend that no lens has.
fn known(points: &[Point]) -> impl Iterator<Item = f64> {
    let last = points.last().map_or(0.0, |p| p.0);
    steps().take_while(move |r| *r <= last)
}

fn rises(points: &[Point]) -> bool {
    points.windows(2).all(|two| two[1].0 > two[0].0)
}

fn sony(numbers: &[i16], meaning: impl Fn(f64) -> f64) -> Option<Vec<Point>> {
    let (count, rest) = numbers.split_first()?;
    let count = usize::try_from(*count).ok().filter(|n| (4..=rest.len().min(32)).contains(n))?;
    let at = |i: usize| (i as f64 + 0.5) / (count - 1) as f64;
    let points = rest[..count].iter().enumerate();
    Some(points.map(|(i, v)| (at(i), meaning(f64::from(*v)))).collect())
}

fn fujifilm(numbers: &[[i32; 2]]) -> Option<Vec<Point>> {
    // 9 distances, and 11 for older cameras.
    let count = matches!(numbers.len(), 19 | 23).then(|| numbers.len() / 2)?;
    let of = |[up, down]: [i32; 2]| (down != 0).then(|| f64::from(up) / f64::from(down));
    let all = numbers.iter().map(|n| of(*n)).collect::<Option<Vec<_>>>()?;
    let points = all[1..=count].iter().copied().zip(all[count + 1..].iter().copied());
    let points = points.collect::<Vec<_>>();
    let reaches = points[0].0 >= 0.0 && (0.9..=1.5).contains(&points[count - 1].0);
    (rises(&points) && reaches).then_some(points)
}

/// The first distance of a Fujifilm camera is often a third of the way out. In the middle nothing is wrong.
fn from_the_middle(mut points: Vec<Point>, value: f64) -> Vec<Point> {
    if points[0].0 > 0.0 {
        points.insert(0, (0.0, value));
    }
    points
}

/// A straight line from point to point, and level before the first and after the last.
pub fn between(points: &[Point], r: f64) -> f64 {
    let after = points.partition_point(|p| p.0 <= r);
    match (after.checked_sub(1).map(|i| points[i]), points.get(after)) {
        (Some((a, v)), Some((b, w))) => v + (w - v) * (r - a) / (b - a),
        (Some((_, v)), None) | (None, Some(&(_, v))) => v,
        (None, None) => 1.0,
    }
}

/// The factor and the curve that come closest to the points, where an error at `r` counts as much as `weight` says.
fn fitted(points: &[Point], weight: impl Fn(f64) -> f64) -> Option<(f64, [f64; 3])> {
    let mut sums = [[0.0; 5]; 4];
    for r in known(points) {
        let w = weight(r);
        let s = r * r;
        let row = [w, w * s, w * s * s, w * s * s * s, w * between(points, r)];
        for (i, sum) in sums.iter_mut().enumerate() {
            sum.iter_mut().zip(row).for_each(|(to, v)| *to += row[i] * v);
        }
    }
    // Gauss, with the largest number first.
    for i in 0..4 {
        let best = (i..4).max_by(|a, b| sums[*a][i].abs().total_cmp(&sums[*b][i].abs()))?;
        sums.swap(i, best);
        let top = sums[i];
        if top[i].abs() < 1e-12 {
            return None;
        }
        for (_, row) in sums.iter_mut().enumerate().filter(|(j, _)| *j != i) {
            let share = row[i] / top[i];
            row.iter_mut().zip(top).for_each(|(to, v)| *to -= share * v);
        }
    }
    let [size, a, b, c] = std::array::from_fn(|i| sums[i][4] / sums[i][i]);
    (size.is_finite() && size > 0.1).then_some((size, [a / size, b / size, c / size]))
}

/// As much of a TIFF as it takes to find these numbers. Nothing is followed but what is asked for.
struct Tiff<'a> {
    bytes: &'a [u8],
    is_little: bool,
}

impl<'a> Tiff<'a> {
    fn new(bytes: &'a [u8]) -> Option<Self> {
        let is_little = match bytes.get(..4)? {
            [b'I', b'I', 42, 0] => true,
            [b'M', b'M', 0, 42] => false,
            _ => return None,
        };
        Some(Self { bytes, is_little })
    }

    fn short(&self, at: usize) -> Option<u16> {
        let two = self.bytes.get(at..at.checked_add(2)?)?.try_into().ok()?;
        Some(if self.is_little { u16::from_le_bytes(two) } else { u16::from_be_bytes(two) })
    }

    fn long(&self, at: usize) -> Option<u32> {
        let four = self.bytes.get(at..at.checked_add(4)?)?.try_into().ok()?;
        Some(if self.is_little { u32::from_le_bytes(four) } else { u32::from_be_bytes(four) })
    }

    fn first(&self) -> Option<usize> {
        Some(self.long(4)? as usize)
    }

    /// The kind of a value, how many there are, and where they begin.
    fn found(&self, directory: usize, tag: u16) -> Option<(u16, usize, usize)> {
        let count = usize::from(self.short(directory)?);
        let at = |i: usize| directory.checked_add(2 + i * 12);
        let entry = (0..count).filter_map(at).find(|at| self.short(*at) == Some(tag))?;
        let (kind, many) = (self.short(entry + 2)?, self.long(entry + 4)? as usize);
        let size = match kind {
            1 | 2 | 6 | 7 => 1,
            3 | 8 => 2,
            4 | 9 | 13 => 4,
            5 | 10 => 8,
            _ => return None,
        };
        let is_inside = many.checked_mul(size)? <= 4;
        Some((kind, many, if is_inside { entry + 8 } else { self.long(entry + 8)? as usize }))
    }

    /// The same for a value of a few numbers. None of those that are read here has many.
    fn value(&self, directory: usize, tag: u16) -> Option<(u16, usize, usize)> {
        self.found(directory, tag).filter(|(_, many, _)| *many <= 256)
    }

    /// The first directory that this tag leads to.
    fn below(&self, directory: usize, tag: u16) -> Option<usize> {
        let (kind, many, at) = self.value(directory, tag)?;
        (matches!(kind, 4 | 13) && many >= 1).then(|| self.long(at))?.map(|at| at as usize)
    }

    fn text(&self, directory: usize, tag: u16) -> Option<&'a [u8]> {
        let (kind, many, at) = self.value(directory, tag)?;
        (kind == 2).then(|| self.bytes.get(at..at.checked_add(many)?))?
    }

    fn shorts(&self, directory: usize, tag: u16) -> Option<Vec<i16>> {
        let (kind, many, at) = self.value(directory, tag)?;
        let of = |i: usize| self.short(at.checked_add(i * 2)?).map(u16::cast_signed);
        matches!(kind, 3 | 8).then(|| (0..many).map(of).collect())?
    }

    fn fractions(&self, directory: usize, tag: u16) -> Option<Vec<[i32; 2]>> {
        let (kind, many, at) = self.value(directory, tag)?;
        let long = |i: usize| self.long(at.checked_add(i * 4)?).map(u32::cast_signed);
        let of = |i: usize| Some([long(2 * i)?, long(2 * i + 1)?]);
        matches!(kind, 5 | 10).then(|| (0..many).map(of).collect())?
    }
}
