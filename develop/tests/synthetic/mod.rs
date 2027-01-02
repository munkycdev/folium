//! A RAW file that no camera made.

use greycard_core::dng::{CfaMosaic, write_cfa_dng};
use greycard_core::raw::*;
use std::io::Cursor;

/// How much the camera has to amplify each colour in this light. With the plain colour matrix below
/// that is a warm light, a little on the green side.
const WHITE: [f32; 3] = [1.05, 1.0, 1.2];

/// A RAW file with a grey ramp from dark to bright, six stops wide, as a DNG with a Bayer pattern.
#[allow(dead_code)]
pub fn raw(width: usize, height: usize) -> Vec<u8> {
    held(width, height, Orientation::Normal)
}

/// The same from a camera that was held in another way.
#[allow(dead_code)]
pub fn held(width: usize, height: usize, orientation: Orientation) -> Vec<u8> {
    let camera = Camera { orientation, ..Default::default() };
    let samples = samples(width, height, &camera);
    let frame = frame(width, height, &camera);
    let mut file = Cursor::new(Vec::new());
    let mosaic = CfaMosaic { samples: &samples, width, height, pattern: &camera.pattern };
    write_cfa_dng(&mut file, &frame, &mosaic, WHITE, &Default::default()).unwrap();
    file.into_inner()
}

/// What can be different about a camera.
#[derive(Clone)]
#[allow(dead_code)]
pub struct Camera {
    pub pattern: CfaPattern,
    pub orientation: Orientation,
    /// How much it amplifies each colour.
    pub white: [f32; 3],
    /// How many stops it kept for the bright parts.
    pub lift: Option<f32>,
    /// How many stops the ramp goes above the brightest that it can tell apart.
    pub over: f32,
    /// Whether it sees only black and white.
    pub is_grey: bool,
    /// Whether the lower half is reddish and has fine lines.
    pub is_lively: bool,
}

impl Default for Camera {
    fn default() -> Self {
        let (pattern, orientation) = (CfaPattern::rggb(), Orientation::Normal);
        Self {
            pattern,
            orientation,
            white: WHITE,
            lift: None,
            over: -0.5,
            is_grey: false,
            is_lively: false,
        }
    }
}

/// A RAW file of this camera that is read already.
#[allow(dead_code)]
pub fn made(width: usize, height: usize, camera: &Camera) -> RawFrame {
    let whole = |s: f32| (s * 65535.0).round().min(65535.0) as u16;
    let samples = samples(width, height, camera).into_iter().map(whole).collect();
    RawFrame { samples: Samples::U16(samples), ..frame(width, height, camera) }
}

fn samples(width: usize, height: usize, camera: &Camera) -> Vec<f32> {
    let light = |x: usize| (6.0 * x as f32 / width as f32 - 6.0 + camera.over).exp2();
    (0..width * height)
        .map(|at| {
            let (x, y) = (at % width, at / width);
            let is_lively = camera.is_lively && y > height / 2;
            let line = if is_lively && x / 9 % 2 == 0 { 0.6 } else { 1.0 };
            let (red, blue) = if is_lively { (1.3, 0.6) } else { (1.0, 1.0) };
            light(x)
                * line
                * match camera.pattern.color_at(y, x) {
                    CfaColor::Red => red / camera.white[0],
                    CfaColor::Blue => blue / camera.white[2],
                    _ => 1.0,
                }
        })
        .collect()
}

fn frame(width: usize, height: usize, camera: &Camera) -> RawFrame {
    let matrix = greycard_core::color::WORKING_SPACE.from_xyz_matrix().unwrap();
    RawFrame {
        make: "Synthetic".into(),
        model: "Ramp".into(),
        other_names: Vec::new(),
        width,
        height,
        channels: 1,
        layout: if camera.is_grey {
            SensorLayout::Monochrome
        } else {
            SensorLayout::Cfa(camera.pattern.clone())
        },
        samples: Samples::U16(Vec::new()),
        levels: Levels {
            black: LevelPattern::uniform(0.0, 1),
            white: LevelPattern::uniform(65535.0, 1),
            black_deltas: None,
            saturation: None,
        },
        as_shot_coefficients: Some(camera.white.map(Into::into)),
        calibrations: vec![Calibration {
            illuminant: 21,
            color_matrix: matrix.rows.iter().flatten().map(|v| *v as f32).collect(),
            forward_matrix: None,
        }],
        crop: None,
        orientation: camera.orientation,
        shot: Shot { exposure_lift: camera.lift, ..Default::default() },
        dng: Default::default(),
    }
}
