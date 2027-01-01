//! Suggested tags (ADR 034). The app shows pictures to a model and tells this what came of it.

use crate::library::LibraryFilter;
use crate::{Folium, FoliumError, count, refused};
use folium_catalog::{Seen, TagLook};

/// A suggested tag.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TagSuggestion {
    /// As it would be kept.
    pub tag: String,
    /// For how many of the photos that were asked about.
    pub photos: u32,
}

/// A picture that the model has not seen. Nothing else is known about it here, so that nothing else can
/// be told to the model.
#[derive(Clone, Debug, uniffi::Record)]
pub struct PictureToTag {
    /// The file it shows, for the answer.
    pub asset: i64,
    /// The picture of the original, as a JPEG.
    pub jpeg: Vec<u8>,
}

/// How far the looking is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TaggingProgress {
    /// Photos that were looked at.
    pub seen: u32,
    /// Photos that wait for it.
    pub waiting: u32,
}

/// A keyword and the photos that are new to it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct KeptTag {
    /// The keyword.
    pub tag: String,
    /// The photos.
    pub photos: Vec<i64>,
}

#[uniffi::export]
impl Folium {
    /// Shows suggestions and lets a search find them, or neither. Nothing is lost by turning it off.
    pub fn show_suggested_tags(&self, on: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().show_suggested_tags(on).map_err(refused)
    }

    /// What is suggested for a photo. For several, what more than half of them have.
    pub fn suggested_tags(&self, captures: Vec<i64>) -> Result<Vec<TagSuggestion>, FoliumError> {
        let tags = self.engine().catalog().suggested_tags(&captures).map_err(refused)?;
        let said = tags.into_iter();
        Ok(said.map(|s| TagSuggestion { tag: s.tag, photos: count(s.photos as usize) }).collect())
    }

    /// Makes a suggestion a keyword of those of the photos that it was made for. Returns these.
    pub fn keep_suggested_tag(
        &self,
        captures: Vec<i64>,
        tag: String,
    ) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog_mut().keep_suggested_tag(&captures, &tag).map_err(refused)
    }

    /// Says that photos must not get this suggestion, or takes that back. Returns the photos for which
    /// it is new.
    pub fn refuse_suggested_tag(
        &self,
        captures: Vec<i64>,
        tag: String,
        no: bool,
    ) -> Result<Vec<i64>, FoliumError> {
        self.engine().catalog_mut().refuse_suggested_tag(&captures, &tag, no).map_err(refused)
    }

    /// The next picture for the model: of the `visible` photos first, then of the latest.
    pub fn next_to_tag(&self, visible: Vec<i64>) -> Result<Option<PictureToTag>, FoliumError> {
        let next = self.engine().catalog_mut().next_to_see(&visible).map_err(refused)?;
        Ok(next.map(|p| PictureToTag { asset: p.asset, jpeg: p.jpeg }))
    }

    /// Keeps what a model said about a picture whose longer side was `side`. Without words it refused to
    /// talk about it. `library_revision` tells of it after `tell_of_tags`.
    pub fn store_tags(
        &self,
        asset: i64,
        model: String,
        side: u32,
        words: Option<Vec<String>>,
    ) -> Result<(), FoliumError> {
        let seen = words.map_or(Seen::Refused, Seen::Words);
        let look = TagLook { asset, model, side, seen };
        self.engine().catalog_mut().store_look(&look).map_err(refused)
    }

    /// Leaves a picture out until the next start, because the model fails at it again and again.
    pub fn put_off_tagging(&self, asset: i64) -> Result<(), FoliumError> {
        self.engine().catalog_mut().put_off_look(asset).map_err(refused)
    }

    /// Lets `library_revision` tell of what was stored.
    pub fn tell_of_tags(&self) {
        self.engine().catalog_mut().release();
    }

    /// How far the looking is.
    pub fn tagging_progress(&self) -> Result<TaggingProgress, FoliumError> {
        let now = self.engine().catalog().tag_progress().map_err(refused)?;
        let number = |number: u64| count(number as usize);
        Ok(TaggingProgress { seen: number(now.seen), waiting: number(now.waiting) })
    }

    /// How many photos a search finds only because of suggestions. A Smart Album would not have them.
    pub fn only_suggested(&self, filter: LibraryFilter) -> Result<u32, FoliumError> {
        let photos = self.engine().catalog_mut().only_suggested(&filter.into()).map_err(refused)?;
        Ok(count(photos.len()))
    }

    /// Keeps the suggestions by which a search finds such photos.
    pub fn keep_found_tags(&self, filter: LibraryFilter) -> Result<Vec<KeptTag>, FoliumError> {
        let kept = self.engine().catalog_mut().keep_found(&filter.into()).map_err(refused)?;
        Ok(kept.into_iter().map(|(tag, photos)| KeptTag { tag, photos }).collect())
    }
}
