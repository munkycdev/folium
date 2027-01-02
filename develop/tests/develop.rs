//! Synthetic photos with known values, developed on the processor.

use folium_develop::{
    Adjustments, Before, Crop, Curves, Developed, Failure, Grading, Photo, Range, Ranges, Ratio,
    Shade, View,
};
use greycard_core::decode::{Decoder, RawlerDecoder};
use std::io::Cursor;
use synthetic::{held, raw};

mod synthetic;

/// A picture that is grey on the left and red on the right.
fn png(width: u32, height: u32) -> Vec<u8> {
    let picture = image::RgbImage::from_fn(width, height, |x, _| {
        image::Rgb(if x < width / 2 { [120, 120, 120] } else { [180, 60, 60] })
    });
    let mut file = Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    file.into_inner()
}

fn develop(photo: &mut Photo, set: Adjustments) -> Developed {
    let instructions = photo.instructions(set, None).unwrap();
    photo.develop(&instructions, &[], View::default()).unwrap()
}

fn before(instructions: String, set: &Adjustments) -> Before {
    Before { instructions, adjustments: set.clone() }
}

/// A curve that makes what is between black and white brighter.
fn bent() -> Curves {
    Curves { all: vec![[0, 0], [400, 600], [1000, 1000]], ..Default::default() }
}

fn redder() -> Ranges {
    let red = Range { saturation: -100, ..Default::default() };
    Ranges { red, orange: red, ..Default::default() }
}

fn blue_shadows(strength: i32) -> Grading {
    Grading { shadows: Shade { hue: 264, strength }, ..Default::default() }
}

fn up_to(side: u32) -> View {
    View { long_side: Some(side), whole: false, fine: false, part: None, veil: None }
}

/// The mean of a colour over a part of the picture, from left to right in shares of its width.
fn mean(picture: &Developed, from: f32, to: f32) -> [f32; 3] {
    let at = |share: f32| (share * picture.width as f32) as usize;
    let mut sum = [0.0; 3];
    let mut count = 0.0;
    for row in picture.rgb.chunks_exact(picture.width as usize * 3) {
        for pixel in row[at(from) * 3..at(to) * 3].as_chunks::<3>().0 {
            (0..3).for_each(|c| sum[c] += f32::from(pixel[c]));
            count += 1.0;
        }
    }
    sum.map(|s| s / count)
}

#[test]
fn a_picture_that_nobody_changed_keeps_its_pixels() {
    let file = png(60, 40);
    let same = develop(&mut Photo::open(&file, false).unwrap(), Adjustments::default());
    assert_eq!((same.width, same.height), (60, 40));
    // The red one is the same colour by its numbers in Display P3.
    for (share, colour) in [(0.25, [120.0, 120.0, 120.0]), (0.75, [166.4, 68.6, 64.6])] {
        let found = mean(&same, share - 0.1, share + 0.1);
        for c in 0..3 {
            assert!((found[c] - colour[c]).abs() <= 1.0, "{found:?} for {colour:?}");
        }
    }
}

#[test]
fn each_value_does_what_its_name_says() {
    let none = Adjustments::default();
    for (name, file, is_raw) in [("RAW", raw(600, 400), true), ("PNG", png(96, 64), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        let plain = develop(&mut photo, none.clone());
        let mut to = |set| develop(&mut photo, set);
        let grey = |p: &Developed| mean(p, 0.2, 0.45);
        let before = grey(&plain);
        assert!((before[0] - before[2]).abs() < 4.0, "{name}: grey is grey, {before:?}");
        assert!(
            grey(&to(Adjustments { exposure: 100, ..none.clone() }))[1] > before[1] + 15.0,
            "{name}"
        );
        assert!(
            grey(&to(Adjustments { exposure: -100, ..none.clone() }))[1] < before[1] - 15.0,
            "{name}"
        );
        let warm = grey(&to(Adjustments { temperature: 60, ..none.clone() }));
        assert!(warm[0] - warm[2] > 8.0, "{name}: warmer, {warm:?}");
        let cold = grey(&to(Adjustments { temperature: -60, ..none.clone() }));
        assert!(cold[2] - cold[0] > 8.0, "{name}: colder, {cold:?}");
        let pink = grey(&to(Adjustments { tint: 60, ..none.clone() }));
        assert!(pink[0] > pink[1] + 4.0 && pink[2] > pink[1] + 4.0, "{name}: pinker, {pink:?}");
        let spread = |p: &Developed| mean(p, 0.8, 0.95)[1] - mean(p, 0.02, 0.1)[1];
        if is_raw {
            let flat = spread(&plain);
            assert!(
                spread(&to(Adjustments { contrast: 80, ..none.clone() })) > flat + 5.0,
                "{name}"
            );
            assert!(
                spread(&to(Adjustments { contrast: -80, ..none.clone() })) < flat - 5.0,
                "{name}"
            );
            let dark = mean(&plain, 0.02, 0.1)[1];
            assert!(
                mean(&to(Adjustments { shadows: 100, ..none.clone() }), 0.02, 0.1)[1] > dark + 5.0
            );
            let bright = mean(&plain, 0.85, 0.98)[1];
            let held = to(Adjustments { highlights: -100, ..none.clone() });
            assert!(mean(&held, 0.85, 0.98)[1] < bright - 5.0);
        } else {
            let red = mean(&to(Adjustments { saturation: -100, ..none.clone() }), 0.6, 0.9);
            assert!((red[0] - red[1]).abs() < 2.0, "{name}: no colour, {red:?}");
        }
        for (ratio, shape) in
            [(Ratio::Square, 1.0), (Ratio::FourFive, 0.8), (Ratio::Wide, 16.0 / 9.0)]
        {
            let cut = to(Adjustments { ratio, ..none.clone() });
            let found = cut.width as f32 / cut.height as f32;
            assert!((found - shape).abs() < 0.05, "{name} {ratio:?}: {found}");
        }
    }
}

/// What shows while a slider moves is close to what stays when it is let go.
#[test]
fn a_sketch_looks_like_the_finished_picture() {
    let none = Adjustments::default();
    for (name, file, is_raw) in [("RAW", raw(1200, 800), true), ("PNG", png(1200, 800), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        // The first one comes twice, because the steps before are kept from one to the next.
        for set in [
            none.clone(),
            Adjustments { exposure: 80, ..none.clone() },
            Adjustments { contrast: 60, highlights: -60, shadows: 60, ..none.clone() },
            Adjustments { temperature: 60, tint: -40, ..none.clone() },
            Adjustments { temperature: -60, saturation: 50, exposure: -50, ..none.clone() },
            Adjustments { ratio: Ratio::Square, ..none.clone() },
            Adjustments { ratio: Ratio::Free, crop: Some(PART), ..none.clone() },
            Adjustments { angle: -40, exposure: 40, ..none.clone() },
            Adjustments { whites: 50, blacks: -50, curves: bent(), ..none.clone() },
            Adjustments { ranges: redder(), grading: blue_shadows(60), ..none.clone() },
            Adjustments { noise: 60, sharpness: 60, ..none.clone() },
            none.clone(),
        ] {
            let instructions = photo.instructions(set.clone(), None).unwrap();
            let sketch = photo.sketch(&instructions, &[], up_to(200)).unwrap();
            let good = photo.develop(&instructions, &[], up_to(200)).unwrap();
            let shape = |p: &Developed| p.width as f32 / p.height as f32;
            assert!((shape(&sketch) - shape(&good)).abs() < 0.02, "{name} {set:?}");
            for from in [0.05, 0.3, 0.6, 0.85] {
                let [a, b] = [&sketch, &good].map(|p| mean(p, from, from + 0.1));
                let near = (0..3).all(|c| (a[c] - b[c]).abs() <= 3.0);
                assert!(near, "{name} {set:?} at {from}: {a:?} for {b:?}");
            }
        }
    }
}

/// Every value goes back to where it was, also after it was stored.
#[test]
fn a_value_that_is_taken_back_leaves_nothing_behind() {
    let none = Adjustments::default();
    for (name, file, is_raw) in [("RAW", raw(96, 64), true), ("PNG", png(96, 64), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        let plain = develop(&mut photo, none.clone());
        for (value, set) in [
            ("exposure", Adjustments { exposure: 60, ..none.clone() }),
            ("contrast", Adjustments { contrast: 60, ..none.clone() }),
            ("highlights", Adjustments { highlights: -60, ..none.clone() }),
            ("shadows", Adjustments { shadows: 60, ..none.clone() }),
            ("temperature", Adjustments { temperature: 60, ..none.clone() }),
            ("tint", Adjustments { tint: 60, ..none.clone() }),
            ("saturation", Adjustments { saturation: 60, ..none.clone() }),
            ("ratio", Adjustments { ratio: Ratio::Square, ..none.clone() }),
            ("turns", Adjustments { turns: 1, ..none.clone() }),
            ("angle", Adjustments { angle: 30, ..none.clone() }),
            ("crop", Adjustments { ratio: Ratio::Free, crop: Some(PART), ..none.clone() }),
            ("whites", Adjustments { whites: 60, ..none.clone() }),
            ("blacks", Adjustments { blacks: -60, ..none.clone() }),
            ("curves", Adjustments { curves: bent(), ..none.clone() }),
            ("ranges", Adjustments { ranges: redder(), ..none.clone() }),
            ("grading", Adjustments { grading: blue_shadows(100), ..none.clone() }),
            ("sharpness", Adjustments { sharpness: 80, ..none.clone() }),
            ("less sharpness", Adjustments { sharpness: -80, ..none.clone() }),
            ("noise", Adjustments { noise: 80, ..none.clone() }),
        ] {
            let stored = before(photo.instructions(set.clone(), None).unwrap(), &set);
            let back = photo.instructions(none.clone(), Some(&stored)).unwrap();
            assert!(
                photo.develop(&back, &[], View::default()).unwrap() == plain,
                "{name}: {value} stays"
            );
        }
    }
}

/// A camera that exposes for the bright parts says how much brighter the photo is meant to be.
#[test]
fn a_photo_starts_as_bright_as_its_camera_meant_it() {
    let mut frame = RawlerDecoder.decode_bytes(&raw(96, 64)).unwrap();
    let brighter = Adjustments { exposure: 200, ..Default::default() };
    let mut plain = Photo::of_raw(frame.clone());
    let dark = mean(&develop(&mut plain, Adjustments::default()), 0.2, 0.8)[1];
    let expected = develop(&mut plain, brighter);
    frame.shot.exposure_lift = Some(2.0);
    let found = develop(&mut Photo::of_raw(frame), Adjustments::default());
    let (expected, found) = (mean(&expected, 0.2, 0.8), mean(&found, 0.2, 0.8));
    // The slider treats the brightest part a little differently.
    assert!(dark + 50.0 < found[1] && (expected[1] - found[1]).abs() < 8.0, "{dark} {found:?}");
}

/// A camera has sharpened its picture already. Seen at a hard edge.
#[test]
fn a_picture_is_not_sharpened_again() {
    let same = develop(&mut Photo::open(&png(60, 40), false).unwrap(), Adjustments::default());
    let beside = |x: usize| same.rgb[(20 * 60 + x) * 3];
    assert_eq!((beside(28), beside(29)), (beside(5), beside(5)));
    assert_eq!((beside(30), beside(31)), (beside(55), beside(55)));
}

/// The shape is the one that its button names, whichever way the camera was held.
#[test]
fn a_photo_that_stands_gets_the_same_shapes() {
    let mut photo = Photo::open(&png(40, 60), false).unwrap();
    let mut cut = |ratio| {
        let cut = develop(&mut photo, Adjustments { ratio, ..Default::default() });
        (cut.width, cut.height)
    };
    assert_eq!((cut(Ratio::FourFive), cut(Ratio::Square)), ((40, 50), (40, 40)));
    assert_eq!(cut(Ratio::Wide).0, 40);
}

#[test]
fn stored_instructions_develop_to_the_same_pixels_and_keep_what_is_unknown() {
    let file = raw(96, 64);
    let mut photo = Photo::open(&file, true).unwrap();
    let set = Adjustments { exposure: 37, temperature: -23, saturation: 11, ..Default::default() };
    let text = photo.instructions(set.clone(), None).unwrap();
    let first = photo.develop(&text, &[], View::default()).unwrap();
    assert!(first != develop(&mut photo, Adjustments::default()));
    let mut again = Photo::open(&file, true).unwrap();
    assert!(first == again.develop(&text, &[], View::default()).unwrap());
    assert_eq!(
        again.instructions(set.clone(), Some(&before(text.clone(), &set))).unwrap(),
        text,
        "no value moved"
    );

    let mut value: serde_json::Value = serde_json::from_str(&text).unwrap();
    value["a newer tool"] = serde_json::json!({ "strength": 3 });
    value["light"]["a newer slider"] = 7.into();
    let later = photo.instructions(
        Adjustments { exposure: 50, ..set.clone() },
        Some(&before(value.to_string(), &set)),
    );
    let later: serde_json::Value = serde_json::from_str(&later.unwrap()).unwrap();
    assert_eq!(later["a newer tool"]["strength"], 3);
    assert_eq!(later["light"]["a newer slider"], 7);
    assert_eq!(later["light"]["exposure"], 0.5);
}

#[test]
fn what_cannot_be_read_is_said_and_not_guessed() {
    let whole = raw(96, 64);
    for (bytes, is_raw) in
        [(&whole[..whole.len() / 3], true), (b"no photo", true), (b"no photo", false)]
    {
        assert!(matches!(Photo::open(bytes, is_raw), Err(Failure::Unreadable(_))));
    }
    let mut photo = Photo::open(&whole, true).unwrap();
    let newer = photo.instructions(Adjustments::default(), None).unwrap();
    let mut value: serde_json::Value = serde_json::from_str(&newer).unwrap();
    value["version"] = 999.into();
    for text in [value.to_string(), "{".into()] {
        assert!(matches!(
            photo.develop(&text, &[], View::default()),
            Err(Failure::UnknownInstructions(_))
        ));
    }
}

#[test]
fn a_smaller_picture_has_its_long_side_as_asked() {
    let mut photo = Photo::open(&raw(96, 64), true).unwrap();
    let text = photo.instructions(Adjustments::default(), None).unwrap();
    let small = photo.develop(&text, &[], up_to(48)).unwrap();
    assert_eq!((small.width, small.height), (48, 32));
}

/// A finished picture goes out of Folium without a word about how the camera was held. So it has to
/// stand upright by itself.
#[test]
fn a_photo_taken_upright_is_developed_upright() {
    use greycard_core::raw::Orientation;
    let lying = develop(&mut Photo::open(&raw(600, 400), true).unwrap(), Adjustments::default());
    assert!(lying.width > lying.height);
    let raw = held(600, 400, Orientation::Rotate90);
    let upright = develop(&mut Photo::open(&raw, true).unwrap(), Adjustments::default());
    assert_eq!((upright.width, upright.height), (lying.height, lying.width));
    // The ramp went from left to right, so after a quarter turn clockwise it goes downwards.
    let row = |y: u32| upright.rgb[(y * upright.width + upright.width / 2) as usize * 3 + 1];
    assert!(row(upright.height * 9 / 10) > row(upright.height / 10) + 30);
}

/// From a quarter to three quarters across, and from a tenth to a half down.
const PART: Crop = Crop { x: 25_000, y: 10_000, w: 50_000, h: 40_000 };

/// Redder to the right and greener towards the bottom, so that a pixel says where it was.
fn chart(width: u32, height: u32) -> Vec<u8> {
    let picture = image::RgbImage::from_fn(width, height, |x, y| {
        image::Rgb([(40 + x * 170 / width) as u8, (40 + y * 170 / height) as u8, 90])
    });
    let mut file = Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    file.into_inner()
}

/// The colour at a place in shares of the picture.
fn at(picture: &Developed, x: f32, y: f32) -> [i32; 3] {
    let (x, y) = ((x * picture.width as f32) as usize, (y * picture.height as f32) as usize);
    let start = (y * picture.width as usize + x) * 3;
    std::array::from_fn(|c| i32::from(picture.rgb[start + c]))
}

fn is_near(a: [i32; 3], b: [i32; 3]) -> bool {
    (0..3).all(|c| (a[c] - b[c]).abs() <= 3)
}

#[test]
fn a_crop_leaves_the_part_that_was_drawn() {
    let none = Adjustments::default();
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let plain = develop(&mut photo, none.clone());
    assert_eq!((plain.frame.photo, plain.frame.crop), ((600, 400), [0.0, 0.0, 1.0, 1.0]));
    let cut =
        develop(&mut photo, Adjustments { ratio: Ratio::Free, crop: Some(PART), ..none.clone() });
    assert_eq!((cut.width, cut.height), (300, 160));
    assert_eq!((cut.frame.photo, cut.frame.crop), ((600, 400), [0.25, 0.1, 0.5, 0.4]));
    assert_eq!(cut.frame.own, [0.0, 0.0, 1.0, 1.0], "where it would be without a crop");
    for (x, y) in [(0.02, 0.02), (0.5, 0.5), (0.97, 0.97)] {
        let (found, was) = (at(&cut, x, y), at(&plain, 0.25 + x / 2.0, 0.1 + y * 0.4));
        assert!(is_near(found, was), "{x} {y}: {found:?} for {was:?}");
    }
}

#[test]
fn it_turns_clockwise_and_the_crop_counts_from_the_photo_as_it_stands() {
    let none = Adjustments::default();
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let plain = develop(&mut photo, none.clone());
    let turned = develop(&mut photo, Adjustments { turns: 1, ..none.clone() });
    assert_eq!((turned.width, turned.height, turned.frame.photo), (400, 600, (400, 600)));
    // What was at the bottom left is at the top left.
    assert!(is_near(at(&turned, 0.02, 0.02), at(&plain, 0.02, 0.97)));
    let set = Adjustments { turns: 1, ratio: Ratio::Free, crop: Some(PART), ..none.clone() };
    let cut = develop(&mut photo, set);
    assert_eq!((cut.width, cut.height), (200, 240));
    assert!(is_near(at(&cut, 0.5, 0.5), at(&turned, 0.5, 0.3)));
    // Three more quarters, and it stands as before.
    assert!(is_near(
        at(&develop(&mut photo, Adjustments { turns: 4, ..none.clone() }), 0.1, 0.1),
        at(&plain, 0.1, 0.1)
    ));
    // What was straight sinks to the right.
    let leaning = develop(&mut photo, Adjustments { angle: 50, ..none.clone() });
    assert!(at(&leaning, 0.9, 0.5)[1] + 10 < at(&leaning, 0.1, 0.5)[1]);
}

/// The engine takes a crop from the middle if the one it gets leaves the photo by a hundredth of a
/// pixel, and at the size of a sketch that happened to many that fit.
#[test]
fn a_crop_stays_where_it_is_at_every_size() {
    let none = Adjustments::default();
    for (name, file, is_raw) in [("RAW", raw(1500, 1000), true), ("PNG", chart(1500, 1000), false)]
    {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        for angle in [-150, -73, -20, 11, 48, 120] {
            let mut set = Adjustments { angle, ..none.clone() };
            let text = photo.instructions(set.clone(), None).unwrap();
            let largest = photo.sketch(&text, &[], up_to(60)).unwrap().frame.crop;
            // Smaller, and moved as far into the corner as it goes.
            let [x, y, w, h] = largest.map(|v| (v * 100_000.0).round() as i32);
            for (dx, dy) in [(0, 0), (0, h / 3), (w / 3, 0)] {
                let crop = Crop { x: x + dx, y: y + dy, w: w * 2 / 3, h: h * 2 / 3 };
                (set.crop, set.ratio) = (Some(crop), Ratio::Free);
                let text = photo.instructions(set.clone(), None).unwrap();
                let small = photo.sketch(&text, &[], up_to(60)).unwrap();
                let good = photo.develop(&text, &[], up_to(60)).unwrap();
                assert_eq!(small.frame, good.frame, "{name} {angle}");
                let wanted = [crop.x, crop.y, crop.w, crop.h].map(|v| v as f32 / 100_000.0);
                let off = (0..4).map(|i| (small.frame.crop[i] - wanted[i]).abs());
                assert!(
                    off.fold(0.0, f32::max) < 0.002,
                    "{name} {angle}: {:?} for {wanted:?}",
                    small.frame
                );
                for (x, y) in [(0.1, 0.1), (0.5, 0.5), (0.9, 0.9)] {
                    let (a, b) = (at(&small, x, y), at(&good, x, y));
                    assert!((0..3).all(|c| (a[c] - b[c]).abs() <= 6), "{name} {angle} {a:?} {b:?}");
                }
            }
        }
    }
}

#[test]
fn a_crop_that_leaves_the_photo_is_drawn_in() {
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let over = Crop { x: 50_000, y: 50_000, w: 60_000, h: 50_000 };
    let set = Adjustments { ratio: Ratio::Free, crop: Some(over), ..Default::default() };
    let [x, y, w, h] = develop(&mut photo, set).frame.crop;
    assert!(
        x >= 0.0 && y >= 0.0 && x + w <= 1.0001 && y + h <= 1.0001 && w > 0.3,
        "{x} {y} {w} {h}"
    );
}

#[test]
fn the_whole_photo_shows_behind_the_frame() {
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let set = Adjustments { ratio: Ratio::Free, crop: Some(PART), ..Default::default() };
    let text = photo.instructions(set.clone(), None).unwrap();
    let all = View { long_side: None, whole: true, fine: false, part: None, veil: None };
    let flat = photo.sketch(&text, &[], all).unwrap();
    assert_eq!((flat.width, flat.height, flat.frame.crop), (600, 400, [0.25, 0.1, 0.5, 0.4]));
    let text = photo.instructions(Adjustments { angle: 100, ..set.clone() }, None).unwrap();
    let leaning = photo.sketch(&text, &[], all).unwrap();
    let shape = leaning.width as f32 / leaning.height as f32;
    // 600 by 400 turned by ten degrees.
    assert!((shape - 660.3 / 498.1).abs() < 0.01, "{} {}", leaning.width, leaning.height);
    assert_eq!(at(&leaning, 0.01, 0.01), [0, 0, 0]);
    assert!(at(&leaning, 0.5, 0.5)[0] > 50);
    let small = photo
        .sketch(
            &text,
            &[],
            View { long_side: Some(300), whole: true, fine: false, part: None, veil: None },
        )
        .unwrap();
    assert!(small.width.abs_diff(300) <= 2, "{}", small.width);
}

/// A small part has as many pixels as a large one, as long as the photo has them.
#[test]
fn a_sketch_of_a_small_crop_is_not_coarse() {
    let mut photo = Photo::open(&chart(3000, 2000), false).unwrap();
    let crop = Some(Crop { x: 40_000, y: 40_000, w: 20_000, h: 20_000 });
    let set = Adjustments { ratio: Ratio::Free, crop, ..Default::default() };
    let text = photo.instructions(set, None).unwrap();
    let sketch = photo.sketch(&text, &[], up_to(500)).unwrap();
    assert!(sketch.width >= 480, "{}", sketch.width);
}

/// Seen on the grey and the red half, and on the noise of a RAW file.
#[test]
fn light_and_colour_do_what_their_names_say() {
    let none = Adjustments::default();
    for (name, file, is_raw) in [("RAW", raw(600, 400), true), ("PNG", png(96, 64), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        let mut to = |set: Adjustments| {
            let picture = develop(&mut photo, set);
            (mean(&picture, 0.15, 0.35), mean(&picture, 0.65, 0.85))
        };
        let (grey, red) = to(none.clone());
        let bright = to(Adjustments { curves: bent(), ..none.clone() }).0;
        assert!(bright[1] > grey[1] + 15.0, "{name}: {grey:?} {bright:?}");
        let only_red = Curves { red: bent().all, ..Default::default() };
        let warm = to(Adjustments { curves: only_red, ..none.clone() }).0;
        assert!(warm[0] > grey[0] + 15.0 && (warm[2] - grey[2]).abs() < 8.0, "{name}: {warm:?}");
        let (same, pale) = to(Adjustments { ranges: redder(), ..none.clone() });
        let width = |c: [f32; 3]| (c[0] - c[1]).abs() + (c[2] - c[1]).abs();
        assert!((same[1] - grey[1]).abs() < 2.0, "{name}: grey is no red, {same:?}");
        // The RAW file is grey all over.
        assert!(is_raw || width(pale) < width(red) / 2.0, "{name}: {red:?} {pale:?}");
        let green = Range { saturation: -100, ..Default::default() };
        let other =
            to(Adjustments { ranges: Ranges { green, ..Default::default() }, ..none.clone() }).1;
        assert!((0..3).all(|c| (other[c] - red[c]).abs() < 2.0), "{name}: {red:?} {other:?}");
        let nothing = to(Adjustments { grading: blue_shadows(0), ..none.clone() }).0;
        assert_eq!(nothing, grey, "{name}: a hue without strength");
        // What is for the dark parts is seen there.
        let darker = Adjustments { exposure: -200, ..none.clone() };
        let dark = to(darker.clone()).0[1];
        let cold = to(Adjustments { grading: blue_shadows(100), ..darker.clone() }).0;
        assert!(cold[2] - cold[0] > 8.0, "{name}: {cold:?}");
        let black = [-100, 100].map(|blacks| to(Adjustments { blacks, ..darker.clone() }).0[1]);
        assert!(black[0] < dark - 1.0 && black[1] > dark + 1.0, "{name}: {dark} {black:?}");
    }
    // Where white begins is a question of the brightest part, so there has to be a darker one.
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let [less, plain, more] = [-100, 0, 100].map(|whites| {
        let picture = develop(&mut photo, Adjustments { whites, ..none.clone() });
        *picture.rgb.iter().max().unwrap() as f32 + mean(&picture, 0.0, 1.0)[1]
    });
    assert!(less < plain - 2.0 && more > plain + 2.0, "{less} {plain} {more}");
}

/// Points that are out of order, outside or too few draw a straight line and stop nothing.
#[test]
fn a_curve_that_is_none_is_a_straight_line() {
    let mut photo = Photo::open(&png(60, 40), false).unwrap();
    let plain = develop(&mut photo, Adjustments::default());
    for all in [
        vec![[500, 500]],
        vec![[0, 0], [700, 200], [600, 900]],
        vec![[0, 0], [500, 500], [500, 800]],
        vec![[-5, 0], [1000, 1000]],
        (0..17).map(|i| [i * 50, 100]).collect(),
    ] {
        let curves = Curves { all: all.clone(), ..Default::default() };
        let set = Adjustments { curves, ..Default::default() };
        assert!(develop(&mut photo, set) == plain, "{all:?}");
    }
}

fn edge(picture: &Developed) -> i32 {
    let (w, middle) = (picture.width as usize, picture.height as usize / 2);
    let row: Vec<i32> = (0..w).map(|x| picture.rgb[(middle * w + x) * 3 + 1].into()).collect();
    row.windows(2).map(|two| (two[1] - two[0]).abs()).sum()
}

#[test]
fn sharpness_goes_both_ways_and_noise_is_taken_away() {
    let none = Adjustments::default();
    let mut raw_photo = Photo::open(&raw(600, 400), true).unwrap();
    let mut rough = |set| edge(&develop(&mut raw_photo, set));
    let steps =
        [-100, -50, 0, 50, 100].map(|sharpness| rough(Adjustments { sharpness, ..none.clone() }));
    assert!(steps.windows(2).all(|two| two[0] <= two[1]) && steps[0] < steps[4], "{steps:?}");
    let calm = [1, 50, 100].map(|noise| rough(Adjustments { noise, ..none.clone() }));
    assert!(calm[2] <= calm[1] && calm[1] <= steps[2], "{calm:?} {steps:?}");

    // A picture was sharpened in its camera, and less than that nobody can make of it.
    let mut picture = Photo::open(&chart(600, 400), false).unwrap();
    let plain = develop(&mut picture, none.clone());
    for set in
        [Adjustments { sharpness: -70, ..none.clone() }, Adjustments { noise: 70, ..none.clone() }]
    {
        assert!(develop(&mut picture, set.clone()) == plain, "{set:?}");
    }
    assert!(edge(&develop(&mut picture, Adjustments { sharpness: 100, ..none })) > edge(&plain));
}

/// Another release of the engine may start a photo otherwise. What is stored stays, until somebody
/// touches just that.
#[test]
fn what_the_engine_started_with_stays_in_an_edit() {
    let none = Adjustments::default();
    let photo = Photo::open(&raw(96, 64), true).unwrap();
    let read = |text: &str| serde_json::from_str::<serde_json::Value>(text).unwrap();
    let first = read(&photo.instructions(none.clone(), None).unwrap());
    let mut old = first.clone();
    old["sharpen"]["iterations"] = 3.into();
    old["noise"]["strength"] = 0.75.into();
    let stored = before(old.to_string(), &none);
    let brighter = Adjustments { exposure: 20, ..none.clone() };
    let next = read(&photo.instructions(brighter, Some(&stored)).unwrap());
    assert_eq!((&next["sharpen"], &next["noise"]), (&old["sharpen"], &old["noise"]));
    let sharper = Adjustments { sharpness: 40, noise: 40, ..none.clone() };
    let text = photo.instructions(sharper.clone(), Some(&stored)).unwrap();
    assert_eq!(read(&text)["sharpen"], first["sharpen"]);
    let back = read(&photo.instructions(none, Some(&before(text, &sharper))).unwrap());
    assert_eq!((&back["sharpen"], &back["noise"]), (&first["sharpen"], &first["noise"]));
    assert_eq!(back["output_sharpen"], first["output_sharpen"]);
}

/// Sharpening and noise are judged pixel by pixel, so a part has to be exactly what the finished
/// picture has there.
#[test]
fn a_part_at_its_actual_size_is_that_of_the_finished_picture() {
    for (name, file, is_raw) in [("RAW", raw(900, 600), true), ("PNG", chart(900, 600), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        for angle in [0, 40] {
            let crop = Some(Crop { x: 20_000, y: 20_000, w: 60_000, h: 60_000 });
            let (ratio, curves) = (Ratio::Free, bent());
            let set = Adjustments {
                angle,
                crop,
                ratio,
                curves,
                highlights: -40,
                sharpness: 60,
                ..Default::default()
            };
            let text = photo.instructions(set, None).unwrap();
            let all = photo.develop(&text, &[], View::default()).unwrap();
            let view = View { part: Some([0.25, 0.5, 0.5, 0.25]), ..Default::default() };
            let part = photo.develop(&text, &[], view).unwrap();
            assert_eq!((all.width, all.height), (540, 360));
            assert_eq!((part.width, part.height), (270, 90), "{name} {angle}");
            let mut worst = 0;
            for y in 5..85_usize {
                for x in 5..265_usize {
                    for c in 0..3 {
                        let a = all.rgb[((y + 180) * 540 + x + 135) * 3 + c];
                        worst = worst.max(a.abs_diff(part.rgb[(y * 270 + x) * 3 + c]));
                    }
                }
            }
            assert!(worst <= 2, "{name} {angle}: {worst}");
        }
    }
}

/// A small picture shows no more sharpening than the finished one has at that size.
#[test]
fn a_small_picture_is_not_sharpened_more() {
    let mut photo = Photo::open(&chart(1200, 800), false).unwrap();
    let plain = photo.instructions(Adjustments::default(), None).unwrap();
    let set = Adjustments { sharpness: 100, ..Default::default() };
    let sharp = photo.instructions(set, None).unwrap();
    let mut at = |text: &str, side| edge(&photo.develop(text, &[], up_to(side)).unwrap());
    assert_eq!(at(&plain, 400), at(&sharp, 400));
    assert!(at(&plain, 900) < at(&sharp, 900));
}

/// Squares of every brightness, which sharpening makes harder everywhere.
fn squares(width: u32, height: u32) -> Vec<u8> {
    let picture = image::RgbImage::from_fn(width, height, |x, y| {
        image::Rgb([(60 + (x / 3 * 37 + y / 3 * 91) % 130) as u8; 3])
    });
    let mut file = Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    file.into_inner()
}

/// A slider that moves shows the photo as sharp as it is once it rests.
#[test]
fn a_sketch_is_as_sharp_as_the_picture_after_it() {
    let part = Some(Crop { x: 20_000, y: 20_000, w: 50_000, h: 50_000 });
    for (crop, angle) in [(None, 0), (part, 0), (None, 40)] {
        let mut photo = Photo::open(&squares(1200, 800), false).unwrap();
        let sharp = Adjustments { sharpness: 100, crop, angle, ..Default::default() };
        let sharp = photo.instructions(sharp, None).unwrap();
        let plain = Adjustments { crop, angle, ..Default::default() };
        let plain = photo.instructions(plain, None).unwrap();
        // In between, a part that is cut first and made smaller then is not the same picture anyway.
        for side in [150, 250, 900] {
            for whole in [false, true] {
                // A fine one has as many pixels as asked for, however slow this computer is.
                let view = View { whole, fine: true, ..up_to(side) };
                let (soft, drawn) =
                    (photo.sketch(&plain, &[], view), photo.sketch(&sharp, &[], view));
                let sketched = edge(&drawn.unwrap()) as f32 / edge(&soft.unwrap()) as f32;
                let (soft, drawn) =
                    (photo.develop(&plain, &[], view), photo.develop(&sharp, &[], view));
                let settled = edge(&drawn.unwrap()) as f32 / edge(&soft.unwrap()) as f32;
                let off = (sketched - settled).abs();
                assert!(off < 0.1, "{crop:?} {angle} {side} {whole}: {sketched} and {settled}");
            }
        }
    }
}
