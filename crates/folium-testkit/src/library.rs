//! A synthetic drive that already holds a small photo library.
//!
//! The pictures are computed hills, and the camera data is made up. The files
//! are small but real enough to decode, so the app can be tried end to end.

/// A file on the drive: its path and its bytes.
pub type DriveFile = (String, Vec<u8>);

/// Number 3 is upright and number 8 is wide.
const SCENES: [&[u8]; 12] = [
    include_bytes!("scenes/00.jpg"),
    include_bytes!("scenes/01.jpg"),
    include_bytes!("scenes/02.jpg"),
    include_bytes!("scenes/03.jpg"),
    include_bytes!("scenes/04.jpg"),
    include_bytes!("scenes/05.jpg"),
    include_bytes!("scenes/06.jpg"),
    include_bytes!("scenes/07.jpg"),
    include_bytes!("scenes/08.jpg"),
    include_bytes!("scenes/09.jpg"),
    include_bytes!("scenes/10.jpg"),
    include_bytes!("scenes/11.jpg"),
];
/// A RAW file with a grey ramp. `develop/tests/synthetic` has written it.
pub const RAMP: &[u8] = include_bytes!("scenes/ramp.dng");
/// The picture that a camera has put inside a RAW file, with half as many pixels each way and in orange.
pub const STAMP: &[u8] = include_bytes!("scenes/stamp.jpg");
const LIVE: &[u8] = include_bytes!("../../folium-domain/src/fixtures/live.jpg");
const CLIP: &[u8] = include_bytes!("scenes/clip.mov");
const CLIP_TIME: &[u8] = b"2026-12-20T09:30:00";

/// Days with the number of captures on each.
const DAYS: [(&str, u32); 9] = [
    ("2025-08-17", 4),
    ("2025-09-14", 3),
    ("2025-10-08", 7),
    ("2025-10-09", 11),
    ("2025-10-10", 12),
    ("2025-10-11", 6),
    ("2026-05-02", 9),
    ("2026-07-19", 14),
    ("2026-12-20", 5),
];

/// Earlier days, for looking back: the first number, the day, the hour and the
/// number of captures. Those from 5100 on are long exposures, and the others were
/// taken with another lens.
const EARLIER: [(u32, &str, u32, u32); 4] = [
    (5001, "2023-12-19", 10, 4),
    (5011, "2024-12-22", 11, 3),
    (5021, "2025-12-21", 9, 5),
    (5101, "2024-08-12", 23, 6),
];

/// Where the photos from a number to another were taken, in degrees north and east. Around the
/// Olympic Peninsula as in the mockup, and a few places far from it. One is in the open sea,
/// where nothing has a name. Two are in a town and just outside of it, so both have the town's
/// position.
const SPOTS: [(u32, u32, f64, f64); 15] = [
    (6001, 6004, 49.31, -123.08),
    (6005, 6005, 46.972, -124.156),
    (6006, 6007, 46.96, -124.202),
    (6008, 6014, 48.057, -123.81),
    (6015, 6025, 47.951, -123.816),
    (6026, 6030, 47.86, -123.934),
    (6031, 6043, 47.921, -124.638),
    (6044, 6052, 48.057, -123.81),
    (6053, 6066, 47.933, -123.41),
    (5001, 5004, 48.8566, 2.3522),
    (5021, 5025, -16.8, 179.98),
    (5101, 5103, -25.3444, 131.0369),
    (5104, 5106, -40.0, -120.0),
    (5201, 5218, 47.61, -122.33),
    (5301, 5311, 47.933, -123.41),
];

/// Where a photo of the library was taken. One in seven does not say it, and nor do whole days.
fn spot(number: u32) -> Option<(f64, f64)> {
    let near = |from: f64| from + f64::from(number % 5) * 0.0004;
    let found = SPOTS.iter().find(|(first, last, ..)| (*first..=*last).contains(&number))?;
    (number % 7 != 3).then(|| (near(found.2), near(found.3)))
}

/// The library. One in five photos has a RAW only, one in five a JPEG only, and
/// the rest have both. Two scans have no capture date.
pub fn sample_library() -> Vec<DriveFile> {
    let mut files = Vec::new();
    let mut number = 6000;
    for (day, count) in DAYS {
        let folder = format!("{}/{day}", &day[..4]);
        for index in 0..count {
            number += 1;
            let minute = index * 17;
            let time = format!("{day}T{:02}:{:02}:{:02}", 7 + minute / 60, minute % 60, index);
            if number % 13 == 0 {
                files.push((format!("{folder}/IMG_{number}.MOV"), clip(&time)));
                continue;
            }
            let jpeg = photo(number, Some(&time));
            if number % 5 != 0 {
                files.push((format!("{folder}/DSCF{number}.RAF"), raf(&jpeg)));
            }
            if number % 5 != 1 {
                files.push((format!("{folder}/DSCF{number}.JPG"), jpeg));
            }
        }
    }
    for (first, day, hour, count) in EARLIER {
        for index in 0..count {
            let time = format!("{day}T{hour:02}:{:02}:00", index * 7);
            let name = format!("{}/{day}/DSCF{}.JPG", &day[..4], first + index);
            files.push((name, photo(first + index, Some(&time))));
        }
    }
    // An export beside the camera's own pair. Three files with one name are a question.
    let mut export = files.iter().find(|file| file.0.ends_with("DSCF6069.JPG")).cloned();
    if let Some((name, bytes)) = &mut export {
        *name = name.replace(".JPG", ".JPEG");
        bytes.extend(b"exported");
    }
    files.extend(export);
    files.push(("Scans/Harbour 1987.jpg".into(), photo(7001, None)));
    files.push(("Scans/Harbour 1988.jpg".into(), photo(7002, None)));
    files.push(("Scans/notes.txt".into(), b"Scanned from slides.".to_vec()));
    files
}

/// Photos at home in Seattle, two a month, and a day in the mountains. Only with these does the
/// library say what a trip is away from.
#[must_use]
pub fn home_photos() -> Vec<DriveFile> {
    const MONTHS: [&str; 9] = [
        "2025-05", "2025-06", "2025-07", "2025-11", "2026-01", "2026-02", "2026-03", "2026-09",
        "2026-11",
    ];
    let at_home = MONTHS.iter().zip((5201..).step_by(2));
    let at_home = at_home.flat_map(|(month, first)| {
        [first, first + 1].map(|number| (number, format!("{month}-10T17:{:02}:00", number % 60)))
    });
    let away = (5301..=5311).map(|number| (number, format!("2025-11-22T10:{:02}:00", number % 60)));
    at_home
        .chain(away)
        .map(|(number, time)| {
            (format!("{}/{}/DSCF{number}.JPG", &time[..4], &time[..10]), photo(number, Some(&time)))
        })
        .collect()
}

/// Six photos of one scene within two seconds, the second also as a RAW file, and another scene
/// right after them.
#[must_use]
pub fn series_photos() -> Vec<DriveFile> {
    let mut files = Vec::new();
    for number in 5401..=5407 {
        let time = format!("2026-12-28T10:00:{:02}", (number - 5401) / 3);
        let jpeg = photo_of(if number < 5407 { 2 } else { 5 }, number, Some(&time));
        let name = format!("2026/2026-12-28/DSCF{number}");
        if number == 5402 {
            files.push((format!("{name}.RAF"), raf(&jpeg)));
        }
        files.push((format!("{name}.JPG"), jpeg));
    }
    files
}

/// What an untidy drive has besides the library, with the date of each file on the drive. There
/// are older copies of two photos, a newer one of a third, one with settings beside it, photos
/// without a date, and a folder of the name that Folium uses for duplicates.
pub fn untidy_files() -> Vec<(String, Vec<u8>, i64)> {
    const DAY: i64 = 86_400;
    let library = sample_library();
    let copy = |name: &str| {
        let found = library.iter().find(|file| file.0.ends_with(name));
        found.expect("a file of the library").1.clone()
    };
    let old = |days: i64| crate::synthetic::MODIFIED - days * DAY;
    let mut files = Vec::new();
    for name in ["DSCF6002.RAF", "DSCF6002.JPG", "DSCF6003.RAF", "DSCF6003.JPG"] {
        files.push((format!("Old laptop/Pictures/{name}"), copy(name), old(300)));
    }
    files.push(("Phone backup/DSCF6004.JPG".into(), copy("DSCF6004.JPG"), old(-1)));
    files.push(("Phone backup/DSCF6007.JPG".into(), copy("DSCF6007.JPG"), old(-1)));
    files.push(("Phone backup/DSCF6007.xmp".into(), b"<x:xmpmeta/>".to_vec(), old(-1)));
    for (number, name) in
        [(7101, "IMG_20190704_153012.jpg"), (7102, "IMG-20190705-WA0001.jpg"), (7103, "Lake.jpg")]
    {
        files.push((format!("Undated/{name}"), photo(number, None), old(2)));
    }
    files.push(("Duplicates/From before/Pier.jpg".into(), photo(7104, None), old(900)));
    files
}

/// A camera card with two days of a trip: eleven photos, one of them without a JPEG, a video
/// and a file that no camera made. The card has no list of capture dates.
pub fn trip_card() -> Vec<DriveFile> {
    let mut files = Vec::new();
    for index in 0..12 {
        let number = 8001 + index;
        let (day, hour) = if index < 7 { ("2026-12-24", 8 + index) } else { ("2026-12-25", index) };
        let time = format!("{day}T{hour:02}:12:00");
        if index == 9 {
            files.push((format!("DCIM/100_FUJI/DSCF{number}.MOV"), clip(&time)));
            continue;
        }
        let jpeg = photo(number, Some(&time));
        files.push((format!("DCIM/100_FUJI/DSCF{number}.RAF"), raf(&jpeg)));
        if index != 4 {
            files.push((format!("DCIM/100_FUJI/DSCF{number}.JPG"), jpeg));
        }
    }
    files.push(("DCIM/100_FUJI/SPOT.GPX".into(), b"<gpx>synthetic</gpx>".to_vec()));
    files
}

/// The card of the trip with a photo that has no date, one that was taken before those with a
/// lower number, and settings that belong to a photo.
pub fn mixed_card() -> Vec<DriveFile> {
    let mut files = trip_card();
    files.push(("DCIM/100_FUJI/DSCF8003.XMP".into(), b"<x:xmpmeta/>".to_vec()));
    files.push(("DCIM/100_FUJI/DSCF8020.JPG".into(), photo(8020, None)));
    files.push(("DCIM/100_FUJI/DSCF8021.JPG".into(), photo(8021, Some("2026-12-25T06:12:00"))));
    files
}

/// The first photo on that card once the camera has emptied it.
pub fn photo_after_the_trip() -> DriveFile {
    ("DCIM/100_FUJI/DSCF8101.JPG".into(), photo(8101, Some("2026-12-26T10:12:00")))
}

/// A Live Photo as an iPhone makes it. Both files carry one identifier, and the motion has sound.
pub fn live_photo() -> [DriveFile; 2] {
    let scene = SCENES[5];
    // The second block of the fixture says when it was taken and holds the identifier.
    let end = 22 + usize::from(u16::from_be_bytes([LIVE[22], LIVE[23]]));
    let still = [&scene[..2], &LIVE[20..end], &scene[2..]].concat();
    [
        ("2026/2026-12-20/IMG_7001.JPG".into(), still),
        ("2026/2026-12-20/IMG_7001.MOV".into(), include_bytes!("scenes/live.mov").to_vec()),
    ]
}

pub(crate) fn clip(time: &str) -> Vec<u8> {
    let mut bytes = CLIP.to_vec();
    let at = bytes.windows(CLIP_TIME.len()).position(|w| w == CLIP_TIME).expect("fixture date");
    bytes[at..at + CLIP_TIME.len()].copy_from_slice(time.as_bytes());
    bytes
}

/// A JPEG with camera data. The number picks the scene and settings, and makes
/// the content unique.
pub(crate) fn photo(number: u32, time: Option<&str>) -> Vec<u8> {
    photo_of(number, number, time)
}

fn photo_of(scene: u32, number: u32, time: Option<&str>) -> Vec<u8> {
    let scene = SCENES[scene as usize % SCENES.len()];
    let mut out = scene[..2].to_vec();
    if let Some(time) = time {
        let exif = exif(number, time);
        out.extend([0xFF, 0xE1]);
        out.extend(length(exif.len() + 2));
        out.extend(exif);
    }
    let comment = format!("synthetic {number}");
    out.extend([0xFF, 0xFE]);
    out.extend(length(comment.len() + 2));
    out.extend(comment.bytes());
    out.extend(&scene[2..]);
    out
}

fn length(bytes: usize) -> [u8; 2] {
    u16::try_from(bytes).expect("a short segment").to_be_bytes()
}

/// A RAW file that can be developed, and a JPEG of the same photo that looks different.
#[must_use]
pub fn raw_pair() -> [DriveFile; 2] {
    const TIME: &str = "2026-12-21T12:00:00";
    // The ramp says neither when it was taken nor by the camera of the others.
    let mut raw = RAMP.to_vec();
    for (old, new) in [(&b"Synthetic\0"[..], &b"FUJIFILM\0\0"[..]), (b"Ramp\0", b"X-T5\0")] {
        let at = raw.windows(old.len()).position(|w| w == old).expect("the camera of the ramp");
        raw[at..at + old.len()].copy_from_slice(new);
    }
    let word = |bytes: &[u8], at: usize| {
        u32::from_le_bytes(bytes[at..at + 4].try_into().expect("four bytes"))
    };
    let pointer = raw.windows(4).position(|w| w == [0x69, 0x87, 4, 0]).expect("its details") + 8;
    let old = word(&raw, pointer) as usize;
    let count = u16::from_le_bytes([raw[old], raw[old + 1]]);
    let entries = raw[old + 2..old + 2 + 12 * usize::from(count)].to_vec();
    let at = u32::try_from(raw.len()).expect("a small file");
    raw[pointer..pointer + 4].copy_from_slice(&at.to_le_bytes());
    // The tags of a directory go up, and all that the ramp has are smaller.
    raw.extend((count + 1).to_le_bytes());
    raw.extend(&entries);
    raw.extend([0x03, 0x90, 2, 0, 20, 0, 0, 0]);
    raw.extend((at + 2 + 12 * u32::from(count + 1) + 4).to_le_bytes());
    raw.extend([0; 4]);
    raw.extend(TIME.replace('-', ":").replace('T', " ").bytes());
    raw.push(0);
    let folder = "2026/2026-12-21/DSCF6080";
    [(format!("{folder}.DNG"), raw), (format!("{folder}.JPG"), photo(6081, Some(TIME)))]
}

/// A header like a RAF file's, around the JPEG that such a file carries.
fn raf(jpeg: &[u8]) -> Vec<u8> {
    let mut out = b"FUJIFILMCCD-RAW synthetic, no sensor data".to_vec();
    out.resize(84, 0);
    out.extend(148_u32.to_be_bytes());
    out.extend(u32::try_from(jpeg.len()).expect("a small picture").to_be_bytes());
    out.resize(148, 0);
    out.extend(jpeg);
    out
}

fn exif(number: u32, time: &str) -> Vec<u8> {
    let taken = format!("{}\0", time.replace('-', ":").replace('T', " "));
    let short = |n: u32| [&(n as u16).to_be_bytes()[..], &[0, 0]].concat();
    let ratio = |a: u32, b: u32| [a.to_be_bytes(), b.to_be_bytes()].concat();
    let shutter = [60, 125, 250, 500, 1000][number as usize % 5];
    let exposure = if (5100..6000).contains(&number) { ratio(8, 1) } else { ratio(1, shutter) };
    let lens: &[u8] = if (5000..5100).contains(&number) {
        b"XF90mmF2 R LM WR\0"
    } else {
        b"XF16-55mmF2.8 R LM WR\0"
    };
    let details = [
        (0x829A, 5, exposure),
        (0x829D, 5, ratio([28, 40, 56, 80][number as usize % 4], 10)),
        (0x8827, 3, short([125, 200, 400, 1600][number as usize % 4])),
        (0x9003, 2, taken.into_bytes()),
        (0x920A, 5, ratio([160, 230, 350, 550][number as usize % 4], 10)),
        (0xA434, 2, lens.to_vec()),
    ];
    let place = spot(number).map(|(latitude, longitude)| {
        let angle = |degrees: f64| {
            let parts = (degrees.abs() * 1e6).round() as u32;
            [ratio(parts, 1_000_000), ratio(0, 1), ratio(0, 1)].concat()
        };
        let side = |degrees: f64, sides: [&[u8]; 2]| sides[usize::from(degrees < 0.0)].to_vec();
        [
            (1, 2, side(latitude, [b"N\0", b"S\0"])),
            (2, 5, angle(latitude)),
            (3, 2, side(longitude, [b"E\0", b"W\0"])),
            (4, 5, angle(longitude)),
        ]
    });
    let camera = vec![(0x010F, 2, b"FUJIFILM\0".to_vec()), (0x0110, 2, b"X-T5\0".to_vec())];
    let mut pointers = vec![(0x8769, 0)];
    pointers.extend(place.as_ref().map(|_| (0x8825, 0)));
    // The first directory is followed by its text, then by the others.
    let second = 8 + directory(&camera, 8, &pointers).len() as u32;
    let details = directory(&details, second, &[]);
    pointers[0].1 = second;
    if let Some(third) = pointers.get_mut(1) {
        third.1 = second + details.len() as u32;
    }
    let mut out = b"Exif\0\0MM\0*\0\0\0\x08".to_vec();
    out.extend(directory(&camera, 8, &pointers));
    out.extend(details);
    if let Some(place) = place {
        out.extend(directory(&place, pointers[1].1, &[]));
    }
    out
}

/// One TIFF directory at `at`, with its long values behind it. `others` are the tags and places
/// of the directories that belong to it.
fn directory(entries: &[(u16, u16, Vec<u8>)], at: u32, others: &[(u16, u32)]) -> Vec<u8> {
    let count = entries.len() + others.len();
    let mut head = length(count).to_vec();
    let mut tail = Vec::<u8>::new();
    let values = at + 2 + 12 * count as u32 + 4;
    for (tag, kind, value) in entries {
        let unit = [0, 1, 1, 2, 4, 8][usize::from(*kind)];
        // A short is padded to the four bytes of its field.
        let items = if *kind == 3 { 1 } else { value.len() as u32 / unit };
        head.extend(tag.to_be_bytes());
        head.extend(kind.to_be_bytes());
        head.extend(items.to_be_bytes());
        if value.len() <= 4 {
            head.extend(value);
            head.resize(head.len() + 4 - value.len(), 0);
        } else {
            head.extend((values + tail.len() as u32).to_be_bytes());
            tail.extend(value);
        }
    }
    for (tag, offset) in others {
        head.extend(tag.to_be_bytes());
        head.extend([0, 4, 0, 0, 0, 1]);
        head.extend(offset.to_be_bytes());
    }
    head.extend([0; 4]);
    head.extend(tail);
    head
}

#[cfg(test)]
mod tests {
    use super::*;
    use folium_domain::{Located, MediaFacts, read_facts};

    fn facts(bytes: &[u8]) -> MediaFacts {
        read_facts(bytes.len() as u64, |offset, buffer: &mut [u8]| {
            let rest = &bytes[bytes.len().min(offset as usize)..];
            let count = rest.len().min(buffer.len());
            buffer[..count].copy_from_slice(&rest[..count]);
            Ok::<_, ()>(count)
        })
        .unwrap()
    }

    #[test]
    fn some_photos_of_the_library_say_where_they_were_taken() {
        let place = |number, time| match facts(&photo(number, Some(time))).located {
            Located::At(position) => Some(position.degrees()),
            Located::Nowhere => None,
            Located::Unclear => panic!("{number} can be read"),
        };
        assert_eq!(place(6040, "2025-10-11T07:00:00"), Some((47.921, -124.638)));
        assert_eq!(place(6005, "2025-09-14T07:00:00"), Some((46.972, -124.156)));
        assert_eq!(place(6009, "2025-10-08T07:17:00"), None, "one in seven does not say it");
        assert_eq!(place(6070, "2026-12-20T07:00:00"), None);
        assert_eq!(place(5105, "2024-08-12T23:28:00"), Some((-40.0, -120.0)));
    }

    #[test]
    fn the_folder_date_and_the_date_inside_agree() {
        let files = sample_library();
        for (path, bytes) in &files {
            let captured = facts(bytes).captured.map(|t| t.to_string());
            match path.split('/').nth(1).filter(|day| day.len() == 10) {
                Some(day) => assert!(captured.unwrap().starts_with(day), "{path}"),
                None => assert_eq!(captured, None, "{path}"),
            }
        }
        let raf = files.iter().find(|(path, _)| path.ends_with(".RAF")).unwrap();
        let facts = facts(&raf.1);
        assert_eq!(facts.camera.as_deref(), Some("FUJIFILM X-T5"));
        assert_eq!(facts.lens.as_deref(), Some("XF16-55mmF2.8 R LM WR"));
        assert!(facts.iso.is_some() && facts.exposure.is_some() && facts.embedded_image.is_some());
    }
}
