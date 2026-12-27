//! What a photographer can set, in Folium's own terms, and how it becomes an edit of Greycard.
//!
//! This is the only place that knows both. The sliders show Folium's values and nothing that was
//! read back from the engine (ADR 023), so that no rounding moves one that nobody touched.

use greycard_core::TempTint;
use greycard_edit::geometry::Aspect;
use greycard_edit::white::LocalWhite;
use greycard_edit::{Edit, WhiteBalance};
use serde::{Deserialize, Serialize};

/// The version of these values. A value that changes its meaning needs another one.
pub const FORMAT: u32 = 1;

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
}

/// A shape, cut around the middle.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Ratio {
    /// As it was shot.
    #[default]
    AsShot,
    /// As wide as high.
    Square,
    /// 5:4, or 4:5 for a photo that stands.
    FiveFour,
    /// 16:9, or 9:16 for a photo that stands.
    Wide,
}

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
        }
    }

    /// Lays the values over `edit`, for a photo of this shape that was shot in this light. What
    /// they do not know in it stays as it is.
    pub fn lay_over(self, edit: &mut Edit, light: Option<TempTint>, stands: bool) {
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
            Ratio::AsShot => Aspect::Free,
            Ratio::Square => Aspect::Ratio { w: 1.0, h: 1.0 },
            Ratio::FiveFour => Aspect::Ratio { w: 5.0, h: 4.0 },
            Ratio::Wide => Aspect::Ratio { w: 16.0, h: 9.0 },
        };
        edit.geometry.portrait = stands && set.ratio != Ratio::AsShot;
        edit.geometry.crop = None;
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
