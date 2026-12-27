//! One open photo.

use crate::Adjustments;
use greycard_core::WorkingImage;
use greycard_core::decode::{Decoder, RawlerDecoder};
use greycard_core::picture::decode_picture;
use greycard_core::raw::RawFrame;
use greycard_edit::Edit;
use greycard_edit::baseline::FrameStart;
use greycard_engine::finish;
use greycard_engine::stages::{Facts, InputKind, Purpose, stages};
use greycard_engine::walk::{Buf, Input, Kept, NoHold, NoModels, plan, walk};
use greycard_render::export::{Metadata, Pixels, Settings, Sharpen, Space};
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
        Self { start, input, facts, kept: Kept::default() }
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
        let (across, down) = self.facts.full();
        set.lay_over(&mut edit, light, across < down);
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
        let settings = Settings {
            long_edge: long_side,
            metadata: Metadata::None,
            sharpen: Sharpen::Off,
            dither: false,
            space: Space::DisplayP3.into(),
            ..Settings::default()
        };
        let purpose = Purpose::Export(Box::new(settings.clone()));
        let steps = stages(&edit, &purpose, &self.facts, None);
        let places = plan(&steps, &purpose, false);
        let walked =
            walk(&steps, &places, &self.input, &mut self.kept, &mut NoModels, &mut None, &NoHold)
                .map_err(|e| Failure::NotDeveloped(format!("{e:?}")))?;
        let mut input = walked.finish_input();
        input.camera = self.facts.camera();
        let Buf::Working(picture) = &walked.buf else {
            return Err(Failure::NotDeveloped("the engine stopped before the picture".into()));
        };
        let finished = finish::render(picture, &edit, &input, &settings)
            .map_err(|e| Failure::NotDeveloped(e.to_string()))?;
        match finished.pixels {
            Pixels::Eight(rgb) => {
                Ok(Developed { width: finished.width, height: finished.height, rgb })
            }
            Pixels::Sixteen(_) => Err(Failure::NotDeveloped("the picture has 16 bits".into())),
        }
    }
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
