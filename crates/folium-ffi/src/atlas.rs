//! What the offline map is drawn from (ADR 025). It is part of the app and needs no library.

use folium_catalog::atlas::{Detail, ShapeKind};

/// What a shape on the map stands for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MapShapeKind {
    /// An area of land, or a hole in one, that ends at the edge of its cell.
    Land,
    /// An area of a lake, in the same way.
    Water,
    /// A line between land and sea.
    Shore,
    /// A line between two countries.
    Border,
    /// A line between two states or provinces.
    Region,
}

/// A part of the map within one cell.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MapShape {
    /// What it stands for.
    pub kind: MapShapeKind,
    /// Longitude and latitude of each point in degrees, one after the other.
    pub points: Vec<f32>,
}

/// A town to write on the map.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MapTown {
    /// What it is called.
    pub name: String,
    /// Degrees north.
    pub latitude: f64,
    /// Degrees east.
    pub longitude: f64,
    /// 1 for few inhabitants up to 6 for more than a million.
    pub size: u8,
}

fn detail(is_fine: bool) -> Detail {
    if is_fine { Detail::Fine } else { Detail::Coarse }
}

/// Width and height of a cell of the map in degrees. The fine ones have more in less space.
#[uniffi::export]
pub fn map_cell_size(is_fine: bool) -> u32 {
    detail(is_fine).cell()
}

/// The shapes in one cell. Columns count from the date line to the east, and rows from the south
/// pole.
#[uniffi::export]
pub fn map_shapes(is_fine: bool, column: u32, row: u32) -> Vec<MapShape> {
    let shape = |shape: folium_catalog::atlas::Shape| MapShape {
        kind: match shape.kind {
            ShapeKind::Land => MapShapeKind::Land,
            ShapeKind::Water => MapShapeKind::Water,
            ShapeKind::Shore => MapShapeKind::Shore,
            ShapeKind::Border => MapShapeKind::Border,
            ShapeKind::Region => MapShapeKind::Region,
        },
        points: shape.points,
    };
    folium_catalog::atlas::shapes(detail(is_fine), column, row).into_iter().map(shape).collect()
}

/// The largest towns between two latitudes and two longitudes, the largest first.
#[uniffi::export]
pub fn map_towns(south: f64, west: f64, north: f64, east: f64, limit: u32) -> Vec<MapTown> {
    let town = |town: folium_catalog::atlas::Town| {
        let (latitude, longitude) = town.position.degrees();
        MapTown { name: town.name.into(), latitude, longitude, size: town.size }
    };
    let found = folium_catalog::atlas::towns(south, west, north, east, limit as usize);
    found.into_iter().map(town).collect()
}
