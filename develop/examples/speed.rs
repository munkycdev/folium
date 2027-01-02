//! How long a step of a slider takes, on a photo of 40 megapixels that no camera made.
//!
//! `cargo run --release --example speed`

use folium_develop::{Adjustments, Crop, Line, Mask, Photo, Ratio, Set, Stroke, View};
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

/// Long strokes with the largest brush that the page has. The last one grows by a point for each picture.
fn paint(photo: &mut Photo) {
    let text = photo.instructions(Adjustments::default(), None).expect("instructions");
    let stroke = |id: u64, points: Vec<i32>| Stroke {
        id,
        radius: 10_000,
        softness: 50,
        strength: 60,
        takes_away: id % 5 == 0,
        points,
    };
    let across = |id: u64| {
        let y = 5_000 + (id as i32 * 7_919) % 55_000;
        (0..90).flat_map(|x| [5_000 + x * 1_000, y + (x % 7) * 100]).collect()
    };
    for count in [1_u64, 10, 50] {
        for id in 1..=count {
            // It is known from before, or this makes it longer.
            photo.paint(&stroke(count * 100 + id, across(id))).expect("a stroke");
        }
        let line = Some(Line { from: [0, 0], to: [0, 60_000] });
        let set = Set { exposure: -80, ..Default::default() };
        let strokes = (1..=count).map(|id| count * 100 + id).collect();
        let mut mask = [Mask { id: count, line, strokes, set, ..Default::default() }];
        let time = |photo: &mut Photo, mask: &[Mask]| {
            let view = View { long_side: Some(1600), veil: Some(count), ..Default::default() };
            let started = Instant::now();
            photo.sketch(&text, mask, view).expect("a picture");
            started.elapsed()
        };
        let first = time(photo, &mask);
        let growing = count * 100 + 99;
        mask[0].strokes.push(growing);
        let mut times = vec![];
        for x in 0..60 {
            photo.paint(&stroke(growing, vec![5_000 + x * 1_500, 30_000])).expect("a stroke");
            times.push(time(photo, &mask));
        }
        times.sort();
        mask[0].strokes.pop();
        let undo = time(photo, &mask);
        mask[0].strokes.pop();
        let again = time(photo, &mask);
        println!(
            "{count:3} strokes: opened {first:>8.1?}, painting median {:>7.1?}, worst {:>7.1?}, undo {undo:>7.1?}, once more {again:>7.1?}",
            times[30], times[59]
        );
    }
}

fn main() {
    let file = synthetic::raw(7728, 5152);
    let started = Instant::now();
    let mut photo = Photo::open(&file, true).expect("a RAW file");
    println!("open                      {:>8.1?}", started.elapsed());
    println!("\npainting a mask, with its veil");
    paint(&mut photo);
    let mut time = |set: Adjustments, long_side, is_sketch| -> Duration {
        let view = View { long_side, whole: false, fine: false, part: None, veil: None };
        let started = Instant::now();
        let instructions = photo.instructions(set, None).expect("instructions");
        let made = if is_sketch {
            photo.sketch(&instructions, &[], view)
        } else {
            photo.develop(&instructions, &[], view)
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
