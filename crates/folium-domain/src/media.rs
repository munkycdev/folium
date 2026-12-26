use crate::ArchivePath;
use alloc::{collections::BTreeMap, format, string::String, vec::Vec};
use core::{fmt, str::FromStr};

/// What a file is, judged by its extension. A label, never evidence of content.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum MediaKind {
    /// A camera original, such as RAF.
    Raw,
    /// A rendered still, such as a camera JPEG.
    Image,
    /// A video or the motion part of a Live Photo.
    Video,
    /// Data that belongs to another file, such as XMP.
    Sidecar,
    /// Not a type Folium imports. Reported to the photographer, never dropped.
    #[default]
    Unrecognised,
}

impl MediaKind {
    /// Classifies a file name.
    pub fn of(name: &str) -> Self {
        let extension = name.rsplit_once('.').map_or("", |(_, e)| e).to_ascii_lowercase();
        match extension.as_str() {
            "raf" | "dng" | "nef" | "cr2" | "cr3" | "arw" | "orf" | "rw2" | "pef" => Self::Raw,
            "jpg" | "jpeg" | "heic" | "heif" | "hif" | "png" | "tif" | "tiff" => Self::Image,
            "mov" | "mp4" | "m4v" | "avi" | "mts" | "m2ts" => Self::Video,
            "xmp" | "aae" | "thm" | "lrv" | "wav" => Self::Sidecar,
            _ => Self::Unrecognised,
        }
    }

    /// Stable text used in the catalog.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Raw => "raw",
            Self::Image => "image",
            Self::Video => "video",
            Self::Sidecar => "sidecar",
            Self::Unrecognised => "unrecognised",
        }
    }
}

/// When the shutter was released, in the camera's own clock with no time zone.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct CaptureTime {
    year: u16,
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
}

/// The text was not a real `YYYY-MM-DDTHH:MM:SS` moment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ParseCaptureTimeError;

impl fmt::Display for ParseCaptureTimeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("expected YYYY-MM-DDTHH:MM:SS")
    }
}

impl core::error::Error for ParseCaptureTimeError {}

impl FromStr for CaptureTime {
    type Err = ParseCaptureTimeError;

    fn from_str(text: &str) -> Result<Self, Self::Err> {
        let field = |range: core::ops::Range<usize>| -> Option<u16> {
            let digits = text.get(range)?;
            digits.bytes().all(|b| b.is_ascii_digit()).then(|| digits.parse().ok())?
        };
        let small = |range| field(range).and_then(|n| u8::try_from(n).ok());
        let parse = || {
            let shape = [(4, b'-'), (7, b'-'), (10, b'T'), (13, b':'), (16, b':')];
            let bytes = text.as_bytes();
            if bytes.len() != 19 || shape.iter().any(|&(i, c)| bytes[i] != c) {
                return None;
            }
            let time = Self {
                year: field(0..4)?,
                month: small(5..7)?,
                day: small(8..10)?,
                hour: small(11..13)?,
                minute: small(14..16)?,
                second: small(17..19)?,
            };
            let leap = time.year % 4 == 0 && (time.year % 100 != 0 || time.year % 400 == 0);
            let days = match time.month {
                2 => 28 + u8::from(leap),
                4 | 6 | 9 | 11 => 30,
                1..=12 => 31,
                _ => return None,
            };
            // Cameras that lost their clock write zeros. That is unknown, not a date.
            ((1..=days).contains(&time.day)
                && time.year >= 1826
                && time.hour < 24
                && time.minute < 60
                && time.second < 60)
                .then_some(time)
        };
        parse().ok_or(ParseCaptureTimeError)
    }
}

impl fmt::Display for CaptureTime {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let Self { year, month, day, hour, minute, second } = self;
        write!(f, "{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}")
    }
}

/// The `attempt`-th place to try for a file, counting from zero.
///
/// Files go under their capture date. An unknown date gets its own folder and is
/// flagged for review; the import date is never used in its place. Later
/// attempts add a number, because an existing file is never replaced.
pub fn archive_candidate(
    name: &str,
    captured: Option<CaptureTime>,
    attempt: u32,
) -> Result<ArchivePath, crate::ArchivePathError> {
    let name = name.rsplit('/').next().unwrap_or(name);
    let folder = captured.map_or_else(
        || String::from("Undated"),
        |t| format!("{0:04}/{0:04}-{1:02}-{2:02}", t.year, t.month, t.day),
    );
    let name = match (attempt, name.rsplit_once('.')) {
        (0, _) => String::from(name),
        (n, Some((stem, extension))) => format!("{stem}-{}.{extension}", n + 1),
        (n, None) => format!("{name}-{}", n + 1),
    };
    ArchivePath::new(format!("{folder}/{name}"))
}

/// Counts for a sentence like "134 photos and 3 videos".
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ShootCount {
    /// A RAW and an image with the same name in the same folder. This is a
    /// suggestion for display (ADR 002), not a confirmed pairing.
    pub raw_image_pairs: usize,
    /// RAW files or images without such a partner.
    pub single_photos: usize,
    /// Video files.
    pub videos: usize,
}

/// Counts what a list of card paths appears to contain.
pub fn count_shoot<'a>(names: impl IntoIterator<Item = &'a str>) -> ShootCount {
    let mut stems: BTreeMap<String, Vec<MediaKind>> = BTreeMap::new();
    let mut count = ShootCount::default();
    for name in names {
        match MediaKind::of(name) {
            MediaKind::Video => count.videos += 1,
            kind @ (MediaKind::Raw | MediaKind::Image) => {
                let stem = name.rsplit_once('.').map_or(name, |(s, _)| s);
                stems.entry(stem.to_ascii_uppercase()).or_default().push(kind);
            }
            MediaKind::Sidecar | MediaKind::Unrecognised => {}
        }
    }
    for kinds in stems.values() {
        let raws = kinds.iter().filter(|k| **k == MediaKind::Raw).count();
        if kinds.len() == 2 && raws == 1 {
            count.raw_image_pairs += 1;
        } else {
            count.single_photos += kinds.len();
        }
    }
    count
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloc::string::ToString;

    #[test]
    fn dates_parse_only_when_real() {
        let text = "2024-02-29T23:59:58";
        assert_eq!(text.parse::<CaptureTime>().unwrap().to_string(), text);
        for bad in [
            "",
            "2023-02-29T00:00:00",
            "0000-00-00T00:00:00",
            "2026-13-01T00:00:00",
            "2026-04-31T00:00:00",
            "2026-01-01T24:00:00",
            "2026-01-01 00:00:00",
            "2026-+1-01T00:00:00",
            "2026-01-01T00:00:00Z",
        ] {
            assert!(bad.parse::<CaptureTime>().is_err(), "{bad:?}");
        }
    }

    #[test]
    fn collisions_get_a_new_name_and_unknown_dates_their_own_folder() {
        let taken = "2026-12-20T09:30:00".parse().ok();
        let path = |name, time, n| archive_candidate(name, time, n).unwrap().to_string();
        assert_eq!(path("DCIM/100_FUJI/A.RAF", taken, 0), "2026/2026-12-20/A.RAF");
        assert_eq!(path("DCIM/100_FUJI/A.RAF", taken, 1), "2026/2026-12-20/A-2.RAF");
        assert_eq!(path("A", None, 2), "Undated/A-3");
        assert!(archive_candidate("..", None, 0).is_err());
    }

    #[test]
    fn counts_pairs_by_name_within_a_folder() {
        let count = count_shoot(["1/A.RAF", "1/A.JPG", "2/A.JPG", "1/B.jpg", "1/C.MOV", "1/A.XMP"]);
        assert_eq!(count, ShootCount { raw_image_pairs: 1, single_photos: 2, videos: 1 });
    }
}
