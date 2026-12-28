//! The world inside the app (ADR 025): what places are called, and the shapes of the map that
//! Folium draws itself. Both are data in the program, so nothing is asked of the network.
//!
//! `names.bin` comes from GeoNames (CC BY 4.0) and is made by `tools/places.py`. `shapes.bin`
//! comes from Natural Earth (public domain) and is made by `tools/shapes.py`.

mod names;
mod shapes;

pub use names::{LIST_VERSION, Named, Town, name, towns};
pub use shapes::{Detail, Shape, ShapeKind, shapes};
