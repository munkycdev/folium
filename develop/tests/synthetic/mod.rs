//! A RAW file that no camera made.

use greycard_core::dng::{CfaMosaic, write_cfa_dng};
use greycard_core::raw::*;
use std::io::Cursor;

/// How much the camera has to amplify each colour in this light. With the plain colour matrix below
/// that is a warm light, a little on the green side.
const WHITE: [f32; 3] = [1.05, 1.0, 1.2];

/// A RAW file with a grey ramp from dark to bright, six stops wide, as a DNG with a Bayer pattern.
pub fn raw(width: usize, height: usize) -> Vec<u8> {
    held(width, height, Orientation::Normal)
}

/// The same from a camera that was held in another way.
pub fn held(width: usize, height: usize, orientation: Orientation) -> Vec<u8> {
    let pattern = CfaPattern::rggb();
    let light = |x: usize| (6.0 * x as f32 / width as f32 - 6.5).exp2();
    let samples: Vec<f32> = (0..width * height)
        .map(|at| {
            let (x, y) = (at % width, at / width);
            light(x)
                * match pattern.color_at(y, x) {
                    CfaColor::Red => 1.0 / WHITE[0],
                    CfaColor::Blue => 1.0 / WHITE[2],
                    _ => 1.0,
                }
        })
        .collect();
    let matrix = greycard_core::color::WORKING_SPACE.from_xyz_matrix().unwrap();
    let frame = RawFrame {
        make: "Synthetic".into(),
        model: "Ramp".into(),
        other_names: Vec::new(),
        width,
        height,
        channels: 1,
        layout: SensorLayout::Cfa(pattern.clone()),
        samples: Samples::U16(Vec::new()),
        levels: Levels {
            black: LevelPattern::uniform(0.0, 1),
            white: LevelPattern::uniform(65535.0, 1),
            black_deltas: None,
            saturation: None,
        },
        as_shot_coefficients: Some(WHITE.map(Into::into)),
        calibrations: vec![Calibration {
            illuminant: 21,
            color_matrix: matrix.rows.iter().flatten().map(|v| *v as f32).collect(),
            forward_matrix: None,
        }],
        crop: None,
        orientation,
        shot: Default::default(),
        dng: Default::default(),
    };
    let mut file = Cursor::new(Vec::new());
    let mosaic = CfaMosaic { samples: &samples, width, height, pattern: &pattern };
    write_cfa_dng(&mut file, &frame, &mosaic, WHITE, &Default::default()).unwrap();
    file.into_inner()
}
