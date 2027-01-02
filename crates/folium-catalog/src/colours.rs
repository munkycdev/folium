//! How much of each colour a photo has (ADR 041), measured on its small picture, in one pass with what
//! it looks like (ADR 042).

use crate::browse::{Conditions, PHOTO};
use crate::series::{Likeness, likeness};
use crate::{Filter, PictureToSee, Result, SqliteCatalog, failed};
use folium_domain::Colour;
use rusqlite::{Row, ToSql, params};
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

/// The version of the measure. With another one every picture is measured again.
const MEASURE: u32 = 2;
/// A photo has a colour from so many thousandths of its picture on.
pub(crate) const ENOUGH: u16 = 200;
/// How many pictures are handed out at once.
const TOGETHER: u32 = 32;

/// A colour that photos of the library have a lot of.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FoundColour {
    /// Which one.
    pub colour: Colour,
    /// How many photos of a view have it.
    pub photos: u64,
    /// The one that stands for them. Among equally good ones that is the one with most of the colour.
    pub capture: i64,
}

/// The share of each colour of `Colour::ALL` in a picture, in thousandths.
pub type ColourShares = [u16; 7];

/// What is known of a small picture.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Measured {
    /// Of each colour.
    pub shares: ColourShares,
    /// Nothing if it is too small to tell.
    pub likeness: Option<Likeness>,
}

/// How good each photo of a view is.
type Ranks = HashMap<i64, (bool, i64)>;

/// Measures a small picture, so many pixels wide. A pixel is red, green, blue and a byte
/// that does not count, in sRGB. Nothing without a pixel.
#[must_use]
pub fn measure(pixels: &[u8], width: usize) -> Option<Measured> {
    shares(pixels).map(|shares| Measured { shares, likeness: likeness(pixels, width) })
}

fn shares(pixels: &[u8]) -> Option<ColourShares> {
    let mut counts = [0_usize; 7];
    let (pixels, _) = pixels.as_chunks::<4>();
    for [red, green, blue, _] in pixels {
        if let Some(colour) = colour_of([*red, *green, *blue]) {
            counts[Colour::ALL.iter().position(|known| *known == colour)?] += 1;
        }
    }
    let share = |count: usize| u16::try_from(count * 1000 / pixels.len()).unwrap_or_default();
    (!pixels.is_empty()).then(|| counts.map(share))
}

/// The colour of a pixel, if it is enough of one. In OKLab equal steps look equal to an eye.
fn colour_of(pixel: [u8; 3]) -> Option<Colour> {
    static LIGHT: LazyLock<[f64; 256]> = LazyLock::new(|| {
        std::array::from_fn(|value| {
            let value = value as f64 / 255.0;
            if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) }
        })
    });
    let [r, g, b] = pixel.map(|value| LIGHT[usize::from(value)]);
    let l = (0.412_221_470_8 * r + 0.536_332_536_3 * g + 0.051_445_994_6 * b).cbrt();
    let m = (0.211_903_498_2 * r + 0.680_699_545_1 * g + 0.107_396_956_6 * b).cbrt();
    let s = (0.088_302_461_9 * r + 0.281_718_837_6 * g + 0.629_978_700_5 * b).cbrt();
    let light = 0.210_454_255_3 * l + 0.793_617_785_0 * m - 0.004_072_046_8 * s;
    let a = 1.977_998_495_1 * l - 2.428_592_205_0 * m + 0.450_593_709_9 * s;
    let b = 0.025_904_037_1 * l + 0.782_771_766_2 * m - 0.808_675_766_0 * s;
    let (strong, hue) = (a.hypot(b), b.atan2(a).to_degrees().rem_euclid(360.0));
    if strong < 0.03 {
        return (0.35..=0.78).contains(&light).then_some(Colour::Slate);
    }
    let (colour, least, lightness) = match hue {
        52.0..110.0 => (Colour::Amber, if hue < 68.0 { 0.105 } else { 0.08 }, 0.35..=0.95),
        110.0..165.0 => (Colour::Moss, 0.035, 0.22..=0.95),
        165.0..232.0 => (Colour::Teal, 0.04, 0.22..=0.95),
        232.0..285.0 => (Colour::Blue, 0.04, 0.20..=0.95),
        285.0..350.0 => (Colour::Violet, 0.05, 0.20..=0.95),
        _ => (Colour::Terracotta, 0.105, 0.25..=0.90),
    };
    (strong >= least && lightness.contains(&light)).then_some(colour)
}

/// The colours that a photo has, from the seven shares of a row, which start at `first` and come in
/// the order of `Colour::ALL`.
pub(crate) fn found(row: &Row<'_>, first: usize) -> rusqlite::Result<Option<Vec<Colour>>> {
    let mut found = Some(Vec::new());
    for (index, colour) in Colour::ALL.into_iter().enumerate() {
        match row.get::<_, Option<u16>>(first + index)? {
            Some(share) if share >= ENOUGH => found.iter_mut().for_each(|all| all.push(colour)),
            Some(_) => {}
            None => found = None,
        }
    }
    Ok(found)
}

/// How many photos of a view these files are of, and the best of them.
fn best(files: &[(Option<i64>, u16)], view: &Ranks) -> (u64, Option<i64>) {
    let in_view = files.iter().filter_map(|(photo, share)| {
        let photo = (*photo)?;
        Some((view.get(&photo)?, share, photo))
    });
    let photos: HashSet<i64> = in_view.clone().map(|(_, _, photo)| photo).collect();
    (photos.len() as u64, in_view.max().map(|(_, _, photo)| photo))
}

impl SqliteCatalog {
    /// Every colour that the library has a photo of, and how many photos of a view have it.
    pub fn colours(&self, filter: &Filter) -> Result<Vec<FoundColour>> {
        let view = self.ranks(filter)?;
        let mut whole = None;
        let mut found = Vec::new();
        for colour in Colour::ALL {
            let name = colour.as_str();
            let sql = format!("SELECT photo_id, {name} FROM assets WHERE {name} >= ?1");
            let files: Vec<(Option<i64>, u16)> =
                self.all(&sql, [ENOUGH], |r| Ok((r.get(0)?, r.get(1)?)))?;
            let (mut photos, mut capture) = best(&files, &view);
            if capture.is_none() {
                let whole = match &mut whole {
                    Some(whole) => whole,
                    None => whole.insert(self.ranks(&Filter::default())?),
                };
                (photos, capture) = (0, best(&files, whole).1);
            }
            found.extend(capture.map(|capture| FoundColour { colour, photos, capture }));
        }
        Ok(found)
    }

    fn ranks(&self, filter: &Filter) -> Result<Ranks> {
        let conditions = Conditions::new(self, filter, true)?;
        let sql = format!(
            "SELECT c.id, NOT c.rejected, c.rating FROM captures c WHERE {}",
            conditions.sql
        );
        let photos = conditions.fetch(self, &sql, |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?))))?;
        Ok(photos.into_iter().collect())
    }

    /// Small pictures of originals whose colours are not measured, and never one of an edit.
    pub fn pictures_to_measure(&self) -> Result<Vec<PictureToSee>> {
        self.all(
            "SELECT a.id, p.jpeg FROM assets a
             JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
             WHERE a.thumbnail = 1 AND a.coloured_by < ?1 LIMIT ?2",
            params![MEASURE, TOGETHER],
            |r| Ok(PictureToSee { asset: r.get(0)?, jpeg: r.get(1)? }),
        )
    }

    /// How many photos have a picture, or may get one, and no measured colours yet.
    pub fn without_colours(&self) -> Result<u64> {
        let sql = format!(
            "SELECT count(*) FROM captures c
             WHERE c.id IN (SELECT photo_id FROM assets WHERE thumbnail = 1 AND coloured_by < ?1
                     UNION SELECT photo_id FROM assets WHERE thumbnail IS NULL AND kind IN (1, 2)
                     UNION SELECT photo_id FROM assets WHERE thumbnail IS NULL AND kind = 4)
                 AND c.departed IS NULL AND {PHOTO}
                 AND NOT EXISTS (SELECT 1 FROM assets a
                     WHERE a.photo_id = c.id AND a.coloured_by >= ?1)"
        );
        Ok(self.all(&sql, [MEASURE], |r| r.get(0))?.into_iter().next().unwrap_or_default())
    }

    /// Keeps what was measured. Of a picture that could not be opened nobody knows the colours, and it is
    /// not asked for again. `revision` leaves this out until `release` is called.
    pub fn store_colours(&mut self, pictures: &[(i64, Option<Measured>)]) -> Result<()> {
        self.hold(|catalog| catalog.write_colours(pictures))
    }

    fn write_colours(&mut self, pictures: &[(i64, Option<Measured>)]) -> Result<()> {
        let columns = Colour::ALL.map(|colour| format!("{} = ?", colour.as_str())).join(", ");
        let sql =
            format!("UPDATE assets SET {columns}, likeness = ?, coloured_by = ? WHERE id = ?");
        let tx = self.db.transaction().map_err(failed)?;
        for (asset, found) in pictures {
            let shares: [Option<u16>; 7] =
                std::array::from_fn(|index| found.map(|all| all.shares[index]));
            let likeness = found.and_then(|all| all.likeness);
            let mut values: Vec<&dyn ToSql> = shares.iter().map(|share| share as _).collect();
            values.extend([&likeness as &dyn ToSql, &MEASURE as &dyn ToSql, asset]);
            tx.prepare_cached(&sql).and_then(|mut s| s.execute(&*values)).map_err(failed)?;
        }
        tx.commit().map_err(failed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(text: u32) -> [u8; 3] {
        let [_, red, green, blue] = text.to_be_bytes();
        [red, green, blue]
    }

    #[test]
    fn the_colours_of_the_mockup_are_what_they_are_called() {
        for (colour, text) in [
            (Colour::Amber, 0xD5_A2_66),
            (Colour::Terracotta, 0xB4_65_4F),
            (Colour::Moss, 0x82_94_56),
            (Colour::Teal, 0x57_93_8F),
            (Colour::Blue, 0x5E_7D_9E),
            (Colour::Slate, 0x9F_A7_AE),
        ] {
            assert_eq!(colour_of(hex(text)), Some(colour), "{text:06x}");
        }
    }

    #[test]
    fn plain_colours_and_what_has_none() {
        for (colour, text) in [
            (Some(Colour::Terracotta), 0xC0_20_20),
            (Some(Colour::Amber), 0xFF_A5_00),
            (Some(Colour::Amber), 0xE8_C8_30),
            (Some(Colour::Moss), 0x2E_6B_2E),
            (Some(Colour::Teal), 0x00_80_80),
            (Some(Colour::Blue), 0x20_50_C0),
            // A clear sky and lavender.
            (Some(Colour::Blue), 0x87_B5_E0),
            (Some(Colour::Violet), 0x9A_7F_C8),
            (Some(Colour::Slate), 0x80_80_80),
            // Black, white, skin and sand.
            (None, 0x00_00_00),
            (None, 0xFF_FF_FF),
            (None, 0xE8_B8_9A),
            (None, 0xD8_C8_A8),
        ] {
            assert_eq!(colour_of(hex(text)), colour, "{text:06x}");
        }
    }

    #[test]
    fn a_share_is_a_part_of_the_whole_picture() {
        let mut pixels = Vec::new();
        for (text, count) in [(0x00_80_80, 25), (0x2E_6B_2E, 15), (0xFF_FF_FF, 60)] {
            let [red, green, blue] = hex(text);
            pixels.extend([red, green, blue, 255].repeat(count));
        }
        let index = |colour| Colour::ALL.iter().position(|known| *known == colour).unwrap();
        let found = shares(&pixels).unwrap();
        assert_eq!((found[index(Colour::Teal)], found[index(Colour::Moss)]), (250, 150));
        assert_eq!(found.iter().sum::<u16>(), 400);
        assert_eq!(shares(&[]), None);
        assert_eq!(shares(&[1, 2, 3]), None);
    }
}
