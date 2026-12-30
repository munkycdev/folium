//! What a guest gets of a photo: the picture and nothing else (ADR 030).

use crate::facts::orientation_in;
use alloc::vec::Vec;
use core::fmt;

/// The longer side of the picture for the wall of an album, at most.
pub const SMALL_SIDE: u32 = 1024;
/// The longer side of the picture that fills the screen, at most.
pub const LARGE_SIDE: u32 = 2048;
/// More than this the site does not take, in bytes.
pub const MOST_BYTES: usize = 8 << 20;

/// A JPEG that holds a picture and nothing else. Its colours are sRGB, which a file without a
/// profile means.
#[derive(Clone, PartialEq, Eq)]
pub struct GuestPicture {
    bytes: Vec<u8>,
    width: u32,
    height: u32,
}

impl fmt::Debug for GuestPicture {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "GuestPicture({} × {}, {} bytes)", self.width, self.height, self.bytes.len())
    }
}

/// Why a picture is not for guests.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NotForGuests {
    /// It is no whole JPEG of the ordinary kinds.
    NotAJpeg,
    /// Its colours would look wrong without the profile that a guest picture does not have.
    OtherColours,
    /// It has to be turned before it is seen, and a guest picture can't say so.
    NotUpright,
    /// It has more pixels or bytes than guests get.
    TooLarge,
    /// The small picture does not show the same as the large one.
    OtherShape,
}

impl fmt::Display for NotForGuests {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::NotAJpeg => "it is no whole JPEG",
            Self::OtherColours => "its colours are not sRGB",
            Self::NotUpright => "it does not stand upright",
            Self::TooLarge => "it is too large for guests",
            Self::OtherShape => "the small picture has another shape than the large one",
        })
    }
}

impl core::error::Error for NotForGuests {}

use NotForGuests::*;

/// A JFIF header that says nothing: no density, no smaller picture.
const HEADER: [u8; 18] = *b"\xFF\xE0\0\x10JFIF\0\x01\x02\0\0\x01\0\x01\0\0";

impl GuestPicture {
    /// Takes the picture out of a JPEG and leaves everything else behind: camera, time, place, names, remarks,
    /// smaller pictures and what stands behind the end.
    pub fn from_jpeg(jpeg: &[u8], longest: u32) -> Result<Self, NotForGuests> {
        let mut bytes = Vec::with_capacity(jpeg.len());
        bytes.extend_from_slice(&[0xFF, 0xD8]);
        bytes.extend_from_slice(&HEADER);
        for part in parts(jpeg) {
            let Part { kind, whole, content } = part?;
            match kind {
                0xE1 if orientation_in(&[&[0xFF, 0xD8], whole, &[0xFF, 0xDA]].concat())
                    .is_some_and(|turned| turned > 1) =>
                {
                    return Err(NotUpright);
                }
                // Without a profile a picture is sRGB. Any other colours would change.
                0xE2 if content.starts_with(b"ICC_PROFILE\0") && !says_srgb(content) => {
                    return Err(OtherColours);
                }
                // Adobe's mark says how the colours are written. 1 is the usual way.
                0xEE if content.starts_with(b"Adobe") && content.get(11) != Some(&1) => {
                    return Err(OtherColours);
                }
                0xE0..=0xEF | 0xFE => {}
                _ => bytes.extend_from_slice(whole),
            }
        }
        let (width, height) = look(&bytes)?;
        if width.max(height) > longest || bytes.len() > MOST_BYTES {
            return Err(TooLarge);
        }
        Ok(Self { bytes, width, height })
    }

    /// One that was made earlier, or that the site has sent. Nothing is left out of it: what is too much is a fault.
    pub fn whole(bytes: Vec<u8>) -> Result<Self, NotForGuests> {
        let (width, height) = look(&bytes)?;
        if width.max(height) > LARGE_SIDE || bytes.len() > MOST_BYTES {
            return Err(TooLarge);
        }
        Ok(Self { bytes, width, height })
    }

    /// The file.
    #[must_use]
    pub fn bytes(&self) -> &[u8] {
        &self.bytes
    }

    /// Width and height in pixels.
    #[must_use]
    pub fn size(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    /// Whether this is the small picture of that large one. A pixel of the shorter side can be
    /// lost when a picture is made smaller.
    pub fn is_small_one_of(&self, large: &Self) -> Result<(), NotForGuests> {
        let [w, h, big_w, big_h] =
            [self.width, self.height, large.width, large.height].map(i64::from);
        if (w * big_h - h * big_w).abs() > big_w.max(big_h) || w > big_w || h > big_h {
            return Err(OtherShape);
        }
        if self.width.max(self.height) > SMALL_SIDE { Err(TooLarge) } else { Ok(()) }
    }
}

/// Whether the profile has the name of plain sRGB, and not that of one of its relatives with other colours. The name is
/// written in one byte for each letter or in two.
fn says_srgb(content: &[u8]) -> bool {
    let name = || {
        let profile = content.get(14..)?;
        let number =
            |at: usize| Some(u32::from_be_bytes(*profile.get(at..)?.first_chunk()?) as usize);
        let entries = (0..number(128)?.min(100)).map(|entry| 132 + 12 * entry);
        let entry =
            entries.into_iter().find(|at| profile.get(*at..at + 4) == Some(&b"desc"[..]))?;
        let (at, size) = (number(entry + 4)?, number(entry + 8)?);
        let said = profile.get(at..at.checked_add(size)?)?;
        let text = match said.get(..4)? {
            b"desc" => said.get(12..)?.split(|letter| *letter == 0).next()?.to_vec(),
            // The first of several languages.
            b"mluc" => {
                let part =
                    |at: usize| Some(u32::from_be_bytes(*said.get(at..)?.first_chunk()?) as usize);
                let (length, start) = (part(20)?, part(24)?);
                let wide = said.get(start..start.checked_add(length)?)?;
                wide.iter().copied().filter(|letter| *letter != 0).collect()
            }
            _ => return None,
        };
        Some(text)
    };
    name().is_some_and(|name| {
        name.starts_with(b"sRGB IEC61966-2") || name == b"sRGB" || name == b"sRGB built-in"
    })
}

/// The size of a picture that holds nothing else. The site looks at a file in the same way (`GuestPicture.cs`),
/// so that a mistake shows on the Mac and not only after it was sent.
fn look(file: &[u8]) -> Result<(u32, u32), NotForGuests> {
    let (mut size, mut colours, mut scans, mut at) = (None, 0, 0, 2);
    for part in parts(file) {
        let Part { kind, whole, content } = part?;
        // Nothing stands between the parts.
        if whole.as_ptr() != file[at..].as_ptr() {
            return Err(NotAJpeg);
        }
        at += whole.len();
        match (kind, content) {
            (0xDB, content) if are_tables(content, |t| 1 + if t[0] < 16 { 64 } else { 128 }) => {}
            (0xC4, content) if are_tables(content, codes) => {}
            // The distance of restarts.
            (0xDD, [_, _]) => {}
            (0xE0, content) if *content == HEADER[4..] => {}
            // JFIF of another program, which says nothing more.
            (0xE0, [b'J', b'F', b'I', b'F', 0, _, _, _, _, _, _, _, 0, 0]) => {}
            (0xC0..=0xC2, &[_, h0, h1, w0, w1, count, ref each @ ..])
                if each.len() == 3 * usize::from(count) && size.is_none() =>
            {
                size = Some([[w0, w1], [h0, h1]].map(|s| u32::from(u16::from_be_bytes(s))));
                // Some programs write red, green and blue as they are, and name them so.
                let is_plain = each.chunks(3).map(|c| c[0]).eq(*b"RGB");
                colours = if is_plain { 0 } else { count };
            }
            (0xDA, [count, rest @ ..])
                if size.is_some() && rest.len() == 3 + 2 * usize::from(*count) =>
            {
                scans += 1;
            }
            (0xD9, _) => {}
            _ => return Err(NotAJpeg),
        }
    }
    match size {
        Some([width, height]) if width > 0 && height > 0 && scans > 0 && at == file.len() => {
            // Four are printing colours.
            if matches!(colours, 1 | 3) { Ok((width, height)) } else { Err(OtherColours) }
        }
        _ => Err(NotAJpeg),
    }
}

/// The length of a table of codes: 16 counts, and as many values as they say.
fn codes(table: &[u8]) -> usize {
    17 + table.iter().skip(1).take(16).map(|count| usize::from(*count)).sum::<usize>()
}

/// Whole tables and nothing behind them.
fn are_tables(mut content: &[u8], length: impl Fn(&[u8]) -> usize) -> bool {
    while !content.is_empty() {
        match content.get(length(content)..) {
            Some(rest) => content = rest,
            None => return false,
        }
    }
    true
}

/// A part of a JPEG. That of a scan goes to the end of its data.
struct Part<'a> {
    kind: u8,
    whole: &'a [u8],
    content: &'a [u8],
}

/// The parts between the beginning and the end of a JPEG, with the end. What follows it is left out.
fn parts(file: &[u8]) -> impl Iterator<Item = Result<Part<'_>, NotForGuests>> {
    let mut at = file.starts_with(&[0xFF, 0xD8]).then_some(2);
    let mut is_first = true;
    core::iter::from_fn(move || {
        let begun = core::mem::take(&mut is_first);
        let Some(start) = at.take() else { return begun.then_some(Err(NotAJpeg)) };
        let part = part_at(file, start);
        if let Some((part, next)) = &part
            && part.kind != 0xD9
        {
            at = Some(*next);
        }
        Some(part.map(|(part, _)| part).ok_or(NotAJpeg))
    })
}

fn part_at(file: &[u8], mut start: usize) -> Option<(Part<'_>, usize)> {
    if *file.get(start)? != 0xFF {
        return None;
    }
    // More of these may stand in front of a mark.
    while *file.get(start + 1)? == 0xFF {
        start += 1;
    }
    let kind = file[start + 1];
    if kind == 0xD9 {
        return Some((Part { kind, whole: &file[start..start + 2], content: &[] }, start + 2));
    }
    let length = usize::from(u16::from_be_bytes([*file.get(start + 2)?, *file.get(start + 3)?]));
    let content = file.get(start + 4..start + 2 + length)?;
    let mut end = start + 2 + length;
    if kind == 0xDA {
        // The data ends at the next mark that is neither a stuffed byte nor a restart.
        let is_data = |two: &[u8]| two[0] != 0xFF || matches!(two[1], 0 | 0xD0..=0xD7);
        end += file.get(end..)?.windows(2).position(|two| !is_data(two))?;
    }
    Some((Part { kind, whole: file.get(start..end)?, content }, end))
}

#[cfg(test)]
mod tests;
