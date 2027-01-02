//! What a camera wrote about its lens, read from files that no camera made. The numbers are from real lenses
//! where somebody has published them (ADR 040).

use folium_develop::lens::{Curves, Notes, bent, between, light, read, says};

#[path = "synthetic/camera.rs"]
mod camera;
use camera::{fujifilm, sony};

/// A Sony 24-70 mm at 24 mm, a 70-200 mm at 200 mm and a 100-400 mm at 400 mm.
const WIDE: [i16; 16] =
    [13, 0, -23, -52, -92, -137, -192, -248, -307, -363, -419, -464, -501, -519, -521, -489];
const LONG: [i16; 16] = [0, 2, 7, 18, 32, 52, 75, 102, 135, 173, 214, 261, 313, 370, 431, 500];
const DARK: [i16; 16] =
    [0, 0, 224, 704, 1360, 2144, 2976, 3856, 4784, 5712, 6624, 7504, 8368, 9200, 9968, 10656];
/// The distances of a Fujifilm camera.
const AT: [f64; 9] =
    [0.353_521, 0.5, 0.612_676, 0.707_042, 0.790_845, 0.866_197, 0.935_211, 1.0, 1.060_563];

fn counted(numbers: &[i16]) -> Vec<i16> {
    [&[numbers.len() as i16], numbers].concat()
}

fn fractions(numbers: impl IntoIterator<Item = f64>) -> Vec<[i32; 2]> {
    numbers.into_iter().map(|v| [(v * 1e6).round() as i32, 1_000_000]).collect()
}

fn with_distances(value: impl Fn(f64) -> f64) -> Vec<[i32; 2]> {
    fractions([1.0].into_iter().chain(AT).chain(AT.map(value)))
}

/// How far the curve is off, in pixels of a photo with 24 megapixels, if its size is chosen best.
fn off(curve: &[f64; 3], truth: impl Fn(f64) -> f64) -> f64 {
    let all = || (1..=100).map(|i| f64::from(i) / 100.0);
    let size = all().map(|r| truth(r) * bent(curve, r)).sum::<f64>()
        / all().map(|r| bent(curve, r).powi(2)).sum::<f64>();
    all().map(|r| (size * bent(curve, r) - truth(r)).abs() * 3606.0).fold(0.0, f64::max)
}

#[test]
fn the_numbers_of_a_sony_become_curves() {
    for numbers in [WIDE, LONG] {
        for is_little in [true, false] {
            let file = sony(&counted(&numbers), &counted(&DARK), is_little);
            let notes = read(&file).expect("notes");
            let curves = notes.curves();
            // What the formula says, without anything of Folium's.
            let truth = |r: f64| {
                let place = (r * 15.0 - 0.5).clamp(0.0, 15.0);
                let (i, share) = ((place as usize).min(14), place - place.floor());
                let share = if place >= 15.0 { 1.0 } else { share };
                let v = f64::from(numbers[i]) * (1.0 - share) + f64::from(numbers[i + 1]) * share;
                r * (1.0 + v / 16384.0)
            };
            let error = off(&curves.bending.expect("bending"), truth);
            assert!(error < 1.0, "{error} pixels");
            let corner = light(&curves.corners.expect("corners"), 1.0);
            let last = (0.5 - (10316.0_f64 / 8192.0 - 1.0).exp2()).exp2();
            assert!((corner - last).abs() < 0.02, "{corner}, not {last}");
        }
    }
}

/// Fujifilm says where a place of the file belongs, and the curve says where a place of the picture comes from.
#[test]
fn the_numbers_of_a_fujifilm_are_turned_around() {
    let barrel = |from: f64| 1.0 - 0.0427 * from * from;
    let file = fujifilm(
        &with_distances(|r| (barrel(r) - 1.0) * 100.0),
        &with_distances(|r| 100.0 - 40.0 * r * r),
        0,
    );
    let curves = read(&file).expect("notes").curves();
    // A place of the file at `from` belongs at `from / barrel(from)`. Found again by halving.
    let truth = |to: f64| {
        let (mut low, mut high) = (0.0, 1.2);
        for _ in 0..60 {
            let middle = (low + high) / 2.0;
            if middle / barrel(middle) < to { low = middle } else { high = middle }
        }
        low
    };
    let curve = curves.bending.expect("bending");
    assert!(off(&curve, truth) < 2.0, "{} pixels", off(&curve, truth));
    // Read the other way around it would be off by more than that.
    let wrong = |r: f64| r * barrel(r);
    assert!(off(&curve, wrong) > 3.0, "{} pixels", off(&curve, wrong));
    let corner = light(&curves.corners.expect("corners"), 1.0);
    assert!((corner - 0.6).abs() < 0.02, "{corner}");
}

#[test]
fn a_part_of_the_sensor_gives_nothing() {
    let numbers = with_distances(|r| -4.0 * r * r);
    assert!(read(&fujifilm(&numbers, &numbers, 0)).is_some());
    assert!(read(&fujifilm(&numbers, &numbers, 2)).is_none());
}

#[test]
fn what_makes_no_sense_gives_no_curve() {
    let none = Curves::default();
    let of = |bending: Vec<i16>| Notes::Sony { bending, corners: Vec::new() }.curves();
    assert_eq!(of(Vec::new()), none);
    assert_eq!(of(vec![16]), none);
    assert_eq!(of(vec![16, 1, 2, 3]), none);
    assert_eq!(of(vec![-4, 1, 2, 3, 4]), none);
    assert_eq!(of(counted(&[i16::MAX; 16])), none);
    assert_eq!(of(counted(&[0, 5000, -5000, 5000, -5000, 5000, -5000, 5000])), none);
    let of = |bending: Vec<[i32; 2]>| Notes::Fujifilm { bending, corners: Vec::new() }.curves();
    let good = with_distances(|r| -4.0 * r * r);
    assert!(of(good.clone()).bending.is_some());
    let but = |i: usize, v: [i32; 2]| {
        let mut numbers = good.clone();
        numbers[i] = v;
        of(numbers)
    };
    assert_eq!(but(4, [1, 0]), none);
    assert_eq!(but(4, [i32::MIN, 1]), none);
    assert_eq!(but(9, [9, 1]), none);
    assert_eq!(but(15, [i32::MAX, 1]), none);
    assert_eq!(of(good[..18].to_vec()), none);
    let fold = Curves { bending: Some([-0.9, 0.0, 0.0]), corners: Some([-1.0, 0.0, 0.0]) };
    assert_eq!(fold.sound(), none);
    let odd = Curves { bending: Some([f64::NAN; 3]), corners: Some([f64::INFINITY; 3]) };
    assert_eq!(odd.sound(), none);
}

/// A damaged file never stops the reader, wherever the damage is.
#[test]
fn a_damaged_file_stops_nothing() {
    let numbers = with_distances(|r| -4.0 * r * r);
    let files = [
        sony(&counted(&WIDE), &counted(&DARK), true),
        sony(&counted(&WIDE), &counted(&DARK), false),
        fujifilm(&numbers, &numbers, 0),
    ];
    for file in files {
        for at in 0..file.len() {
            for value in [0, 1, 0x7f, 0xff] {
                let mut file = file.clone();
                file[at] = value;
                let _ = (read(&file).map(|n| n.curves()), says(&file));
            }
            let _ = (read(&file[..at]), says(&file[..at]));
        }
    }
    for file in [&b""[..], b"II*\0", b"MM\0*\xff\xff\xff\xff", b"FUJIFILM", b"\xff\xd8\xff"] {
        assert!(read(file).is_none());
    }
}

#[test]
fn a_camera_says_what_it_corrected_itself() {
    assert_eq!(says(&sony(&counted(&WIDE), &counted(&DARK), true)), Some((true, false)));
    assert_eq!(between(&[(0.5, 2.0), (1.0, 4.0)], 0.75), 3.0);
}

#[path = "../examples/lens/measure.rs"]
mod measure;

/// The trial on real files measures how far a lens bends. Here it has to find a bend that is known.
#[test]
fn the_measuring_finds_a_bend_that_is_known() {
    let (w, h) = (900_usize, 600_usize);
    // Spots that look different everywhere, as a smooth function of the place.
    let scene = |x: f64, y: f64| {
        let wave = |a: f64, b: f64, c: f64| (x * a + y * b + c + (x * b * 0.7).sin() * 2.0).sin();
        128.0 + 30.0 * (wave(0.31, 0.17, 0.0) + wave(-0.15, 0.43, 1.0) + wave(0.081, -0.113, 2.0))
    };
    let corner = (w as f64).hypot(h as f64) / 2.0;
    let of = |place: &dyn Fn(f64) -> f64| {
        let light = (0..w * h).map(|at| {
            let (x, y) = ((at % w) as f64 - w as f64 / 2.0, (at / w) as f64 - h as f64 / 2.0);
            let r = (x.hypot(y) / corner).max(1e-9);
            (scene(x * place(r) / r, y * place(r) / r)) as f32
        });
        measure::Grey { width: w, height: h, light: light.collect() }
    };
    // The camera's picture is straight and a little larger. In the other one the lens has pulled things in.
    let curve = [-0.05, 0.01, 0.0];
    let back = |from: f64| (0..30).fold(from, |to, _| to - (bent(&curve, to) - from));
    let (camera, plain) = (of(&|r| r / 1.02), of(&back));
    let found = measure::places(&camera, &plain);
    assert!(found.len() > 200, "{} places", found.len());
    let (off, size) = measure::error(&found, |r| bent(&curve, r));
    let (without, _) = measure::error(&found, |r| r);
    assert!(off * 3606.0 < 1.5, "{} pixels", off * 3606.0);
    assert!(without * 3606.0 > 8.0, "{} pixels", without * 3606.0);
    assert!((size - 1.02).abs() < 0.002, "{size}");
}

#[path = "../examples/lens/look.rs"]
mod look;

/// The whole trial, on a photo that no camera made: a sensor behind a lens that pulls things in, and the JPEG
/// that the camera straightened.
#[test]
fn the_trial_tells_right_numbers_from_wrong_ones() {
    let (w, h) = (1000_usize, 750_usize);
    let corner = (w as f64).hypot(h as f64) / 2.0;
    let scene = |x: f64, y: f64| {
        let wave = |a: f64, b: f64, c: f64| (x * a + y * b + c + (x * b * 0.7).sin() * 2.0).sin();
        0.3 + 0.07 * (wave(0.31, 0.17, 0.0) + wave(-0.15, 0.43, 1.0) + wave(0.081, -0.113, 2.0))
    };
    let barrel = |from: f64| 1.0 - 0.0427 * from * from;
    let seen = |at: usize, place: &dyn Fn(f64) -> f64| {
        let (x, y) = ((at % w) as f64 - w as f64 / 2.0, (at / w) as f64 - h as f64 / 2.0);
        let share = place((x.hypot(y) / corner).max(1e-9));
        scene(x * share, y * share)
    };
    // This camera does not use 144 columns on the right, 4 rows above and 2 below.
    let wide = w + 144;
    let mut sensor = vec![1024_u16; wide * (h + 6)];
    for at in 0..w * h {
        let light = 1024.0 + 12_000.0 * seen(at, &|r| 1.0 / barrel(r));
        sensor[(at / w + 4) * wide + at % w] = light as u16;
    }
    let light = (0..w * h).map(|at| (255.0 * seen(at, &|_| 0.97).powf(1.0 / 2.2)) as u8);
    let mut jpeg = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 92)
        .encode(&light.collect::<Vec<_>>(), w as u32, h as u32, image::ExtendedColorType::L8)
        .unwrap();
    let corners = with_distances(|_| 100.0);
    let say = |share: f64| {
        let numbers = with_distances(|r| share * (barrel(r) - 1.0) * 100.0);
        let file = camera::fujifilm_photo(wide, &sensor, &jpeg, &numbers, &corners);
        look::look(&file).unwrap()
    };
    let (right, wrong) = (say(1.0), say(-1.0));
    println!("{}\n{}", right.text, wrong.text);
    assert!(right.without > 8.0, "{}", right.text);
    assert!(right.with.expect("a curve") < 3.0, "{}", right.text);
    assert!(wrong.with.expect("a curve") > right.without, "{}", wrong.text);
}
