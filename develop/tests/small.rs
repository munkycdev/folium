//! Small originals: the photo itself, as far as its light and colours go, without its file.

use folium_develop::*;
use greycard_core::raw::*;
use synthetic::{Camera, made};

mod synthetic;

fn up_to(side: u32) -> View {
    View { long_side: Some(side), ..Default::default() }
}

fn shrunk(photo: &mut Photo) -> Photo {
    Photo::restore(&photo.shrink().unwrap().pack().unwrap()).unwrap()
}

/// How far two pictures are apart: on average, and for all but one pixel in a hundred. One can be a
/// pixel narrower, because it was cut from fewer. Then it is laid over the other one in cells.
fn apart(a: &Developed, b: &Developed) -> (f32, u8) {
    assert!(a.width.abs_diff(b.width) <= 1 && a.height.abs_diff(b.height) <= 1);
    assert_eq!(a.frame, b.frame);
    let (a, b) = if (a.width, a.height) == (b.width, b.height) {
        (a.rgb.clone(), b.rgb.clone())
    } else {
        (cells(a), cells(b))
    };
    let mut all: Vec<u8> = a.iter().zip(&b).map(|(a, b)| a.abs_diff(*b)).collect();
    all.sort_unstable();
    let sum: f32 = all.iter().map(|&d| f32::from(d)).sum();
    (sum / all.len() as f32, all[all.len() * 99 / 100])
}

/// The means of 20 by 20 parts.
fn cells(picture: &Developed) -> Vec<u8> {
    let (width, height) = (picture.width as usize, picture.height as usize);
    let part = |n: usize, of: usize| n * of / 20..(n + 1) * of / 20;
    let mut all = Vec::new();
    for (down, across, c) in
        (0..20).flat_map(|d| (0..20).flat_map(move |a| (0..3).map(move |c| (d, a, c))))
    {
        let places = part(down, height)
            .flat_map(|y| part(across, width).map(move |x| (y * width + x) * 3 + c));
        let values: Vec<u32> = places.map(|p| picture.rgb[p].into()).collect();
        all.push((values.iter().sum::<u32>() / values.len() as u32) as u8);
    }
    all
}

/// Every slider at both of its ends, and what has a shape.
fn all() -> Vec<(String, Adjustments)> {
    let none = Adjustments::default();
    let mut all = vec![("nothing".into(), none.clone())];
    type Slider = fn(&mut Adjustments) -> &mut i32;
    let sliders: [(&str, Slider); 11] = [
        ("contrast", |a| &mut a.contrast),
        ("highlights", |a| &mut a.highlights),
        ("shadows", |a| &mut a.shadows),
        ("whites", |a| &mut a.whites),
        ("blacks", |a| &mut a.blacks),
        ("temperature", |a| &mut a.temperature),
        ("tint", |a| &mut a.tint),
        ("saturation", |a| &mut a.saturation),
        ("red", |a| &mut a.ranges.red.brightness),
        ("sharpness", |a| &mut a.sharpness),
        ("angle", |a| &mut a.angle),
    ];
    for (name, slider) in sliders {
        for value in [-100, 100] {
            let mut set = none.clone();
            *slider(&mut set) = value;
            all.push((format!("{name} {value}"), set));
        }
    }
    for exposure in [-200, 200] {
        all.push((format!("exposure {exposure}"), Adjustments { exposure, ..none.clone() }));
    }
    let crop = Some(Crop { x: 10_000, y: 20_000, w: 50_000, h: 60_000 });
    all.push(("noise".into(), Adjustments { noise: 60, ..none.clone() }));
    all.push(("crop".into(), Adjustments { crop, ratio: Ratio::Free, turns: 1, ..none.clone() }));
    all.push(("square".into(), Adjustments { ratio: Ratio::Square, ..none.clone() }));
    let curves = Curves { all: vec![[0, 0], [400, 600], [1000, 1000]], ..Default::default() };
    all.push(("curve".into(), Adjustments { curves, ..none }));
    all
}

fn cameras() -> Vec<(&'static str, Camera)> {
    let plain = Camera { over: 1.5, is_lively: true, ..Default::default() };
    let bayer = || plain.clone();
    vec![
        ("dark", Camera::default()),
        ("plain", bayer()),
        ("upright", Camera { orientation: Orientation::Rotate90, ..bayer() }),
        ("upside down", Camera { orientation: Orientation::Rotate180, ..bayer() }),
        ("the other way", Camera { orientation: Orientation::Rotate270, ..bayer() }),
        ("X-Trans", Camera { pattern: CfaPattern::xtrans(), ..bayer() }),
        (
            "black and white",
            Camera { is_grey: true, white: [1.0; 3], over: 1.5, ..Default::default() },
        ),
        ("strong gains", Camera { white: [2.0, 1.0, 1.6], ..bayer() }),
        ("kept for bright parts", Camera { lift: Some(1.0), white: [2.0, 1.0, 1.6], ..bayer() }),
    ]
}

fn compare(
    name: &str,
    photo: &mut Photo,
    side: u32,
    sets: &[(String, Adjustments)],
    limit: (f32, u8),
) {
    let mut small = shrunk(photo);
    for (what, set) in sets {
        let text = photo.instructions(set.clone(), None).unwrap();
        assert_eq!(text, small.instructions(set.clone(), None).unwrap(), "{name}, {what}");
        let view = View { fine: true, ..up_to(side) };
        let [a, b] = [&mut *photo, &mut small].map(|p| p.sketch(&text, &set.masks, view).unwrap());
        let (mean, most) = apart(&a, &b);
        println!("{mean:.2} {most} {name}, {what}");
        assert!(mean <= limit.0 && most <= limit.1, "{name}, {what}: {mean} {most}");
    }
}

#[test]
fn it_gives_the_same_instructions_and_the_same_picture() {
    for (name, camera) in cameras() {
        compare(name, &mut Photo::of_raw(made(720, 480, &camera)), 400, &all(), (0.1, 1));
    }
}

/// The photo has four times as many pixels as the small original, and bright parts above white.
#[test]
fn a_large_photo_looks_the_same_on_the_page() {
    let sets: Vec<_> = all()
        .into_iter()
        .filter(|(what, _)| {
            ["nothing", "highlights -100", "shadows 100", "exposure -200", "crop", "curve"]
                .contains(&what.as_str())
        })
        .collect();
    assert_eq!(sets.len(), 6);
    for (name, camera) in &cameras()[4..] {
        compare(name, &mut Photo::of_raw(made(4200, 2800, camera)), 1000, &sets, (0.8, 5));
    }
}

/// A picture has no camera to ask, and its colours are balanced in another way.
#[test]
fn a_picture_gets_one_too() {
    let picture = image::RgbImage::from_fn(2600, 1700, |x, y| {
        image::Rgb([(x / 11) as u8, (y / 7) as u8, if x / 40 % 2 == 0 { 255 } else { 90 }])
    });
    let mut file = std::io::Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    let mut photo = Photo::open(&file.into_inner(), false).unwrap();
    compare("PNG", &mut photo, 900, &all(), (0.8, 5));
}

#[test]
fn masks_lie_where_they_lie_on_the_photo() {
    let camera = Camera {
        over: 1.5,
        is_lively: true,
        orientation: Orientation::Rotate90,
        ..Default::default()
    };
    let mut photo = Photo::of_raw(made(1500, 1000, &camera));
    let mut small = shrunk(&mut photo);
    let points = vec![20_000, 20_000, 60_000, 50_000];
    let stroke =
        Stroke { id: 7, radius: 6000, softness: 50, strength: 100, takes_away: false, points };
    let oval = Oval { middle: [60_000, 50_000], half: [20_000, 10_000], angle: 300, soft: 40 };
    let set = Set { exposure: 120, temperature: 50, shadows: 40, ..Default::default() };
    let masks = vec![
        Mask { id: 1, strokes: vec![7], set, ..Default::default() },
        Mask { id: 2, set, oval: Some(oval), ..Default::default() },
    ];
    for photo in [&photo, &small] {
        photo.paint(&stroke).unwrap();
    }
    let crop = Some(Crop { x: 10_000, y: 10_000, w: 70_000, h: 80_000 });
    let set = Adjustments { masks, crop, turns: 1, temperature: -30, ..Default::default() };
    let text = photo.instructions(set.clone(), None).unwrap();
    assert_eq!(text, small.instructions(set.clone(), None).unwrap());
    let view = View { fine: true, veil: Some(1), ..up_to(600) };
    let [a, b] = [&mut photo, &mut small].map(|p| p.sketch(&text, &set.masks, view).unwrap());
    let (mean, most) = apart(&a, &b);
    assert!(mean < 0.3 && most <= 3, "{mean} {most}");
    assert_eq!(a.veil, b.veil);
}

#[test]
fn it_is_never_taken_for_the_photo() {
    let mut photo = Photo::of_raw(made(1500, 1000, &Camera::default()));
    let mut small = shrunk(&mut photo);
    let text = small.instructions(Adjustments::default(), None).unwrap();
    let part = View { part: Some([0.2, 0.2, 0.1, 0.1]), ..up_to(900) };
    for view in [View::default(), part] {
        assert!(matches!(small.develop(&text, &[], view), Err(Failure::NeedsOriginal(_))));
    }
    assert_eq!(small.develop(&text, &[], up_to(600)).unwrap().width, 600);
    assert!(matches!(small.shrink(), Err(Failure::NeedsOriginal(_))), "not from itself");
}

#[test]
fn a_damaged_one_is_said_to_be() {
    let whole = Photo::of_raw(made(400, 300, &Camera::default())).shrink().unwrap().pack().unwrap();
    assert!(Photo::restore(&whole).is_ok());
    let wrong = |file: &[u8]| matches!(Photo::restore(file), Err(Failure::Unreadable(_)));
    for cut in [0, 5, 12, 15, 19, 23, 24, 300, whole.len() - 1] {
        assert!(wrong(&whole[..cut]), "cut at {cut}");
    }
    for at in (0..whole.len()).step_by(whole.len() / 60) {
        let mut file = whole.clone();
        file[at] ^= 16;
        assert!(wrong(&file), "changed at {at}");
    }
    assert!(wrong(&synthetic::raw(60, 40)), "a RAW file is none");
}
