//! Where on the earth something was.

/// Ten-millionths of a degree in one degree.
const FINE: f64 = 1e7;

/// A point on the earth, in ten-millionths of a degree, which is about a centimetre.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Position {
    latitude: i32,
    longitude: i32,
}

impl Position {
    /// A point in degrees, north and east counting up. There is none beyond the poles or the
    /// date line, and exactly 0/0 is what devices write when they do not know.
    pub fn new(latitude: f64, longitude: f64) -> Option<Self> {
        let valid = (-90.0..=90.0).contains(&latitude) && (-180.0..=180.0).contains(&longitude);
        let fine = |degrees: f64| (degrees * FINE + if degrees < 0.0 { -0.5 } else { 0.5 }) as i32;
        valid
            .then(|| Self { latitude: fine(latitude), longitude: fine(longitude) })
            .filter(|point| (point.latitude, point.longitude) != (0, 0))
    }

    /// The point that [`Self::fine`] describes.
    pub fn from_fine(latitude: i32, longitude: i32) -> Option<Self> {
        Self::new(f64::from(latitude) / FINE, f64::from(longitude) / FINE)
    }

    /// Latitude and longitude in ten-millionths of a degree.
    pub fn fine(self) -> (i32, i32) {
        (self.latitude, self.longitude)
    }

    /// Latitude and longitude in degrees.
    pub fn degrees(self) -> (f64, f64) {
        (f64::from(self.latitude) / FINE, f64::from(self.longitude) / FINE)
    }

    /// Reads ISO 6709 as videos carry it, such as `+47.9210-124.6380+010.5/`. The number of
    /// digits before the point says whether minutes and seconds follow the degrees.
    pub fn from_iso6709(text: &str) -> Option<Self> {
        let second = text.get(1..)?.find(['+', '-'])? + 1;
        let (latitude, rest) = text.split_at(second);
        let end = rest.get(1..)?.find(['+', '-', '/', 'C']).map_or(rest.len(), |at| at + 1);
        Self::new(angle(latitude, 2)?, angle(&rest[..end], 3)?)
    }
}

/// `+DD.d`, `+DDMM.m` or `+DDMMSS.s`, with as many digits for the degrees as given.
fn angle(text: &str, degrees: usize) -> Option<f64> {
    let number = text.strip_prefix(['+', '-'])?;
    let whole = number.find('.').unwrap_or(number.len());
    if !number.bytes().all(|b| b.is_ascii_digit() || b == b'.') {
        return None;
    }
    let part = |range: core::ops::Range<usize>| number.get(range)?.parse::<f64>().ok();
    let size = match whole.checked_sub(degrees)? {
        0 => part(0..number.len())?,
        2 => part(0..degrees)? + sixtieth(part(degrees..number.len())?)?,
        4 => {
            let minutes = part(degrees..whole - 2)?;
            let seconds = sixtieth(part(whole - 2..number.len())?)?;
            part(0..degrees)? + sixtieth(minutes + seconds)?
        }
        _ => return None,
    };
    Some(if text.starts_with('-') { -size } else { size })
}

fn sixtieth(value: f64) -> Option<f64> {
    (value < 60.0).then_some(value / 60.0)
}

/// Changes when a newer Folium can read positions that this one cannot, or reads them better.
/// Files that an older one has read are then read once more.
pub const POSITION_READER: u32 = 1;

/// What a file says about where it was taken.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Located {
    /// It was not possible to read that far, so nothing is known.
    #[default]
    Unclear,
    /// The file was read and names no place.
    Nowhere,
    /// Here.
    At(Position),
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_real_point_is_a_position() {
        assert_eq!(Position::new(47.921, -124.638).unwrap().fine(), (479_210_000, -1_246_380_000));
        assert_eq!(Position::from_fine(1, -1).unwrap().fine(), (1, -1));
        assert_eq!(Position::new(-90.0, 180.0).unwrap().degrees(), (-90.0, 180.0));
        assert!(Position::new(0.0, 10.0).is_some(), "the equator is a place");
        for (latitude, longitude) in [(0.0, 0.0), (90.1, 0.0), (0.0, -180.5), (f64::NAN, 1.0)] {
            assert_eq!(Position::new(latitude, longitude), None);
        }
    }

    #[test]
    fn a_video_can_write_it_in_three_ways() {
        let read = |text| Position::from_iso6709(text).map(Position::degrees);
        assert_eq!(read("+47.9210-124.6380+010.5/"), Some((47.921, -124.638)));
        assert_eq!(read("-33.5+151/"), Some((-33.5, 151.0)));
        assert_eq!(read("+47.5-124.25CRSWGS_84/"), Some((47.5, -124.25)));
        assert_eq!(read("+4730-12415.0/"), Some((47.5, -124.25)));
        assert_eq!(read("+473000-1241500/"), Some((47.5, -124.25)));
        for text in ["", "+", "47-124/", "+47/", "+4760-12415/", "+477-124/", "+00-000/", "+4é-1"]
        {
            assert_eq!(read(text), None, "{text}");
        }
    }
}
