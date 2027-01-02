//! How long a step of a slider takes, on a photo of 40 megapixels that no camera made.
//!
//! `cargo run --release --example speed`

use folium_develop::{Adjustments, Crop, Photo, Ratio, View};
use std::time::{Duration, Instant};

#[path = "../tests/synthetic/mod.rs"]
mod synthetic;

type Slider = fn(i32) -> Adjustments;

/// A fifth of the photo each way.
const PART: Crop = Crop { x: 40_000, y: 40_000, w: 20_000, h: 20_000 };

const SLIDERS: [(&str, Slider); 6] = [
    ("exposure", |v| Adjustments { exposure: v, ..Default::default() }),
    ("shadows", |v| Adjustments { shadows: v, ..Default::default() }),
    ("temperature", |v| Adjustments { temperature: v, ..Default::default() }),
    ("saturation", |v| Adjustments { saturation: v, ..Default::default() }),
    ("angle", |v| Adjustments { angle: v, ..Default::default() }),
    ("in a crop", |v| Adjustments {
        exposure: v,
        ratio: Ratio::Free,
        crop: Some(PART),
        ..Default::default()
    }),
];

fn main() {
    let file = synthetic::raw(7728, 5152);
    let started = Instant::now();
    let mut photo = Photo::open(&file, true).expect("a RAW file");
    println!("open                      {:>8.1?}", started.elapsed());
    let mut time = |set: Adjustments, long_side, is_sketch| -> Duration {
        let view = View { long_side, whole: false, fine: false, part: None };
        let started = Instant::now();
        let instructions = photo.instructions(set, None).expect("instructions");
        let made = if is_sketch {
            photo.sketch(&instructions, view)
        } else {
            photo.develop(&instructions, view)
        };
        made.expect("a picture");
        started.elapsed()
    };
    let none = Adjustments::default();
    for side in [1600, 1200, 800] {
        println!("\n{side} across: the first     {:>8.1?}", time(none.clone(), Some(side), true));
        for (name, slider) in SLIDERS {
            let mut times: Vec<_> =
                (1..=20).map(|v| time(slider(v * 4), Some(side), true)).collect();
            times.sort();
            println!("  {name:12} median {:>8.1?}  95 of 100 {:>8.1?}", times[9], times[18]);
        }
    }
    println!();
    let warm = Adjustments { temperature: 40, ..Default::default() };
    for (name, set) in [("finished", none.clone()), ("again", SLIDERS[0].1(50)), ("warmer", warm)] {
        println!("{name:10} 2560 across   {:>8.1?}", time(set, Some(2560), false));
    }
    println!("finished   in full size  {:>8.1?}", time(none, None, false));
}
