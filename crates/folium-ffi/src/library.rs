//! Browsing. None of this needs a drive except `scan_archive` and making
//! thumbnails.

use crate::collections::SmartRule;
use crate::{ARCHIVE, ARCHIVE_NAME, Folium, FoliumError, count, refused};
use folium_catalog::{
    Bucket, FileEvidence, GridEntry, Left, Loss, NextPreview, OnCard, Order, Pairing, Set,
    SqliteCatalog, ThumbnailJob, Unit, Unsaved, Within,
};
use folium_domain::{ItemId, Located, MediaKind, MountId, Rendering, VolumeId, say_orientation};
use folium_engine::inventory::{
    DriveEntry, DriveFile, DriveReader, DriveStore, Finding, PositionStore, ScanEnd, UnplacedFile,
    Wanted, read_again, read_positions, read_rest, scan,
};
use folium_engine::ports::{ArchiveError, Asset, CatalogError, Revision, SourceError};
use folium_engine::{CardFile, EngineError};
use folium_testkit::library::{home_photos, sample_library, series_photos};
use std::convert::Infallible;
use std::ops::Range;
use std::sync::PoisonError;
use std::sync::atomic::Ordering;
use std::thread;
use std::time::{Duration, Instant};

/// What to show. The default shows everything.
#[derive(Clone, Debug, Default, uniffi::Record)]
pub struct LibraryFilter {
    /// Words that must all be found: in names, keywords, camera and lens, or as a month, a
    /// date or a kind of file. Empty shows everything.
    #[uniffi(default = "")]
    pub name: String,
    /// Photos with a file of this kind.
    #[uniffi(default = None)]
    pub kind: Option<FileKind>,
    /// Photos with a file that has no verified copy on the archive.
    #[uniffi(default = false)]
    pub not_archived: bool,
    /// Photos in this album.
    #[uniffi(default = None)]
    pub album: Option<i64>,
    /// Photos that a rule finds. Used only without an album.
    #[uniffi(default = None)]
    pub rule: Option<SmartRule>,
    /// Shows the photos that the album or rule cannot decide about in place of
    /// those that belong.
    #[uniffi(default = false)]
    pub undecided: bool,
    /// Photos that this rule finds as well. The filters above the grid use it.
    #[uniffi(default = None)]
    pub also: Option<SmartRule>,
    /// Photos in the Lightbox.
    #[uniffi(default = false)]
    pub lightbox: bool,
    /// Photos with a file that is on the archive and at no known source.
    #[uniffi(default = false)]
    pub only_on_archive: bool,
    /// Photos from this import.
    #[uniffi(default = None)]
    pub import: Option<i64>,
    /// Photos with a file that was deleted at its source and is nowhere else, in place of all
    /// others.
    #[uniffi(default = false)]
    pub departed: bool,
    /// Photos at this place, and those without a position that were taken within an hour of one
    /// there. A rule asks for a place alone.
    #[uniffi(default = None)]
    pub place_or_time: Option<i64>,
    /// Photos in which this person is, as somebody confirmed. No rule can ask for that.
    #[uniffi(default = None)]
    pub person: Option<i64>,
    /// What counts as well as words of `name`, in keywords and suggested tags.
    #[uniffi(default = [])]
    pub near: Vec<NearWords>,
}

/// Words that count as well as one of a search (ADR 043).
#[derive(Clone, Debug, PartialEq, Eq, Hash, uniffi::Record)]
pub struct NearWords {
    /// The word of the search, in small letters.
    pub word: String,
    /// Words of the library.
    pub near: Vec<String>,
}

/// A word of a search.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SoughtWord {
    /// In small letters.
    pub word: String,
    /// It is a date, a place, a camera, a lens or a kind of file. No other word can take its place.
    pub is_certain: bool,
}

/// The words that count as well as each one of a `search`: of `others`, the nearest first. `distances` has a row for
/// each word of the search, which is empty for a certain one.
#[uniffi::export]
pub fn near_words(
    search: Vec<String>,
    others: Vec<String>,
    distances: Vec<Vec<Option<f64>>>,
) -> Vec<Vec<String>> {
    folium_catalog::near_words(&search, &others, &distances)
}

fn near(all: Vec<NearWords>) -> Vec<folium_catalog::NearWords> {
    all.into_iter().map(|n| folium_catalog::NearWords { word: n.word, near: n.near }).collect()
}

/// What comes first. Photos without a date come last when ordered by time.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Enum)]
pub enum LibraryOrder {
    /// The latest photo.
    #[default]
    Newest,
    /// The earliest photo.
    Oldest,
    /// The latest to become known to Folium.
    Added,
    /// The most stars.
    Rating,
    /// The file name.
    Name,
    /// The least safe: without a copy on the archive, with only that copy, with more.
    Safety,
}

impl From<LibraryOrder> for Order {
    fn from(order: LibraryOrder) -> Self {
        match order {
            LibraryOrder::Newest => Self::Newest,
            LibraryOrder::Oldest => Self::Oldest,
            LibraryOrder::Added => Self::Added,
            LibraryOrder::Rating => Self::Rating,
            LibraryOrder::Name => Self::Name,
            LibraryOrder::Safety => Self::Safety,
        }
    }
}

/// What a file is, judged by its name.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FileKind {
    /// A camera original.
    Raw,
    /// A rendered still.
    Image,
    /// A video.
    Video,
    /// Anything else.
    Other,
}

impl From<MediaKind> for FileKind {
    fn from(kind: MediaKind) -> Self {
        match kind {
            MediaKind::Raw => Self::Raw,
            MediaKind::Image => Self::Image,
            MediaKind::Video => Self::Video,
            MediaKind::Sidecar | MediaKind::Unrecognised => Self::Other,
        }
    }
}

impl From<LibraryFilter> for folium_catalog::Filter {
    fn from(filter: LibraryFilter) -> Self {
        let rule = filter.rule.map(|rule| Set::Rule(rule.into()));
        let within = |set, undecided| Within { set, undecided, archive: VolumeId::new(ARCHIVE) };
        let set = filter.album.map(Set::Collection).or(rule);
        let set = set.map(|set| within(set, filter.undecided));
        let also = filter.also.map(|rule| within(Set::Rule(rule.into()), false));
        Self {
            within: set.into_iter().chain(also).collect(),
            place_or_time: filter.place_or_time,
            person: filter.person,
            near: near(filter.near),
            batch: filter.import,
            departed: filter.departed,
            gathered: filter.lightbox,
            only_on: filter.only_on_archive.then(|| VolumeId::new(ARCHIVE)),
            name: Some(filter.name.trim().to_owned()).filter(|name| !name.is_empty()),
            kind: filter.kind.map(|kind| match kind {
                FileKind::Raw => MediaKind::Raw,
                FileKind::Image => MediaKind::Image,
                FileKind::Video => MediaKind::Video,
                FileKind::Other => MediaKind::Sidecar,
            }),
            unarchived_on: filter.not_archived.then(|| VolumeId::new(ARCHIVE)),
            ..Self::default()
        }
    }
}

/// A day with photos. The counts say where every position in the grid is.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LibraryDay {
    /// `YYYY-MM-DD`, or empty for photos without a known date. They come last.
    pub day: String,
    /// Photos and videos on it.
    pub captures: u32,
    /// How many contain a video.
    pub videos: u32,
    /// How many have a flag.
    pub flagged: u32,
}

/// One tile of the grid.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct GridPhoto {
    /// Identifies the photo.
    pub capture: i64,
    /// File name without its folder.
    pub name: String,
    /// `YYYY-MM-DDTHH:MM:SS`, or `YYYY-MM-DD` if only the day is known.
    pub captured: Option<String>,
    /// Whether it contains a RAW file.
    pub has_raw: bool,
    /// Whether it contains a rendered still.
    pub has_image: bool,
    /// Whether it contains a video.
    pub has_video: bool,
    /// `JPG`, `HEIC` and so on, if it contains a rendered still.
    pub image_format: Option<String>,
    /// Seconds of its video, if known.
    pub duration: Option<f64>,
    /// 0 to 5 stars.
    pub rating: u8,
    /// Whether it is a pick.
    pub flagged: bool,
    /// Whether it was rejected.
    pub rejected: bool,
    /// Whether it is in the Lightbox.
    pub in_lightbox: bool,
    /// Where it can be found: a source that has it, or the archive.
    pub source: String,
    /// Whether the archive holds a verified copy of every file.
    pub archived: bool,
    /// Whether one of its files has no lasting place besides the archive.
    pub single: bool,
    /// What it has lost at its source, where nothing else had it.
    #[uniffi(default = None)]
    pub loss: Option<PhotoLoss>,
    /// Whether one of its files is edited in Folium.
    #[uniffi(default = false)]
    pub edited: bool,
    /// The edit that the Catalog shows, or nothing for the original. Another number means another
    /// picture.
    #[uniffi(default = None)]
    pub shows: Option<i64>,
    /// Where it is among photos in a row that look alike.
    #[uniffi(default = None)]
    pub series: Option<SeriesPlace>,
}

/// Where a photo is in its series.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SeriesPlace {
    /// 1 for the first.
    pub place: u32,
    /// How many photos the whole series has.
    pub of: u32,
}

/// What became of a photo of which something was deleted at its source.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PhotoLoss {
    /// Another file of it is left.
    InPart,
    /// Another file of it is left, and the source has a newer version of what is gone.
    ReplacedInPart,
    /// Nothing is left of it, and the source has a newer version.
    Replaced,
    /// Nothing is left of it.
    Gone,
}

/// The picture of a photo in its actual size, or why there is none now.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Original {
    /// Here it is.
    Read {
        /// The file.
        name: String,
        /// Whether this is only the picture that the camera has put inside a RAW file.
        is_inside: bool,
        /// The picture, as it is in the file.
        image: Vec<u8>,
    },
    /// The archive drive is away.
    NoDrive,
    /// The archive has no verified copy of a photo that can be shown.
    NotArchived,
    /// The file is too large to be shown, or could not be read just now.
    Unreadable,
}

/// A video in the catalog, or the motion of a Live Photo.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Playable {
    /// Its file.
    pub name: String,
    /// Whether it belongs to a Live Photo, which has a picture of its own.
    pub is_live: bool,
    /// Where it can be read now.
    pub place: PlayablePlace,
}

/// Where a video can be read, or why it cannot be read now.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PlayablePlace {
    /// Here. `read_movie` reads it.
    Here { movie: Movie },
    /// The archive drive is away.
    NoDrive,
    /// The archive has no verified copy of it.
    NotArchived,
}

/// Where a photo is in the grid.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoPlace {
    /// How many photos come before it.
    pub index: u32,
    /// Whether it is there. If not, `index` is where it would be.
    pub shown: bool,
}

/// Somewhere a file is known to be, or to have been.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FilePlace {
    /// The card or drive.
    pub storage: String,
    /// Whether that is the archive.
    pub on_archive: bool,
    /// Whether it counts as a place to keep a file. A memory card never does.
    pub lasting: bool,
    /// Path there.
    pub path: String,
    /// What is known about the copy there.
    pub state: PlaceState,
    /// Seconds since 1970 when that was last established.
    pub at: Option<i64>,
}

/// What is known about one copy.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PlaceState {
    /// Seen on a card or another source.
    Seen,
    /// Its content was read back from the archive.
    Verified,
    /// Being written or waiting to be read back.
    InProgress,
    /// Stopped early or read back wrong. The file is kept.
    Unusable,
    /// It was not there when the drive was last looked at.
    Missing,
    /// It has another size or date than before, and was not read since.
    Unchecked,
    /// In the folder for duplicates. That is there to be cleaned, so it never counts.
    Aside,
    /// The source no longer has it, or has it under another name.
    Gone,
    /// It was deleted at the source.
    Deleted,
    /// The source has another version of it.
    Replaced,
}

/// One file of a photo.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LibraryFile {
    /// File name without its folder.
    pub name: String,
    /// What it is.
    pub kind: FileKind,
    /// Size in bytes.
    pub size: u64,
    /// Whether the archive holds a copy whose content was read back.
    pub archived: bool,
    /// Whether the archive holds the only lasting copy that is known.
    pub only_copy: bool,
    /// Whether only cards ever held it, so that one of them has to be kept.
    pub needs_its_card: bool,
    /// When Folium noticed that it is gone from everywhere, in seconds since 1970, if it is.
    #[uniffi(default = None)]
    pub departed: Option<i64>,
    /// Every known place.
    pub places: Vec<FilePlace>,
    /// Maker and model.
    pub camera: Option<String>,
    /// Lens.
    pub lens: Option<String>,
    /// Width in pixels.
    pub width: Option<u32>,
    /// Height in pixels.
    pub height: Option<u32>,
    /// Exposure time in seconds.
    pub exposure: Option<f64>,
    /// F-number.
    pub aperture: Option<f64>,
    /// Sensitivity.
    pub iso: Option<u32>,
    /// Focal length in millimetres.
    pub focal_length: Option<f64>,
}

/// A photo that may be the other half of this one.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PossiblePair {
    /// Identifies the pairing.
    pub pairing: i64,
    /// Name of the other file.
    pub other_name: String,
    /// The answer so far, if there is one.
    pub together: Option<bool>,
    /// Whether Folium gave that answer by itself.
    pub automatic: bool,
    /// Why the two look like one photo, in words.
    pub basis: String,
}

/// Everything the inspector shows.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LibraryDetails {
    /// `YYYY-MM-DDTHH:MM:SS` by the camera's clock, or `YYYY-MM-DD` if only the day is known.
    pub captured: Option<String>,
    /// Its files, in the order they became known.
    pub files: Vec<LibraryFile>,
    /// Settings of other programs, voice notes and the like that lie beside its files.
    pub companions: Vec<String>,
    /// Whether they lie on the archive drive. Otherwise a source that is followed has them.
    pub companions_on_archive: bool,
    /// RAW and image files that look like the same shutter release.
    pub pairs: Vec<PossiblePair>,
    /// Whether it is a Live Photo whose motion has not been found anywhere.
    pub lacks_motion: bool,
    /// 0 to 5 stars.
    pub rating: u8,
    /// Whether it is a pick.
    pub flagged: bool,
    /// Whether it was rejected.
    pub rejected: bool,
    /// In alphabetical order.
    pub keywords: Vec<String>,
}

/// The state of the archive, as far as Folium knows.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ArchiveReport {
    /// Files in the catalog.
    pub files: u64,
    /// Files with a verified copy on the archive.
    pub verified: u64,
    /// Those files of the catalog that belong to a photo and are none.
    pub companions: u64,
    /// Files that are copied or checked as soon as their card, source or drive is here.
    pub queued: u64,
    /// Files whose copy is gone from the drive, or cannot be read there any more.
    pub missing: u64,
    /// Files whose copy is on the drive and has to be read again before it counts.
    pub unchecked: u64,
    /// Files that stopped on their way.
    pub attention: u64,
    /// Photos with a file that was deleted at its source and is nowhere else.
    #[uniffi(default = 0)]
    pub departed: u64,
    /// Those of the others that still have another file, and are shown as before.
    #[uniffi(default = 0)]
    pub departed_in_part: u64,
    /// Those of them where each file that is gone has a newer version at its source.
    #[uniffi(default = 0)]
    pub replaced: u64,
    /// Files that were deleted at their source before Folium could read them.
    #[uniffi(default = 0)]
    pub deleted_unread: u64,
    /// What the drive is called.
    pub name: String,
    /// Whether the archive drive is connected now.
    pub connected: bool,
    /// The latest scan, if there was one.
    pub scan: Option<ScanAccount>,
}

/// What a scan of the archive covered.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ScanAccount {
    /// Seconds since 1970 when it finished. Absent if it did not.
    pub finished: Option<i64>,
    /// Media files it examined.
    pub media: u64,
    /// Those of them that nobody has read yet.
    pub unread: u64,
    /// Files of other types, left unread.
    pub other: u64,
    /// What it could not examine.
    pub unreadable: Vec<String>,
    /// Libraries of other programs, which are left out as a whole.
    pub libraries: Vec<String>,
    /// Known copies that were not where they should be.
    pub missing: u64,
    /// Files that were lost within the last 30 days, and copied to the drive again.
    pub restored: u64,
    /// The latest look did not reach the end, and none is going on.
    pub interrupted: bool,
}

/// How a scan ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ScanOutcome {
    /// It reached the end.
    Finished,
    /// The drive looked empty although it should not be.
    LooksEmpty,
    /// The archive is not connected, or left.
    NoArchive,
    /// A different drive is connected.
    WrongDrive,
    /// The drive reported an error.
    Failed,
    /// Files are moving on it. A list of the drive would miss them.
    Moving,
}

/// A picture to make smaller.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ThumbnailRequest {
    /// The file it stands for.
    pub asset: i64,
    /// An encoded image. Empty for a video, which is read in parts instead.
    pub image: Vec<u8>,
    /// The video, if it is one.
    pub movie: Option<Movie>,
}

/// A RAW file whose preview is too small for a whole screen.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SoftPicture {
    pub asset: i64,
    /// The longer side of the preview in pixels, or 0 if there is none.
    pub side: u32,
}

/// What a preview needs so that it looks sharp on a whole screen, in pixels of its longer side.
const SHARP: u32 = 2000;

/// A video on the archive or on a card. `read_movie` gives its content.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Movie {
    /// Where it is on the archive or on the card.
    pub path: String,
    /// Its size in bytes.
    pub size: u64,
    /// The card it is on, if it is not on the archive.
    pub card: Option<MovieCard>,
}

/// What allows reading a part of a video on a card.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MovieCard {
    /// An import covers it. The date of the file shows whether it has changed.
    Import { batch: i64, modified: i64 },
    /// The picker of this card is open.
    Picker { mount: String },
}

/// Files without a counted copy, and the cards that hold them.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct NeededCard {
    /// What the cards are called. Any one of them has all of the files.
    pub cards: Vec<String>,
    /// How many photos.
    pub photos: u64,
    /// How many videos.
    pub videos: u64,
    /// How many files that are neither.
    pub others: u64,
    /// Whether they were on the cards when those were last read. If not, no other card has them.
    pub there: bool,
}

pub(crate) fn file_name(path: &str) -> String {
    path.rsplit('/').next().unwrap_or(path).to_owned()
}

/// What a drive is called. A real one brings its own name.
fn storage(name: String) -> String {
    if name == ARCHIVE { ARCHIVE_NAME.into() } else { name }
}

/// What is said instead of *archived* while Folium only reads: it has seen these files, and nobody may think
/// that the photos are safe because of that.
fn only_seen(file: &mut LibraryFile, name: &str) {
    (file.archived, file.only_copy) = (false, false);
    for place in file.places.iter_mut().filter(|place| place.on_archive) {
        (place.on_archive, place.lasting, place.storage) = (false, false, name.into());
        if place.state == PlaceState::Verified {
            place.state = PlaceState::Seen;
        }
    }
}

fn item(entry: GridEntry) -> GridPhoto {
    GridPhoto {
        capture: entry.capture,
        name: file_name(&entry.name),
        captured: entry.captured,
        has_raw: entry.has_raw,
        has_image: entry.has_image,
        has_video: entry.has_video,
        image_format: entry.image.map(|name| {
            let ending = name.rsplit('.').next().unwrap_or_default().to_ascii_uppercase();
            if ending == "JPEG" { "JPG".into() } else { ending }
        }),
        duration: entry.duration,
        rating: entry.rating,
        flagged: entry.flagged,
        rejected: entry.rejected,
        in_lightbox: entry.gathered,
        archived: entry.archived_on.as_deref() == Some(ARCHIVE),
        single: entry.single,
        loss: entry.loss.map(|loss| match loss {
            Loss::InPart => PhotoLoss::InPart,
            Loss::ReplacedInPart => PhotoLoss::ReplacedInPart,
            Loss::Replaced => PhotoLoss::Replaced,
            Loss::Gone => PhotoLoss::Gone,
        }),
        edited: entry.edited,
        shows: entry.shows,
        series: None,
        source: entry.source.or(entry.archived_on.map(storage)).unwrap_or_default(),
    }
}

fn file(evidence: FileEvidence) -> LibraryFile {
    let places: Vec<_> = evidence
        .copies
        .into_iter()
        .map(|copy| FilePlace {
            on_archive: copy.storage == ARCHIVE,
            storage: storage(copy.storage),
            path: copy.path,
            lasting: copy.lasting,
            state: match copy.state.as_str() {
                _ if copy.left == Some(Left::Deleted) => PlaceState::Deleted,
                _ if copy.left == Some(Left::Replaced) => PlaceState::Replaced,
                "seen" => PlaceState::Seen,
                "verified" | "found-identical" => PlaceState::Verified,
                "aside" => PlaceState::Aside,
                "gone" | "moved" => PlaceState::Gone,
                "missing" | "replaced" => PlaceState::Missing,
                "changed" => PlaceState::Unchecked,
                "planned" | "copying" | "written" => PlaceState::InProgress,
                _ => PlaceState::Unusable,
            },
            at: copy.at,
        })
        .collect();
    let archived = places.iter().any(|p| p.on_archive && p.state == PlaceState::Verified);
    let elsewhere = |p: &FilePlace| p.lasting && !p.on_archive && p.state == PlaceState::Seen;
    let only_copy = archived && !places.iter().any(elsewhere);
    LibraryFile {
        kind: MediaKind::of(&evidence.name).into(),
        name: file_name(&evidence.name),
        size: evidence.size,
        archived,
        only_copy,
        needs_its_card: evidence.never_saved,
        departed: evidence.departed,
        places,
        camera: evidence.shot.camera,
        lens: evidence.shot.lens,
        width: evidence.shot.dimensions.map(|d| d.0),
        height: evidence.shot.dimensions.map(|d| d.1),
        exposure: evidence.shot.exposure,
        aperture: evidence.shot.aperture,
        iso: evidence.shot.iso,
        focal_length: evidence.shot.focal_length,
    }
}

fn period(bucket: Bucket) -> LibraryDay {
    LibraryDay {
        day: bucket.period,
        captures: count(bucket.captures as usize),
        videos: count(bucket.videos as usize),
        flagged: count(bucket.flagged as usize),
    }
}

/// Lets a look at the drive, and the reading after it, share the catalog. Each call holds it
/// briefly, so browsing goes on while a large drive is read.
struct SharedCatalog<'a> {
    folium: &'a Folium,
    /// Whether anything was read.
    has_read: bool,
    /// When the window hears of what was read. That makes it count the whole catalog, so it
    /// becomes rarer the longer this goes on.
    tell: Instant,
    pause: Duration,
}

impl<'a> SharedCatalog<'a> {
    fn new(folium: &'a Folium) -> Self {
        let pause = Duration::from_secs(2);
        Self { folium, has_read: false, tell: Instant::now() + pause, pause }
    }

    fn with<T>(&self, work: impl FnOnce(&mut SqliteCatalog) -> T) -> T {
        self.folium.give_way();
        work(self.folium.engine.lock().unwrap_or_else(PoisonError::into_inner).catalog_mut())
    }

    /// Lets the window hear of what was read, if it is time.
    fn tell(&mut self, catalog: &mut SqliteCatalog) {
        if Instant::now() > self.tell {
            catalog.release();
            self.pause = (self.pause * 2).min(Duration::from_secs(60));
            self.tell = Instant::now() + self.pause;
        }
    }
}

impl PositionStore for SharedCatalog<'_> {
    fn next_unplaced(
        &self,
        look: i64,
        after: Option<&UnplacedFile>,
    ) -> Result<Vec<UnplacedFile>, CatalogError> {
        self.with(|catalog| catalog.next_unplaced(look, after))
    }

    fn record_located(&mut self, files: &[(UnplacedFile, Located)]) -> Result<(), CatalogError> {
        if files.is_empty() {
            return Ok(());
        }
        self.folium.give_way();
        let mut engine = self.folium.engine.lock().unwrap_or_else(PoisonError::into_inner);
        self.has_read = true;
        engine.catalog_mut().hold(|catalog| catalog.record_located(files))?;
        self.tell(engine.catalog_mut());
        Ok(())
    }
}

impl DriveStore for SharedCatalog<'_> {
    fn open_look(&mut self, volume: &VolumeId) -> Result<i64, CatalogError> {
        self.with(|catalog| catalog.open_look(volume))
    }

    fn record_listing(&mut self, look: i64, page: &[DriveEntry]) -> Result<(), CatalogError> {
        self.with(|catalog| catalog.record_listing(look, page))
    }

    fn complete_look(&mut self, look: i64) -> Result<bool, CatalogError> {
        self.folium.give_way();
        let mut engine = self.folium.engine.lock().unwrap_or_else(PoisonError::into_inner);
        let ended = engine.catalog_mut().complete_look(look)?;
        // Reading can take hours. Nothing may be written meanwhile if something is odd.
        match engine.drive_was_scanned(ended.then_some(look)) {
            Err(EngineError::Catalog(error)) => Err(error),
            _ => Ok(ended),
        }
    }

    fn lost_at_once(&self, look: i64) -> Result<u64, CatalogError> {
        self.with(|catalog| catalog.lost_at_once(look))
    }

    fn let_go(&mut self, look: i64) -> Result<(), CatalogError> {
        self.with(|catalog| catalog.let_go(look))
    }

    fn closed_places(&self, look: i64) -> Result<u64, CatalogError> {
        self.with(|catalog| catalog.closed_places(look))
    }

    fn next_unread(&self, look: i64, wanted: &Wanted) -> Result<Option<DriveFile>, CatalogError> {
        self.with(|catalog| catalog.next_unread(look, wanted))
    }

    fn next_unknown(
        &self,
        look: i64,
        after: Option<&DriveFile>,
    ) -> Result<Option<DriveFile>, CatalogError> {
        self.with(|catalog| catalog.next_unknown(look, after))
    }

    fn record_read(
        &mut self,
        look: i64,
        file: &DriveFile,
        finding: &Finding,
        proves: bool,
    ) -> Result<(), CatalogError> {
        self.folium.give_way();
        let mut engine = self.folium.engine.lock().unwrap_or_else(PoisonError::into_inner);
        self.has_read = true;
        if *finding == Finding::Gone && engine.went() {
            return Ok(());
        }
        engine.catalog_mut().hold(|catalog| catalog.record_read(look, file, finding, proves))?;
        self.tell(engine.catalog_mut());
        match engine.drive_was_read() {
            Err(EngineError::Catalog(error)) => Err(error),
            _ => Ok(()),
        }
    }

    fn proven_copy(&self, look: i64, asset: &Asset) -> Result<Option<DriveFile>, CatalogError> {
        self.with(|catalog| catalog.proven_copy(look, asset))
    }
}

#[uniffi::export]
impl Folium {
    /// Changes whenever the catalog does.
    pub fn library_revision(&self) -> u64 {
        self.engine().catalog_mut().revision()
    }

    /// Every day that matches, newest first.
    pub fn library_days(&self, filter: LibraryFilter) -> Result<Vec<LibraryDay>, FoliumError> {
        let days = self.engine().catalog_mut().timeline(&filter.into(), Unit::Day);
        Ok(days.map_err(refused)?.into_iter().map(period).collect())
    }

    /// How many files the photos that match have together.
    pub fn library_file_count(&self, filter: LibraryFilter) -> Result<u32, FoliumError> {
        let files = self.engine().catalog().count_files(&filter.into()).map_err(refused)?;
        Ok(count(files as usize))
    }

    /// Photos from the `skip`-th of a day on, continuing into earlier days.
    pub fn library_page(
        &self,
        filter: LibraryFilter,
        day: String,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridPhoto>, FoliumError> {
        let mut engine = self.engine();
        let page = engine.catalog_mut().page_from_day(&filter.into(), &day, skip, limit);
        self.items(engine.catalog(), page.map_err(refused)?)
    }

    /// Photos from the `skip`-th on, in any order. For time, `library_page` gets to a
    /// distant day sooner.
    pub fn library_page_in_order(
        &self,
        filter: LibraryFilter,
        order: LibraryOrder,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridPhoto>, FoliumError> {
        let mut engine = self.engine();
        let page = engine.catalog_mut().page_in_order(&filter.into(), order.into(), skip, limit);
        self.items(engine.catalog(), page.map_err(refused)?)
    }

    /// The photos of the series that a photo is in, as far as this view has them and in its
    /// order, or nothing.
    pub fn library_series(
        &self,
        filter: LibraryFilter,
        order: LibraryOrder,
        capture: i64,
    ) -> Result<Vec<i64>, FoliumError> {
        let engine = self.engine();
        let series = engine.catalog().series_of(capture).map_err(refused)?;
        engine.catalog().arranged(&filter.into(), order.into(), &series).map_err(refused)
    }

    /// Only which photos there are, from the `skip`-th on, so that many can be selected.
    pub fn library_captures(
        &self,
        filter: LibraryFilter,
        order: LibraryOrder,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<i64>, FoliumError> {
        let found = self.engine().catalog().captures(&filter.into(), order.into(), skip, limit);
        found.map_err(refused)
    }

    /// Some photos in the order of the grid, without those that are not in this view.
    pub fn library_arranged(
        &self,
        filter: LibraryFilter,
        order: LibraryOrder,
        captures: Vec<i64>,
    ) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog().arranged(&filter.into(), order.into(), &captures).map_err(refused)
    }

    /// Where a photo is in the grid, or where it would be. `None` if there is no such photo.
    pub fn library_place(
        &self,
        filter: LibraryFilter,
        order: LibraryOrder,
        capture: i64,
    ) -> Result<Option<PhotoPlace>, FoliumError> {
        let (engine, filter) = (self.engine(), filter.into());
        let catalog = engine.catalog();
        let index = catalog.place(&filter, order.into(), capture).map_err(refused)?;
        let shown = !catalog.shown(&filter, &[capture]).map_err(refused)?.is_empty();
        Ok(index.map(|index| PhotoPlace { index: count(index as usize), shown }))
    }

    /// The words of a search, without the little ones. None for a search that asks for what is not there.
    pub fn library_sought_words(&self, text: String) -> Result<Vec<SoughtWord>, FoliumError> {
        let words = self.engine().catalog().sought(&text).map_err(refused)?.into_iter();
        Ok(words.map(|w| SoughtWord { word: w.word, is_certain: w.is_certain }).collect())
    }

    /// Whether anything in the library has a word of a search.
    pub fn library_has_word(&self, word: String) -> Result<bool, FoliumError> {
        self.engine().catalog().has_word(&word).map_err(refused)
    }

    /// The single words of the keywords and suggested tags that photos have.
    pub fn library_words(&self) -> Result<Vec<String>, FoliumError> {
        self.engine().catalog().words_of_library().map_err(refused)
    }

    /// The rule that finds what a search finds, so that it can be kept as a Smart Album.
    pub fn library_search_rule(
        &self,
        text: String,
        also: Vec<NearWords>,
    ) -> Result<Option<SmartRule>, FoliumError> {
        let rule = self.engine().catalog().search_rule(&text, &near(also)).map_err(refused)?;
        Ok(rule.as_ref().map(SmartRule::from))
    }

    /// Which of these photos match. A file that has joined another photo stands for it.
    pub fn library_shown(
        &self,
        filter: LibraryFilter,
        captures: Vec<i64>,
    ) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog().shown(&filter.into(), &captures).map_err(refused)
    }

    /// The hours with photos, latest first, as `YYYY-MM-DDTHH`. For one busy day.
    pub fn library_hours(&self, filter: LibraryFilter) -> Result<Vec<LibraryDay>, FoliumError> {
        let hours = self.engine().catalog_mut().timeline(&filter.into(), Unit::Hour);
        Ok(hours.map_err(refused)?.into_iter().map(period).collect())
    }

    /// The files of a photo, where they are, and what they might belong to.
    pub fn library_details(&self, capture: i64) -> Result<LibraryDetails, FoliumError> {
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        let files = catalog.evidence(capture).map_err(refused)?;
        let mut files: Vec<_> = files.into_iter().map(file).collect();
        if self.is_only_reading() {
            files.iter_mut().for_each(|file| only_seen(file, self.drive_name()));
        }
        let mut pairs = Vec::new();
        for pairing in catalog.pairings_of(capture).map_err(refused)? {
            let Pairing { pair, together, automatic, basis } = pairing;
            let other = if pair.lead == capture { pair.other } else { pair.lead };
            let other_name = file_name(&catalog.name(other).map_err(refused)?);
            pairs.push(PossiblePair { pairing: pair.id, other_name, together, automatic, basis });
        }
        let lacks_motion = catalog.lacks_motion(capture).map_err(refused)?;
        let facts = catalog.facts(capture, &crate::collections::archive()).map_err(refused)?;
        let (companions, companions_on_archive) = catalog.companions(capture).map_err(refused)?;
        let companions_on_archive = companions_on_archive && !self.is_only_reading();
        Ok(LibraryDetails {
            rating: facts.rating,
            flagged: facts.flagged,
            rejected: facts.rejected,
            keywords: facts.keywords,
            captured: Some(facts.captured).filter(|time| !time.is_empty()),
            files,
            companions,
            companions_on_archive,
            pairs,
            lacks_motion,
        })
    }

    /// Says whether two files are one photo. The answer can be changed.
    pub fn answer_pair(&self, pairing: i64, together: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().answer_pairing(pairing, together).map_err(refused)
    }

    /// How many suggested pairs wait for an answer.
    pub fn waiting_pairs(&self) -> Result<u32, FoliumError> {
        Ok(self.engine().catalog_mut().waiting_suggestions().map_err(refused)?.0)
    }

    /// Confirms the suggested pairs, if there are still exactly `expected`.
    /// Otherwise more have arrived, and nothing changes.
    pub fn confirm_pairs(&self, expected: u32) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        let (waiting, last) = catalog.waiting_suggestions().map_err(refused)?;
        if waiting != expected {
            return Err(refused("The suggestions have changed. Please look again."));
        }
        catalog.confirm_suggestions(last).map(drop).map_err(refused)
    }

    /// What is known about the archive.
    pub fn archive_report(&self) -> Result<ArchiveReport, FoliumError> {
        let volume = VolumeId::new(ARCHIVE);
        let connected = self.drive.is_here();
        let mut engine = self.engine();
        let looking = self.scanning.load(Ordering::SeqCst)
            || engine.inspection() == Some(folium_engine::Inspection::Listing);
        let catalog = engine.catalog_mut();
        let coverage = catalog.coverage(&volume).map_err(refused)?;
        let outlook = catalog.outlook(&volume).map_err(refused)?;
        let departed = catalog.departed().map_err(refused)?;
        let scan = catalog.last_scan(&volume).map_err(refused)?.map(|report| ScanAccount {
            finished: report.ended,
            media: report.media,
            unread: report.unread,
            other: report.other,
            libraries: report.libraries,
            unreadable: report
                .unreadable
                .into_iter()
                .map(|(path, why)| format!("{path} ({why})"))
                .collect(),
            missing: report.missing,
            restored: report.restored,
            interrupted: (report.interrupted || report.ended.is_none()) && !looking,
        });
        Ok(ArchiveReport {
            files: coverage.files,
            verified: coverage.verified,
            companions: catalog.count_companions().map_err(refused)?,
            queued: outlook.queued,
            missing: outlook.missing,
            unchecked: outlook.unchecked,
            attention: outlook.attention,
            departed: departed.photos,
            departed_in_part: departed.in_part,
            replaced: departed.replaced,
            deleted_unread: departed.unread,
            name: self.drive_name().into(),
            connected,
            scan,
        })
    }

    /// How many verified files are known only from the archive. They were read in full, and
    /// there was nothing to compare them with.
    pub fn files_found_on_archive(&self) -> Result<u64, FoliumError> {
        self.engine().catalog().files_found_on(&VolumeId::new(ARCHIVE)).map_err(refused)
    }

    /// Looks at the archive drive again. It lists the files and reads none of them: that is for
    /// `read_drive`, which waits for everything else. Call it away from the main thread.
    pub fn scan_archive(&self) -> Result<ScanOutcome, FoliumError> {
        let volume = VolumeId::new(ARCHIVE);
        let connections = || self.connections.load(Ordering::SeqCst);
        let before = connections();
        if !self.engine().scan_begins().map_err(refused)? {
            return Ok(ScanOutcome::Moving);
        }
        self.scanning.store(true, Ordering::SeqCst);
        let end = scan(&mut self.drive.clone(), &mut SharedCatalog::new(self), &volume, || {
            connections() != before
        });
        self.scanning.store(false, Ordering::SeqCst);
        self.engine().scan_ended();
        Ok(match end.map_err(refused)? {
            ScanEnd::Listed(_) | ScanEnd::Complete => ScanOutcome::Finished,
            ScanEnd::Stopped => ScanOutcome::NoArchive,
            ScanEnd::LooksEmpty => ScanOutcome::LooksEmpty,
            ScanEnd::Drive(ArchiveError::Unavailable) => ScanOutcome::NoArchive,
            ScanEnd::Drive(ArchiveError::WrongVolume) => ScanOutcome::WrongDrive,
            ScanEnd::Drive(_) => ScanOutcome::Failed,
        })
    }

    /// Reads the files on the archive drive that nobody has read, without changing them, and
    /// waits whenever something else reads or writes. Call it away from the main thread, each
    /// time that `work` has ended. Returns whether `work` has to run again. It ends when the
    /// drive leaves or is looked at anew, and what it has read stays known.
    pub fn read_drive(&self) -> Result<bool, FoliumError> {
        let connection = self.connections.load(Ordering::SeqCst);
        let Some(look) = self.engine().look_to_read() else { return Ok(false) };
        if self.reading.swap(true, Ordering::SeqCst) {
            return Ok(false);
        }
        let ended = || {
            self.connections.load(Ordering::SeqCst) != connection
                || self.scanning.load(Ordering::SeqCst)
                || self.engine().look_to_read() != Some(look)
        };
        let stop = || {
            loop {
                if ended() {
                    return true;
                }
                if self.busy.load(Ordering::SeqCst) == 0 {
                    return false;
                }
                thread::sleep(Duration::from_millis(5));
            }
        };
        let (volume, mut drive) = (VolumeId::new(ARCHIVE), self.drive.clone());
        let mut shared = SharedCatalog::new(self);
        let mut end = read_rest(&mut drive, &mut shared, &volume, look, stop);
        if matches!(end, Ok(ScanEnd::Complete)) && self.checks_identical.load(Ordering::SeqCst) {
            let files = self.engine().catalog().unproven_outside(&volume);
            end = files
                .and_then(|files| read_again(&mut drive, &mut shared, &volume, look, files, stop));
            if matches!(end, Ok(ScanEnd::Complete)) {
                self.checks_identical.store(false, Ordering::SeqCst);
            }
        }
        // Last, because nothing is at risk while Folium does not know where a photo was taken.
        if matches!(end, Ok(ScanEnd::Complete)) {
            end = read_positions(&mut drive, &mut shared, &volume, look, stop);
        }
        let has_read = shared.has_read;
        self.engine().catalog_mut().release();
        self.reading.store(false, Ordering::SeqCst);
        end.map_err(refused)?;
        Ok(has_read)
    }

    /// The stored picture for a photo, as a JPEG.
    pub fn thumbnail(&self, capture: i64) -> Result<Option<Vec<u8>>, FoliumError> {
        self.engine().catalog_mut().thumbnail(capture).map_err(refused)
    }

    /// The next picture to make smaller, starting with the photos on screen.
    /// `None` means that there is nothing to do until a drive, a card or a file arrives.
    pub fn next_thumbnail(
        &self,
        visible: Vec<i64>,
    ) -> Result<Option<ThumbnailRequest>, FoliumError> {
        loop {
            let Some(job) = self.thumbnail_job(&visible)? else { return Ok(None) };
            if job.is_video {
                return Ok(Some(ThumbnailRequest {
                    asset: job.asset,
                    image: vec![],
                    movie: Some(movie(job)),
                }));
            }
            match self.read_image(&job) {
                Image::Read(image) => {
                    return Ok(Some(ThumbnailRequest { asset: job.asset, image, movie: None }));
                }
                Image::TooLarge => self.store_thumbnail(job.asset, None)?,
                Image::Away => return Ok(None),
                Image::Unreadable => self.set_aside(job.asset, job.card.is_some())?,
            }
        }
    }

    /// The picture of a photo that is large enough for a whole screen, as a JPEG. `None` until
    /// one was made.
    pub fn preview(&self, capture: i64) -> Result<Option<Vec<u8>>, FoliumError> {
        self.engine().catalog_mut().preview(capture).map_err(refused)
    }

    /// The image to make the preview of one photo from. `None` if there is a preview already or
    /// the image cannot be read now.
    pub fn request_preview(&self, capture: i64) -> Result<Option<ThumbnailRequest>, FoliumError> {
        let job = {
            let mut engine = self.engine();
            let cards = engine.approved();
            let catalog = engine.catalog_mut();
            let archived = if self.drive.is_here() {
                catalog.preview_job(&VolumeId::new(ARCHIVE), capture).map_err(refused)?
            } else {
                None
            };
            match archived {
                Some(job) => Some(job),
                None => catalog.card_preview(&cards, capture).map_err(refused)?,
            }
        };
        let Some(job) = job else { return Ok(None) };
        Ok(match self.read_image(&job) {
            Image::Read(image) => Some(ThumbnailRequest { asset: job.asset, image, movie: None }),
            _ => None,
        })
    }

    /// The picture of a photo in its actual size, from the copy on the archive, or from the
    /// card during its import. The file is only read, and nothing of it is kept.
    pub fn read_original(&self, capture: i64) -> Result<Original, FoliumError> {
        let (archived, on_card) = {
            let engine = self.engine();
            let archived = engine.catalog().original_job(&VolumeId::new(ARCHIVE), capture);
            let on_card = engine.catalog().card_original(&engine.approved(), capture);
            (archived.map_err(refused)?, on_card.map_err(refused)?)
        };
        let is_known = archived.is_some();
        let archived = archived.filter(|_| self.drive.is_here());
        let Some((job, name, is_inside)) = archived.or(on_card) else {
            return Ok(if is_known { Original::NoDrive } else { Original::NotArchived });
        };
        Ok(match self.read_image(&job) {
            Image::Read(image) => Original::Read { name: file_name(&name), is_inside, image },
            Image::Away if job.card.is_some() => Original::NotArchived,
            Image::Away => Original::NoDrive,
            Image::TooLarge | Image::Unreadable => Original::Unreadable,
        })
    }

    /// The video that a photo is or has, from the copy on the archive, or from the card during its
    /// import. `None` for a photo without one.
    pub fn playable(&self, capture: i64) -> Result<Option<Playable>, FoliumError> {
        let engine = self.engine();
        let catalog = engine.catalog();
        let Some((name, is_live)) = catalog.video_of(capture).map_err(refused)? else {
            return Ok(None);
        };
        let archived = catalog.video_job(&VolumeId::new(ARCHIVE), capture).map_err(refused)?;
        let on_card = catalog.card_video(&engine.approved(), capture).map_err(refused)?;
        let is_known = archived.is_some();
        let place = match archived.filter(|_| self.drive.is_here()).or(on_card) {
            Some(job) => PlayablePlace::Here { movie: movie(job) },
            None if is_known => PlayablePlace::NoDrive,
            None => PlayablePlace::NotArchived,
        };
        Ok(Some(Playable { name: file_name(&name), is_live, place }))
    }

    /// The next image to make a preview from while nobody waits for one. `None` once every photo
    /// that can be read has one, or the room for them is used up. `free` is what the disk of the
    /// catalog has left, in bytes.
    pub fn next_preview(&self, free: u64) -> Result<Option<ThumbnailRequest>, FoliumError> {
        let volume = VolumeId::new(ARCHIVE);
        loop {
            let on_drive = if self.drive.is_here() {
                self.engine().catalog_mut().next_preview(&volume, free).map_err(refused)?
            } else {
                NextPreview::Nothing
            };
            let job = match on_drive {
                NextPreview::Make(job) => job,
                NextPreview::Look => continue,
                NextPreview::Nothing => {
                    let mut engine = self.engine();
                    let cards = engine.approved();
                    let catalog = engine.catalog_mut();
                    if cards.is_empty() || !catalog.has_room(free).map_err(refused)? {
                        return Ok(None);
                    }
                    let job = catalog.next_card_preview(&cards).map_err(refused)?;
                    let Some(job) = job else { return Ok(None) };
                    job
                }
            };
            match self.read_image(&job) {
                Image::Read(image) => {
                    return Ok(Some(ThumbnailRequest { asset: job.asset, image, movie: None }));
                }
                Image::TooLarge => self.store_preview(job.asset, None, free)?,
                Image::Away => return Ok(None),
                Image::Unreadable => self.set_aside(job.asset, job.card.is_some())?,
            }
        }
    }

    /// How many photos and videos wait for a picture that a card can give now. The card has to
    /// stay until there are none. `free` is what the disk of the catalog has left, in bytes.
    pub fn pictures_from_card(&self, free: u64) -> Result<u64, FoliumError> {
        let engine = self.engine();
        let cards = engine.approved();
        if cards.is_empty() {
            return Ok(0);
        }
        let large = engine.catalog().has_room(free).map_err(refused)?;
        engine.catalog().card_pictures_left(&cards, large).map_err(refused)
    }

    /// The cards that hold photos without a counted copy, from all imports.
    pub fn needed_cards(&self) -> Result<Vec<NeededCard>, FoliumError> {
        let engine = self.engine();
        let found = engine.catalog().unsaved(engine.being_copied()).map_err(refused)?;
        let needed = |u: Unsaved| NeededCard {
            cards: u.cards,
            photos: u.photos,
            videos: u.videos,
            others: u.others,
            there: u.there,
        };
        Ok(found.into_iter().map(needed).collect())
    }

    /// Keeps a preview made by the app if there is room, or notes that none can be made.
    pub fn store_preview(
        &self,
        asset: i64,
        jpeg: Option<Vec<u8>>,
        free: u64,
    ) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        if jpeg.is_some() && !catalog.has_room(free).map_err(refused)? {
            return Ok(());
        }
        catalog.store_preview(asset, jpeg.as_deref()).map_err(refused)
    }

    /// The RAW file of a photo if the preview that is kept of it is too small, as when a camera has
    /// put only a small picture inside. Folium can develop a larger one. `None` before a preview
    /// was made, and for a photo that shows another file or a version.
    pub fn soft_picture(&self, capture: i64) -> Result<Option<SoftPicture>, FoliumError> {
        let found = self.engine().catalog().raw_preview(capture).map_err(refused)?;
        Ok(found.and_then(|(asset, jpeg)| {
            let size = jpeg.and_then(|jpeg| size_of(&jpeg));
            let side = size.map_or(0, |(width, height)| width.max(height));
            (side < SHARP).then_some(SoftPicture { asset, side })
        }))
    }

    /// Part of a video, at most 4 MB. A video can be larger than the memory.
    pub fn read_movie(&self, movie: Movie, at: u64, length: u32) -> Result<Vec<u8>, FoliumError> {
        let _busy = self.busy();
        let mut part = vec![0; usize::try_from(length).unwrap_or(MAX_PART).min(MAX_PART)];
        let read = match movie.card {
            Some(MovieCard::Import { batch, modified }) => {
                let revision = Revision { size: movie.size, modified };
                let file = CardFile { batch, item: ItemId::new(movie.path), revision };
                self.engine().read_card(&file, at, &mut part).map_err(|e| format!("{e:?}"))
            }
            Some(MovieCard::Picker { mount }) => {
                let (mount, item) = (MountId::new(mount), ItemId::new(movie.path));
                let read = self.engine().look_into(&mount, &item, at, &mut part);
                read.map_err(|e| format!("{e:?}"))
            }
            // The drive is read without holding the catalog.
            None => {
                let mut drive = self.drive.clone();
                let read = drive.read_at(&VolumeId::new(ARCHIVE), &movie.path, at, &mut part);
                read.map_err(|e| format!("{e:?}"))
            }
        };
        part.truncate(read.map_err(refused)?);
        Ok(part)
    }

    /// Passes over a video that could not be read. It is tried again when a drive or card comes.
    pub fn pass_over_thumbnail(&self, asset: i64, movie: Movie) -> Result<(), FoliumError> {
        let on_card = movie.card.is_some();
        self.engine().looked_at_card();
        let is_here = match movie.card {
            Some(MovieCard::Import { batch, .. }) => self.engine().approved().contains(&batch),
            // It belongs to no photo of the catalog.
            Some(MovieCard::Picker { .. }) => false,
            None => self.drive.is_here(),
        };
        if is_here { self.set_aside(asset, on_card) } else { Ok(()) }
    }

    /// Keeps a picture made by the app, or notes that none can be made.
    pub fn store_thumbnail(&self, asset: i64, jpeg: Option<Vec<u8>>) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        engine.looked_at_card();
        engine.catalog_mut().store_thumbnail(asset, jpeg.as_deref()).map_err(refused)
    }

    /// Synthetic: puts a small photo library on the archive drive.
    pub fn simulate_sample_library(&self) {
        for (path, bytes) in sample_library() {
            self.mac.place_on_archive(ARCHIVE, &path, bytes);
        }
        self.drive_replaced();
    }

    /// Synthetic: puts photos at home on the archive drive, and a day away from it.
    pub fn simulate_home_photos(&self) {
        for (path, bytes) in home_photos() {
            self.mac.place_on_archive(ARCHIVE, &path, bytes);
        }
        self.drive_replaced();
    }

    /// Synthetic: puts a series of shots on the archive drive.
    pub fn simulate_series(&self) {
        for (path, bytes) in series_photos() {
            self.mac.place_on_archive(ARCHIVE, &path, bytes);
        }
        self.drive_replaced();
    }

    /// Synthetic: puts one file of each other type on the archive drive, and settings beside one.
    pub fn simulate_other_types(&self) {
        for (name, bytes) in folium_testkit::types::TYPES {
            self.mac.place_on_archive(ARCHIVE, &format!("Types/Sample {name}"), bytes.to_vec());
        }
        self.mac.place_on_archive(ARCHIVE, "Types/Sample psd.xmp", b"settings".to_vec());
        self.drive_replaced();
    }

    /// Synthetic: hides a file on the archive, as if someone had moved it.
    pub fn simulate_file_vanished(&self, path: String) {
        self.mac.hide_on_archive(ARCHIVE, &path);
        self.drive_replaced();
    }
}

/// The largest picture that a camera or a converter has put inside a RAW file, for one that macOS
/// cannot open. It says itself how it has to be turned.
#[uniffi::export]
pub fn picture_inside(content: Vec<u8>) -> Option<Vec<u8>> {
    let Ok(found) = folium_domain::rendering_inside(content.len() as u64, reader(&content));
    let Rendering { at, orientation } = found?;
    let range = usize::try_from(at.start).ok()?..usize::try_from(at.end).ok()?;
    let mut jpeg = content.get(range)?.to_vec();
    say_orientation(&mut jpeg, orientation);
    Some(jpeg)
}

/// Width and height of a JPEG.
fn size_of(jpeg: &[u8]) -> Option<(u32, u32)> {
    let Ok(facts) = folium_domain::read_facts(jpeg.len() as u64, reader(jpeg));
    facts.dimensions
}

/// Reads parts of what is in memory already.
fn reader(content: &[u8]) -> impl FnMut(u64, &mut [u8]) -> Result<usize, Infallible> {
    |offset, buffer| {
        let start = usize::try_from(offset).ok();
        let rest = start.and_then(|start| content.get(start..)).unwrap_or(&[]);
        let count = rest.len().min(buffer.len());
        buffer[..count].copy_from_slice(&rest[..count]);
        Ok(count)
    }
}

/// How a video is read in parts.
fn movie(job: ThumbnailJob) -> Movie {
    let import =
        |card: OnCard| MovieCard::Import { batch: card.batch, modified: card.revision.modified };
    Movie { path: job.path, size: job.part.end, card: job.card.map(import) }
}

/// Larger images are left without a thumbnail for now.
const MAX_IMAGE: u64 = 256 << 20;

/// What came of reading an image.
pub(crate) enum Image {
    Read(Vec<u8>),
    TooLarge,
    /// The drive or the card left, or nobody allows reading the card any more.
    Away,
    /// Moved, changed or unreadable now. That may not last.
    Unreadable,
}

impl Folium {
    /// The preview of a photo that is only a RAW file, if it is sharp on a whole screen. It is what the large view shows.
    pub(crate) fn sharp_preview(&self, capture: i64) -> Result<Option<Vec<u8>>, FoliumError> {
        let found = self.engine().catalog().raw_preview(capture).map_err(refused)?;
        let is_sharp = |jpeg: &Vec<u8>| size_of(jpeg).is_some_and(|(w, h)| w.max(h) >= SHARP);
        Ok(found.and_then(|(_, jpeg)| jpeg).filter(is_sharp))
    }

    fn items(
        &self,
        catalog: &SqliteCatalog,
        page: Vec<GridEntry>,
    ) -> Result<Vec<GridPhoto>, FoliumError> {
        let moments = page.iter().filter_map(|entry| entry.captured.as_deref());
        let series = catalog.in_series(moments).map_err(refused)?;
        let item = |entry| {
            let photo = self.item(entry);
            let series = series.get(&photo.capture);
            let series = series.map(|found| SeriesPlace { place: found.place, of: found.of });
            GridPhoto { series, ..photo }
        };
        Ok(page.into_iter().map(item).collect())
    }

    fn item(&self, entry: GridEntry) -> GridPhoto {
        let mut photo = item(entry);
        if self.is_only_reading() && photo.archived {
            (photo.archived, photo.source) = (false, self.drive_name().into());
        }
        photo
    }

    fn thumbnail_job(&self, visible: &[i64]) -> Result<Option<ThumbnailJob>, FoliumError> {
        let mut engine = self.engine();
        let cards = engine.approved();
        let catalog = engine.catalog_mut();
        if self.drive.is_here() {
            let job = catalog.next_thumbnail(&VolumeId::new(ARCHIVE), visible).map_err(refused)?;
            if job.is_some() {
                return Ok(job);
            }
        }
        if cards.is_empty() {
            return Ok(None);
        }
        catalog.next_card_thumbnail(&cards, visible).map_err(refused)
    }

    fn set_aside(&self, asset: i64, on_card: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().set_thumbnail_aside(asset, on_card).map_err(refused)
    }

    /// Reads a drive without holding the catalog, and a card in parts.
    pub(crate) fn read_image(&self, job: &ThumbnailJob) -> Image {
        let _busy = self.busy();
        if job.part.end.saturating_sub(job.part.start) > MAX_IMAGE {
            return Image::TooLarge;
        }
        let card = job.card.map(|card| CardFile {
            batch: card.batch,
            item: ItemId::new(&*job.path),
            revision: card.revision,
        });
        let volume = VolumeId::new(ARCHIVE);
        let mut drive = self.drive.clone();
        let read = read_whole(&job.part, |at, buffer| {
            if let Some(card) = &card {
                let end = buffer.len().min(CARD_PART);
                let read = self.engine().read_card(card, at, &mut buffer[..end]);
                read.map_err(|error| error == SourceError::Gone)
            } else {
                let read = drive.read_at(&volume, &job.path, at, buffer);
                read.map_err(|e| matches!(e, ArchiveError::Unavailable | ArchiveError::WrongVolume))
            }
        });
        if card.is_some() {
            self.engine().looked_at_card();
        }
        match read {
            Ok(Some(image)) => Image::Read(image),
            Ok(None) | Err(false) => Image::Unreadable,
            Err(true) => Image::Away,
        }
    }
}

/// Reads a range completely. `None` if it is too large or ends too early.
pub(crate) fn read_whole<E>(
    part: &Range<u64>,
    mut read: impl FnMut(u64, &mut [u8]) -> Result<usize, E>,
) -> Result<Option<Vec<u8>>, E> {
    let length = part.end.saturating_sub(part.start);
    if length > MAX_IMAGE {
        return Ok(None);
    }
    let mut image = vec![0; length as usize];
    let mut filled = 0;
    while filled < image.len() {
        match read(part.start + filled as u64, &mut image[filled..])? {
            0 => return Ok(None),
            more => filled += more,
        }
    }
    Ok(Some(image))
}

/// How much of a card is read before somebody else gets a turn.
pub(crate) const CARD_PART: usize = 1 << 20;
const MAX_PART: usize = 4 << 20;
