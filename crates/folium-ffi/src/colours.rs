//! The colours of photos (ADR 041).

use crate::library::LibraryFilter;
use crate::{Folium, FoliumError, count, refused};
use folium_catalog::measure;
use folium_domain::Colour;

/// A colour that a photo can have a lot of.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PhotoColour {
    /// Orange to yellow.
    Amber,
    /// Red to rust.
    Terracotta,
    /// Green.
    Moss,
    /// Between green and blue.
    Teal,
    /// Blue.
    Blue,
    /// Violet.
    Violet,
    /// Grey, neither dark nor bright.
    Slate,
}

/// A colour that photos of the library have a lot of.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ColourInfo {
    /// Which one.
    pub colour: PhotoColour,
    /// How many photos that match have it.
    pub photos: u32,
    /// The photo that stands for them.
    pub capture: i64,
}

/// A small picture whose colours are not measured.
#[derive(Clone, Debug, uniffi::Record)]
pub struct PictureToMeasure {
    /// The file it was made of.
    pub asset: i64,
    /// A small JPEG.
    pub jpeg: Vec<u8>,
}

/// A picture opened by the app.
#[derive(Clone, Debug, uniffi::Record)]
pub struct OpenedPicture {
    /// The file it was made of.
    pub asset: i64,
    /// Red, green, blue and an unused byte for each pixel, in sRGB. Nothing if it could not be opened.
    pub pixels: Option<Vec<u8>>,
    /// How many pixels are in a row.
    pub width: u32,
}

#[uniffi::export]
impl Folium {
    /// Every colour that the library has a photo of.
    pub fn library_colours(&self, filter: LibraryFilter) -> Result<Vec<ColourInfo>, FoliumError> {
        let found = self.engine().catalog().colours(&filter.into()).map_err(refused)?;
        let told = found.into_iter().map(|f| ColourInfo {
            colour: f.colour.into(),
            photos: count(f.photos as usize),
            capture: f.capture,
        });
        Ok(told.collect())
    }

    /// Some pictures whose colours are not measured, or none if all are.
    pub fn pictures_to_measure(&self) -> Result<Vec<PictureToMeasure>, FoliumError> {
        let next = self.engine().catalog().pictures_to_measure().map_err(refused)?;
        Ok(next.into_iter().map(|p| PictureToMeasure { asset: p.asset, jpeg: p.jpeg }).collect())
    }

    /// Measures pictures and keeps the result. `library_revision` tells of it after `tell_of_colours`.
    pub fn measure_colours(&self, pictures: Vec<OpenedPicture>) -> Result<(), FoliumError> {
        // Before the engine is asked for, so that nobody waits for the arithmetic.
        let measured = |p: OpenedPicture| {
            (p.asset, p.pixels.as_deref().and_then(|pixels| measure(pixels, p.width as usize)))
        };
        let measured: Vec<_> = pictures.into_iter().map(measured).collect();
        self.give_way();
        self.engine().catalog_mut().store_colours(&measured).map_err(refused)
    }

    /// Lets `library_revision` tell of what was measured.
    pub fn tell_of_colours(&self) {
        self.engine().catalog_mut().release();
    }

    /// How many photos have no measured colours yet.
    pub fn photos_without_colours(&self) -> Result<u32, FoliumError> {
        let number = self.engine().catalog().without_colours().map_err(refused)?;
        Ok(count(number as usize))
    }
}

impl From<PhotoColour> for Colour {
    fn from(colour: PhotoColour) -> Self {
        match colour {
            PhotoColour::Amber => Self::Amber,
            PhotoColour::Terracotta => Self::Terracotta,
            PhotoColour::Moss => Self::Moss,
            PhotoColour::Teal => Self::Teal,
            PhotoColour::Blue => Self::Blue,
            PhotoColour::Violet => Self::Violet,
            PhotoColour::Slate => Self::Slate,
        }
    }
}

impl From<Colour> for PhotoColour {
    fn from(colour: Colour) -> Self {
        match colour {
            Colour::Amber => Self::Amber,
            Colour::Terracotta => Self::Terracotta,
            Colour::Moss => Self::Moss,
            Colour::Teal => Self::Teal,
            Colour::Blue => Self::Blue,
            Colour::Violet => Self::Violet,
            Colour::Slate => Self::Slate,
        }
    }
}
