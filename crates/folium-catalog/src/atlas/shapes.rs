//! Coasts, lakes and borders for the map that Folium draws (ADR 025).
//!
//! `shapes.bin` has two levels. Each is a grid of cells from the south-west on, with a list of
//! where the shapes of each cell start. A shape is its kind, the number of its points and the
//! points, each as two parts of the cell.

static SHAPES: &[u8] = include_bytes!("shapes.bin");
const HEADER: usize = 12;

/// How finely a coast is drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Detail {
    /// For a map of a continent, in cells of 30 degrees.
    Coarse,
    /// For anything smaller, in cells of 5 degrees.
    Fine,
}

impl Detail {
    /// Width and height of a cell in degrees.
    pub fn cell(self) -> u32 {
        match self {
            Self::Coarse => 30,
            Self::Fine => 5,
        }
    }
}

/// What a shape stands for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShapeKind {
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
#[derive(Clone, Debug, PartialEq)]
pub struct Shape {
    /// What it stands for.
    pub kind: ShapeKind,
    /// Longitude and latitude of each point in degrees, one after the other.
    pub points: Vec<f32>,
}

fn number(at: usize) -> usize {
    SHAPES[at..at + 4].iter().rev().fold(0, |n, &byte| n << 8 | usize::from(byte))
}

/// The shapes in one cell. Columns count from the date line to the east, and rows from the south
/// pole. A cell that does not exist has none.
pub fn shapes(detail: Detail, column: u32, row: u32) -> Vec<Shape> {
    let size = detail.cell();
    let (wide, high) = (360 / size, 180 / size);
    if column >= wide || row >= high {
        return Vec::new();
    }
    let level = match detail {
        Detail::Coarse => HEADER,
        Detail::Fine => HEADER + number(4),
    };
    let body = level + (wide * high) as usize * 4 + 4;
    let start = level + (row * wide + column) as usize * 4;
    let mut rest = &SHAPES[body + number(start)..body + number(start + 4)];
    let share =
        |part: &[u8]| f64::from(u16::from_le_bytes([part[0], part[1]])) / 65535.0 * f64::from(size);
    let (west, south) = (f64::from(column * size) - 180.0, f64::from(row * size) - 90.0);
    let mut found = Vec::new();
    while let [kind, low, high, points @ ..] = rest {
        let (points, next) = points.split_at(usize::from(u16::from_le_bytes([*low, *high])) * 4);
        rest = next;
        let kind = match kind {
            0 => ShapeKind::Land,
            1 => ShapeKind::Water,
            2 => ShapeKind::Shore,
            3 => ShapeKind::Border,
            _ => ShapeKind::Region,
        };
        let degrees = |p: &[u8]| [(west + share(p)) as f32, (south + share(&p[2..])) as f32];
        found.push(Shape {
            kind,
            points: points.as_chunks::<4>().0.iter().flat_map(|p| degrees(p)).collect(),
        });
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Whether a position is inside an odd number of areas of a kind, as a painter fills them.
    fn is_in(kind: ShapeKind, detail: Detail, latitude: f32, longitude: f32) -> bool {
        let size = detail.cell() as f32;
        let (column, row) = ((longitude + 180.0) / size, (latitude + 90.0) / size);
        let mut inside = false;
        for shape in shapes(detail, column as u32, row as u32).iter().filter(|s| s.kind == kind) {
            let points: Vec<_> =
                shape.points.as_chunks::<2>().0.iter().map(|p| (p[0], p[1])).collect();
            for (n, b) in points.iter().enumerate() {
                let a = points[(n + points.len() - 1) % points.len()];
                if (a.1 > latitude) != (b.1 > latitude)
                    && longitude < (b.0 - a.0) * (latitude - a.1) / (b.1 - a.1) + a.0
                {
                    inside = !inside;
                }
            }
        }
        inside
    }

    #[test]
    fn land_is_land_and_water_is_water() {
        for detail in [Detail::Coarse, Detail::Fine] {
            for (place, latitude, longitude) in [
                ("Olympic Peninsula", 47.8, -123.7),
                ("Paris", 48.85, 2.35),
                ("Uluru", -25.34, 131.03),
                ("Antarctica", -85.0, 40.0),
                ("Chukotka, across the date line", 67.0, -175.0),
            ] {
                assert!(is_in(ShapeKind::Land, detail, latitude, longitude), "{place} {detail:?}");
            }
            for (place, latitude, longitude) in
                [("Pacific", 47.5, -127.0), ("Atlantic", 30.0, -40.0), ("Tasman Sea", -38.0, 160.0)]
            {
                assert!(!is_in(ShapeKind::Land, detail, latitude, longitude), "{place} {detail:?}");
            }
            assert!(is_in(ShapeKind::Water, detail, 47.7, -87.5), "Lake Superior {detail:?}");
        }
    }

    #[test]
    fn every_cell_can_be_read_and_stays_within_its_edges() {
        for detail in [Detail::Coarse, Detail::Fine] {
            let size = detail.cell();
            let mut kinds = [0; 5];
            for (column, row) in
                (0..180 / size).flat_map(|row| (0..360 / size).map(move |column| (column, row)))
            {
                let west = (column * size) as f32 - 180.0;
                let south = (row * size) as f32 - 90.0;
                let across = west - 0.001..=west + size as f32 + 0.001;
                let up = south - 0.001..=south + size as f32 + 0.001;
                for shape in shapes(detail, column, row) {
                    kinds[shape.kind as usize] += 1;
                    assert!(shape.points.len() >= 4 && shape.points.len().is_multiple_of(2));
                    for point in shape.points.as_chunks::<2>().0 {
                        assert!(across.contains(&point[0]) && up.contains(&point[1]));
                    }
                }
            }
            let expected = if detail == Detail::Fine { 5 } else { 4 };
            assert_eq!(kinds.iter().filter(|&&n| n > 100).count(), expected, "{kinds:?}");
        }
        assert!(shapes(Detail::Coarse, 12, 0).is_empty());
        assert!(shapes(Detail::Fine, 0, 36).is_empty());
    }
}
