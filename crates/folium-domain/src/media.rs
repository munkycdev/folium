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

// What enters the catalog stays, so an ending that mostly means something else is in none of
// these: `ts` and `mod` (a camcorder's video, and program text), `dat`, `cap` and `ptx`. PDF and
// the files of drawing programs are documents. Settings that lie in a folder of their own (`nksc`,
// `cos`, `cop`, `cot`) wait until Folium can keep that folder beside the photo. ADR 019 has the
// reasons.

/// What cameras write as RAW, by maker. macOS 26 shows most of these.
const RAW: &[&str] = &[
    "raf", "dng", "gpr", // Fujifilm, Adobe and many others, GoPro
    "cr2", "cr3", "crw", // Canon
    "nef", "nefx", "nrw", // Nikon
    "arw", "arq", "axr", "srf", "sr2", // Sony
    "orf", "ori", "rw2", "rwl", "raw", // Olympus and OM System, Panasonic, Leica
    "pef", "srw", "x3f", "erf", "mrw", // Pentax, Samsung, Sigma, Epson, Minolta
    "3fr", "fff", "iiq", "mos", "mef", // Hasselblad, Imacon, Phase One, Leaf, Mamiya
    "dcr", "kdc", "k25", "dcs", "bay", "mdc", "dxo", // Kodak, Casio, Minolta, DxO
];
const IMAGES: &[&str] = &[
    "jpg", "jpeg", "jpe", "jfif", "jif", "mpo", "jps", "insp", // JPEG, also two in one
    "heic", "heif", "heics", "hif", "avci", "avif", "avifs", "jxl", "webp", "gif", "png", "apng",
    "tif", "tiff", "psd", "psb", "bmp", "dib", "tga", "ico", "icns", "pict", "pct", "pic", "sgi",
    "jp2", "j2k", "j2c", "jpf", "jpx", "exr", "hdr", "pbm", "pgm", "ppm", "pnm", "pfm", "dds",
    "ktx", "ktx2", "astc", "pvr", "dcm", // Surfaces for games, and medical pictures
];
const VIDEOS: &[&str] = &[
    "mov", "qt", "mp4", "m4v", "avi", "divx", "mts", "m2ts", "m2t", "tod", "mpg", "mpeg", "mpe",
    "m1v", "m2v", "vob", "3gp", "3gpp", "3g2", "wmv", "asf", "flv", "f4v", "mkv", "webm", "ogv",
    "mxf", "dv", "insv", "360", "r3d", "braw", "crm",
];
/// Settings of other programs, small proxies of a camera, voice notes and subtitles of a flight.
const COMPANIONS: &[&str] = &[
    "xmp", "aae", "acr", "dop", "pp3", "arp", "on1", "vrd", "dr4", "mie", "thm", "lrv", "lrf",
    "wav", "srt",
];

impl MediaKind {
    /// Classifies a file name.
    pub fn of(name: &str) -> Self {
        let extension = name.rsplit_once('.').map_or("", |(_, e)| e).to_ascii_lowercase();
        let among = |list: &[&str]| list.contains(&extension.as_str());
        if among(RAW) {
            Self::Raw
        } else if among(IMAGES) {
            Self::Image
        } else if among(VIDEOS) {
            Self::Video
        } else if among(COMPANIONS) {
            Self::Sidecar
        } else {
            Self::Unrecognised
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

/// A day on the calendar, for a photo whose time nobody knows.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Day(CaptureTime);

impl From<CaptureTime> for Day {
    fn from(time: CaptureTime) -> Self {
        Self(CaptureTime { hour: 0, minute: 0, second: 0, ..time })
    }
}

impl FromStr for Day {
    type Err = ParseCaptureTimeError;

    /// Reads `YYYY-MM-DD`.
    fn from_str(text: &str) -> Result<Self, Self::Err> {
        format!("{text}T00:00:00").parse().map(Self)
    }
}

impl fmt::Display for Day {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let CaptureTime { year, month, day, .. } = self.0;
        write!(f, "{year:04}-{month:02}-{day:02}")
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
    let folder = captured.map_or_else(|| String::from(UNDATED), |t| folder_of(t.into()));
    ArchivePath::new(format!("{folder}/{}", numbered(file_name(name), attempt)))
}

/// Where photos without a date are kept on the archive drive.
pub const UNDATED: &str = "Undated";
/// Where duplicates are moved to. Dave cleans it by hand, so nothing in it counts as a copy.
pub const ASIDE: &str = "Duplicates";

/// Whether a file lies in the folder for duplicates. Most drives do not tell capitals apart.
pub fn is_aside(path: &str) -> bool {
    path.split_once('/').is_some_and(|(top, _)| top.eq_ignore_ascii_case(ASIDE))
}

/// Whether a file lies in the folder for photos without a date.
pub fn is_undated(path: &str) -> bool {
    path.split_once('/').is_some_and(|(top, _)| top == UNDATED)
}

fn folder_of(day: Day) -> String {
    let day = format!("{day}");
    format!("{}/{day}", &day[..4])
}

/// The `attempt`-th place for a duplicate: its old path, below the folder for duplicates.
pub fn aside_place(path: &str, attempt: u32) -> Result<ArchivePath, crate::ArchivePathError> {
    let (folder, name) = path.rsplit_once('/').map_or(("", path), |(folder, name)| (folder, name));
    let slash = if folder.is_empty() { "" } else { "/" };
    ArchivePath::new(format!("{ASIDE}/{folder}{slash}{}", numbered(name, attempt)))
}

/// The `attempt`-th place for a photo or video once its day is known.
pub fn dated_place(
    path: &str,
    day: Day,
    attempt: u32,
) -> Result<ArchivePath, crate::ArchivePathError> {
    ArchivePath::new(format!("{}/{}", folder_of(day), numbered(file_name(path), attempt)))
}

fn file_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

/// The day, and the time if there is one, that a camera or a phone wrote into the name of a file:
/// `IMG_20190704_153012`, `PXL_20190704_153012345`, `2019-07-04 15.30.12` or
/// `IMG-20190704-WA0001`. Numbers that only look like a date are none, so the date has to stand
/// alone, and before 1990 no camera wrote one.
pub fn date_in_name(path: &str) -> Option<(Day, Option<CaptureTime>)> {
    let name = stem(file_name(path)).as_bytes();
    let digits = |from: usize, count: usize| -> Option<&str> {
        let part = name.get(from..from + count)?;
        part.iter().all(u8::is_ascii_digit).then(|| core::str::from_utf8(part).ok())?
    };
    let is_digit = |at: usize| name.get(at).is_some_and(u8::is_ascii_digit);
    let between = |at: usize, marks: &[u8]| name.get(at).is_some_and(|b| marks.contains(b));
    (0..name.len()).filter(|&at| at == 0 || !is_digit(at - 1)).find_map(|at| {
        let year = digits(at, 4)?;
        let (month, day, end) = if between(at + 4, b"-_.") && between(at + 7, b"-_.") {
            (digits(at + 5, 2)?, digits(at + 8, 2)?, at + 10)
        } else {
            (digits(at + 4, 2)?, digits(at + 6, 2)?, at + 8)
        };
        if is_digit(end) || year < "1990" {
            return None;
        }
        let date: Day = format!("{year}-{month}-{day}").parse().ok()?;
        let time = || {
            let from = end + 1;
            if !between(end, b"-_. T") {
                return None;
            }
            let (minute, second, end) = if between(from + 2, b"-.:") && between(from + 5, b"-.:") {
                (from + 3, from + 6, from + 8)
            } else {
                (from + 2, from + 4, from + 6)
            };
            let (hour, minute, second) = (digits(from, 2)?, digits(minute, 2)?, digits(second, 2)?);
            // A Pixel writes thousandths after the seconds.
            let more = (end..).take_while(|&at| is_digit(at)).count();
            (more == 0 || more == 3)
                .then(|| format!("{date}T{hour}:{minute}:{second}").parse().ok())?
        };
        Some((date, time()))
    })
}

/// A file name with a number for every attempt but the first.
fn numbered(name: &str, attempt: u32) -> String {
    match (attempt, name.rsplit_once('.')) {
        (0, _) => String::from(name),
        // With a dash it could get the name of another photo's companion.
        (n, Some((stem, extension))) if MediaKind::of(name) == MediaKind::Sidecar => {
            format!("{stem}.{}.{extension}", n + 1)
        }
        (n, Some((stem, extension))) => format!("{stem}-{}.{extension}", n + 1),
        (n, None) => format!("{name}-{}", n + 1),
    }
}

/// The photo that a companion says it belongs to, by the name both have. `DSCF1.RAF.xmp` names the
/// photo in full. `DSCF1.XMP` leaves its ending out.
pub fn stem(path: &str) -> &str {
    path.rsplit_once('.').map_or(path, |(stem, _)| stem)
}

/// Whether a companion says by its name that it belongs to that photo. `DSCF1.2.XMP` is what
/// Folium calls a second version. Capitals make no difference, as on most drives of a Mac.
pub fn is_beside(companion: &str, photo: &str) -> bool {
    let name = stem(companion);
    let first = name.rsplit_once('.').and_then(|(first, number)| {
        (!number.is_empty() && number.bytes().all(|b| b.is_ascii_digit())).then_some(first)
    });
    [Some(name), first]
        .into_iter()
        .flatten()
        .any(|name| name.eq_ignore_ascii_case(photo) || name.eq_ignore_ascii_case(stem(photo)))
}

/// Where a companion goes so that it lies beside its photo, under the name that the photo got
/// there. `photo` is how the photo was called where both came from.
pub fn beside(
    companion: &str,
    photo: &str,
    there: &ArchivePath,
    attempt: u32,
) -> Option<ArchivePath> {
    let there = there.as_str();
    let after = |name: &str| {
        let (first, ending) = companion.split_at_checked(name.len())?;
        first.eq_ignore_ascii_case(name).then_some(ending)
    };
    let place = if let Some(ending) = after(photo) {
        format!("{there}{ending}")
    } else {
        format!("{}{}", stem(there), after(stem(photo))?)
    };
    let place = match (attempt, place.rsplit_once('.')) {
        (0, _) => place,
        (n, Some((stem, ending))) => format!("{stem}.{}.{ending}", n + 1),
        (_, None) => return None,
    };
    ArchivePath::new(place).ok()
}

/// The name for a companion whose own name would put it beside a photo that is not its own.
pub fn beside_none(companion: &str) -> String {
    let ending = companion.rsplit_once('.').map_or("", |(_, ending)| ending);
    format!("{} (other photo).{ending}", stem(companion))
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
    fn an_ending_is_in_one_list_and_says_nothing_else() {
        let lists = [RAW, IMAGES, VIDEOS, COMPANIONS];
        let kinds = [MediaKind::Raw, MediaKind::Image, MediaKind::Video, MediaKind::Sidecar];
        let mut seen = alloc::collections::BTreeSet::new();
        for (list, kind) in lists.into_iter().zip(kinds) {
            for ending in list {
                assert!(seen.insert(ending), "{ending} twice");
                assert_eq!(MediaKind::of(&format!("A.{}", ending.to_uppercase())), kind);
            }
        }
        for other in ["go.mod", "app.ts", "flight.gpx", "letter.pdf", "raf", "A", ""] {
            assert_eq!(MediaKind::of(other), MediaKind::Unrecognised, "{other}");
        }
    }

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
    fn a_companion_lies_beside_its_photo_under_the_name_it_got() {
        let there = ArchivePath::new("2026/2026-12-20/A-2.RAF").unwrap();
        let place = |name, n| beside(name, "1/A.RAF", &there, n).map(|p| p.to_string());
        assert_eq!(place("1/A.XMP", 0).unwrap(), "2026/2026-12-20/A-2.XMP");
        assert_eq!(place("1/A.XMP", 1).unwrap(), "2026/2026-12-20/A-2.2.XMP");
        assert_eq!(place("1/A.RAF.xmp", 0).unwrap(), "2026/2026-12-20/A-2.RAF.xmp");
        assert_eq!(place("1/A.RAF.xmp", 1).unwrap(), "2026/2026-12-20/A-2.RAF.2.xmp");
        assert_eq!(place("2/A.XMP", 0), None);
        for theirs in ["1/A-2.XMP", "1/A-2.RAF.xmp", "1/A-2.2.XMP", "1/A-2.RAF.12.xmp"] {
            assert!(is_beside(theirs, "1/A-2.RAF"), "{theirs}");
        }
        assert!(is_beside("1/a-2.xmp", "1/A-2.RAF"), "a drive does not tell capitals apart");
        assert_eq!(place("1/a.raf.xmp", 0).unwrap(), "2026/2026-12-20/A-2.RAF.xmp");
        for other in ["1/A.XMP", "1/A-2-2.XMP", "2/A-2.XMP", "1/A-2.JPG.xmp", "1/A-2..XMP"] {
            assert!(!is_beside(other, "1/A-2.RAF"), "{other}");
        }
        assert!(is_beside("1/A.2.XMP", "1/A.2.RAF"), "a photo can have such a name too");
        assert!(!is_beside(&beside_none("1/A.XMP"), "1/A.RAF"));
        assert_eq!(beside_none("1/A.XMP"), "1/A (other photo).XMP");
        let path = archive_candidate("1/A.XMP", None, 1).unwrap();
        assert_eq!(path.as_str(), "Undated/A.2.XMP");
    }

    #[test]
    fn a_duplicate_keeps_its_old_path_and_a_photo_gets_the_folder_of_its_day() {
        let day: Day = "2019-07-04".parse().unwrap();
        let aside = |path, n| aside_place(path, n).unwrap().to_string();
        assert_eq!(aside("Trips/Rome/A.JPG", 0), "Duplicates/Trips/Rome/A.JPG");
        assert_eq!(aside("A.JPG", 1), "Duplicates/A-2.JPG");
        let dated = |path, n| dated_place(path, day, n).unwrap().to_string();
        assert_eq!(dated("Undated/A.JPG", 0), "2019/2019-07-04/A.JPG");
        assert_eq!(dated("Undated/Scans/A.JPG", 1), "2019/2019-07-04/A-2.JPG");
        assert!(is_aside("duplicates/A.JPG") && is_aside("Duplicates/x/A.JPG"));
        assert!(!is_aside("Duplicates") && !is_aside("Duplicates 2/A.JPG"));
        assert!(!is_aside("2019/Duplicates/A.JPG"));
        assert!(is_undated("Undated/A.JPG") && !is_undated("2019/Undated/A.JPG"));
        for bad in ["2019-02-30", "2019-7-4", "2019-07-04T00:00:00", ""] {
            assert!(bad.parse::<Day>().is_err(), "{bad}");
        }
    }

    #[test]
    fn a_date_in_a_name_counts_only_if_a_camera_would_write_it() {
        let found = |name| {
            date_in_name(name).map(|(day, time)| match time {
                Some(time) => time.to_string(),
                None => day.to_string(),
            })
        };
        for (name, date) in [
            ("Undated/IMG_20190704_153012.jpg", "2019-07-04T15:30:12"),
            ("PXL_20190704_153012345.MP.jpg", "2019-07-04T15:30:12"),
            ("2019-07-04 15.30.12.jpg", "2019-07-04T15:30:12"),
            ("Screenshot 2019-07-04 at 15.30.12.png", "2019-07-04"),
            ("IMG-20190704-WA0001.jpg", "2019-07-04"),
            ("20190704.jpg", "2019-07-04"),
        ] {
            assert_eq!(found(name).as_deref(), Some(date), "{name}");
        }
        for name in [
            "DSCF1234.JPG",
            "IMG_20191504_153012.jpg",
            "120190704.jpg",
            "201907041.jpg",
            "19890704_120000.jpg",
            "FB_IMG_1562254212345.jpg",
            "20190704/A.jpg",
            "é2019.jpg",
        ] {
            assert_eq!(found(name), None, "{name}");
        }
    }

    #[test]
    fn counts_pairs_by_name_within_a_folder() {
        let count = count_shoot(["1/A.RAF", "1/A.JPG", "2/A.JPG", "1/B.jpg", "1/C.MOV", "1/A.XMP"]);
        assert_eq!(count, ShootCount { raw_image_pairs: 1, single_photos: 2, videos: 1 });
    }
}
