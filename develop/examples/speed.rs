//! How long a step of a slider takes, on a photo of 40 megapixels that no camera made.
//!
//! `cargo run --release --example speed`

use folium_develop::{Adjustments, Photo};
use std::time::Instant;

#[path = "../tests/synthetic/mod.rs"]
mod synthetic;

/// The long side of the picture on the page.
const SIDE: u32 = 1600;

fn main() {
    let file = synthetic::raw(7728, 5152);
    let started = Instant::now();
    let mut photo = Photo::open(&file, true).expect("a RAW file");
    println!("open                    {:>8.1?}", started.elapsed());
    let mut step = |set: Adjustments, side| {
        let started = Instant::now();
        let instructions = photo.instructions(set, None).expect("instructions");
        photo.develop(&instructions, side).expect("a picture");
        started.elapsed()
    };
    let none = Adjustments::default();
    println!("the first picture       {:>8.1?}", step(none, Some(SIDE)));
    let sliders: [(&str, fn(i32) -> Adjustments); 4] = [
        ("exposure", |v| Adjustments { exposure: v, ..Default::default() }),
        ("shadows", |v| Adjustments { shadows: v, ..Default::default() }),
        ("temperature", |v| Adjustments { temperature: v, ..Default::default() }),
        ("saturation", |v| Adjustments { saturation: v, ..Default::default() }),
    ];
    for (name, slider) in sliders {
        let mut times: Vec<_> = (1..=20).map(|v| step(slider(v * 4), Some(SIDE))).collect();
        times.sort();
        println!("{name:16} median {:>8.1?}  95 of 100 {:>8.1?}", times[9], times[18]);
    }
    println!("finished, 5120 wide     {:>8.1?}", step(none, Some(5120)));
}
