//! One open photo.

use crate::Adjustments;
use greycard_core::color::apply3;
use greycard_core::decode::{Decoder, RawlerDecoder};
use greycard_core::picture::decode_picture;
use greycard_core::raw::RawFrame;
use greycard_core::{TempTint, WorkingImage};
use greycard_edit::Edit;
use greycard_edit::baseline::FrameStart;
use greycard_edit::white::picture_light;
use greycard_edit::{ForFrame, NoStores, WhiteBalance, WhiteShift};
use greycard_engine::finish::{self, FinishInput};
use greycard_engine::stages::{Facts, InputKind, Purpose, stages};
use greycard_engine::walk::{Buf, Input, Kept, NoHold, NoModels, plan, walk};
use greycard_render::export::{self, Metadata, Pixels, Rendered, Settings, Sharpen, Space, fit};
use greycard_render::geometry;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::sync::Arc;

/// The release of the engine that developed a picture. Stored with every edit.
pub const RELEASE: &str = "greycard 0.15.0";

/// Why there is no picture.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Failure {
    /// The file is of a type that cannot be developed, or it is damaged.
    Unreadable(String),
    /// The instructions are not from this engine, or from a newer one.
    UnknownInstructions(String),
    /// The engine gave up on it.
    NotDeveloped(String),
}

/// A finished picture: 8 bits for each of red, green and blue, in Display P3, because a Mac shows
/// more colours than sRGB has and this picture may outlive the photo.
#[derive(Clone, PartialEq, Eq)]
pub struct Developed {
    /// Pixels across.
    pub width: u32,
    /// Pixels down.
    pub height: u32,
    /// Row by row, from the top.
    pub rgb: Vec<u8>,
}

/// A photo in memory, ready to be developed again and again.
pub struct Photo {
    /// Where every edit of it starts: what its camera meant by the samples, and for a picture
    /// nothing at all.
    start: Edit,
    input: Input,
    facts: Facts,
    kept: Kept,
    /// The same for sketches, which start from fewer pixels.
    kept_small: Kept,
    small: Option<Small>,
}

/// A photo at the size of its sketches, before any of the light and colour that a slider changes.
struct Small {
    /// What it was made from. The walk hands out the same one until a step before it changes.
    from: Arc<WorkingImage>,
    long_side: Option<u32>,
    picture: WorkingImage,
}

impl Photo {
    /// Reads a photo that Folium has in memory.
    pub fn open(bytes: &[u8], is_raw: bool) -> Result<Self, Failure> {
        let unreadable = |e: greycard_core::Error| Failure::Unreadable(e.to_string());
        if is_raw {
            return Ok(Self::of_raw(RawlerDecoder.decode_bytes(bytes).map_err(unreadable)?));
        }
        let mut picture = decode_picture(bytes).map_err(unreadable)?;
        // The engine keeps the pixels apart from what the file says about them.
        let image = std::mem::replace(&mut picture.image, WorkingImage::new(0, 0));
        let input = Input::Picture { image: Arc::new(image), meta: Arc::new(picture) };
        // Its camera has sharpened it and corrected its lens already.
        Ok(Self::new(input, Edit::for_picture()))
    }

    /// A RAW file that is decoded already. Some cameras expose for the bright parts and say how
    /// much brighter the photo is meant to be.
    pub fn of_raw(frame: RawFrame) -> Self {
        let start = FrameStart::of_frame(&frame).start(Edit::default());
        Self::new(Input::Raw(Arc::new(frame)), start)
    }

    fn new(input: Input, start: Edit) -> Self {
        let facts = input.facts(0);
        Self {
            start,
            input,
            facts,
            kept: Kept::default(),
            kept_small: Kept::default(),
            small: None,
        }
    }

    /// The instructions of the engine for these values, as text to store. `before` is what was
    /// stored last. What Folium does not know in it goes on unchanged.
    pub fn instructions(&self, set: Adjustments, before: Option<&str>) -> Result<String, Failure> {
        let unknown = |e: serde_json::Error| Failure::UnknownInstructions(e.to_string());
        let mut edit = match before {
            Some(text) => read(text)?,
            None => self.start.clone(),
        };
        let light = match &self.facts.input {
            InputKind::Raw { white, .. } => *white,
            InputKind::Picture { .. } => None,
        };
        set.lay_over(&mut edit, light);
        let mut text = serde_json::to_value(&edit).map_err(unknown)?;
        if let Some(before) = before {
            let known = serde_json::to_value(read(before)?).map_err(unknown)?;
            keep_unknown(&mut text, serde_json::from_str(before).map_err(unknown)?, &known);
        }
        serde_json::to_string(&text).map_err(unknown)
    }

    /// Develops the photo by these instructions, no larger than `long_side`.
    pub fn develop(
        &mut self,
        instructions: &str,
        long_side: Option<u32>,
    ) -> Result<Developed, Failure> {
        let edit = read(instructions)?;
        let settings = settings(long_side);
        let purpose = Purpose::Export(Box::new(settings.clone()));
        let (picture, input) = walked(&self.input, &self.facts, &edit, &purpose, &mut self.kept)?;
        made(
            finish::render(&picture, &edit, &input, &settings)
                .map_err(|e| Failure::NotDeveloped(e.to_string()))?,
        )
    }

    /// The same quickly, while a slider moves: from a quarter or a ninth of the pixels of a RAW
    /// file, without the sharpening, and made small before the light and the colours instead of
    /// after them.
    pub fn sketch(
        &mut self,
        instructions: &str,
        long_side: Option<u32>,
    ) -> Result<Developed, Failure> {
        let mut edit = read(instructions)?;
        // The engine balances the colours early on. Doing that last keeps all steps before it.
        let wanted = std::mem::replace(&mut edit.white_balance, WhiteBalance::AsShot);
        let (from, input) =
            walked(&self.input, &self.facts, &edit, &Purpose::Reduced, &mut self.kept_small)?;
        let is_same = |s: &Small| Arc::ptr_eq(&s.from, &from) && s.long_side == long_side;
        if !self.small.as_ref().is_some_and(is_same) {
            let picture = fit(&from, long_side).unwrap_or_else(|| (*from).clone());
            self.small = Some(Small { from, long_side, picture });
        }
        let small = &self.small.as_ref().expect("it was made just now").picture;
        let balanced = balanced(small, input.white.as_ref(), &wanted);
        // What was measured on the photo, such as where its shadows are, goes by the pixels it had.
        let (width, height) = (input.source.0 as f32, input.source.1 as f32);
        edit.geometry = edit.geometry.decided_at(width, height, input.camera);
        let cut = geometry::apply(balanced.as_ref().unwrap_or(small), &edit.geometry)
            .map_err(|e| Failure::NotDeveloped(e.to_string()))?;
        let framed = edit.geometry.frame(width, height, None).size.0;
        let loader = ForFrame { stores: &NoStores, own_curve: input.own_curve.clone() };
        made(export::render_framed(
            &cut,
            framed,
            framed,
            &edit,
            &loader,
            input.source,
            &settings(None),
            &input.rasters,
            input.clip_level,
            input.guide.as_deref(),
            input.kind,
            input.white.as_ref(),
            None,
        ))
    }
}

fn settings(long_side: Option<u32>) -> Settings {
    Settings {
        long_edge: long_side,
        metadata: Metadata::None,
        sharpen: Sharpen::Off,
        dither: false,
        space: Space::DisplayP3.into(),
        ..Settings::default()
    }
}

/// The photo after all steps before its light and colours, and what those have to know of it.
fn walked(
    photo: &Input,
    facts: &Facts,
    edit: &Edit,
    purpose: &Purpose,
    kept: &mut Kept,
) -> Result<(Arc<WorkingImage>, FinishInput), Failure> {
    let steps = stages(edit, purpose, facts, None);
    let places = plan(&steps, purpose, false);
    let walked = walk(&steps, &places, photo, kept, &mut NoModels, &mut None, &NoHold)
        .map_err(|e| Failure::NotDeveloped(format!("{e:?}")))?;
    let mut input = walked.finish_input();
    input.camera = facts.camera();
    match walked.buf {
        Buf::Working(picture) => Ok((picture, input)),
        _ => Err(Failure::NotDeveloped("the engine stopped before the picture".into())),
    }
}

fn made(picture: Rendered) -> Result<Developed, Failure> {
    let Rendered { width, height, pixels, .. } = picture;
    match pixels {
        Pixels::Eight(rgb) => Ok(Developed { width, height, rgb }),
        Pixels::Sixteen(_) => Err(Failure::NotDeveloped("the picture has 16 bits".into())),
    }
}

/// A picture in the light of its camera, balanced for another one. None if it is the same light.
fn balanced(
    picture: &WorkingImage,
    shot: Option<&WhiteShift>,
    wanted: &WhiteBalance,
) -> Option<WorkingImage> {
    let shot = shot?;
    let light = match *wanted {
        WhiteBalance::AsShot => return None,
        WhiteBalance::Custom { temperature, tint } => TempTint { cct: temperature, duv: tint },
        WhiteBalance::Offset { .. } => picture_light(wanted, shot.global)?,
    };
    let turned = shot.to_temp_tint(light)?;
    let data = picture.data.as_chunks::<3>().0.par_iter().flat_map_iter(|&p| apply3(&turned, p));
    Some(WorkingImage { data: data.collect(), ..*picture })
}

fn read(text: &str) -> Result<Edit, Failure> {
    let edit: Edit =
        serde_json::from_str(text).map_err(|e| Failure::UnknownInstructions(e.to_string()))?;
    if edit.version > greycard_edit::VERSION {
        return Err(Failure::UnknownInstructions("they were written by a newer engine".into()));
    }
    Ok(edit)
}

/// Adds what `before` has and the engine does not know, at every depth. `known` is what the engine
/// makes of `before`. What it knows and leaves out now was taken back.
fn keep_unknown(now: &mut Value, before: Value, known: &Value) {
    let (Value::Object(now), Value::Object(before)) = (now, before) else { return };
    for (name, value) in before {
        match (now.get_mut(&name), known.get(&name)) {
            (Some(newer), Some(known)) => keep_unknown(newer, value, known),
            (None, None) => drop(now.insert(name, value)),
            _ => {}
        }
    }
}
