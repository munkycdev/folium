//! Parts of a photo with sliders of their own (ADR 036), and how they become masks of Greycard.
//!
//! The engine paints every stroke again for each picture. Here each mask keeps what was painted on it,
//! and a longer stroke adds only its new points, so that painting keeps up with the hand.

use crate::adjustments::{DUV, MIRED};
use greycard_edit::brush::{self, Op, RASTER_WIDTH, Raster};
use greycard_edit::mask::{Component, Mode, Shape};
use greycard_edit::white::LocalWhite;
use greycard_edit::{Adjustment, Look, MAX_MASKS};
use greycard_render::finish::{Learned, Local, RasterRef};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::ops::Range;
use std::sync::{Arc, Mutex};

/// Places count in parts of the width of the photo as it was held, both across and down.
const WHOLE: f32 = 100_000.0;

/// A part of the photo with sliders of its own. Without a shape and a stroke it covers nothing.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Mask {
    /// A random number.
    pub id: u64,
    /// From everything on one side to nothing on the other.
    pub line: Option<Line>,
    /// Everything inside.
    pub oval: Option<Oval>,
    /// What was painted over it, in order, by number.
    pub strokes: Vec<u64>,
    /// It does nothing for now.
    pub off: bool,
    /// It covers what it would not, and the other way round.
    pub inverted: bool,
    /// How much of the sliders counts, 0 to 100.
    pub amount: Amount,
    /// Its sliders.
    pub set: Set,
}

/// All of it if nothing else is said.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Amount(pub i32);

impl Default for Amount {
    fn default() -> Self {
        Self(100)
    }
}

/// A gradient.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Line {
    /// Up to here it covers everything.
    pub from: [i32; 2],
    /// And from here nothing.
    pub to: [i32; 2],
}

/// An oval.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Oval {
    /// Where it is.
    pub middle: [i32; 2],
    /// Half its width and half its height.
    pub half: [i32; 2],
    /// Tenths of a degree clockwise.
    pub angle: i32,
    /// How much of it is soft, 0 to 100.
    pub soft: i32,
}

/// The sliders of a mask. They add to those of the whole photo.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
#[allow(missing_docs)]
pub struct Set {
    pub exposure: i32,
    pub contrast: i32,
    pub highlights: i32,
    pub shadows: i32,
    pub whites: i32,
    pub blacks: i32,
    pub temperature: i32,
    pub tint: i32,
    pub saturation: i32,
}

/// A stroke of the brush, or more points for one that is being painted.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Stroke {
    /// By this number the masks name it.
    pub id: u64,
    /// Half its width.
    pub radius: i32,
    /// How much of it is soft, 0 to 100.
    pub softness: i32,
    /// How much it paints, 1 to 100.
    pub strength: i32,
    /// Whether it takes away instead of adding.
    pub takes_away: bool,
    /// Right, down, right, down and so on.
    pub points: Vec<i32>,
}

/// More points than this nobody paints on one photo in a day, also counting what was taken back. They take 80 MB.
const MOST_POINTS: usize = 10_000_000;

/// The strokes of an open photo, for both threads.
#[derive(Clone, Default)]
pub(crate) struct Strokes(Arc<Mutex<Known>>);

#[derive(Default)]
struct Known {
    strokes: HashMap<u64, brush::Stroke>,
    points: usize,
}

impl Strokes {
    /// Adds a stroke, or its points to the one that has this number. False if it is no good one.
    pub fn add(&self, stroke: &Stroke) -> bool {
        let Ok(mut known) = self.0.lock() else { return false };
        let points = stroke.points.as_chunks::<2>();
        if stroke.radius <= 0 || !points.1.is_empty() || known.points + points.0.len() > MOST_POINTS
        {
            return false;
        }
        known.points += points.0.len();
        let share = |value: i32| value.clamp(0, 100) as f32 / 100.0;
        let op = if stroke.takes_away { Op::Subtract } else { Op::Add };
        let radius = stroke.radius as f32 / WHOLE;
        let new = || brush::Stroke::new(op, radius, share(stroke.softness), share(stroke.strength));
        let all = &mut known.strokes.entry(stroke.id).or_insert_with(new).points;
        all.extend(points.0.iter().map(|p| p.map(|v| v as f32 / WHOLE)));
        true
    }

    /// The strokes of a mask, or the number of one that is missing.
    fn of(&self, mask: &Mask) -> Result<Vec<brush::Stroke>, u64> {
        let known = self.0.lock().map_err(|_| mask.id)?;
        mask.strokes.iter().map(|id| known.strokes.get(id).cloned().ok_or(*id)).collect()
    }
}

/// Everything that some strokes do to the mask below them. Of a value `m` there remains
/// `m * (1 - paint - cut) + paint`, and that holds for several layers in a row as well.
#[derive(Clone)]
struct Layer {
    paint: Vec<u8>,
    cut: Vec<u8>,
}

/// So many steps back need no stroke to be painted again. Each takes 6 MB, and 12 MB for an upright photo,
/// so only the mask that is painted keeps them.
const STEPS: usize = 6;

/// What was painted on one mask so far.
struct Plane {
    aspect: f32,
    strokes: Vec<brush::Stroke>,
    /// What the first strokes did, and how many these were, for the last few states.
    past: Vec<(usize, Layer)>,
    /// The last stroke alone. It can still grow.
    last: Option<Raster>,
    /// All of them.
    now: Layer,
    /// The same as two masks in a row, because the engine has one brush that paints and takes away at
    /// once: what remains of the shape is (1 - cut) and then (1 - paint) of it.
    paint: Arc<Raster>,
    cut: Option<Arc<Raster>>,
}

impl Plane {
    fn new(aspect: f32) -> Self {
        let paint = Raster::new(aspect);
        let now = Layer::from(&paint);
        let paint = Arc::new(paint);
        Self { aspect, strokes: Vec::new(), past: Vec::new(), last: None, now, paint, cut: None }
    }

    /// Keeps only what a picture needs, while another mask is painted.
    fn rest(&mut self) {
        (self.past, self.last) = (Vec::new(), None);
    }

    fn bring_to(&mut self, strokes: &[brush::Stroke]) {
        if self.strokes == strokes {
            return;
        }
        let same = self.strokes.iter().zip(strokes).take_while(|(a, b)| a == b).count();
        let all = 0..self.now.paint.len();
        let mut changed = all.clone();
        let has_below = self.last.is_some() && self.past.last().is_some_and(|p| p.0 == same);
        if same + 1 == strokes.len() && strokes.len() == self.strokes.len() && has_below {
            changed = self.grown(&self.strokes[same], &strokes[same]).unwrap_or(all);
        } else {
            if same == self.strokes.len() {
                self.past.push((same, self.now.clone()));
            }
            self.past.retain(|p| p.0 <= same);
            let below = self.past.last();
            let count = below.map_or(0, |p| p.0);
            if count == strokes.len() {
                // Only a step back leads here, and the next one does not need this state.
                self.now = self.past.pop().map_or_else(|| Layer::new(self.aspect), |p| p.1);
                self.last = None;
                return self.finish(strokes);
            }
            let others = &strokes[count..strokes.len() - 1];
            if !others.is_empty() || below.is_none() {
                let mut layer = below.map_or_else(|| Layer::new(self.aspect), |p| p.1.clone());
                Layer::of(others, self.aspect).iter().for_each(|above| layer.add(above));
                self.past.push((strokes.len() - 1, layer));
            }
            self.last = Some(Raster::new(self.aspect));
            self.past.drain(..self.past.len().saturating_sub(STEPS));
        }
        if let (Some(stroke), Some(last), Some((_, below))) =
            (strokes.last(), &mut self.last, self.past.last())
        {
            last.update(std::slice::from_ref(stroke));
            let above = (last.data(), last.cut());
            self.now.lay(below, above, changed);
        }
        self.finish(strokes);
    }

    /// The part of the raster that changes when a stroke only gets longer.
    fn grown(&self, old: &brush::Stroke, new: &brush::Stroke) -> Option<Range<usize>> {
        let count = old.points.len();
        let same = brush::Stroke { points: new.points.get(..count)?.to_vec(), ..new.clone() };
        if count == 0 || same != *old {
            return None;
        }
        let down = || new.points[count - 1..].iter().map(|p| p[1]);
        let edge = |v: f32| (v * RASTER_WIDTH as f32).max(0.0) as usize * RASTER_WIDTH;
        let (top, bottom) = (down().fold(f32::MAX, f32::min), down().fold(f32::MIN, f32::max));
        let end = self.now.paint.len();
        let first = edge(top - new.radius - 0.002).min(end);
        Some(first..edge(bottom + new.radius + 0.002).clamp(first, end))
    }

    fn finish(&mut self, strokes: &[brush::Stroke]) {
        let Layer { paint, cut } = &self.now;
        let raster = |data| Arc::new(Raster::from_data(self.aspect, RASTER_WIDTH, data));
        let rest = cut.par_iter().zip(paint).map(|(&cut, &paint)| match (cut, 255 - paint) {
            (0, _) | (_, 0) => 0,
            (cut, left) => {
                let left = u32::from(left);
                ((u32::from(cut) * 255 + left / 2) / left).min(255) as u8
            }
        });
        let takes_away = strokes.iter().any(|s| s.op == Op::Subtract);
        self.cut = takes_away.then(|| raster(rest.collect()));
        self.paint = raster(paint.clone());
        self.strokes = strokes.to_vec();
    }
}

impl From<&Raster> for Layer {
    fn from(raster: &Raster) -> Self {
        let paint = raster.data().to_vec();
        Self { cut: raster.cut().map_or_else(|| vec![0; paint.len()], <[u8]>::to_vec), paint }
    }
}

impl Layer {
    fn new(aspect: f32) -> Self {
        Self::from(&Raster::new(aspect))
    }

    /// Many strokes at once, by all processors, as layers from below to above.
    fn of(strokes: &[brush::Stroke], aspect: f32) -> Vec<Self> {
        let share = strokes.len().div_ceil(rayon::current_num_threads()).max(1);
        strokes.par_chunks(share).map(|some| Self::from(&Raster::of(some, aspect))).collect()
    }

    fn add(&mut self, above: &Self) {
        let below = self.clone();
        self.lay(&below, (&above.paint, Some(&above.cut)), 0..below.paint.len());
    }

    /// Makes this one layer on another, in a part of it. What is above may take nothing away.
    fn lay(&mut self, below: &Self, above: (&[u8], Option<&[u8]>), part: Range<usize>) {
        const ROW: usize = RASTER_WIDTH;
        let of = |a: u32, b: u32| (a * b + 127) / 255;
        let rows = self.paint[part.clone()].par_chunks_mut(ROW);
        rows.zip(self.cut[part.clone()].par_chunks_mut(ROW)).enumerate().for_each(
            |(row, (paint, cut))| {
                let start = part.start + row * ROW;
                for (at, (paint, cut)) in (start..).zip(paint.iter_mut().zip(cut)) {
                    let [p1, c1, p2] = [below.paint[at], below.cut[at], above.0[at]].map(u32::from);
                    let c2 = above.1.map_or(0, |cut| u32::from(cut[at]));
                    let (left1, left2) =
                        (255_u32.saturating_sub(p1 + c1), 255_u32.saturating_sub(p2 + c2));
                    let all = (p2 + of(p1, left2)).min(255);
                    *paint = all as u8;
                    // What neither painted nor left is taken away, and without a cut that is nothing.
                    let none = c1 + c2 == 0;
                    *cut =
                        if none { 0 } else { (255 - all).saturating_sub(of(left1, left2)) as u8 };
                }
            },
        );
    }
}

/// What was painted on the masks of a photo.
#[derive(Default)]
pub(crate) struct Planes(HashMap<u64, Plane>);

impl Planes {
    /// What is painted on a mask. Only the one that changed last keeps its steps.
    fn of(&mut self, mask: u64, strokes: &[brush::Stroke], aspect: f32) -> &Plane {
        if self.0.get(&mask).is_none_or(|plane| plane.strokes != strokes) {
            self.0.iter_mut().filter(|(id, _)| **id != mask).for_each(|(_, plane)| plane.rest());
        }
        let plane = self.0.entry(mask).or_insert_with(|| Plane::new(aspect));
        plane.bring_to(strokes);
        plane
    }
}

/// How the strokes come into a picture.
pub(crate) enum Painted<'a> {
    /// From what is painted already, quickly.
    Planes(&'a mut Planes),
    /// Stroke by stroke, by the engine alone.
    Strokes,
}

/// The masks as the engine takes them, and what is painted on them.
#[derive(Default)]
pub(crate) struct Ready {
    masks: Vec<Adjustment>,
    painted: Vec<((u64, usize), Arc<Raster>)>,
}

impl Ready {
    /// All masks that do something. `aspect` is the height of the photo by its width.
    pub fn of(
        masks: &[Mask],
        strokes: &Strokes,
        mut painted: Painted<'_>,
        aspect: f32,
    ) -> Result<Self, u64> {
        if let Painted::Planes(planes) = &mut painted {
            planes.0.retain(|id, _| masks.iter().any(|m| m.id == *id));
        }
        let mut ready = Self::default();
        for mask in masks.iter().filter(|m| m.acts()) {
            ready.add(mask, strokes, &mut painted, aspect)?;
        }
        Ok(ready)
    }

    /// One mask by itself, whatever it does.
    fn only(mask: &Mask, strokes: &Strokes, planes: &mut Planes, aspect: f32) -> Result<Self, u64> {
        let mut ready = Self::default();
        ready.add(mask, strokes, &mut Painted::Planes(planes), aspect)?;
        Ok(ready)
    }

    fn add(
        &mut self,
        mask: &Mask,
        strokes: &Strokes,
        painted: &mut Painted<'_>,
        aspect: f32,
    ) -> Result<(), u64> {
        let mut parts: Vec<Component> = mask
            .shape()
            .map(|shape| Component { shape, ..Default::default() })
            .into_iter()
            .collect();
        if !mask.strokes.is_empty() {
            let strokes = strokes.of(mask)?;
            match painted {
                Painted::Strokes => {
                    parts.push(Component { shape: Shape::Brush { strokes }, ..Default::default() })
                }
                Painted::Planes(planes) => {
                    let plane = planes.of(mask.id, &strokes, aspect);
                    // Without a shape nothing is below.
                    let cut = plane.cut.clone().filter(|_| !parts.is_empty());
                    let layers = cut.map(|cut| (Mode::Subtract, cut));
                    for (mode, raster) in
                        layers.into_iter().chain([(Mode::Add, plane.paint.clone())])
                    {
                        // The engine takes a painted mask from elsewhere for a shape that a model finds.
                        self.painted.push(((mask.id, parts.len()), raster));
                        parts.push(Component {
                            shape: Shape::Subject {},
                            mode,
                            ..Default::default()
                        });
                    }
                }
            }
        }
        if parts.is_empty() {
            return Ok(());
        }
        let mut ready = Adjustment {
            id: mask.id,
            opacity: mask.amount.0.clamp(0, 100) as f32 / 100.0,
            look: mask.set.look(),
            ..Default::default()
        };
        ready.mask.components = parts;
        ready.mask.invert = mask.inverted;
        self.masks.push(ready);
        Ok(())
    }

    /// Lays them over a photo that may have masks of another program.
    pub fn lay_over(self, masks: &mut Vec<Adjustment>, learned: &mut Learned) {
        let room = MAX_MASKS.saturating_sub(masks.len());
        masks.extend(self.masks.into_iter().take(room));
        learned.rasters.extend(self.painted);
    }
}

/// How much of each pixel a mask covers. `place` says where the middle of a pixel lies on the photo.
pub(crate) fn veil(
    mask: &Mask,
    strokes: &Strokes,
    planes: &mut Planes,
    aspect: f32,
    (width, height): (u32, u32),
    place: impl Fn(u32, u32) -> (f32, f32) + Sync,
) -> Result<Vec<u8>, u64> {
    let ready = Ready::only(mask, strokes, planes, aspect)?;
    let Some(mask) = ready.masks.first() else {
        return Ok(vec![0; width as usize * height as usize]);
    };
    let raster =
        |part| ready.painted.iter().find(|p| p.0.1 == part).map(|p| RasterRef(p.1.clone()));
    let rasters = (0..mask.mask.components.len()).map(raster).collect();
    let local = Local::of(mask, aspect, rasters, None);
    let row = |y| {
        let (local, place) = (&local, &place);
        (0..width).map(move |x| {
            let (u, v) = place(x, y);
            (local.weight_sampled(u, v, None) * 255.0).round() as u8
        })
    };
    Ok((0..height).into_par_iter().flat_map_iter(row).collect())
}

impl Mask {
    fn acts(&self) -> bool {
        !self.off && self.amount.0 > 0 && self.set != Set::default()
    }

    fn shape(&self) -> Option<Shape> {
        let share = |p: [i32; 2]| p.map(|v| v as f32 / WHOLE);
        if let Some(Line { from, to }) = self.line {
            return Some(Shape::Linear { from: share(from), to: share(to), curvature: 0.0 });
        }
        self.oval.map(|oval| Shape::Radial {
            center: share(oval.middle),
            radius: share(oval.half),
            angle: oval.angle as f32 / 10.0,
            feather: oval.soft.clamp(0, 100) as f32 / 100.0,
        })
    }
}

impl Set {
    /// In the measures of the sliders for the whole photo.
    fn look(self) -> Look {
        let share = |value: i32| value.clamp(-100, 100) as f32 / 100.0;
        let mut look = Look::default();
        look.light.exposure = self.exposure.clamp(-200, 200) as f32 / 100.0;
        look.light.tone.contrast = 1.0 + share(self.contrast) / 2.0;
        look.light.tone.highlights = share(self.highlights) * 2.0;
        look.light.tone.shadows = share(self.shadows) * 2.0;
        look.light.tone.whites = share(self.whites) * 2.0;
        look.light.tone.blacks = share(self.blacks) * 0.3;
        look.color.enabled = true;
        look.color.saturation = share(self.saturation);
        if (self.temperature, self.tint) != (0, 0) {
            look.white_balance = LocalWhite::Relative {
                mired: f64::from(share(self.temperature)) * MIRED,
                tint: f64::from(share(self.tint)) * DUV,
            };
        }
        look
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stroke(number: u32, points: u32) -> brush::Stroke {
        let op = if number % 3 == 2 { Op::Subtract } else { Op::Add };
        let mut made = brush::Stroke::new(op, 0.03 + (number % 5) as f32 * 0.01, 0.5, 0.8);
        let at = |v: u32| (v % 97) as f32 / 97.0;
        made.points =
            (0..points).map(|p| [at(number * 31 + p * 7), at(number * 17 + p * 3) * 0.6]).collect();
        made
    }

    /// Whatever way leads to some strokes, what they painted is what they paint from the beginning.
    #[test]
    fn every_way_leads_to_the_same_plane() {
        // Numbers that look random and are the same in each run.
        let mut seed = 7_u32;
        let mut random = move |below: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) % below
        };
        let mut plane = Plane::new(0.3);
        let (mut strokes, mut next, mut saved) = (Vec::new(), 0, Vec::new());
        for step in 0..45 {
            match random(7) {
                0 | 1 => (0..=random(3)).for_each(|_| {
                    next += 1;
                    strokes.push((next, 2));
                }),
                2 => strokes.truncate(strokes.len().saturating_sub(1 + random(2) as usize)),
                3 if !strokes.is_empty() => {
                    next += 1;
                    *strokes.last_mut().unwrap() = (next, 3);
                }
                4 if !strokes.is_empty() => strokes.last_mut().unwrap().1 += 1 + random(3),
                5 => std::mem::swap(&mut saved, &mut strokes),
                6 => plane.rest(),
                _ => {}
            }
            let all: Vec<_> = strokes.iter().map(|s| stroke(s.0, s.1)).collect();
            plane.bring_to(&all);
            let mut fresh = Plane::new(0.3);
            fresh.bring_to(&all);
            let far = |a: &[u8], b: &[u8]| a.iter().zip(b).map(|(a, b)| a.abs_diff(*b)).max();
            let most =
                far(&plane.now.paint, &fresh.now.paint).max(far(&plane.now.cut, &fresh.now.cut));
            assert!(most <= Some(6), "step {step}: {most:?} with {strokes:?}");
            assert!(plane.past.len() <= STEPS);
        }
    }
}
