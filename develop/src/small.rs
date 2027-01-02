//! A small original: what a photo is right before its light and colours, for editing while the drive
//! with the file is away (ADR 038). It holds no finished picture and replaces no photo.

use crate::photo::{Base, RELEASE, Shot};
use greycard_core::CameraProfile;
use greycard_core::{TempTint, WorkingImage};
use greycard_edit::geometry::Crop;
use greycard_edit::{Edit, WhiteShift};
use greycard_engine::finish::FinishInput;
use greycard_render::export::fit;
use greycard_render::finish::{Baseline, Source, guide_plane};
use rawcolor::{Calibration, CalibrationIlluminant, Chromaticity, Mat3, Vec3};
use rawler::decompressors::ljpeg::LjpegDecompressor;
use rawler::ljpeg92::LjpegCompressor;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

/// How each one begins, with the number of its form.
const MARK: &[u8; 12] = b"folium-small";
const FORM: u32 = 1;
/// The longest side. The page shows no more of a whole photo.
const SIDE: u32 = 2048;
/// Square roots of light in this many bits, with room below for what is darker than black: the noise
/// of a sensor is about the same everywhere on such a scale.
const BITS: u8 = 12;
const MOST: f32 = 4095.0;
const BLACK: f32 = 256.0;
/// What the engine says of a camera that has no colours.
const NO_CHANGE: ([f32; 3], [[f32; 3]; 3]) =
    ([1.0; 3], [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]);
/// No light of a photo is brighter than this, where 1 is white.
const BRIGHTEST: f32 = 64.0;

/// What is known of the photo. Everything here is what the engine has found out with the file.
#[derive(Serialize, Deserialize)]
struct Facts {
    /// The engine that made it. Another one starts a photo in another way, so it makes its own.
    release: String,
    start: Edit,
    /// The size of the photo as it was held.
    size: (u32, u32),
    camera: Option<Crop>,
    /// The colour of the light it was taken in, as temperature and tint.
    light: Option<(f64, f64)>,
    clip_level: f32,
    /// Stops of a RAW file's camera, of a merge, and of the file itself. None for a picture.
    scene: Option<(f32, f32, Option<f32>)>,
    white: Option<White>,
    profile: Option<Profile>,
    /// The size of the small picture, and the light that is the largest number in it.
    picture: (u32, u32),
    top: f32,
}

#[derive(Serialize, Deserialize)]
struct White {
    global: (f64, f64),
    /// How the camera's colours were balanced and what they became, if it has any.
    camera: Option<([f32; 3], [[f32; 3]; 3])>,
}

#[derive(Serialize, Deserialize)]
struct Profile {
    primary: Calibrated,
    secondary: Option<Calibrated>,
    balance: [f64; 3],
}

type Matrix = [[f64; 3]; 3];

#[derive(Serialize, Deserialize)]
struct Calibrated {
    light: Light,
    colour: Matrix,
    forward: Option<Matrix>,
    body: Matrix,
}

#[derive(Serialize, Deserialize)]
enum Light {
    Code(u16),
    Place(f64, f64),
}

/// The small original of a photo as a file, or why there can be none.
pub(crate) fn pack(shot: &Shot, base: &Base) -> Result<Vec<u8>, String> {
    if base.input.own_curve.is_some() {
        return Err("the file brings a tone map of its own".into());
    }
    let small = fit(&base.picture, Some(SIDE));
    let small = small.as_ref().unwrap_or(&base.picture);
    let brightest = small.data.par_iter().copied().reduce(|| 1.0, f32::max);
    let top = brightest.clamp(1.0, BRIGHTEST);
    let scale = (MOST - BLACK) / top.sqrt();
    let samples: Vec<u16> = small
        .data
        .par_iter()
        .map(|&v| (to_root(v) * scale + BLACK).clamp(0.0, MOST).round() as u16)
        .collect();
    let (width, height) = (small.width, small.height);
    let pixels = LjpegCompressor::new(&samples, width, height, 3, BITS, 1, 0, 0)
        .and_then(LjpegCompressor::encode)
        .map_err(|e| e.to_string())?;
    let scene = match base.input.kind {
        Source::Scene(b) => Some((b.stops(), b.headroom(), b.dng())),
        Source::Display => None,
        Source::Film(_) => return Err("it is a print of a film".into()),
    };
    let white = base.input.white.as_ref();
    let facts = Facts {
        release: RELEASE.into(),
        start: shot.start.clone(),
        size: shot.pixels,
        camera: shot.camera,
        light: shot.light.map(pair),
        clip_level: base.input.clip_level,
        scene,
        // The engine gives one that changes nothing for a black and white camera, and for a picture.
        white: white.map(|w| White {
            global: pair(w.global),
            camera: w.camera().filter(|camera| *camera != NO_CHANGE),
        }),
        profile: base.profile.as_deref().map(Profile::of),
        picture: (width as u32, height as u32),
        top,
    };
    let facts = serde_json::to_vec(&facts).map_err(|e| e.to_string())?;
    let content = [&(facts.len() as u32).to_le_bytes()[..], &facts, &pixels].concat();
    let sum = crc32fast::hash(&content).to_le_bytes();
    Ok([MARK, &FORM.to_le_bytes()[..], &sum, &content].concat())
}

/// The photo that was made small, or why this is none.
pub(crate) fn unpack(file: &[u8]) -> Result<(Shot, Base), String> {
    let damaged = || "it is damaged".to_owned();
    let (mark, rest) = file.split_at_checked(MARK.len()).ok_or_else(damaged)?;
    let (form, rest) = rest.split_first_chunk::<4>().ok_or_else(damaged)?;
    if mark != MARK || u32::from_le_bytes(*form) != FORM {
        return Err("it is no small original of this release".into());
    }
    let (sum, rest) = rest.split_first_chunk::<4>().ok_or_else(damaged)?;
    // Nothing of a damaged one is looked at, so the decoder gets only what the encoder has made.
    if crc32fast::hash(rest) != u32::from_le_bytes(*sum) {
        return Err(damaged());
    }
    let (length, rest) = rest.split_first_chunk::<4>().ok_or_else(damaged)?;
    let (facts, pixels) =
        rest.split_at_checked(u32::from_le_bytes(*length) as usize).ok_or_else(damaged)?;
    let facts: Facts = serde_json::from_slice(facts).map_err(|e| e.to_string())?;
    if facts.release != RELEASE {
        return Err("another engine made it".into());
    }
    let (w, h) = facts.picture;
    let is_sound = (1..=SIDE).contains(&w)
        && (1..=SIDE).contains(&h)
        && facts.size.0 >= w
        && facts.size.1 >= h
        && (1.0..=BRIGHTEST).contains(&facts.top);
    if !is_sound {
        return Err(damaged());
    }
    let (width, height) = (w as usize, h as usize);
    let packed = LjpegDecompressor::new(pixels)?;
    if (packed.width(), packed.height(), packed.components()) != (width * 3, height, 3) {
        return Err(damaged());
    }
    let mut samples = vec![0; width * height * 3];
    packed.decode(&mut samples, 0, width * 3, width * 3, height, false)?;
    let scale = facts.top.sqrt() / (MOST - BLACK);
    let data = samples.par_iter().map(|&s| from_root((f32::from(s) - BLACK) * scale)).collect();
    let picture = WorkingImage { width, height, data };

    let profile = facts.profile.map(|p| p.back().map(Arc::new).ok_or_else(damaged)).transpose()?;
    let white = facts.white.map(|w| {
        let global = light(w.global);
        match (w.camera, &profile) {
            (Some((gains, rows)), Some(profile)) => {
                WhiteShift::from_parts((**profile).clone(), gains, rows, global)
            }
            (_, Some(_)) => WhiteShift::neutral(global),
            _ => WhiteShift::picture(global),
        }
    });
    let kind = facts.scene.map_or(Source::Display, |(stops, headroom, dng)| {
        Source::Scene(Baseline::of_stops(stops).with_headroom(headroom).with_dng(dng))
    });
    let input = FinishInput {
        source: facts.picture,
        full: facts.size,
        guide: Some(Arc::new(guide_plane(&picture))),
        planes: None,
        rasters: Default::default(),
        white,
        clip_level: facts.clip_level,
        kind,
        camera: facts.camera,
        eight_bit: false,
        own_curve: None,
    };
    let shot = Shot {
        start: facts.start,
        pixels: facts.size,
        camera: facts.camera,
        light: facts.light.map(light),
        file: None,
    };
    Ok((shot, Base { picture: Arc::new(picture), input, profile }))
}

fn to_root(light: f32) -> f32 {
    light.abs().sqrt().copysign(light)
}

fn from_root(root: f32) -> f32 {
    (root * root).copysign(root)
}

fn pair(light: TempTint) -> (f64, f64) {
    (light.cct, light.duv)
}

fn light((cct, duv): (f64, f64)) -> TempTint {
    TempTint { cct, duv }
}

impl Profile {
    fn of(profile: &CameraProfile) -> Self {
        Self {
            primary: Calibrated::of(&profile.primary),
            secondary: profile.secondary.as_ref().map(Calibrated::of),
            balance: profile.analog_balance.0,
        }
    }

    fn back(self) -> Option<CameraProfile> {
        let secondary = match self.secondary {
            Some(s) => Some(s.back()?),
            None => None,
        };
        let [x, y, z] = self.balance;
        let analog_balance = Vec3::new(x, y, z);
        Some(CameraProfile { primary: self.primary.back()?, secondary, analog_balance })
    }
}

impl Calibrated {
    fn of(c: &Calibration) -> Self {
        let code = (0..=255).find(|&n| {
            CalibrationIlluminant::from_exif_code(n).is_some_and(|known| known == c.illuminant)
        });
        let place = c.illuminant.chromaticity();
        Self {
            light: code.map_or(Light::Place(place.x, place.y), Light::Code),
            colour: c.color_matrix.rows,
            forward: c.forward_matrix.map(|m| m.rows),
            body: c.camera_calibration.rows,
        }
    }

    fn back(self) -> Option<Calibration> {
        let matrix = |rows| Mat3 { rows };
        let illuminant = match self.light {
            Light::Code(code) => CalibrationIlluminant::from_exif_code(code)?,
            Light::Place(x, y) => CalibrationIlluminant::Custom(Chromaticity::new(x, y)),
        };
        Some(Calibration {
            illuminant,
            color_matrix: matrix(self.colour),
            forward_matrix: self.forward.map(matrix),
            camera_calibration: matrix(self.body),
        })
    }
}
