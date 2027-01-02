//! Parts of a photo with sliders of their own (ADR 036), on photos that no camera made.

use folium_develop::{
    Adjustments, Amount, Before, Crop, Developed, Failure, Line, Mask, Oval, Photo, Ratio, Set,
    Stroke, View,
};
use std::io::Cursor;
use synthetic::raw;

mod synthetic;

/// Gets brighter to the right in red and downwards in green.
fn chart(width: u32, height: u32) -> Vec<u8> {
    let picture = image::RgbImage::from_fn(width, height, |x, y| {
        image::Rgb([(40 + x * 170 / width) as u8, (40 + y * 170 / height) as u8, 90])
    });
    let mut file = Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    file.into_inner()
}

fn none() -> Adjustments {
    Adjustments::default()
}

fn up_to(side: u32) -> View {
    View { long_side: Some(side), ..Default::default() }
}

/// An oval on the middle of a photo of 3:2.
fn oval(half: [i32; 2], soft: i32) -> Mask {
    let oval = Oval { middle: [50_000, 33_333], half, angle: 0, soft };
    Mask { id: 1, oval: Some(oval), ..Default::default() }
}

/// All of the photo.
fn all(set: Set) -> Mask {
    Mask { set, ..oval([400_000, 400_000], 0) }
}

fn brighter(mask: Mask) -> Mask {
    Mask { set: Set { exposure: 100, ..Default::default() }, ..mask }
}

fn stroke(id: u64, points: &[i32]) -> Stroke {
    let points = points.to_vec();
    Stroke { id, radius: 6000, softness: 50, strength: 100, takes_away: false, points }
}

/// How far two pictures are apart: where it is most, and for most pixels.
fn apart(a: &Developed, b: &Developed) -> (u8, u8) {
    assert_eq!((a.width, a.height), (b.width, b.height));
    let mut apart: Vec<u8> = a.rgb.iter().zip(&b.rgb).map(|(a, b)| a.abs_diff(*b)).collect();
    apart.sort_unstable();
    (*apart.last().unwrap(), apart[apart.len() * 99 / 100])
}

fn at(picture: &Developed, x: f32, y: f32) -> i32 {
    let (x, y) = ((x * picture.width as f32) as usize, (y * picture.height as f32) as usize);
    let start = (y * picture.width as usize + x) * 3;
    picture.rgb[start..start + 3].iter().map(|v| i32::from(*v)).sum()
}

/// The veil in the middle of the picture, and in its corner.
fn covers(picture: &Developed) -> (u8, u8) {
    let veil = picture.veil.as_ref().unwrap();
    assert_eq!(veil.len() * 3, picture.rgb.len());
    (veil[(picture.height / 2 * picture.width + picture.width / 2) as usize], veil[0])
}

/// A mask over everything does exactly what the slider for the whole photo does, and both add up.
#[test]
fn a_slider_of_a_mask_is_the_one_of_the_whole_photo() {
    type Same = (&'static str, Adjustments, Set, Adjustments);
    let same: [Same; 11] = [
        (
            "exposure",
            none(),
            Set { exposure: 70, ..Default::default() },
            Adjustments { exposure: 70, ..none() },
        ),
        (
            "contrast",
            none(),
            Set { contrast: -40, ..Default::default() },
            Adjustments { contrast: -40, ..none() },
        ),
        (
            "highlights",
            none(),
            Set { highlights: -60, ..Default::default() },
            Adjustments { highlights: -60, ..none() },
        ),
        (
            "shadows",
            none(),
            Set { shadows: 60, ..Default::default() },
            Adjustments { shadows: 60, ..none() },
        ),
        (
            "whites",
            none(),
            Set { whites: 40, ..Default::default() },
            Adjustments { whites: 40, ..none() },
        ),
        (
            "blacks",
            none(),
            Set { blacks: -50, ..Default::default() },
            Adjustments { blacks: -50, ..none() },
        ),
        (
            "temperature",
            none(),
            Set { temperature: 30, ..Default::default() },
            Adjustments { temperature: 30, ..none() },
        ),
        (
            "tint",
            none(),
            Set { tint: -50, ..Default::default() },
            Adjustments { tint: -50, ..none() },
        ),
        (
            "saturation",
            none(),
            Set { saturation: 50, ..Default::default() },
            Adjustments { saturation: 50, ..none() },
        ),
        (
            "warmer than a photo that is warmer",
            Adjustments { temperature: 40, tint: 20, ..none() },
            Set { temperature: 20, tint: -30, ..Default::default() },
            Adjustments { temperature: 60, tint: -10, ..none() },
        ),
        (
            "color comes back",
            Adjustments { saturation: -100, exposure: 20, ..none() },
            Set { saturation: 100, exposure: -20, ..Default::default() },
            none(),
        ),
    ];
    for (file, is_raw) in [(raw(600, 400), true), (chart(600, 400), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        for (name, whole, set, sum) in &same {
            let text = |set: &Adjustments| photo.instructions(set.clone(), None).unwrap();
            let (whole, sum) = (text(whole), text(sum));
            let masks = [all(*set)];
            for develop in [Photo::develop, Photo::sketch] {
                let plain = develop(&mut photo, &whole, &[], up_to(300)).unwrap();
                let masked = develop(&mut photo, &whole, &masks, up_to(300)).unwrap();
                let wanted = develop(&mut photo, &sum, &[], up_to(300)).unwrap();
                let (most, far) = apart(&masked, &wanted);
                assert!(far <= 1 && most <= 3, "{name}, RAW {is_raw}: {most} and {far}");
                let does = |p| apart(p, &plain).0 > 3;
                // The RAW file is grey.
                assert!(does(&wanted) || (is_raw && name.starts_with("sat")), "{name}");
                assert_eq!(does(&masked), does(&wanted), "{name}");
            }
        }
    }
}

/// Strokes that paint and take away, with a shape below and without.
fn painted(photo: &Photo) -> [Mask; 3] {
    for stroke in [
        stroke(1, &[20_000, 20_000, 70_000, 40_000]),
        Stroke { strength: 60, ..stroke(2, &[60_000, 10_000, 30_000, 50_000, 31_000, 50_500]) },
        Stroke { takes_away: true, strength: 70, ..stroke(3, &[50_000, 5000, 50_000, 60_000]) },
        Stroke { softness: 0, ..stroke(4, &[80_000, 20_000]) },
    ] {
        photo.paint(&stroke).unwrap();
    }
    let strokes = vec![1, 2, 3, 4];
    let line = Some(Line { from: [10_000, 10_000], to: [70_000, 50_000] });
    [
        brighter(Mask { strokes: strokes.clone(), ..Mask { id: 7, ..Default::default() } }),
        brighter(Mask { strokes: strokes.clone(), line, ..Mask { id: 8, ..Default::default() } }),
        brighter(Mask { strokes, inverted: true, ..oval([30_000, 15_000], 60) }),
    ]
}

/// What a mask covers stays where it is on the photo, however that is framed.
fn framed() -> [Adjustments; 4] {
    let crop = Some(Crop { x: 20_000, y: 15_000, w: 50_000, h: 60_000 });
    [
        none(),
        Adjustments { ratio: Ratio::Free, crop, ..none() },
        Adjustments { angle: 60, temperature: 40, ..none() },
        Adjustments { turns: 1, angle: -35, ratio: Ratio::Free, crop, ..none() },
    ]
}

#[test]
fn a_sketch_with_masks_looks_like_the_picture_after_it() {
    for (file, is_raw) in [(raw(900, 600), true), (chart(900, 600), false)] {
        let mut photo = Photo::open(&file, is_raw).unwrap();
        let mut masks = painted(&photo).to_vec();
        masks[1].set = Set { temperature: 60, shadows: 40, ..Default::default() };
        masks[2].amount = Amount(50);
        for set in framed() {
            let text = photo.instructions(set.clone(), None).unwrap();
            for mask in &masks {
                let mask = std::slice::from_ref(mask);
                let view = View { veil: Some(mask[0].id), ..up_to(300) };
                let [sketch, good, plain] = [
                    photo.sketch(&text, mask, view).unwrap(),
                    photo.develop(&text, mask, view).unwrap(),
                    photo.sketch(&text, &[], view).unwrap(),
                ];
                let most = apart(&sketch, &plain).0;
                // On this crop the oval is soft and counts half.
                assert!(most > 5, "{} does something: {most} {set:?}", mask[0].id);
                for (x, y) in [(0.2, 0.3), (0.5, 0.5), (0.7, 0.4), (0.85, 0.8), (0.3, 0.75)] {
                    let (a, b) = (at(&sketch, x, y), at(&good, x, y));
                    assert!((a - b).abs() <= 12, "{set:?} {mask:?} at {x} {y}: {a} for {b}");
                }
                let most = sketch.veil.iter().flatten().zip(good.veil.iter().flatten());
                if (sketch.width, sketch.height) == (good.width, good.height) {
                    assert!(most.map(|(a, b)| a.abs_diff(*b)).max().unwrap() <= 3, "{set:?}");
                }
            }
        }
    }
}

/// While somebody paints, the strokes come from planes that grow. What is kept is painted by the engine
/// alone, and is the same.
#[test]
fn what_is_painted_bit_by_bit_is_the_finished_picture() {
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let text = photo.instructions(none(), None).unwrap();
    let masks = painted(&photo);
    for mask in &masks {
        let engine = photo.develop(&text, std::slice::from_ref(mask), View::default()).unwrap();
        // First stroke by stroke, then back by one and forward again, and back by more.
        for count in [1, 2, 3, 4, 3, 4, 3, 2, 4] {
            let some = [Mask { strokes: mask.strokes[..count].to_vec(), ..mask.clone() }];
            let grown = photo.develop(&text, &some, up_to(600)).unwrap();
            let once = photo.develop(&text, &some, View::default()).unwrap();
            let (most, far) = apart(&grown, &once);
            assert!(most <= 1, "{count} strokes of mask {}: {most} {far}", mask.id);
            assert_eq!(once == engine, count == 4);
        }
    }
    // A stroke gets longer under one number and is thinned under another when it is let go.
    let mut growing = Mask { strokes: vec![1, 50], ..masks[0].clone() };
    photo.paint(&stroke(50, &[20_000, 60_000])).unwrap();
    for x in 1..30 {
        photo.paint(&stroke(50, &[20_000 + x * 2000, 60_000 - x * 1000])).unwrap();
        photo.sketch(&text, std::slice::from_ref(&growing), up_to(300)).unwrap();
    }
    photo.paint(&stroke(51, &[20_000, 60_000, 78_000, 31_000])).unwrap();
    let long = photo.sketch(&text, std::slice::from_ref(&growing), up_to(300)).unwrap();
    growing.strokes[1] = 51;
    let thin = photo.sketch(&text, &[growing], up_to(300)).unwrap();
    assert!(apart(&long, &thin).0 <= 2, "{:?}", apart(&long, &thin));
}

#[test]
fn a_place_on_the_picture_leads_to_the_photo() {
    let mut photo = Photo::open(&chart(900, 600), false).unwrap();
    for set in framed() {
        let text = photo.instructions(set.clone(), None).unwrap();
        for (whole, develop) in
            [(false, Photo::sketch as fn(&mut _, &_, &_, _) -> _), (true, Photo::develop)]
        {
            let view = View { whole, ..up_to(400) };
            let plain: Developed = develop(&mut photo, &text, &[], view).unwrap();
            let [a, b, c, d, e, f] = plain.frame.place.unwrap();
            let (x, y) = (0.62, 0.41);
            let middle = [a * x + b * y + c, d * x + e * y + f].map(|v| (v * 100_000.0) as i32);
            let oval = Oval { middle, half: [1500, 1500], angle: 0, soft: 0 };
            let dot = [Mask { id: 9, oval: Some(oval), ..Default::default() }];
            let view = View { veil: Some(9), ..view };
            let veil = develop(&mut photo, &text, &dot, view).unwrap().veil.unwrap();
            let width = plain.width as usize;
            let on: Vec<_> = (0..veil.len()).filter(|i| veil[*i] > 127).collect();
            let mid = |of: fn(usize, usize) -> usize| {
                on.iter().map(|i| of(*i, width) as f32 + 0.5).sum::<f32>() / on.len() as f32
            };
            let found =
                (mid(|i, w| i % w) / plain.width as f32, mid(|i, w| i / w) / plain.height as f32);
            assert!(
                (found.0 - x).abs() < 0.01 && (found.1 - y).abs() < 0.01,
                "{set:?}, all of it: {whole}: {found:?}"
            );
        }
    }
}

#[test]
fn a_veil_shows_what_a_mask_covers_also_if_it_does_nothing() {
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let text = photo.instructions(none(), None).unwrap();
    let view = View { veil: Some(1), ..up_to(300) };
    let plain = photo.sketch(&text, &[], view).unwrap();
    assert_eq!(plain.veil, None, "there is no such mask");
    let round = oval([20_000, 20_000], 20);
    let off = Mask { off: true, ..brighter(round.clone()) };
    let to_nothing = Mask { amount: Amount(0), ..brighter(round.clone()) };
    for mask in [round.clone(), off, to_nothing] {
        let seen = photo.sketch(&text, &[mask], view).unwrap();
        assert_eq!(covers(&seen), (255, 0));
        assert!(seen.rgb == plain.rgb, "the picture is as before");
    }
    // Half of the amount is half of the change and not half of the veil.
    let half = Mask { amount: Amount(50), ..brighter(round.clone()) };
    let whole = photo.sketch(&text, &[brighter(round.clone())], view).unwrap();
    let half = photo.sketch(&text, &[half], view).unwrap();
    assert_eq!(covers(&half), (255, 0));
    let middle = |p: &Developed| at(p, 0.5, 0.5);
    assert!(middle(&plain) + 20 < middle(&half) && middle(&half) + 20 < middle(&whole));
    let turned = Mask { inverted: true, ..round };
    assert_eq!(covers(&photo.sketch(&text, &[turned], view).unwrap()), (0, 255));
    for inverted in [false, true] {
        let empty = brighter(Mask { id: 1, inverted, ..Default::default() });
        let seen = photo.sketch(&text, &[empty], view).unwrap();
        assert!(covers(&seen) == (0, 0) && seen.rgb == plain.rgb, "inverted {inverted}");
    }
}

/// Folium's masks are never in the words of the engine. Those that are belong to another program.
#[test]
fn masks_of_another_program_stay_as_they_are() {
    let mut photo = Photo::open(&chart(600, 400), false).unwrap();
    let set =
        Adjustments { masks: vec![all(Set { exposure: -50, ..Default::default() })], ..none() };
    let text = photo.instructions(set.clone(), None).unwrap();
    assert!(!text.contains("radial"), "{text}");
    let mut words: serde_json::Value = serde_json::from_str(&text).unwrap();
    let theirs = serde_json::json!([{
        "id": 3, "name": "Theirs", "from_later": {"a": [1, 2]},
        "mask": {"components": [
            {"shape": {"kind": "radial", "center": [0.5, 0.3], "radius": [5.0, 5.0], "angle": 0.0, "feather": 0.0}},
            {"shape": {"kind": "from_later", "value": 0.123456789}, "invert": false},
        ]},
        "look": {"light": {"exposure": 1.0}},
    }]);
    words["adjustments"] = theirs.clone();
    let before = Before { instructions: words.to_string(), adjustments: set.clone() };
    let next = Adjustments { contrast: 10, ..set.clone() };
    let after = photo.instructions(next, Some(&before)).unwrap();
    let kept: serde_json::Value = serde_json::from_str(&after).unwrap();
    assert_eq!(kept["adjustments"], theirs);

    // Both count. The engine has room for 16, and theirs go first.
    let plain = photo.develop(&text, &[], up_to(300)).unwrap();
    let bright = photo.develop(&words.to_string(), &[], up_to(300)).unwrap();
    let both = photo.develop(&words.to_string(), &set.masks, up_to(300)).unwrap();
    assert_eq!([plain.frame.others, bright.frame.others, both.frame.others], [0, 1, 1]);
    let middle = |p: &Developed| at(p, 0.5, 0.5);
    assert!(middle(&plain) + 20 < middle(&both) && middle(&both) + 20 < middle(&bright));
    let many: Vec<Mask> = (10..30).map(|id| Mask { id, ..set.masks[0].clone() }).collect();
    let fifteen = photo.develop(&words.to_string(), &many[..15], up_to(300)).unwrap();
    assert!(photo.develop(&words.to_string(), &many, up_to(300)).unwrap() == fifteen);
}

#[test]
fn a_stroke_that_is_missing_or_wrong_is_said() {
    let mut photo = Photo::open(&chart(60, 40), false).unwrap();
    let text = photo.instructions(none(), None).unwrap();
    for bad in [
        Stroke { radius: 0, ..stroke(5, &[1, 2]) },
        stroke(5, &[1, 2, 3]),
        stroke(5, &vec![0; 20_000_002]),
    ] {
        assert!(matches!(photo.paint(&bad), Err(Failure::NotDeveloped(_))));
    }
    let mask = [brighter(Mask { id: 2, strokes: vec![5], ..Default::default() })];
    for develop in [Photo::develop, Photo::sketch] {
        let failed = develop(&mut photo, &text, &mask, up_to(60));
        assert!(matches!(failed, Err(Failure::NotDeveloped(_))));
    }
    // Once it is there, its twin has it too.
    let mut twin = photo.twin();
    photo.paint(&stroke(5, &[1, 2])).unwrap();
    assert!(twin.develop(&text, &mask, up_to(60)).is_ok());
}
