//! One file, measured.

use folium_develop::lens::{bent, between, read, says};
use folium_develop::{Adjustments, Photo, View};
use image::imageops::{FilterType, resize, rotate90, rotate180, rotate270};
use image::{GrayImage, RgbImage};
use rawler::decoders::RawDecodeParams;
use rawler::rawsource::RawSource;

use super::measure::{Grey, error, places};

/// The longest side of the pictures that are compared.
const SIDE: u32 = 1600;
/// Half the diagonal of a photo with 24 megapixels.
const PIXELS: f64 = 3606.0;

fn grey(image: &RgbImage, width: u32, height: u32) -> Grey {
    let grey: GrayImage = image::imageops::grayscale(image);
    let small = resize(&grey, width, height, FilterType::Triangle);
    let light = small.pixels().map(|p| f32::from(p.0[0])).collect();
    Grey { width: width as usize, height: height as usize, light }
}

/// What one file says.
pub struct Found {
    pub text: String,
    /// How far the places are off without the numbers, in pixels of a photo with 24 megapixels.
    pub without: f64,
    /// The same with Folium's curve.
    pub with: Option<f64>,
}

/// The picture that the camera made, the way the file holds it, and how to turn it.
fn camera(bytes: &[u8]) -> Option<(RgbImage, Option<u16>)> {
    let source = RawSource::new_from_slice(bytes);
    let decoder = rawler::get_decoder(&source).ok()?;
    let params = RawDecodeParams::default();
    let image = decoder.preview_image(&source, &params).ok()??;
    let about = decoder.raw_metadata(&source, &params).ok()?;
    Some((image.to_rgb8(), about.exif.orientation))
}

pub fn look(bytes: &[u8]) -> Result<Found, String> {
    let notes = read(bytes).ok_or("no numbers about the lens")?;
    let (preview, turned) = camera(bytes).ok_or("no JPEG inside")?;
    let preview = match turned {
        Some(6) => rotate90(&preview),
        Some(3) => rotate180(&preview),
        Some(8) => rotate270(&preview),
        _ => preview,
    };
    let mut photo = Photo::open(bytes, true).map_err(|e| format!("{e:?}"))?;
    let set = Adjustments::default();
    let edit = photo.instructions(set.clone(), None).map_err(|e| format!("{e:?}"))?;
    let view = View { long_side: Some(SIDE), ..Default::default() };
    let made = photo.develop(&edit, &set.masks, view).map_err(|e| format!("{e:?}"))?;
    let (w, h) = (made.width, made.height);
    let shape = |w: u32, h: u32| f64::from(w) / f64::from(h);
    let (ours, theirs) = (shape(w, h), shape(preview.width(), preview.height()));
    if (ours / theirs - 1.0).abs() > 0.01 {
        return Err(format!("another shape: {ours:.3} and {theirs:.3}"));
    }
    let plain = RgbImage::from_raw(w, h, made.rgb).ok_or("no picture")?;
    let found = places(&grey(&preview, w, h), &grey(&plain, w, h));
    let maker = if bytes.starts_with(b"FUJIFILM") { "Fujifilm" } else { "Sony" };
    let mut text = format!(
        "{maker}, {} x {} pixels, JPEG of {} pixels inside, {} places found\n",
        made.frame.photo.0,
        made.frame.photo.1,
        preview.width().max(preview.height()),
        found.len()
    );
    if let Some((bends, corners)) = says(bytes) {
        text +=
            &format!("  the camera says: bending corrected {bends}, corners corrected {corners}\n");
    }
    let (without, size) = error(&found, |r| r);
    text += &format!("  without numbers: {:.1} pixels off at size {size:.4}\n", without * PIXELS);
    let curves = notes.curves();
    if let Some(points) = notes.bending() {
        let (off, size) = error(&found, |r| r * between(&points, r));
        text += &format!("  camera's points: {:.1} pixels off at size {size:.4}\n", off * PIXELS);
        let end = (points.last().expect("points").1 - 1.0) * 100.0;
        text += &format!("  it bends by {end:.2} percent at the last point\n");
    }
    let mut with = None;
    match curves.bending {
        Some(curve) => {
            let (off, size) = error(&found, |r| bent(&curve, r));
            with = Some(off * PIXELS);
            text +=
                &format!("  Folium's curve: {:.1} pixels off at size {size:.4}\n", off * PIXELS);
        }
        None => text += "  Folium has no curve for the bending\n",
    }
    text +=
        &format!("  Folium has a curve for the corners: {}\n  measured:", curves.corners.is_some());
    for i in 1..10 {
        let near = |r: f64| (r * 10.0 - f64::from(i) - 0.5).abs() < 0.5;
        let mut all =
            found.iter().filter(|(r, _)| near(*r)).map(|(r, s)| s / r).collect::<Vec<_>>();
        all.sort_by(f64::total_cmp);
        if let Some(middle) = all.get(all.len() / 2) {
            text += &format!(" {:.2}: {middle:.4}", (f64::from(i) + 0.5) / 10.0);
        }
    }
    Ok(Found { text, without: without * PIXELS, with })
}
