//! Develops a photo that Folium has read. It gets bytes and gives pixels, and never learns where
//! the photo is (ADR 021 and 023).

mod adjustments;
mod photo;
pub mod talk;

pub use adjustments::{Adjustments, Crop, FORMAT, Ratio};
pub use photo::{Developed, Failure, Frame, Photo, RELEASE, View};
