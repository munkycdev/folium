//! Stars, flags, keywords, the Lightbox and pinned views. All of it is kept in the
//! catalog, and no file is changed for it.

use crate::{ARCHIVE, Folium, FoliumError, count, refused};
use folium_catalog::{Mark, Pin, Verdict};
use folium_domain::VolumeId;

/// Something to say about a photo.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PhotoMark {
    /// Stars.
    Rating {
        /// 0 to 5. 0 means unrated.
        stars: u8,
    },
    /// Whether it is a pick, or the opposite.
    Judged {
        /// One takes the place of the other.
        verdict: PhotoVerdict,
    },
    /// Whether it is in the Lightbox.
    Lightbox {
        /// Whether it is.
        on: bool,
    },
}

/// What the photographer thinks of a photo while sorting.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PhotoVerdict {
    /// Nothing yet.
    Undecided,
    /// A flag.
    Pick,
    /// Rejected. The photo and its files stay as they are.
    Reject,
}

impl From<PhotoMark> for Mark {
    fn from(mark: PhotoMark) -> Self {
        match mark {
            PhotoMark::Rating { stars } => Self::Rating(stars),
            PhotoMark::Judged { verdict } => Self::Judged(match verdict {
                PhotoVerdict::Undecided => Verdict::None,
                PhotoVerdict::Pick => Verdict::Pick,
                PhotoVerdict::Reject => Verdict::Reject,
            }),
            PhotoMark::Lightbox { on } => Self::Gathered(on),
        }
    }
}

impl From<Mark> for PhotoMark {
    fn from(mark: Mark) -> Self {
        match mark {
            Mark::Rating(stars) => Self::Rating { stars },
            Mark::Judged(verdict) => Self::Judged {
                verdict: match verdict {
                    Verdict::None => PhotoVerdict::Undecided,
                    Verdict::Pick => PhotoVerdict::Pick,
                    Verdict::Reject => PhotoVerdict::Reject,
                },
            },
            Mark::Gathered(on) => Self::Lightbox { on },
        }
    }
}

/// A mark on one file of a photo.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MarkedPhoto {
    /// The photo, or a file that belongs to one.
    pub capture: i64,
    /// Its mark.
    pub mark: PhotoMark,
}

/// How many photos each place in the sidebar holds.
#[derive(Clone, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct LibraryTally {
    /// All of them.
    pub photos: u32,
    /// Those with a flag.
    pub flagged: u32,
    /// Those that were rejected.
    pub rejected: u32,
    /// Those without a star.
    pub unrated: u32,
    /// Those with a video.
    pub videos: u32,
    /// Those with a RAW file.
    pub raw: u32,
    /// Those in the Lightbox.
    pub lightbox: u32,
    /// Those with a verified copy on the archive.
    pub archived: u32,
    /// Those that each card and source has now.
    pub sources: Vec<SourceTally>,
}

/// How many photos a source has now.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SourceTally {
    /// Identifies it in a rule.
    pub id: String,
    /// What it is called.
    pub label: String,
    /// Its photos.
    pub photos: u32,
}

/// What several photos have in common, and what they add up to.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoSum {
    /// How many there are.
    pub photos: u32,
    /// Those with a video.
    pub videos: u32,
    /// Their files.
    pub files: u32,
    /// The files with a verified copy on the archive.
    pub verified: u32,
    /// Whether each has a flag.
    pub flagged: bool,
    /// Whether each was rejected.
    pub rejected: bool,
    /// How many have a flag.
    pub picks: u32,
    /// How many were rejected.
    pub rejects: u32,
    /// Whether each is in the Lightbox.
    pub in_lightbox: bool,
    /// Their stars, if all have the same.
    pub rating: Option<u8>,
    /// The keywords that any of them has, in alphabetical order.
    pub keywords: Vec<String>,
}

/// A saved view.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PinnedView {
    /// Identifies it.
    pub id: i64,
    /// What it is called.
    pub name: String,
    /// The view, in the app's own words.
    pub view: String,
}

#[uniffi::export]
impl Folium {
    /// Marks photos, all or none of them. Returns what each of their files had before.
    pub fn mark_photos(
        &self,
        captures: Vec<i64>,
        mark: PhotoMark,
    ) -> Result<Vec<MarkedPhoto>, FoliumError> {
        let before = self.engine().catalog_mut().mark(&captures, mark.into()).map_err(refused)?;
        Ok(before.into_iter().map(|(capture, m)| MarkedPhoto { capture, mark: m.into() }).collect())
    }

    /// Takes a change of marks back, with the answer of `mark_photos`.
    pub fn restore_marks(&self, before: Vec<MarkedPhoto>) -> Result<(), FoliumError> {
        let before: Vec<_> = before.into_iter().map(|m| (m.capture, m.mark.into())).collect();
        self.engine().catalog_mut().unmark(&before).map_err(refused)
    }

    /// Adds a keyword to photos, or takes it off. Returns the photos that changed.
    pub fn set_keyword(
        &self,
        captures: Vec<i64>,
        name: String,
        on: bool,
    ) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog_mut().set_keyword(&captures, &name, on).map_err(refused)
    }

    /// What these photos add up to.
    pub fn sum_of(&self, captures: Vec<i64>) -> Result<PhotoSum, FoliumError> {
        let sum = self.engine().catalog().together(&captures, &VolumeId::new(ARCHIVE));
        let sum = sum.map_err(refused)?;
        let number = |number: u64| count(number as usize);
        Ok(PhotoSum {
            photos: number(sum.photos),
            videos: number(sum.videos),
            files: number(sum.files),
            verified: number(sum.verified),
            flagged: sum.flagged,
            rejected: sum.rejected,
            picks: number(sum.picks),
            rejects: number(sum.rejects),
            in_lightbox: sum.gathered,
            rating: sum.rating,
            keywords: sum.keywords,
        })
    }

    /// The counts of the sidebar.
    pub fn library_tally(&self) -> Result<LibraryTally, FoliumError> {
        let tally = self.engine().catalog().tally(&VolumeId::new(ARCHIVE)).map_err(refused)?;
        let photos = |number: u64| count(number as usize);
        Ok(LibraryTally {
            photos: photos(tally.photos),
            flagged: photos(tally.flagged),
            rejected: photos(tally.rejected),
            unrated: photos(tally.unrated),
            videos: photos(tally.videos),
            raw: photos(tally.raw),
            lightbox: photos(tally.gathered),
            archived: photos(tally.archived),
            sources: tally
                .sources
                .into_iter()
                .map(|(id, label, number)| SourceTally { id, label, photos: photos(number) })
                .collect(),
        })
    }

    /// Keeps a view to come back to.
    pub fn pin_view(&self, name: String, view: String) -> Result<i64, FoliumError> {
        self.engine().catalog_mut().pin(&name, &view).map_err(refused)
    }

    /// Takes a pinned view out of the sidebar, or puts it back.
    pub fn put_pin_away(&self, id: i64, away: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().put_pin_away(id, away).map_err(refused)
    }

    /// The pinned views, the oldest first.
    pub fn pinned_views(&self) -> Result<Vec<PinnedView>, FoliumError> {
        let pins = self.engine().catalog().pins().map_err(refused)?;
        Ok(pins.into_iter().map(|Pin { id, name, view }| PinnedView { id, name, view }).collect())
    }
}
