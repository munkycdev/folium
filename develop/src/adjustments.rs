//! What a photographer can set, in Folium's own terms, and how it becomes an edit of Greycard.
//!
//! This is the only place that knows both. The sliders show Folium's values and nothing that was
//! read back from the engine (ADR 023), so that no rounding moves one that nobody touched.

use greycard_core::TempTint;
use greycard_edit::geometry::{self, Aspect};
use greycard_edit::white::LocalWhite;
use greycard_edit::{Edit, WhiteBalance};
use serde::{Deserialize, Serialize};

/// The latest version of these values (ADR 035). Folium stores each state with the lowest one that can
/// say it. A value that changes its meaning needs another name.
pub const FORMAT: u32 = 2;

/// Every value is nothing by default. A picture then stays as it is, and a RAW file is developed
/// the way the engine starts one, with its sharpening and the corrections of the lens.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Adjustments {
    /// In hundredths of a stop, up to two stops either way.
    pub exposure: i32,
    /// From -100 to 100, like all that follow.
    pub contrast: i32,
    /// The bright parts.
    pub highlights: i32,
    /// The dark parts.
    pub shadows: i32,
    /// Colder below zero, warmer above.
    pub temperature: i32,
    /// Greener below zero, pinker above.
    pub tint: i32,
    /// -100 has no colour.
    pub saturation: i32,
    /// The shape of the picture.
    pub ratio: Ratio,
    /// Quarter turns clockwise, before everything that follows.
    pub turns: u8,
    /// Tenths of a degree clockwise, up to 15 degrees either way.
    pub angle: i32,
    /// The part that is left. Nothing is the largest of its shape around the middle.
    pub crop: Option<Crop>,
}

/// A part of the photo as it stands after its quarter turns, in hundred-thousandths of its width and
/// height. A photo that leans reaches beyond itself, so a good one can begin below 0.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Crop {
    /// From the left.
    pub x: i32,
    /// From the top.
    pub y: i32,
    /// Across.
    pub w: i32,
    /// Down.
    pub h: i32,
}

/// A shape. Without a crop it is cut around the middle.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Ratio {
    /// As it was shot.
    #[default]
    AsShot,
    /// As wide as high.
    Square,
    /// 4:5, always upright.
    FourFive,
    /// 16:9, always wide.
    Wide,
    /// Whatever the crop is.
    Free,
}

/// A crop counts in parts of this.
const WHOLE: f32 = 100_000.0;

impl Adjustments {
    /// The values within their ranges, whoever sent them.
    fn held(self) -> Self {
        let within = |value: i32| value.clamp(-100, 100);
        Self {
            exposure: self.exposure.clamp(-200, 200),
            contrast: within(self.contrast),
            highlights: within(self.highlights),
            shadows: within(self.shadows),
            temperature: within(self.temperature),
            tint: within(self.tint),
            saturation: within(self.saturation),
            ratio: self.ratio,
            turns: self.turns % 4,
            angle: self.angle.clamp(-150, 150),
            crop: self.crop.filter(|c| c.w > 0 && c.h > 0),
        }
    }

    /// Lays the values over `edit`, for a photo of this size that was shot in this
    /// light. What they do not know in it stays as it is.
    pub fn lay_over(self, edit: &mut Edit, (width, height): (f32, f32), light: Option<TempTint>) {
        let set = self.held();
        let share = |value: i32| value as f32 / 100.0;
        edit.light.enabled = true;
        edit.light.exposure = share(set.exposure);
        // Half as steep at one end and half steeper at the other.
        edit.light.tone.contrast = 1.0 + share(set.contrast) / 2.0;
        // Two stops either way, which is all that the engine takes.
        edit.light.tone.highlights = share(set.highlights) * 2.0;
        edit.light.tone.shadows = share(set.shadows) * 2.0;
        edit.color.enabled = true;
        edit.color.saturation = share(set.saturation);
        edit.white_balance = white(set, light);
        edit.geometry.aspect = match set.ratio {
            Ratio::AsShot if set.crop.is_some() => Aspect::Original,
            Ratio::AsShot | Ratio::Free => Aspect::Free,
            Ratio::Square => Aspect::Ratio { w: 1.0, h: 1.0 },
            Ratio::FourFive => Aspect::Ratio { w: 5.0, h: 4.0 },
            Ratio::Wide => Aspect::Ratio { w: 16.0, h: 9.0 },
        };
        edit.geometry.portrait = set.ratio == Ratio::FourFive;
        // The engine turns the other way.
        edit.geometry.turns = (4 - set.turns) % 4;
        edit.geometry.angle = if set.angle == 0 { 0.0 } else { -set.angle as f32 / 10.0 };
        // Rounding can have moved an edge beyond the photo, and the engine would take another part then.
        edit.geometry.crop = set.crop.map(|c| {
            let [x, y, w, h] = [c.x, c.y, c.w, c.h].map(|v| v as f32 / WHOLE);
            edit.geometry.drawn_in(&geometry::Crop { x, y, w, h }, width, height)
        });
    }
}

/// Mired at the end of the slider. At daylight that is 4,000 kelvin on one side and 9,000 on the
/// other.
const MIRED: f64 = 70.0;
/// Distance from the line of natural light at the end of the slider.
const DUV: f64 = 0.03;

fn white(set: Adjustments, light: Option<TempTint>) -> WhiteBalance {
    if (set.temperature, set.tint) == (0, 0) {
        return WhiteBalance::AsShot;
    }
    // Both name the light. The colder and the greener it is said to be, the warmer and the pinker
    // the picture gets.
    let mired = f64::from(set.temperature) / 100.0 * MIRED;
    let tint = f64::from(set.tint) / 100.0 * DUV;
    let moved = |shot| LocalWhite::Relative { mired, tint }.temp_tint(shot);
    match light.and_then(moved) {
        Some(TempTint { cct, duv }) => WhiteBalance::Custom { temperature: cct, tint: duv },
        None => WhiteBalance::Offset { mired, tint },
    }
}
