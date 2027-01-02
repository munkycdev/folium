//! What an exported picture is called and what it says about itself (ADR 026).

use crate::{CaptureTime, stem};
use alloc::{format, string::String, vec, vec::Vec};
use core::fmt;

/// The name of a new file in a folder that the photographer picked. It is a single name: it cannot
/// lead into another folder, however a version is called.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ExportName(String);

/// No file system that a Mac writes to takes a longer name, in bytes.
const LONGEST: usize = 255;
/// What stays free of that for a number and the ending.
const SPARE: usize = 16;

impl ExportName {
    /// The photo, its version, and a number for every attempt but the first: `DSCF6069 Warm 2.jpg`.
    #[must_use]
    pub fn new(photo: &str, version: &str, attempt: u32) -> Self {
        let photo = photo.rsplit(['/', '\\']).next().unwrap_or_default();
        let mut name = String::new();
        for part in [plain(stem(photo)), plain(version)] {
            if !name.is_empty() && !part.is_empty() {
                name.push(' ');
            }
            name.push_str(&part);
        }
        while name.len() > LONGEST - SPARE {
            name.pop();
        }
        let name = name.trim_end_matches([' ', '.']);
        let name = if name.is_empty() { "Photo" } else { name };
        Self(match attempt {
            0 => format!("{name}.jpg"),
            n => format!("{name} {}.jpg", n + 1),
        })
    }

    /// A name that was made here before and was stored meanwhile, or that somebody typed. Nothing if it
    /// is none that every system takes.
    #[must_use]
    pub fn known(name: &str) -> Option<Self> {
        let is_one = name.len() <= LONGEST
            && name.rsplit_once('.').is_some_and(|(stem, ending)| {
                ["jpg", "jpeg"].iter().any(|one| ending.eq_ignore_ascii_case(one))
                    && !stem.is_empty()
                    && plain(stem) == stem
            });
        is_one.then(|| Self(name.into()))
    }

    /// The text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for ExportName {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

/// A part of a name that every system can store, and that shows as what it is.
fn plain(text: &str) -> String {
    let mut plain = String::new();
    for c in text.chars() {
        match c {
            // The last ones turn the order of the letters around, so that `gpj.` could look like `.jpg`.
            '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' => {}
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => plain.push('-'),
            c if c.is_control() => plain.push(' '),
            c => plain.push(c),
        }
    }
    // A name that begins with a dot is hidden.
    plain.trim_start_matches([' ', '.']).trim_end_matches([' ', '.']).into()
}

/// What an exported picture says about itself, and nothing else. In particular it does not say
/// where it was taken, with which single camera, or by whom.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Described {
    /// Maker and model.
    pub camera: Option<String>,
    /// Lens model.
    pub lens: Option<String>,
    /// By the camera's clock.
    pub captured: Option<CaptureTime>,
    /// Exposure time in seconds.
    pub exposure: Option<f64>,
    /// Aperture as an f-number.
    pub aperture: Option<f64>,
    /// ISO sensitivity.
    pub iso: Option<u32>,
    /// Focal length in millimetres.
    pub focal_length: Option<f64>,
}

/// The bytes are not a JPEG that this can describe.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NotAJpeg;

/// Puts a description into a JPEG in place of any that is there. The picture itself is copied as it
/// is, bit by bit, and so are its colours.
pub fn describe(jpeg: &[u8], said: &Described) -> Result<Vec<u8>, NotAJpeg> {
    let mut at = 2;
    if jpeg.get(..at) != Some(&[0xFF, 0xD8]) {
        return Err(NotAJpeg);
    }
    let (mut kept, mut size) = (vec![], None);
    loop {
        let &[0xFF, kind, high, low] = jpeg.get(at..at + 4).ok_or(NotAJpeg)? else {
            return Err(NotAJpeg);
        };
        // From here on it is the picture, up to the end of the file.
        if kind == 0xDA {
            break;
        }
        let next = at + 2 + usize::from(u16::from_be_bytes([high, low]));
        let segment = jpeg.get(at..next).filter(|s| s.len() >= 4).ok_or(NotAJpeg)?;
        // The frame says how large the picture is. Four numbers in between mean something else.
        if matches!(kind, 0xC0..=0xCF) && !matches!(kind, 0xC4 | 0xC8 | 0xCC) {
            let &[_, _, _, _, _, a, b, c, d, ..] = segment else { return Err(NotAJpeg) };
            size = Some([[a, b], [c, d]].map(|side| u32::from(u16::from_be_bytes(side))));
        }
        // Exif and XMP, what Photoshop writes, and remarks can hold a place or a name.
        if !matches!(kind, 0xE1 | 0xED | 0xFE) {
            kept.push(segment);
        }
        at = next;
    }
    let [height, width] = size.ok_or(NotAJpeg)?;
    let exif = exif((width, height), said);
    let mut out = Vec::with_capacity(jpeg.len() + exif.len() + 16);
    out.extend_from_slice(&jpeg[..2]);
    // The first segment of a JFIF file stays the first.
    let (first, others) = match kept.split_first() {
        Some((first, others)) if first[1] == 0xE0 => (*first, others),
        _ => (&[][..], &kept[..]),
    };
    out.extend_from_slice(first);
    out.extend_from_slice(&[0xFF, 0xE1]);
    // Texts are cut, so it is far shorter than a segment can be.
    out.extend_from_slice(&(exif.len() as u16 + 2).to_be_bytes());
    out.extend_from_slice(&exif);
    others.iter().for_each(|segment| out.extend_from_slice(segment));
    out.extend_from_slice(&jpeg[at..]);
    Ok(out)
}

/// One entry of a directory: its tag, its type, how many of them, and the bytes.
struct Entry(u16, u16, u32, Vec<u8>);

impl Entry {
    fn text(tag: u16, text: &str) -> Self {
        let mut end = text.len().min(127);
        while !text.is_char_boundary(end) {
            end -= 1;
        }
        let mut bytes = Vec::from(&text.as_bytes()[..end]);
        bytes.push(0);
        Self(tag, 2, bytes.len() as u32, bytes)
    }

    fn short(tag: u16, value: u16) -> Self {
        Self(tag, 3, 1, vec![(value >> 8) as u8, value as u8, 0, 0])
    }

    fn long(tag: u16, value: u32) -> Self {
        Self(tag, 4, 1, value.to_be_bytes().into())
    }

    fn ratio(tag: u16, (above, below): (u32, u32)) -> Self {
        Self(tag, 5, 1, [above.to_be_bytes(), below.to_be_bytes()].concat())
    }
}

/// A directory with what does not fit into its entries behind it. `start` is where it begins.
fn directory(start: usize, entries: &[Entry]) -> Vec<u8> {
    let mut out = Vec::from((entries.len() as u16).to_be_bytes());
    let mut behind = vec![];
    let free = start + 2 + entries.len() * 12 + 4;
    for Entry(tag, kind, count, bytes) in entries {
        out.extend_from_slice(&tag.to_be_bytes());
        out.extend_from_slice(&kind.to_be_bytes());
        out.extend_from_slice(&count.to_be_bytes());
        if bytes.len() <= 4 {
            out.extend_from_slice(bytes);
            out.resize(out.len() + 4 - bytes.len(), 0);
        } else {
            out.extend_from_slice(&((free + behind.len()) as u32).to_be_bytes());
            behind.extend_from_slice(bytes);
            // Everything begins at an even place.
            behind.resize(behind.len().next_multiple_of(2), 0);
        }
    }
    // There is no directory after this one.
    out.extend_from_slice(&[0; 4]);
    out.extend_from_slice(&behind);
    out
}

fn exif((width, height): (u32, u32), said: &Described) -> Vec<u8> {
    let mut photo = vec![];
    photo.extend(said.exposure.and_then(seconds).map(|r| Entry::ratio(0x829A, r)));
    photo.extend(said.aperture.and_then(hundredths).map(|r| Entry::ratio(0x829D, r)));
    photo.extend(said.iso.map(|iso| Entry::short(0x8827, u16::try_from(iso).unwrap_or(u16::MAX))));
    photo.push(Entry(0x9000, 7, 4, b"0232".to_vec()));
    if let Some(time) = said.captured {
        // `2026-12-20T18:04:00` is `2026:12:20 18:04:00` here.
        let time = format!("{time}").replace('-', ":").replace('T', " ");
        photo.push(Entry::text(0x9003, &time));
    }
    photo.extend(said.focal_length.and_then(hundredths).map(|r| Entry::ratio(0x920A, r)));
    // The colours are those of the profile in the file, and not sRGB.
    photo.push(Entry::short(0xA001, 0xFFFF));
    photo.push(Entry::long(0xA002, width));
    photo.push(Entry::long(0xA003, height));
    photo.extend(said.lens.as_deref().map(|lens| Entry::text(0xA434, lens)));

    let mut main = vec![];
    main.extend(said.camera.as_deref().map(|camera| Entry::text(0x0110, camera)));
    // The picture stands upright by itself.
    main.push(Entry::short(0x0112, 1));
    main.push(Entry::long(0x8769, 0));
    let start = 8;
    let second = start + directory(start, &main).len();
    main.pop();
    main.push(Entry::long(0x8769, second as u32));

    let mut out = Vec::from(*b"Exif\0\0MM\0\x2A\0\0\0\x08");
    out.extend_from_slice(&directory(start, &main));
    out.extend_from_slice(&directory(second, &photo));
    out
}

/// Short times are written as the camera says them, such as 1/250.
fn seconds(time: f64) -> Option<(u32, u32)> {
    if time > 0.0 && time < 1.0 {
        let below = whole(1.0 / time)?;
        // 0.3 or 0.6 is no such fraction.
        if (time * f64::from(below) - 1.0).abs() < 0.01 {
            return Some((1, below));
        }
    }
    let above = whole(time * 10_000.0)?;
    Some(if above.is_multiple_of(10_000) { (above / 10_000, 1) } else { (above, 10_000) })
}

fn hundredths(value: f64) -> Option<(u32, u32)> {
    whole(value * 100.0).map(|above| (above, 100))
}

/// The nearest whole number, if there is one that is not nothing.
fn whole(value: f64) -> Option<u32> {
    let value = value + 0.5;
    (value >= 1.0 && value < f64::from(u32::MAX)).then_some(value as u32)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Located, read_facts};
    use alloc::string::ToString;

    fn name(photo: &str, version: &str, attempt: u32) -> String {
        ExportName::new(photo, version, attempt).to_string()
    }

    #[test]
    fn a_name_says_what_it_is() {
        assert_eq!(name("DSCF6069.RAF", "Version 1", 0), "DSCF6069 Version 1.jpg");
        assert_eq!(name("DSCF6069.RAF", "Version 1", 1), "DSCF6069 Version 1 2.jpg");
        assert_eq!(name("DCIM/100_FUJI/DSCF6069.RAF", "Ünter 3", 0), "DSCF6069 Ünter 3.jpg");
        assert_eq!(name("", "", 0), "Photo.jpg");
        assert_eq!(name("DSCF6069.RAF", " . ", 0), "DSCF6069.jpg");
    }

    #[test]
    fn no_name_leads_out_of_its_folder() {
        for version in [
            "../../x",
            "/etc/x",
            "a/b",
            "..",
            "a\0b",
            "a\nb",
            ".hidden",
            "C:\\x",
            "\u{202E}gpj.",
            "~",
        ] {
            for photo in ["../../y.RAF", "..", ".RAF", "a/../b.JPG", ""] {
                let name = name(photo, version, 0);
                assert!(!name.contains(['/', '\\', ':', '\0', '\n', '\u{202E}']), "{name:?}");
                assert!(!name.starts_with('.') && name.ends_with(".jpg"), "{name:?}");
            }
        }
        for long in ["x".repeat(4000), "ü".repeat(4000), "📷".repeat(4000)] {
            assert!(name("DSCF6069.RAF", &long, 998).len() <= LONGEST);
        }
    }

    fn segment(kind: u8, content: &[u8]) -> Vec<u8> {
        let mut out = vec![0xFF, kind];
        out.extend_from_slice(&(content.len() as u16 + 2).to_be_bytes());
        out.extend_from_slice(content);
        out
    }

    fn picture() -> Vec<u8> {
        [
            segment(0xE0, b"JFIF\0\x01\x01\0\0\x01\0\x01\0\0"),
            segment(0xE1, b"Exif\0\0MM\0\x2A\0\0\0\x08\0\0 at home"),
            segment(0xE1, b"http://ns.adobe.com/xap/1.0/\0<x>at home</x>"),
            segment(0xE2, b"ICC_PROFILE\0\x01\x01the colours"),
            segment(0xED, b"Photoshop 3.0\0at home"),
            segment(0xFE, b"at home"),
            segment(0xDB, b"tables"),
            segment(0xC0, b"\x08\0\x28\0\x3C\x03"),
            segment(0xDA, b"scan"),
        ]
        .concat()
    }

    fn jpeg() -> Vec<u8> {
        [&[0xFF, 0xD8][..], &picture(), b"\x12\x34\xFF\x00\x56\xFF\xD9"].concat()
    }

    fn facts(jpeg: &[u8]) -> crate::MediaFacts {
        let read = |at: u64, into: &mut [u8]| {
            let rest = &jpeg[(at as usize).min(jpeg.len())..];
            let count = rest.len().min(into.len());
            into[..count].copy_from_slice(&rest[..count]);
            Ok::<_, ()>(count)
        };
        read_facts(jpeg.len() as u64, read).unwrap()
    }

    fn all() -> Described {
        Described {
            camera: Some("FUJIFILM X-T5".into()),
            lens: Some("XF16-55mmF2.8 R LM WR".into()),
            captured: "2026-12-20T18:04:09".parse().ok(),
            exposure: Some(1.0 / 250.0),
            aperture: Some(2.8),
            iso: Some(125),
            focal_length: Some(23.5),
        }
    }

    #[test]
    fn the_file_says_what_folium_knows_and_not_where() {
        let out = describe(&jpeg(), &all()).unwrap();
        let found = facts(&out);
        assert_eq!(found.camera.as_deref(), Some("FUJIFILM X-T5"));
        assert_eq!(found.lens.as_deref(), Some("XF16-55mmF2.8 R LM WR"));
        assert_eq!(found.captured, all().captured);
        assert_eq!(found.exposure, Some((1, 250)));
        assert_eq!(found.aperture, Some((280, 100)));
        assert_eq!(found.focal_length, Some((2350, 100)));
        assert_eq!((found.iso, found.dimensions), (Some(125), Some((60, 40))));
        assert_eq!(found.located, Located::Nowhere);
        assert!(!out.windows(7).any(|part| part == b"at home"));
    }

    #[test]
    fn the_picture_and_its_colours_stay_bit_by_bit() {
        let out = describe(&jpeg(), &all()).unwrap();
        let from = |bytes: &[u8]| {
            let at = bytes.windows(2).position(|pair| pair == [0xFF, 0xDB]).unwrap();
            bytes[at..].to_vec()
        };
        assert_eq!(from(&out), from(&jpeg()));
        assert!(out.windows(11).any(|part| part == b"the colours"));
        assert!(out[2..].starts_with(&segment(0xE0, b"JFIF\0\x01\x01\0\0\x01\0\x01\0\0")));
        // A second time changes nothing more.
        assert_eq!(describe(&out, &all()).unwrap(), out);
    }

    #[test]
    fn a_photo_that_says_nothing_is_described_as_well() {
        let found = facts(&describe(&jpeg(), &Described::default()).unwrap());
        assert_eq!((found.camera, found.captured, found.exposure), (None, None, None));
        assert_eq!(found.dimensions, Some((60, 40)));
    }

    #[test]
    fn times_are_written_as_the_camera_says_them() {
        for (time, written) in [
            (1.0 / 8000.0, (1, 8000)),
            (1.0 / 60.0, (1, 60)),
            (0.5, (1, 2)),
            (0.6, (6000, 10_000)),
            (1.0, (1, 1)),
            (1.3, (13_000, 10_000)),
            (30.0, (30, 1)),
        ] {
            assert_eq!(seconds(time), Some(written), "{time}");
        }
        for none in [0.0, -1.0, f64::NAN, f64::INFINITY] {
            assert_eq!((seconds(none), hundredths(none)), (None, None), "{none}");
        }
    }

    #[test]
    fn what_is_no_jpeg_is_refused() {
        let good = jpeg();
        let scan = good.windows(2).position(|pair| pair == [0xFF, 0xDA]).unwrap();
        for bad in [&b""[..], b"\xFF\xD8", b"\x89PNG", &good[..scan], &good[..30]] {
            assert_eq!(describe(bad, &all()), Err(NotAJpeg));
        }
        // A segment that says it is shorter than its own length.
        assert_eq!(describe(b"\xFF\xD8\xFF\xE0\0\0\0\0\0\0", &all()), Err(NotAJpeg));
    }
}
