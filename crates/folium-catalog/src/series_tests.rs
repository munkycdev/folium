//! Series of shots (ADR 042), with made up pictures.

use crate::browse::kind_bit;
use crate::colours::measure;
use crate::series::likeness;
use crate::{InSeries, SqliteCatalog};
use folium_domain::MediaKind;
use rusqlite::params;

const WIDTH: usize = 96;
const HEIGHT: usize = 64;

/// A scene of soft hills of light. Every seed gives another one.
fn scene(seed: u32, shift: f64, light: f64) -> Vec<u8> {
    // Numbers without a pattern, always the same for a seed.
    let mut state = seed;
    let mut part = || {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        f64::from(state >> 8) / f64::from(1 << 24)
    };
    for _ in 0..20 {
        part();
    }
    let hills: Vec<[f64; 3]> = (0..60).map(|_| [part() * 110.0, part() * 64.0, part()]).collect();
    let mut pixels = Vec::new();
    for y in 0..HEIGHT {
        for x in 0..WIDTH {
            let (x, y) = (x as f64 + shift, y as f64);
            let of = |[a, b, high]: &[f64; 3]| {
                high * (-((x - a).powi(2) + (y - b).powi(2)) / 120.0).exp()
            };
            let value = (hills.iter().map(of).sum::<f64>() * 50.0 * light + 20.0).min(255.0) as u8;
            pixels.extend([value, value, value, 255]);
        }
    }
    pixels
}

struct Library(SqliteCatalog);

impl Library {
    fn new() -> Self {
        Self(SqliteCatalog::in_memory().unwrap())
    }

    fn add(&mut self, name: &str, taken: &str, pixels: &[u8]) -> i64 {
        self.add_by("Camera", name, taken, pixels)
    }

    fn add_by(&mut self, camera: &str, name: &str, taken: &str, pixels: &[u8]) -> i64 {
        let kind = kind_bit(MediaKind::of(name));
        let taken = if taken.len() == 8 { format!("2026-05-02T{taken}") } else { taken.into() };
        let db = &self.0.db;
        db.execute("INSERT INTO captures (captured, kinds) VALUES (?1, ?2)", params![taken, kind])
            .unwrap();
        let photo = db.last_insert_rowid();
        db.execute(
            "INSERT INTO assets (sha256, size, capture_id, name, kind, camera)
             VALUES (?1, 1, ?1, ?2, ?3, nullif(?4, ''))",
            params![photo, name, kind, camera],
        )
        .unwrap();
        db.execute("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)", params![photo, name])
            .unwrap();
        self.0.store_colours(&[(photo, measure(pixels, WIDTH))]).unwrap();
        photo
    }

    fn series(&self, photo: i64) -> Vec<i64> {
        self.0.series_of(photo).unwrap()
    }
}

#[test]
fn a_burst_is_a_series_and_other_scenes_are_not() {
    let mut library = Library::new();
    let burst: Vec<i64> = (0..6)
        .map(|n| {
            let (name, taken) = (format!("DCIM/A{n}.ARW"), format!("10:00:0{}", n / 3));
            library.add(&name, &taken, &scene(1, f64::from(n) * 1.5, 1.0))
        })
        .collect();
    let other = library.add("DCIM/A6.ARW", "10:00:03", &scene(2, 0.0, 1.0));
    let again = library.add("DCIM/A7.ARW", "10:00:04", &scene(3, 0.0, 1.0));
    for photo in &burst {
        assert_eq!(library.series(*photo), burst);
    }
    assert_eq!(library.series(other), [0; 0]);
    let found = library.0.in_series(["2026-05-02"]).unwrap();
    assert_eq!(found.len(), 6);
    assert_eq!(found[&burst[2]], InSeries { place: 3, of: 6 });
    assert!(!found.contains_key(&again));
    assert!(library.0.in_series(["2026-05-04", "not a day", ""]).unwrap().is_empty());
}

#[test]
fn a_bracket_is_a_series() {
    let mut library = Library::new();
    let shots: Vec<i64> = [1.0, 0.5, 1.8]
        .iter()
        .zip(1..)
        .map(|(light, n)| library.add(&format!("B{n}.ARW"), "10:00:00", &scene(4, 0.0, *light)))
        .collect();
    assert_eq!(library.series(shots[0]), shots);
}

#[test]
fn the_longer_the_pause_the_more_alike_they_have_to_be() {
    let moved = |pause: [&str; 3], shift: f64| {
        let mut library = Library::new();
        let photos: Vec<i64> = (0..3)
            .map(|n| library.add(&format!("C{n}.JPG"), pause[n], &scene(5, n as f64 * shift, 1.0)))
            .collect();
        library.series(photos[1]).len()
    };
    let (burst, slow) =
        (["10:00:00", "10:00:01", "10:00:02"], ["10:00:00", "10:01:00", "10:02:00"]);
    assert_eq!((moved(burst, 4.0), moved(slow, 4.0)), (3, 0));
    assert_eq!((moved(slow, 0.0), moved(["10:00:00", "10:02:01", "10:04:02"], 0.0)), (3, 0));
}

#[test]
fn files_of_one_shot_are_no_series() {
    let mut library = Library::new();
    let picture = scene(6, 0.0, 1.0);
    let first = library.add("one/D1.ARW", "10:00:00", &picture);
    library.add("two/d1.jpg", "10:00:00", &picture);
    library.add("exports/D1.JPG", "10:00:00", &picture);
    library.add("D2.ARW", "10:00:01", &picture);
    assert_eq!(library.series(first), [0; 0]);
    library.add("D3.ARW", "10:00:02", &picture);
    assert_eq!(library.series(first).len(), 5);
}

#[test]
fn only_by_one_camera_with_a_time_and_across_midnight() {
    let mut library = Library::new();
    let picture = scene(7, 0.0, 1.0);
    let late = ["2026-05-02T23:59:59", "2026-05-03T00:00:00", "2026-05-03T00:00:01"];
    let night: Vec<i64> =
        late.iter().map(|taken| library.add(&format!("E{taken}.JPG"), taken, &picture)).collect();
    let second = library.add_by("Other", "F1.JPG", late[1], &picture);
    let unknown = library.add_by("", "F2.JPG", late[1], &picture);
    let day = library.add("F3.JPG", "2026-05-03", &picture);
    let video = library.add("F4.MP4", late[1], &picture);
    for photo in [second, unknown, day, video] {
        assert_eq!(library.series(photo), [0; 0]);
    }
    for (photo, on) in night.iter().zip(late) {
        assert_eq!(library.series(*photo), night);
        assert_eq!(library.0.in_series([on]).unwrap()[photo].of, 3);
    }
}

#[test]
fn a_joined_pair_counts_once_and_a_departed_photo_not() {
    let mut library = Library::new();
    let shots: Vec<i64> = (0..4)
        .map(|n| library.add(&format!("G{n}.JPG"), &format!("10:00:0{n}"), &scene(8, 0.0, 1.0)))
        .collect();
    let raw = library.add("G1.ARW", "10:00:01", &scene(9, 0.0, 1.0));
    assert_eq!(library.series(raw), [0; 0]);
    library
        .0
        .db
        .execute("UPDATE captures SET lead_id = ?1 WHERE id = ?2", [shots[1], raw])
        .unwrap();
    assert_eq!(library.series(shots[1]), shots);
    library.0.db.execute("UPDATE captures SET departed = 1 WHERE id = ?1", [shots[3]]).unwrap();
    assert_eq!(library.series(shots[0]), shots[..3]);
    library.0.db.execute("UPDATE captures SET departed = 1 WHERE id = ?1", [shots[2]]).unwrap();
    assert_eq!(library.series(shots[0]), [0; 0]);
}

#[test]
fn a_picture_without_enough_pixels_has_no_answers() {
    assert_eq!(likeness(&[9; 8 * 20 * 4], 8), None);
    assert_eq!(likeness(&[9; 8 * 20 * 4], 20), None);
    assert_eq!(likeness(&[9; 81 * 4], 0), None);
    // Even light and a little noise say nothing.
    assert_eq!(likeness(&[9; 81 * 4], 9), Some([0; 16]));
    let noise: Vec<u8> = (0..81).flat_map(|n| [9 + n % 2; 4]).collect();
    assert_eq!(likeness(&noise, 9), Some([0; 16]));
}
