//! Edits (ADR 023). The app develops a photo in a program of its own, and here it gets the bytes
//! for that and keeps what was done. No file of a photo is ever written.

use crate::library::{Image, file_name};
use crate::{ARCHIVE, Folium, FoliumError, refused};
use folium_catalog::{Draft, Edit, EditableFile, Finished, NewEdit, Stroke};
use folium_domain::{ContentDigest, VolumeId};

/// Where a file can be read now.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum EditableAt {
    /// On the archive drive, or on a card during its import.
    Here,
    /// On the archive drive, which is away.
    DriveAway,
    /// Neither of them has it.
    Nowhere,
}

/// A file of a photo that can be edited.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct EditablePhoto {
    /// Identifies the file. Every edit belongs to one.
    pub asset: i64,
    /// File name without its folder.
    pub name: String,
    /// Whether it is a RAW file.
    pub is_raw: bool,
    /// Whether it is edited now.
    pub has_edits: bool,
    /// Where it can be read.
    pub at: EditableAt,
}

/// The content of a file for editing.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum EditableContent {
    /// Exactly what Folium knows this file to be.
    Read {
        /// All of it.
        photo: Vec<u8>,
    },
    /// The drive or the card is away.
    Away,
    /// It could not be read, or is too large.
    Unreadable,
    /// It is not the file any more that Folium has checked.
    Changed,
}

/// The next state of a file.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct NewPhotoEdit {
    /// The version of Folium's own values.
    pub format: u32,
    /// Folium's own values.
    pub adjustments: String,
    /// The words of the engine, as it wrote them.
    pub instructions: String,
    /// The release of the engine.
    pub release: String,
    /// Whether nothing is set.
    pub is_plain: bool,
}

/// A stroke of the brush on a photo (ADR 036).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PaintedStroke {
    /// A random number, by which the states name it.
    pub id: i64,
    /// Half its width, in hundred-thousandths of the width of the photo.
    pub radius: i32,
    /// How much of it is soft, 0 to 100.
    pub softness: i32,
    /// How much it paints, 1 to 100.
    pub strength: i32,
    /// Whether it takes away instead of adding.
    pub takes_away: bool,
    /// Right, down, right, down and so on, up to 500 points.
    pub points: Vec<i32>,
}

impl From<PaintedStroke> for Stroke {
    fn from(stroke: PaintedStroke) -> Self {
        let PaintedStroke { id, radius, softness, strength, takes_away, points } = stroke;
        Self { id, radius, softness, strength, takes_away, points }
    }
}

impl From<Stroke> for PaintedStroke {
    fn from(stroke: Stroke) -> Self {
        let Stroke { id, radius, softness, strength, takes_away, points } = stroke;
        Self { id, radius, softness, strength, takes_away, points }
    }
}

/// A stored state of a file.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoEdit {
    /// Identifies it.
    pub id: i64,
    /// The file.
    pub asset: i64,
    /// The photo of that file.
    pub capture: i64,
    /// What it is.
    pub state: NewPhotoEdit,
    /// The version that was opened here. The number of the state itself if it is none.
    pub version: i64,
    /// When it was stored, in seconds since 1970.
    pub made: i64,
    /// Its name, if it is a version.
    pub name: Option<String>,
}

/// Where the work on a file stands.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoDraft {
    /// The state, or nothing for the original.
    pub edit: Option<PhotoEdit>,
    /// Whether there is a step to go back.
    pub can_undo: bool,
    /// Whether there is a step to go forward.
    pub can_redo: bool,
}

/// A finished picture.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FinishedPicture {
    /// The state that it shows.
    pub edit: i64,
    /// The release of the engine that made it.
    pub release: String,
    /// Pixels across.
    pub width: u32,
    /// Pixels down.
    pub height: u32,
    /// The picture.
    pub jpeg: Vec<u8>,
}

/// The edit that the Catalog shows for a photo.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ShownEdit {
    /// Its state.
    pub edit: PhotoEdit,
    /// Its finished picture, in full size.
    pub jpeg: Vec<u8>,
}

/// A finished picture that the grid has no small one of.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LargeEdit {
    /// The state that it shows.
    pub edit: i64,
    /// The picture.
    pub jpeg: Vec<u8>,
}

impl Folium {
    /// Reads a finished picture while the catalog is free for others.
    pub(crate) fn read_finished(&self, finished: &Finished) -> Option<Vec<u8>> {
        let jpeg = finished.read();
        if jpeg.is_none() {
            self.engine().catalog().note_damaged(finished);
        }
        jpeg
    }
}

fn edit(edit: Edit) -> PhotoEdit {
    PhotoEdit {
        id: edit.id,
        asset: edit.asset,
        capture: edit.photo,
        state: NewPhotoEdit {
            format: edit.format,
            adjustments: edit.adjustments,
            instructions: edit.instructions,
            release: edit.release,
            is_plain: edit.is_plain,
        },
        version: edit.version,
        made: edit.made,
        name: edit.name,
    }
}

fn draft(draft: Draft) -> PhotoDraft {
    PhotoDraft { edit: draft.edit.map(edit), can_undo: draft.can_undo, can_redo: draft.can_redo }
}

impl Folium {
    fn editable(&self, capture: i64) -> Result<Vec<EditableFile>, FoliumError> {
        let engine = self.engine();
        engine
            .catalog()
            .editable_files(&VolumeId::new(ARCHIVE), &engine.approved(), capture)
            .map_err(refused)
    }
}

#[uniffi::export]
impl Folium {
    /// The files of a photo that can be edited. The one that was edited last comes first, and
    /// among those that are not edited the RAW file.
    pub fn files_to_edit(&self, capture: i64) -> Result<Vec<EditablePhoto>, FoliumError> {
        let is_mounted = self.drive.is_here();
        Ok(self
            .editable(capture)?
            .into_iter()
            .map(|file| EditablePhoto {
                asset: file.asset,
                name: file_name(&file.name),
                is_raw: file.is_raw,
                has_edits: file.has_edits,
                at: match (file.archived, file.on_card) {
                    (Some(_), _) if is_mounted => EditableAt::Here,
                    (_, Some(_)) => EditableAt::Here,
                    (Some(_), None) => EditableAt::DriveAway,
                    (None, None) => EditableAt::Nowhere,
                },
            })
            .collect())
    }

    /// Reads one of those files once and completely, and compares it with what Folium knows of
    /// it, so that nothing is ever developed in the name of another file.
    pub fn read_to_edit(&self, capture: i64, asset: i64) -> Result<EditableContent, FoliumError> {
        let file = self.editable(capture)?.into_iter().find(|file| file.asset == asset);
        let Some(file) = file else { return Ok(EditableContent::Away) };
        let archived = file.archived.filter(|_| self.drive.is_here());
        let Some(job) = archived.or(file.on_card) else { return Ok(EditableContent::Away) };
        Ok(match self.read_image(&job) {
            Image::Read(photo) if ContentDigest::of(&photo).to_string() == file.sha256 => {
                EditableContent::Read { photo }
            }
            Image::Read(_) => EditableContent::Changed,
            Image::Away => EditableContent::Away,
            Image::TooLarge | Image::Unreadable => EditableContent::Unreadable,
        })
    }

    /// Where the work on a file stands.
    pub fn edit_draft(&self, asset: i64) -> Result<PhotoDraft, FoliumError> {
        self.engine().catalog().draft(asset).map(draft).map_err(refused)
    }

    /// Everything that was ever painted on a file.
    pub fn painted_strokes(&self, asset: i64) -> Result<Vec<PaintedStroke>, FoliumError> {
        let strokes = self.engine().catalog().strokes(asset).map_err(refused)?;
        Ok(strokes.into_iter().map(Into::into).collect())
    }

    /// Stores the next state of a file, together with what was painted since the last one.
    #[uniffi::method(default(strokes = []))]
    pub fn store_edit(
        &self,
        asset: i64,
        state: NewPhotoEdit,
        strokes: Vec<PaintedStroke>,
    ) -> Result<PhotoDraft, FoliumError> {
        let strokes: Vec<Stroke> = strokes.into_iter().map(Into::into).collect();
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        let new = NewEdit {
            format: state.format,
            adjustments: &state.adjustments,
            instructions: &state.instructions,
            release: &state.release,
            is_plain: state.is_plain,
            strokes: &strokes,
        };
        catalog
            .store_edit(asset, new)
            .and_then(|_| catalog.draft(asset))
            .map(draft)
            .map_err(refused)
    }

    /// Goes to the state before.
    pub fn undo_edit(&self, asset: i64) -> Result<PhotoDraft, FoliumError> {
        self.engine().catalog_mut().undo_edit(asset).map(draft).map_err(refused)
    }

    /// Goes one state forward again.
    pub fn redo_edit(&self, asset: i64) -> Result<PhotoDraft, FoliumError> {
        self.engine().catalog_mut().redo_edit(asset).map(draft).map_err(refused)
    }

    /// Opens a stored state, such as a version. *Undo* leads back to what was there before.
    pub fn open_edit(&self, asset: i64, edit: i64) -> Result<PhotoDraft, FoliumError> {
        self.engine().catalog_mut().open_edit(asset, edit).map(draft).map_err(refused)
    }

    /// The versions of a file, the oldest first.
    pub fn edit_versions(&self, asset: i64) -> Result<Vec<PhotoEdit>, FoliumError> {
        let versions = self.engine().catalog().versions(asset).map_err(refused)?;
        Ok(versions.into_iter().map(edit).collect())
    }

    /// Makes the state on the page a version, and returns it. If it is one already, there are two.
    pub fn save_edit_version(&self, asset: i64, name: String) -> Result<i64, FoliumError> {
        self.engine().catalog_mut().save_version(asset, &name).map_err(refused)
    }

    /// Gives a version another name.
    pub fn name_edit_version(&self, edit: i64, name: String) -> Result<(), FoliumError> {
        self.engine().catalog_mut().name_version(edit, &name).map_err(refused)
    }

    /// Takes a version off the list. The state stays.
    pub fn put_edit_version_away(&self, edit: i64) -> Result<(), FoliumError> {
        self.engine().catalog_mut().put_version_away(edit).map_err(refused)
    }

    /// Chooses what the Catalog shows for a file: a state, or the original.
    pub fn prefer_edit(&self, asset: i64, edit: Option<i64>) -> Result<(), FoliumError> {
        self.engine().catalog_mut().prefer(asset, edit).map_err(refused)
    }

    /// The state that the Catalog shows for a photo, or nothing for the original.
    pub fn preferred_edit(&self, capture: i64) -> Result<Option<PhotoEdit>, FoliumError> {
        Ok(self.engine().catalog().preferred(capture).map_err(refused)?.map(edit))
    }

    /// The edit that the Catalog shows for a photo, with its picture. Nothing for the original,
    /// and for an edit whose picture is not finished.
    pub fn shown_edit(&self, capture: i64) -> Result<Option<ShownEdit>, FoliumError> {
        let (chosen, finished) = {
            let engine = self.engine();
            let Some(chosen) = engine.catalog().preferred(capture).map_err(refused)? else {
                return Ok(None);
            };
            let finished = engine.catalog().finished(chosen.id).map_err(refused)?;
            (chosen, finished)
        };
        let jpeg = self.read_finished(&finished);
        Ok(jpeg.map(|jpeg| ShownEdit { edit: edit(chosen), jpeg }))
    }

    /// The state that the Catalog would show for a photo if its picture were finished. Until then
    /// it shows the original.
    pub fn awaited_edit(&self, capture: i64) -> Result<Option<PhotoEdit>, FoliumError> {
        let engine = self.engine();
        let catalog = engine.catalog();
        let Some(chosen) = catalog.preferred(capture).map_err(refused)? else { return Ok(None) };
        let is_finished = catalog.is_finished(chosen.id).map_err(refused)?;
        Ok((!is_finished).then(|| edit(chosen)))
    }

    /// The states that still need a finished picture, the latest first.
    pub fn unfinished_edits(&self) -> Result<Vec<PhotoEdit>, FoliumError> {
        let unfinished = self.engine().catalog().unfinished().map_err(refused)?;
        Ok(unfinished.into_iter().map(edit).collect())
    }

    /// Keeps a finished picture for good. The catalog is free while the file is written.
    pub fn keep_finished(&self, picture: FinishedPicture) -> Result<(), FoliumError> {
        let size = (picture.width, picture.height);
        let pictures = self.engine().catalog().finished_pictures();
        let kept = pictures.keep(&picture.jpeg).map_err(refused)?;
        self.engine()
            .catalog_mut()
            .record_rendition(picture.edit, &picture.release, size, &kept)
            .map_err(refused)
    }

    /// The next finished picture to make smaller copies of, for the grid and for a whole screen.
    pub fn next_large_edit(&self) -> Result<Option<LargeEdit>, FoliumError> {
        loop {
            let next = self.engine().catalog().next_without_copies().map_err(refused)?;
            let Some(finished) = next else { return Ok(None) };
            // A damaged one is noted, and is not the next one again.
            if let Some(jpeg) = self.read_finished(&finished) {
                return Ok(Some(LargeEdit { edit: finished.edit, jpeg }));
            }
        }
    }

    /// Keeps the smaller copies, or notes that none can be made.
    pub fn store_edit_copies(
        &self,
        edit: i64,
        small: Option<Vec<u8>>,
        large: Option<Vec<u8>>,
    ) -> Result<(), FoliumError> {
        self.engine()
            .catalog_mut()
            .store_edit_copies(edit, small.as_deref(), large.as_deref())
            .map_err(refused)
    }
}
