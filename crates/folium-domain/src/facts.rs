//! What a media file says about itself.
//!
//! Files are read in small ranges, so a video of any size costs little. Nothing
//! in a file is trusted: every offset is checked, the work is bounded, and a
//! damaged file yields fewer facts, never a wrong kind of failure.

use crate::{CaptureTime, Located, Position};
use alloc::{format, string::String, vec, vec::Vec};
use core::convert::Infallible;
use core::ops::Range;

/// A fraction as cameras store it.
pub type Ratio = (u32, u32);

/// Facts found inside a file. Each is absent when the file does not state it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MediaFacts {
    /// When the shutter was released, by the camera's clock. Modification,
    /// digitisation and zone-less video header times do not count.
    pub captured: Option<CaptureTime>,
    /// Maker and model.
    pub camera: Option<String>,
    /// Lens model.
    pub lens: Option<String>,
    /// Width and height as stored, before rotation.
    pub dimensions: Option<(u32, u32)>,
    /// Exposure time in seconds.
    pub exposure: Option<Ratio>,
    /// Aperture as an f-number.
    pub aperture: Option<Ratio>,
    /// ISO sensitivity.
    pub iso: Option<u32>,
    /// Focal length in millimetres.
    pub focal_length: Option<Ratio>,
    /// Where a camera RAW holds a JPEG rendering of itself.
    pub embedded_image: Option<Range<u64>>,
    /// The identifier that Apple writes into both the still and the motion of a
    /// Live Photo.
    pub live_photo: Option<String>,
    /// How long a video runs, in seconds.
    pub duration: Option<Ratio>,
    /// Where it was taken.
    pub located: Located,
}

const BLOCK: u64 = 4096;

/// Reads the facts from a file of `size` bytes. `read` fills a buffer from an
/// offset, and its errors are returned as they are.
pub fn read_facts<E>(
    size: u64,
    read: impl FnMut(u64, &mut [u8]) -> Result<usize, E>,
) -> Result<MediaFacts, E> {
    reading(size, read, |file| {
        let mut facts = MediaFacts::default();
        // `None` here only means that the file ended or stopped making sense.
        let _ = examine(file, &mut facts);
        facts
    })
}

/// Lets `look` go through a file. An error of `read` is returned as it is.
fn reading<T, E>(
    size: u64,
    mut read: impl FnMut(u64, &mut [u8]) -> Result<usize, E>,
    look: impl FnOnce(&mut File<'_>) -> T,
) -> Result<T, E> {
    let mut failure = None;
    let mut fetch = |offset: u64, buffer: &mut [u8]| {
        let mut filled = 0;
        while filled < buffer.len() {
            match read(offset + filled as u64, &mut buffer[filled..]) {
                Ok(0) => break,
                Ok(count) => filled += count.min(buffer.len() - filled),
                Err(error) => {
                    failure = Some(error);
                    return None;
                }
            }
        }
        Some(filled)
    };
    let mut file = File { fetch: &mut fetch, size, block: None, held: Vec::new(), budget: 512 };
    let found = look(&mut file);
    failure.map_or(Ok(found), Err)
}

/// A JPEG that a camera or a converter has put inside a RAW file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rendering {
    /// Where it is in the file.
    pub at: Range<u64>,
    /// How the picture has to be turned, from 1 to 8, unless the JPEG says so itself.
    pub orientation: u8,
}

/// The largest JPEG inside a RAW file of `size` bytes, which `read` reads as in [`read_facts`]. For a
/// camera that the system does not know, it is the only picture there is without developing the file.
pub fn rendering_inside<E>(
    size: u64,
    read: impl FnMut(u64, &mut [u8]) -> Result<usize, E>,
) -> Result<Option<Rendering>, E> {
    reading(size, read, largest_inside)
}

/// The JPEG of a [`Rendering`] that says itself how it has to be turned.
pub fn say_orientation(jpeg: &mut Vec<u8>, orientation: u8) {
    if orientation_in(jpeg).is_none() && orientation != 1 && jpeg.starts_with(&[0xFF, 0xD8]) {
        // An Exif block with this one entry, before all others.
        let mut block =
            b"\xFF\xE1\0\x22Exif\0\0MM\0\x2A\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0".to_vec();
        block.extend([orientation, 0, 0, 0, 0, 0, 0]);
        jpeg.splice(2..2, block);
    }
}

/// How a whole JPEG says that it has to be turned.
pub(crate) fn orientation_in(jpeg: &[u8]) -> Option<u32> {
    let read = |offset: u64, buffer: &mut [u8]| {
        let rest =
            usize::try_from(offset).ok().and_then(|offset| jpeg.get(offset..)).unwrap_or(&[]);
        let count = rest.len().min(buffer.len());
        buffer[..count].copy_from_slice(&rest[..count]);
        Ok::<_, Infallible>(count)
    };
    let Ok(own) = reading(jpeg.len() as u64, read, own_orientation);
    own
}

/// How a JPEG says that it has to be turned.
fn own_orientation(file: &mut File<'_>) -> Option<u32> {
    let mut at = 2;
    loop {
        let [mark, code] = file.array(at)?;
        if mark != 0xFF || code == 0xDA {
            return None;
        }
        if code == 0xE1 && &file.array(at + 4)? == b"Exif\0\0" {
            let (little, first) = tiff_start(file, at + 10)?;
            let all = entries(file, at + 10, first, little);
            return number(file, all.iter().find(|entry| entry.tag == 0x0112)?, little);
        }
        at += 2 + u64::from(file.u16(at + 2)?).max(2);
    }
}

fn largest_inside(file: &mut File<'_>) -> Option<Rendering> {
    let size = file.size;
    let mut facts = MediaFacts::default();
    let _ = examine(file, &mut facts);
    if let Some(at) = facts.embedded_image {
        return Some(Rendering { at, orientation: 1 });
    }
    file.budget = 512;
    let (little, first) = tiff_start(file, 0)?;
    let (mut directories, mut next) = (vec![first], 0);
    let (mut largest, mut orientation) = ((0, 0..0), 1);
    while let Some(&directory) = directories.get(next) {
        next += 1;
        let all = entries(file, 0, directory, little);
        let mut value = |tag| {
            let entry = all.iter().find(|entry| entry.tag == tag)?;
            // Several strips are no JPEG that could be taken out.
            (entry.count == 1).then(|| number(file, entry, little))?
        };
        if next == 1 {
            orientation = value(0x0112).filter(|o| (1..=8).contains(o)).map_or(1, |o| o as u8);
        }
        let named = value(0x0201).zip(value(0x0202));
        let is_jpeg = matches!(value(0x0103), Some(6 | 7));
        let strip = value(0x0111).zip(value(0x0117)).filter(|_| is_jpeg);
        for (at, length) in [named, strip].into_iter().flatten() {
            let range = u64::from(at)..u64::from(at) + u64::from(length);
            let pixels = if range.end <= size { pixels(file, range.start) } else { None };
            if pixels.is_some_and(|pixels| pixels > largest.0) {
                largest = (pixels?, range);
            }
        }
        let mut more = vec![];
        for entry in all.iter().filter(|entry| entry.tag == 0x014A) {
            more.extend((0..entry.count.min(16)).map(|index| entry.at + index * 4));
        }
        more.push(u64::from(directory) + 2 + all.len() as u64 * 12);
        for at in more {
            // In a damaged file they can lead to each other.
            let found = tiff_u32(file, at, little).filter(|found| *found != 0);
            directories.extend(
                found.filter(|found| directories.len() < 32 && !directories.contains(found)),
            );
        }
    }
    (largest.0 > 0).then_some(Rendering { at: largest.1, orientation })
}

/// How many pixels a JPEG has. The kind without loss holds the values of a sensor, and is no picture.
fn pixels(file: &mut File<'_>, base: u64) -> Option<u64> {
    if file.array(base)? != [0xFF, 0xD8] {
        return None;
    }
    let mut at = base + 2;
    loop {
        let [mark, code] = file.array(at)?;
        match (mark, code) {
            (0xFF, 0xC0..=0xC2) => {
                return Some(u64::from(file.u16(at + 5)?) * u64::from(file.u16(at + 7)?));
            }
            (0xFF, 0xC3 | 0xC5..=0xC7 | 0xC9..=0xCB | 0xCD..=0xCF | 0xDA) => return None,
            (0xFF, _) => at += 2 + u64::from(file.u16(at + 2)?).max(2),
            _ => return None,
        }
    }
}

struct File<'a> {
    fetch: &'a mut dyn FnMut(u64, &mut [u8]) -> Option<usize>,
    size: u64,
    block: Option<u64>,
    held: Vec<u8>,
    /// Blocks that may still be read. Offsets in a damaged file can form loops.
    budget: u32,
}

impl File<'_> {
    fn byte(&mut self, at: u64) -> Option<u8> {
        let block = at / BLOCK;
        if self.block != Some(block) {
            if at >= self.size || self.budget == 0 {
                return None;
            }
            self.budget -= 1;
            self.held.resize(BLOCK as usize, 0);
            self.block = None;
            let filled = (self.fetch)(block * BLOCK, &mut self.held)?;
            self.held.truncate(filled);
            self.block = Some(block);
        }
        self.held.get((at % BLOCK) as usize).copied()
    }

    fn array<const N: usize>(&mut self, at: u64) -> Option<[u8; N]> {
        let mut out = [0; N];
        for (i, slot) in out.iter_mut().enumerate() {
            *slot = self.byte(at.checked_add(i as u64)?)?;
        }
        Some(out)
    }

    fn u16(&mut self, at: u64) -> Option<u16> {
        self.array(at).map(u16::from_be_bytes)
    }

    fn u32(&mut self, at: u64) -> Option<u32> {
        self.array(at).map(u32::from_be_bytes)
    }

    fn text(&mut self, at: u64, length: u64) -> Option<String> {
        let mut bytes = vec![];
        for i in 0..length.min(128) {
            match self.byte(at.checked_add(i)?)? {
                0 => break,
                byte => bytes.push(byte),
            }
        }
        let text = String::from_utf8(bytes).ok()?;
        let text = text.trim();
        (!text.is_empty() && !text.chars().any(char::is_control)).then(|| text.into())
    }
}

fn examine(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let start: [u8; 16] = file.array(0)?;
    match &start {
        [0xFF, 0xD8, ..] => jpeg(file, 0, facts),
        b"FUJIFILMCCD-RAW " => {
            let offset = u64::from(file.u32(84)?);
            let length = u64::from(file.u32(88)?);
            jpeg(file, offset, facts);
            // The rendering has its own size, which is not the photograph's.
            facts.dimensions = None;
            if file.array(offset)? == [0xFF, 0xD8] && offset + length <= file.size {
                facts.embedded_image = Some(offset..offset + length);
            }
            Some(())
        }
        // Olympus writes letters where TIFF has 42.
        [b'I', b'I', 42, 0, ..]
        | [b'M', b'M', 0, 42, ..]
        | [b'I', b'I', b'R', b'O' | b'S', ..]
        | [b'M', b'M', b'O', b'R', ..] => {
            tiff(file, 0, facts);
            // The first image in a RAW is often a thumbnail.
            facts.dimensions = None;
            Some(())
        }
        [b'I', b'I', b'U', 0, ..] => panasonic(file, facts),
        [_, _, _, _, b'f', b't', b'y', b'p', ..] => boxes(file, facts),
        [0x89, b'P', b'N', b'G', ..] => png(file, facts),
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => webp(file, facts),
        [b'8', b'B', b'P', b'S', ..] => photoshop(file, facts),
        [0, 0, 0, 12, b'J', b'X', b'L', b' ', ..] => {
            let exif = child(file, 0..file.size, b"Exif")?;
            let skip = u64::from(file.u32(exif.start)?);
            tiff(file, exif.start.checked_add(4 + skip)?, facts)
        }
        _ => None,
    }
}

/// PNG is a row of chunks, each with its length in front.
fn png(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let mut at = 8;
    let mut size = None;
    // The date mostly comes before the picture. A few parts of the picture are passed over to
    // find a date behind it, and a large one is not read to its end for that.
    let mut parts = 0;
    while let Some(length) = file.u32(at).map(u64::from) {
        let kind: [u8; 4] = file.array(at + 4)?;
        match &kind {
            b"IDAT" if parts == 32 => break,
            b"IDAT" => parts += 1,
            b"IHDR" => size = Some((file.u32(at + 8)?, file.u32(at + 12)?)),
            b"eXIf" => {
                tiff(file, at + 8, facts);
                break;
            }
            b"IEND" => {
                facts.located = Located::Nowhere;
                break;
            }
            _ => {}
        }
        at = at.checked_add(12 + length)?;
    }
    facts.dimensions = size;
    Some(())
}

/// WebP is a row of chunks too, with the length after the name.
fn webp(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let mut at = 12;
    let mut size = None;
    let mut described = false;
    while let Some(kind) = file.array::<4>(at) {
        let length = u64::from(tiff_u32(file, at + 4, true)?);
        match &kind {
            b"VP8X" => {
                let [a, b, c, d, e, f] = file.array(at + 12)?;
                let side =
                    |bytes: [u8; 3]| u32::from_le_bytes([bytes[0], bytes[1], bytes[2], 0]) + 1;
                size = Some((side([a, b, c]), side([d, e, f])));
            }
            b"EXIF" => {
                // Some programs repeat the name that a JPEG has there.
                let skip = if &file.array(at + 8)? == b"Exif\0\0" { 6 } else { 0 };
                described = true;
                tiff(file, at + 8 + skip, facts);
            }
            _ => {}
        }
        at = at.checked_add(8 + length + length % 2)?;
    }
    if !described && at >= file.size {
        facts.located = Located::Nowhere;
    }
    facts.dimensions = size;
    Some(())
}

/// A Photoshop file has numbered blocks about the picture before the picture.
fn photoshop(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let size = Some((file.u32(18)?, file.u32(14)?));
    let mut at = 30 + u64::from(file.u32(26)?);
    let end = at + 4 + u64::from(file.u32(at)?);
    at += 4;
    while at < end && &file.array(at)? == b"8BIM" {
        let number = file.u16(at + 4)?;
        let [name] = file.array(at + 6)?;
        let name = 1 + u64::from(name);
        let length = u64::from(file.u32(at + 6 + name + name % 2)?);
        let content = at + 10 + name + name % 2;
        if number == 1058 {
            tiff(file, content, facts);
            facts.dimensions = size;
            return Some(());
        }
        at = content + length + length % 2;
    }
    if at >= end {
        facts.located = Located::Nowhere;
    }
    facts.dimensions = size;
    Some(())
}

/// An RW2 keeps most facts in the JPEG rendering that its first directory names.
fn panasonic(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let first = tiff_u32(file, 4, true)?;
    let picture = entries(file, 0, first, true).into_iter().find(|entry| entry.tag == 0x002E);
    if let Some(Entry { at, count, .. }) = picture {
        jpeg(file, at, facts);
        let end = at.checked_add(count).filter(|&end| end <= file.size);
        if let (Some(end), Some([0xFF, 0xD8])) = (end, file.array(at)) {
            facts.embedded_image = Some(at..end);
        }
    }
    if facts.captured.is_none() {
        tiff(file, 0, facts);
    }
    facts.dimensions = None;
    Some(())
}

fn jpeg(file: &mut File<'_>, base: u64, facts: &mut MediaFacts) -> Option<()> {
    let mut at = base.checked_add(2)?;
    let mut size = None;
    let mut described = false;
    // The first image frame follows every block that describes it.
    while size.is_none() {
        let [mark, code] = file.array(at)?;
        if mark != 0xFF {
            return None;
        }
        let length = u64::from(file.u16(at + 2)?);
        match code {
            0xE1 if &file.array(at + 4)? == b"Exif\0\0" => {
                described = true;
                tiff(file, at + 10, facts);
            }
            0xC0..=0xC3 | 0xC5..=0xC7 | 0xC9..=0xCB | 0xCD..=0xCF => {
                size = Some((file.u16(at + 7)?.into(), file.u16(at + 5)?.into()));
            }
            0xDA => return None,
            _ => {}
        }
        at += 2 + length.max(2);
    }
    if !described {
        facts.located = Located::Nowhere;
    }
    facts.dimensions = size;
    Some(())
}

struct Entry {
    tag: u16,
    kind: u16,
    count: u64,
    at: u64,
}

/// The byte order of a TIFF block, and its first directory.
fn tiff_start(file: &mut File<'_>, base: u64) -> Option<(bool, u32)> {
    let little = match &file.array(base)? {
        b"II" => true,
        b"MM" => false,
        _ => return None,
    };
    Some((little, tiff_u32(file, base + 4, little)?))
}

fn tiff(file: &mut File<'_>, base: u64, facts: &mut MediaFacts) -> Option<()> {
    let (little, first) = tiff_start(file, base)?;
    let mut make = None;
    let mut model = None;
    let mut exif = None;
    let mut gps = None;
    let all = entries(file, base, first, little);
    let complete =
        tiff_u16(file, base + u64::from(first), little).map(usize::from) == Some(all.len());
    for entry in all {
        match entry.tag {
            0x010F => make = file.text(entry.at, entry.count),
            0x0110 => model = file.text(entry.at, entry.count),
            0x8769 => exif = tiff_u32(file, entry.at, little),
            0x8825 => gps = Some(tiff_u32(file, entry.at, little)),
            _ => {}
        }
    }
    facts.located = match gps {
        Some(at) => at.map_or(Located::Unclear, |at| place(file, base, at, little)),
        None if complete => Located::Nowhere,
        None => Located::Unclear,
    };
    facts.camera = match (make, model) {
        (Some(make), Some(model)) if !model.starts_with(&make) => Some(format!("{make} {model}")),
        (make, model) => model.or(make),
    };
    exposure(file, base, exif?, little, facts);
    Some(())
}

/// What an Exif directory says about the moment of capture.
fn exposure(file: &mut File<'_>, base: u64, at: u32, little: bool, facts: &mut MediaFacts) {
    for entry in entries(file, base, at, little) {
        let ratio = |file: &mut File<'_>| {
            let pair = (tiff_u32(file, entry.at, little)?, tiff_u32(file, entry.at + 4, little)?);
            (entry.kind == 5 && pair.0 > 0 && pair.1 > 0).then_some(pair)
        };
        match entry.tag {
            0x829A => facts.exposure = ratio(file),
            0x829D => facts.aperture = ratio(file),
            0x920A => facts.focal_length = ratio(file),
            0x8827 => facts.iso = number(file, &entry, little).filter(|&n| n > 0),
            0x927C => facts.live_photo = apple_note(file, entry.at),
            0xA434 => facts.lens = file.text(entry.at, entry.count),
            0x9003 => {
                facts.captured = file.text(entry.at, entry.count).and_then(|t| moment(&t));
            }
            0xA002 => {
                let height = facts.dimensions.map_or(0, |d| d.1);
                facts.dimensions = number(file, &entry, little).map(|w| (w, height));
            }
            0xA003 => {
                let width = facts.dimensions.map_or(0, |d| d.0);
                facts.dimensions = number(file, &entry, little).map(|h| (width, h));
            }
            _ => {}
        }
    }
    facts.dimensions = facts.dimensions.filter(|&(w, h)| w > 0 && h > 0);
}

/// What a GPS directory says. A device that has no fix writes nothing, zeros, or that it is void.
fn place(file: &mut File<'_>, base: u64, at: u32, little: bool) -> Located {
    let all = entries(file, base, at, little);
    if tiff_u16(file, base + u64::from(at), little).map(usize::from) != Some(all.len()) {
        return Located::Unclear;
    }
    let mut halves = [(None, None); 2];
    for entry in all {
        let (half, is_angle) = match entry.tag {
            1 => (0, false),
            2 => (0, true),
            3 => (1, false),
            4 => (1, true),
            9 if file.byte(entry.at) == Some(b'V') => return Located::Nowhere,
            _ => continue,
        };
        if is_angle {
            if entry.kind != 5 || entry.count != 3 {
                continue;
            }
            let mut angle = Some(0.0);
            for (part, unit) in [1.0, 60.0, 3600.0].into_iter().enumerate() {
                let at = entry.at + part as u64 * 8;
                let (Some(over), Some(under)) =
                    (tiff_u32(file, at, little), tiff_u32(file, at + 4, little))
                else {
                    return Located::Unclear;
                };
                let value = (under > 0).then(|| f64::from(over) / f64::from(under) / unit);
                angle = angle.zip(value).map(|(sum, value)| sum + value);
            }
            halves[half].1 = angle;
        } else {
            let Some(letter) = file.byte(entry.at) else { return Located::Unclear };
            halves[half].0 = match (half, letter) {
                (0, b'N') | (1, b'E') => Some(1.0),
                (0, b'S') | (1, b'W') => Some(-1.0),
                _ => None,
            };
        }
    }
    let [latitude, longitude] = halves.map(|(sign, size)| Some(sign? * size?));
    latitude
        .zip(longitude)
        .and_then(|(latitude, longitude)| Position::new(latitude, longitude))
        .map_or(Located::Nowhere, Located::At)
}

/// The Live Photo identifier in an iPhone's private block. Its offsets count from
/// its own start.
fn apple_note(file: &mut File<'_>, at: u64) -> Option<String> {
    let start: [u8; 14] = file.array(at)?;
    if !start.starts_with(b"Apple iOS\0") {
        return None;
    }
    let little = &start[12..] == b"II";
    let entry = entries(file, at, 14, little).into_iter().find(|e| e.tag == 0x11 && e.kind == 2)?;
    file.text(entry.at, entry.count)
}

/// The entries of one directory, with the position of each value.
fn entries(file: &mut File<'_>, base: u64, offset: u32, little: bool) -> Vec<Entry> {
    let mut found = Vec::new();
    let start = base + u64::from(offset);
    let Some(count) = tiff_u16(file, start, little) else { return found };
    for index in 0..u64::from(count.min(512)) {
        let at = start + 2 + index * 12;
        let mut entry = || {
            let kind = tiff_u16(file, at + 2, little)?;
            let count = u64::from(tiff_u32(file, at + 4, little)?);
            let unit = match kind {
                1 | 2 | 6 | 7 => 1,
                3 | 8 => 2,
                4 | 9 | 11 | 13 => 4,
                _ => 8,
            };
            let inline = count.checked_mul(unit)? <= 4;
            let value =
                if inline { at + 8 } else { base + u64::from(tiff_u32(file, at + 8, little)?) };
            Some(Entry { tag: tiff_u16(file, at, little)?, kind, count, at: value })
        };
        match entry() {
            Some(entry) => found.push(entry),
            None => break,
        }
    }
    found
}

fn number(file: &mut File<'_>, entry: &Entry, little: bool) -> Option<u32> {
    match entry.kind {
        3 => tiff_u16(file, entry.at, little).map(u32::from),
        4 => tiff_u32(file, entry.at, little),
        _ => None,
    }
}

fn tiff_u16(file: &mut File<'_>, at: u64, little: bool) -> Option<u16> {
    let bytes = file.array(at)?;
    Some(if little { u16::from_le_bytes(bytes) } else { u16::from_be_bytes(bytes) })
}

fn tiff_u32(file: &mut File<'_>, at: u64, little: bool) -> Option<u32> {
    let bytes = file.array(at)?;
    Some(if little { u32::from_le_bytes(bytes) } else { u32::from_be_bytes(bytes) })
}

/// `2026:12:20 09:30:00`, or the start of `2026-12-20T09:30:00-0800`.
fn moment(text: &str) -> Option<CaptureTime> {
    let (date, time) = (text.get(..10)?, text.get(11..19)?);
    format!("{}T{time}", date.replace(':', "-")).parse().ok()
}

/// HEIC, QuickTime and MP4 are trees of sized boxes.
fn boxes(file: &mut File<'_>, facts: &mut MediaFacts) -> Option<()> {
    let end = file.size;
    if let Some(movie) = child(file, 0..end, b"moov") {
        if &file.array(8)? == b"crx " {
            return canon(file, movie, facts);
        }
        return quicktime(file, movie, facts);
    }
    let meta = child(file, 0..end, b"meta")?;
    let inside = meta.start + 4..meta.end;
    let Some(exif) = exif_item(file, inside)? else {
        facts.located = Located::Nowhere;
        return Some(());
    };
    // The item starts with the distance to the TIFF header.
    let skip = u64::from(file.u32(exif)?);
    tiff(file, exif.checked_add(4 + skip)?, facts)
}

/// A CR3 keeps its facts in TIFF blocks inside a box of Canon's own.
fn canon(file: &mut File<'_>, movie: Range<u64>, facts: &mut MediaFacts) -> Option<()> {
    const ID: [u8; 16] = 0x85c0_b687_820f_11e0_8111_f4ce_462b_6a48_u128.to_be_bytes();
    let mut rest = movie;
    let own = loop {
        let own = child(file, rest.clone(), b"uuid")?;
        if file.array(own.start)? == ID {
            break own.start + 16..own.end;
        }
        rest.start = own.end;
    };
    if let Some(camera) = child(file, own.clone(), b"CMT1") {
        tiff(file, camera.start, facts);
    }
    // The first directory of these blocks is the GPS and the Exif directory itself.
    if let Some(gps) = child(file, own.clone(), b"CMT4") {
        let start = tiff_start(file, gps.start);
        facts.located =
            start.map_or(Located::Unclear, |(little, first)| place(file, gps.start, first, little));
    }
    let base = child(file, own, b"CMT2")?.start;
    let (little, first) = tiff_start(file, base)?;
    exposure(file, base, first, little, facts);
    facts.dimensions = None;
    Some(())
}

/// The contents of the first box of a kind.
fn child(file: &mut File<'_>, within: Range<u64>, kind: &[u8; 4]) -> Option<Range<u64>> {
    let mut at = within.start;
    while at.checked_add(8)? <= within.end {
        let (length, header) = match file.u32(at)? {
            0 => (within.end - at, 8),
            1 => (file.array(at + 8).map(u64::from_be_bytes)?, 16),
            length => (u64::from(length), 8),
        };
        let end = at.checked_add(length).filter(|&end| length >= header && end <= within.end)?;
        if &file.array(at + 4)? == kind {
            return Some(at + header..end);
        }
        at = end;
    }
    None
}

/// Only Apple's creation date carries the local time. The movie header is meant
/// to be UTC, and many cameras write local time there, so it proves neither.
fn quicktime(file: &mut File<'_>, movie: Range<u64>, facts: &mut MediaFacts) -> Option<()> {
    facts.duration =
        child(file, movie.clone(), b"mvhd").and_then(|header| running_time(file, header.start));
    let user = child(file, movie.clone(), b"udta");
    if adds_up(file, movie.clone()) {
        let place = user.clone().and_then(|user| child(file, user, b"\xA9xyz"));
        let place = place.and_then(|place| {
            let length = u64::from(file.u16(place.start)?);
            Position::from_iso6709(&file.text(place.start + 4, length)?)
        });
        facts.located = place.map_or(Located::Nowhere, Located::At);
    }
    let direct = child(file, movie, b"meta");
    let mut meta = match direct {
        Some(meta) => meta,
        None => user.and_then(|user| child(file, user, b"meta"))?,
    };
    // MP4 puts a version before the contents, and QuickTime does not.
    if file.u32(meta.start)? == 0 {
        meta.start += 4;
    }
    let keys = child(file, meta.clone(), b"keys")?;
    let list = child(file, meta, b"ilst")?;
    // Its place may be among the keys. If they cannot be read to the end, nobody knows.
    let so_far = facts.located;
    if so_far == Located::Nowhere {
        facts.located = Located::Unclear;
    }
    let mut at = keys.start + 8;
    for index in 1..=file.u32(keys.start + 4)?.min(256) {
        let length = u64::from(file.u32(at)?);
        let name = file.text(at + 8, length.checked_sub(8)?)?;
        at += length;
        let item = child(file, list.clone(), &index.to_be_bytes());
        let Some(data) = item.and_then(|item| child(file, item, b"data")) else { continue };
        let value = file.text(data.start + 8, (data.end - data.start).checked_sub(8)?);
        match name.as_str() {
            "com.apple.quicktime.creationdate" => {
                facts.captured = value.and_then(|t| moment(&t));
            }
            "com.apple.quicktime.model" => facts.camera = value,
            "com.apple.quicktime.content.identifier" => facts.live_photo = value,
            "com.apple.quicktime.location.ISO6709" => {
                if let Some(place) = value.and_then(|t| Position::from_iso6709(&t)) {
                    facts.located = Located::At(place);
                }
            }
            _ => {}
        }
    }
    if facts.located == Located::Unclear {
        facts.located = so_far;
    }
    Some(())
}

/// Whether the boxes fill their space exactly, so that one that was not found is not there.
fn adds_up(file: &mut File<'_>, within: Range<u64>) -> bool {
    let mut at = within.start;
    while at < within.end {
        let Some(length) = file.u32(at).map(u64::from).filter(|&length| length >= 8) else {
            return false;
        };
        at = at.saturating_add(length);
    }
    at == within.end
}

/// Units and units per second, after a version and two dates.
fn running_time(file: &mut File<'_>, at: u64) -> Option<Ratio> {
    let (scale, length) = match file.byte(at)? {
        0 => (file.u32(at + 12)?, file.u32(at + 16)?),
        1 => (file.u32(at + 20)?, (file.u32(at + 24)? == 0).then_some(file.u32(at + 28)?)?),
        _ => return None,
    };
    // All ones means that nobody measured it.
    (scale > 0 && length > 0 && length < u32::MAX).then_some((length, scale))
}

/// Finds where a HEIC file keeps its Exif block. The inner answer is that it has none.
fn exif_item(file: &mut File<'_>, meta: Range<u64>) -> Option<Option<u64>> {
    let infos = child(file, meta.clone(), b"iinf")?;
    let first = infos.start + if file.byte(infos.start)? == 0 { 6 } else { 8 };
    let mut at = first;
    let mut wanted = None;
    while wanted.is_none() && at + 8 <= infos.end {
        let length = u64::from(file.u32(at)?);
        let version = file.byte(at + 8)?;
        let (id, kind) = match version {
            2 => (u32::from(file.u16(at + 12)?), at + 16),
            3 => (file.u32(at + 12)?, at + 18),
            _ => (0, at),
        };
        if &file.array(kind)? == b"Exif" {
            wanted = Some(id);
        }
        at += length.max(8);
    }
    let Some(wanted) = wanted else { return Some(None) };
    let places = child(file, meta, b"iloc")?;
    let version = file.byte(places.start)?;
    let [sizes, base_size] = file.array(places.start + 4)?;
    let widths = [sizes >> 4, sizes & 15, base_size >> 4, base_size & 15];
    let [offset_size, length_size, base_size, index_size] = widths;
    let mut at = places.start + 6;
    let wide = version >= 2;
    let items = sized(file, &mut at, if wide { 4 } else { 2 })?;
    for _ in 0..items.min(4096) {
        let id = sized(file, &mut at, if wide { 4 } else { 2 })?;
        let method = if version >= 1 { sized(file, &mut at, 2)? & 15 } else { 0 };
        at += 2;
        let base = sized(file, &mut at, base_size)?;
        for extent in 0..sized(file, &mut at, 2)? {
            if version >= 1 {
                sized(file, &mut at, index_size)?;
            }
            let offset = sized(file, &mut at, offset_size)?;
            sized(file, &mut at, length_size)?;
            if id == u64::from(wanted) && extent == 0 {
                return (method == 0).then(|| base.checked_add(offset))?.map(Some);
            }
        }
    }
    None
}

fn sized(file: &mut File<'_>, at: &mut u64, width: u8) -> Option<u64> {
    let mut value = 0;
    for _ in 0..width {
        value = value << 8 | u64::from(file.byte(*at)?);
        *at += 1;
    }
    Some(value)
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloc::string::ToString;

    const JPEG: &[u8] = include_bytes!("fixtures/camera.jpg");
    const RAF: &[u8] = include_bytes!("fixtures/camera.raf");
    const HEIC: &[u8] = include_bytes!("fixtures/phone.heic");
    const MOV: &[u8] = include_bytes!("fixtures/phone.mov");
    // Written by other software from synthetic pictures. See fixtures/README.md.
    const ALL: [&[u8]; 8] = [
        JPEG,
        RAF,
        HEIC,
        MOV,
        include_bytes!("fixtures/camera.tif"),
        include_bytes!("fixtures/camera.mp4"),
        include_bytes!("fixtures/live.jpg"),
        include_bytes!("fixtures/live.mov"),
    ];

    fn facts(bytes: &[u8]) -> MediaFacts {
        read_facts(bytes.len() as u64, |offset, buffer| {
            let rest = &bytes[bytes.len().min(offset as usize)..];
            // Short reads are normal.
            let count = rest.len().min(buffer.len()).min(1000);
            buffer[..count].copy_from_slice(&rest[..count]);
            Ok::<_, ()>(count)
        })
        .unwrap()
    }

    fn captured(bytes: &[u8]) -> Option<String> {
        facts(bytes).captured.map(|t| t.to_string())
    }

    #[test]
    fn a_camera_jpeg_states_everything() {
        let expected = MediaFacts {
            captured: "2026-12-20T09:30:00".parse().ok(),
            camera: Some("FUJIFILM X-T5".into()),
            lens: Some("XF16-55mmF2.8 R LM WR".into()),
            dimensions: Some((64, 48)),
            exposure: Some((1, 250)),
            aperture: Some((80, 10)),
            iso: Some(400),
            focal_length: Some((230, 10)),
            embedded_image: None,
            live_photo: None,
            duration: None,
            located: Located::Nowhere,
        };
        assert_eq!(facts(JPEG), expected);
        assert_eq!(facts(HEIC), expected);
    }

    #[test]
    fn a_video_states_how_long_it_runs() {
        let movie = |header: &[&[u8]]| {
            let header = boxed(b"mvhd", header);
            facts(&[boxed(b"ftyp", &[b"qt  "]), boxed(b"moov", &[&header])].concat()).duration
        };
        let n = u32::to_be_bytes;
        assert_eq!(movie(&[&n(0), &n(9), &n(9), &n(600), &n(10_800)]), Some((10_800, 600)));
        let long = [&n(1 << 24), &[0; 16][..], &n(600), &n(0), &n(1200)];
        assert_eq!(movie(&long), Some((1200, 600)));
        for (scale, length) in [(0, 5), (5, 0), (5, u32::MAX)] {
            assert_eq!(movie(&[&n(0), &n(9), &n(9), &n(scale), &n(length)]), None);
        }
    }

    #[test]
    fn a_raf_speaks_through_its_embedded_jpeg() {
        let raf = facts(RAF);
        assert_eq!(raf.camera.as_deref(), Some("FUJIFILM X-T5"));
        assert_eq!(raf.dimensions, None, "the rendering is not the photograph");
        let range = raf.embedded_image.unwrap();
        assert_eq!(&RAF[range.start as usize..range.end as usize], JPEG);
    }

    /// A RAW file like those of Sony, Nikon and Adobe: directories that name one JPEG each.
    fn raw(directories: &[(&[(u16, u32)], u32)], jpegs: &[&[u8]]) -> Vec<u8> {
        let mut file = b"II*\0\x08\0\0\0".to_vec();
        for (entries, next) in directories {
            file.extend((entries.len() as u16).to_le_bytes());
            for (tag, value) in *entries {
                file.extend([tag.to_le_bytes(), 4u16.to_le_bytes()].concat());
                file.extend([1u32.to_le_bytes(), value.to_le_bytes()].concat());
            }
            file.extend(next.to_le_bytes());
        }
        file.resize(512, 0);
        jpegs.iter().for_each(|jpeg| file.extend(*jpeg));
        file
    }

    fn inside(content: &[u8]) -> Option<Rendering> {
        let read = |offset: u64, buffer: &mut [u8]| {
            let rest = content.get(offset as usize..).unwrap_or(&[]);
            let count = rest.len().min(buffer.len());
            buffer[..count].copy_from_slice(&rest[..count]);
            Ok::<_, Infallible>(count)
        };
        rendering_inside(content.len() as u64, read).unwrap()
    }

    #[test]
    fn a_picture_says_how_it_is_turned() {
        let own = |jpeg: &[u8]| {
            let mut jpeg = jpeg.to_vec();
            say_orientation(&mut jpeg, 8);
            jpeg
        };
        let plain = [0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, 0xFF, 0xDA, 0, 2];
        let told = own(&plain);
        assert_eq!((told.len(), &told[..2], &told[38..]), (48, &plain[..2], &plain[2..]));
        // What it says itself is never changed.
        assert_eq!(own(&told), told);
        let mut other = told.clone();
        say_orientation(&mut other, 6);
        assert_eq!(other, told);
        let mut upright = plain.to_vec();
        say_orientation(&mut upright, 1);
        assert_eq!(upright, plain);
        assert_eq!(own(b"II*\0"), b"II*\0");
        assert_eq!(own(&[]), []);
    }

    #[test]
    fn the_largest_picture_inside_a_raw_is_found() {
        let frame = |code: u8, side: u8| {
            [0xFF, 0xD8, 0xFF, code, 0, 11, 8, 0, side, 0, side, 1, 1, 0x11, 0]
        };
        let (small, large, sensor) = (frame(0xC0, 16), frame(0xC0, 90), frame(0xC3, 200));
        let jpegs: [&[u8]; 3] = [&small, &large, &sensor];
        // The first directory ends at 62, where the next begins. Its orientation counts for all.
        let first = [(0x0112, 6), (0x0201, 512), (0x0202, 15), (0x014A, 62)];
        let inner = [(0x0103, 7), (0x0111, 527), (0x0117, 15)];
        let file = raw(
            &[(&first, 0), (&inner, 104), (&[(0x0103, 7), (0x0111, 542), (0x0117, 15)], 0)],
            &jpegs,
        );
        assert_eq!(inside(&file), Some(Rendering { at: 527..542, orientation: 6 }));
        assert_eq!(&file[527..542], &large);
        // The values of a sensor alone are no picture, nor is one that is cut off or packed otherwise.
        assert_eq!(inside(&raw(&[(&[(0x0201, 542), (0x0202, 15)], 0)], &jpegs)), None);
        assert_eq!(inside(&raw(&[(&[(0x0201, 542), (0x0202, 16)], 0)], &jpegs)), None);
        assert_eq!(inside(&raw(&[(&[(0x0103, 1), (0x0111, 527), (0x0117, 15)], 0)], &jpegs)), None);
        // Directories that lead to themselves come to an end.
        assert_eq!(inside(&raw(&[(&[(0x014A, 8)], 8)], &jpegs)), None);
        for end in 0..file.len() {
            let _ = inside(&file[..end]);
        }
        let raf = inside(RAF).unwrap();
        assert_eq!((Some(raf.at), raf.orientation), (facts(RAF).embedded_image, 1));
        assert_eq!(inside(JPEG), None);
    }

    /// The TIFF block inside the camera JPEG.
    fn exif_block() -> Vec<u8> {
        let start = JPEG.windows(6).position(|w| w == b"Exif\0\0").unwrap();
        let length = u16::from_be_bytes([JPEG[start - 2], JPEG[start - 1]]);
        JPEG[start + 6..start - 2 + usize::from(length)].to_vec()
    }

    #[test]
    fn pictures_of_other_types_say_when_they_were_taken() {
        let wanted = |dimensions| MediaFacts { dimensions, ..facts(JPEG) };
        let [png, webp, psd, jxl] = others();
        assert_eq!(facts(&png), wanted(Some((9, 7))));
        assert_eq!(facts(&webp), wanted(Some((9, 7))));
        // A date behind a few parts of the picture is found, and one behind many is not looked for.
        let part = [&0u32.to_be_bytes()[..], b"IDAT", &[0; 4]].concat();
        let late = |count| [&png[..33], &part.repeat(count), &png[33..]].concat();
        assert_eq!(facts(&late(32)), wanted(Some((9, 7))));
        assert_eq!((facts(&late(33)).captured, facts(&late(33)).dimensions), (None, Some((9, 7))));
        assert_eq!(facts(&psd), wanted(Some((9, 7))));
        assert_eq!(facts(&jxl), facts(JPEG));
        let mut avif = HEIC.to_vec();
        avif[8..12].copy_from_slice(b"avif");
        assert_eq!(facts(&avif).captured, facts(JPEG).captured);
    }

    /// A PNG, a WebP, a PSD and a JPEG XL, 9 by 7, with the facts of the camera JPEG.
    fn others() -> [Vec<u8>; 4] {
        let exif = &exif_block()[..];
        let chunk = |kind: &[u8], body: &[u8]| {
            [&(body.len() as u32).to_be_bytes(), kind, body, &[0; 4]].concat()
        };
        let head = [0, 0, 0, 9, 0, 0, 0, 7, 8, 2, 0, 0, 0];
        let png = [
            b"\x89PNG\r\n\x1a\n".to_vec(),
            chunk(b"IHDR", &head),
            chunk(b"eXIf", exif),
            chunk(b"IEND", b""),
        ];

        let chunk = |kind: &[u8], body: &[u8]| {
            let odd = &[0][..body.len() % 2];
            [kind, &(body.len() as u32).to_le_bytes(), body, odd].concat()
        };
        let webp = [
            b"RIFF\0\0\0\0WEBP".to_vec(),
            chunk(b"VP8X", &[8, 0, 0, 0, 8, 0, 0, 6, 0, 0]),
            chunk(b"VP8 ", b"odd"),
            chunk(b"EXIF", &[b"Exif\0\0", exif].concat()),
        ];

        let block = |number: u16, name: &[u8], body: &[u8]| {
            let odd = &[0][..body.len() % 2];
            let size = (body.len() as u32).to_be_bytes();
            [b"8BIM", &number.to_be_bytes() as &[u8], name, &size, body, odd].concat()
        };
        let blocks = [block(1005, b"\0\0", b"odd"), block(1058, b"\x01a", exif)].concat();
        let psd = [
            b"8BPS\0\x01\0\0\0\0\0\0\0\x03\0\0\0\x07\0\0\0\x09\0\x08\0\x03".to_vec(),
            0u32.to_be_bytes().to_vec(),
            (blocks.len() as u32).to_be_bytes().to_vec(),
            blocks,
        ];

        let jxl = [
            b"\0\0\0\x0cJXL \r\n\x87\n".to_vec(),
            boxed(b"ftyp", &[b"jxl \0\0\0\0jxl "]),
            boxed(b"Exif", &[&[0; 4], exif]),
        ];
        [png.concat(), webp.concat(), psd.concat(), jxl.concat()]
    }

    fn olympus() -> Vec<u8> {
        let mut bytes = exif_block();
        let letters = if bytes[0] == b'I' { b"RO" } else { b"OR" };
        bytes[2..4].copy_from_slice(letters);
        bytes
    }

    fn panasonic() -> Vec<u8> {
        let mut bytes = b"IIU\0\x08\0\0\0\x01\0\x2e\0\x07\0".to_vec();
        bytes.extend((JPEG.len() as u32).to_le_bytes());
        bytes.extend(26_u32.to_le_bytes());
        bytes.extend([0; 4]);
        bytes.extend(JPEG);
        bytes
    }

    /// A box of a QuickTime or HEIF file.
    fn boxed(kind: &[u8; 4], contents: &[&[u8]]) -> Vec<u8> {
        let contents = contents.concat();
        [&(contents.len() as u32 + 8).to_be_bytes(), &kind[..], &contents].concat()
    }

    fn canon() -> Vec<u8> {
        let camera = exif_block();
        // The same block again, starting at its Exif directory.
        let mut exposure = camera.clone();
        let little = camera[0] == b'I';
        let tag: &[u8] = if little { &[0x69, 0x87, 4, 0] } else { &[0x87, 0x69, 0, 4] };
        let at = camera.windows(4).position(|w| w == tag).unwrap() + 8;
        exposure.copy_within(at..at + 4, 4);
        let id = 0x85c0_b687_820f_11e0_8111_f4ce_462b_6a48_u128.to_be_bytes();
        let blocks = [boxed(b"CMT1", &[&camera]), boxed(b"CMT2", &[&exposure])].concat();
        let other = boxed(b"uuid", &[&[7; 16], b"something else"]);
        let movie = boxed(b"moov", &[&other, &boxed(b"uuid", &[&id, &blocks])]);
        [boxed(b"ftyp", &[b"crx ", &[0; 4], b"crx isom"]), movie].concat()
    }

    #[test]
    fn other_makers_raw_files_state_their_date() {
        for (maker, bytes) in
            [("Olympus", olympus()), ("Panasonic", panasonic()), ("Canon", canon())]
        {
            let found = facts(&bytes);
            let embedded_image = (maker == "Panasonic").then(|| 26..26 + JPEG.len() as u64);
            assert_eq!(
                found,
                MediaFacts { dimensions: None, embedded_image, ..facts(JPEG) },
                "{maker}"
            );
        }
    }

    /// Tag, kind, count and value.
    type Given<'a> = (u16, u16, u32, &'a [u8]);

    /// A GPS directory at the end of a TIFF block that has none. The block is the one of the
    /// camera JPEG, whose first directory gets one more entry.
    fn with_gps(block: &[u8], entries: &[Given<'_>]) -> Vec<u8> {
        assert_eq!(&block[..2], b"MM");
        let mut out = block.to_vec();
        let first = u32::from_be_bytes(out[4..8].try_into().unwrap()) as usize;
        let count = usize::from(u16::from_be_bytes(out[first..first + 2].try_into().unwrap()));
        let mut directory = out[first..first + 2 + count * 12].to_vec();
        directory[..2].copy_from_slice(&(count as u16 + 1).to_be_bytes());
        let start = out.len();
        out[4..8].copy_from_slice(&(start as u32).to_be_bytes());
        let gps = start + directory.len() + 12 + 4;
        directory.extend([0x88, 0x25, 0, 4, 0, 0, 0, 1]);
        directory.extend((gps as u32).to_be_bytes());
        out.extend(directory);
        out.extend([0; 4]);
        out.extend((entries.len() as u16).to_be_bytes());
        let mut values = Vec::<u8>::new();
        for (tag, kind, count, value) in entries {
            out.extend([tag.to_be_bytes(), kind.to_be_bytes()].concat());
            out.extend(count.to_be_bytes());
            if value.len() <= 4 {
                out.extend(*value);
                out.extend(&[0; 4][value.len()..]);
            } else {
                let at = gps + 2 + entries.len() * 12 + 4 + values.len();
                out.extend((at as u32).to_be_bytes());
                values.extend(*value);
            }
        }
        out.extend([0; 4]);
        out.extend(values);
        out
    }

    fn angles(parts: [(u32, u32); 3]) -> Vec<u8> {
        parts.iter().flat_map(|(a, b)| [a.to_be_bytes(), b.to_be_bytes()].concat()).collect()
    }

    /// 47° 55' 15.6" north, 124° 38' 16.8" west: Rialto Beach.
    fn beach() -> Vec<u8> {
        let (north, west) =
            (angles([(47, 1), (55, 1), (156, 10)]), angles([(124, 1), (38, 1), (1680, 100)]));
        with_gps(
            &exif_block(),
            &[(1, 2, 2, b"N\0"), (2, 5, 3, &north), (3, 2, 2, b"W\0"), (4, 5, 3, &west)],
        )
    }

    fn jpeg_with(block: &[u8]) -> Vec<u8> {
        let length = (block.len() as u16 + 8).to_be_bytes();
        let own = own_exif();
        let (before, after) = (&JPEG[..own.start], &JPEG[own.end..]);
        [before, &[0xFF, 0xE1], &length, b"Exif\0\0", block, after].concat()
    }

    /// The whole Exif segment of the camera JPEG.
    fn own_exif() -> Range<usize> {
        let start = JPEG.windows(6).position(|w| w == b"Exif\0\0").unwrap() - 4;
        let length = u16::from_be_bytes([JPEG[start + 2], JPEG[start + 3]]);
        start..start + 2 + usize::from(length)
    }

    fn here() -> Located {
        Located::At(Position::new(47.921, -124.638).unwrap())
    }

    #[test]
    fn a_photo_says_where_it_was_taken() {
        let found = facts(&jpeg_with(&beach()));
        assert_eq!(found, MediaFacts { located: here(), ..facts(JPEG) }, "and all else as before");
        let start = facts(RAF).embedded_image.unwrap().start as usize;
        let raf = [&RAF[..start], &jpeg_with(&beach())].concat();
        assert_eq!(facts(&raf).located, here());
        assert_eq!(facts(&beach()).located, here(), "a TIFF");
        for other in ALL.iter().chain(&[&olympus()[..], &panasonic(), &canon()]) {
            assert_eq!(facts(other).located, Located::Nowhere);
        }
    }

    #[test]
    fn canon_keeps_the_place_in_a_box_of_its_own() {
        // Its first directory is the GPS directory itself.
        let mut block = beach();
        let tag = block.windows(4).position(|w| w == [0x88, 0x25, 0, 4]).unwrap() + 8;
        block.copy_within(tag..tag + 4, 4);
        let whole = canon();
        let at = whole.windows(4).position(|w| w == b"CMT2").unwrap() - 4;
        let extra = boxed(b"CMT4", &[&block]);
        let mut bytes = [&whole[..at], &extra, &whole[at..]].concat();
        let sizes = [b"moov", b"uuid"]
            .map(|kind| bytes[..at].windows(4).rposition(|w| w == kind).unwrap() - 4);
        for size in sizes {
            let old = u32::from_be_bytes(bytes[size..size + 4].try_into().unwrap());
            bytes[size..size + 4].copy_from_slice(&(old + extra.len() as u32).to_be_bytes());
        }
        assert_eq!(facts(&bytes), MediaFacts { located: here(), ..facts(&whole) });
    }

    #[test]
    fn a_position_that_is_none_counts_as_nowhere() {
        let north = angles([(47, 1), (55, 1), (0, 1)]);
        let west = angles([(124, 1), (38, 1), (0, 1)]);
        let zero = angles([(0, 1); 3]);
        let broken = angles([(47, 1), (55, 0), (0, 1)]);
        let far = angles([(91, 1), (0, 1), (0, 1)]);
        let located =
            |entries: &[Given<'_>]| facts(&jpeg_with(&with_gps(&exif_block(), entries))).located;
        let (n, w): (Given<'_>, Given<'_>) = ((1, 2, 2, b"N\0"), (3, 2, 2, b"W\0"));
        assert!(matches!(located(&[n, (2, 5, 3, &north), w, (4, 5, 3, &west)]), Located::At(_)));
        let cases: [&[Given<'_>]; 9] = [
            &[],
            &[(2, 5, 3, &north), w, (4, 5, 3, &west)],
            &[(1, 2, 2, b"X\0"), (2, 5, 3, &north), w, (4, 5, 3, &west)],
            &[n, (2, 5, 3, &north), w],
            &[n, (2, 5, 3, &zero), w, (4, 5, 3, &zero)],
            &[n, (2, 5, 3, &broken), w, (4, 5, 3, &west)],
            &[n, (2, 5, 3, &far), w, (4, 5, 3, &west)],
            &[n, (2, 3, 3, &north), w, (4, 5, 3, &west)],
            &[n, (2, 5, 3, &north), w, (4, 5, 3, &west), (9, 2, 2, b"V\0")],
        ];
        for entries in cases {
            assert_eq!(located(entries), Located::Nowhere, "{entries:?}");
        }
    }

    #[test]
    fn a_file_that_cannot_be_read_so_far_does_not_say_nowhere() {
        let whole = jpeg_with(&beach());
        let start = own_exif().start + 10;
        for cut in start..start + beach().len() {
            assert_eq!(facts(&whole[..cut]).located, Located::Unclear, "cut at {cut}");
        }
        for unknown in [&b"RIFF\0\0\0\0AVI LIST"[..], b"GIF89a          ", &[0; 64]] {
            assert_eq!(facts(unknown).located, Located::Unclear);
        }
        let [png, webp, psd, _] = others();
        for file in [&png, &webp, &psd] {
            assert_eq!(facts(file).located, Located::Nowhere);
        }
        // Without the last chunk that says so, a WebP was still read to its end.
        assert_eq!(
            facts(&webp[..webp.len() - 8 - exif_block().len() - 6]).located,
            Located::Nowhere
        );
        // A picture without any description of itself was read all the same.
        let bare = [&JPEG[..own_exif().start], &JPEG[own_exif().end..]];
        assert_eq!(facts(&bare.concat()).located, Located::Nowhere);
        assert_eq!(facts(&HEIC[..HEIC.len() / 8]).located, Located::Unclear);
    }

    #[test]
    fn a_video_says_where_it_was_taken() {
        let text = b"+47.9210-124.6380+010.5/";
        let old = boxed(b"\xA9xyz", &[&(text.len() as u16).to_be_bytes(), &[0x15, 0xC7], text]);
        let movie = |parts: &[&[u8]]| {
            facts(&[boxed(b"ftyp", &[b"qt  "]), boxed(b"moov", parts)].concat()).located
        };
        assert_eq!(movie(&[&boxed(b"udta", &[&old])]), here());
        // Apple's udta ends with four zeros.
        assert_eq!(movie(&[&boxed(b"udta", &[&old, &[0; 4]])]), here());
        let name = b"com.apple.quicktime.location.ISO6709";
        let n = u32::to_be_bytes;
        let key = [&n(name.len() as u32 + 8)[..], b"mdta", name].concat();
        let keys = boxed(b"keys", &[&n(0), &n(1), &key]);
        let data = boxed(b"data", &[&n(1), &n(0), text]);
        let item = [&n(data.len() as u32 + 8)[..], &n(1), &data].concat();
        let meta = boxed(b"meta", &[&keys, &boxed(b"ilst", &[&item])]);
        assert_eq!(movie(&[&meta]), here());
        assert_eq!(movie(&[&boxed(b"udta", &[])]), Located::Nowhere);
        assert_eq!(movie(&[&meta[..meta.len() - 1]]), Located::Unclear, "damaged");
    }

    #[test]
    fn only_a_local_capture_time_is_a_capture_time() {
        assert_eq!(captured(MOV).as_deref(), Some("2026-12-20T09:30:00"));
        assert_eq!(facts(MOV).camera.as_deref(), Some("iPhone 17 Pro"));
        assert_eq!(facts(MOV).duration, Some((200, 1000)));
        // This one has a UTC header time only.
        assert_eq!(captured(ALL[5]), None);
        // A JPEG that was digitised and modified, but not captured.
        let mut edited = JPEG.to_vec();
        let tag = edited.windows(4).position(|w| w == [0x90, 0x03, 0, 2]).unwrap();
        edited[tag + 1] = 0xF0;
        assert_eq!(captured(&edited), None);
        assert_eq!(captured(b"folium/v1/DSCF0001.RAF"), None);
    }

    #[test]
    fn both_halves_of_a_live_photo_carry_one_identifier() {
        let [still, motion] = [ALL[6], ALL[7]].map(facts);
        assert_eq!(still.live_photo.as_deref(), Some("7E0A4B52-1C3D-4E5F-8A9B-0123456789AB"));
        assert_eq!(still.live_photo, motion.live_photo);
        assert_eq!(still.camera.as_deref(), Some("Apple iPhone 17 Pro"));
        assert!(ALL[..6].iter().all(|file| facts(file).live_photo.is_none()));
    }

    #[test]
    fn damage_never_panics_or_runs_away() {
        let (olympus, panasonic, canon) = (olympus(), panasonic(), canon());
        let others = others();
        let others = others.iter().map(Vec::as_slice);
        for file in ALL.into_iter().chain([&olympus[..], &panasonic, &canon]).chain(others) {
            for cut in (0..file.len()).step_by(7) {
                facts(&file[..cut]);
            }
            for at in (0..file.len().min(2000)).step_by(3) {
                for value in [0x00, 0xFF] {
                    let mut bytes = file.to_vec();
                    bytes[at] = value;
                    let mut reads = 0;
                    let _ = read_facts(u64::MAX, |offset, buffer: &mut [u8]| {
                        reads += usize::from(offset % BLOCK == 0);
                        // An endless file, so that only the budget can stop it.
                        let rest = &bytes[offset as usize % bytes.len()..];
                        let count = rest.len().min(buffer.len());
                        buffer[..count].copy_from_slice(&rest[..count]);
                        Ok::<_, ()>(count)
                    });
                    assert!(reads <= 512);
                }
            }
        }
    }

    #[test]
    fn a_read_error_is_passed_on() {
        let failed = read_facts(100, |_, _: &mut [u8]| Err("card gone"));
        assert_eq!(failed, Err("card gone"));
    }
}
