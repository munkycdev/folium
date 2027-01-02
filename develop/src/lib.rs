//! Develops a photo that Folium has read. It gets bytes and gives pixels, and never learns where
//! the photo is (ADR 021 and 023).

mod adjustments;
pub mod lens;
mod masks;
mod photo;
mod small;
pub mod talk;

pub use adjustments::{
    Adjustments, Before, Crop, Curves, FORMAT, Grading, Range, Ranges, Ratio, Shade,
};
pub use masks::{Amount, Line, Mask, Oval, Set, Stroke};
pub use photo::{Developed, Failure, Frame, Photo, RELEASE, Shrinking, View};
