//! One open photo.

use crate::masks::{Painted, Planes, Ready, Strokes, veil};
use crate::{Adjustments, Before, Mask, Stroke, small};
use greycard_core::color::{apply3, white_balance_at};
use greycard_core::decode::{Decoder, RawlerDecoder};
use greycard_core::picture::decode_picture;
use greycard_core::raw::RawFrame;
use greycard_core::{CameraProfile, TempTint, WorkingImage};
use greycard_edit::Edit;
use greycard_edit::baseline::FrameStart;
use greycard_edit::geometry::{Aspect, Crop, Geometry};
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
use std::time::Instant;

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
    /// A small original is not enough for this, or it cannot be made of this photo.
    NeedsOriginal(String),
}

/// A finished picture: 8 bits for each of red, green and blue, in Display P3, because a Mac shows
/// more colours than sRGB has and this picture may outlive the photo.
#[derive(Clone, PartialEq)]
pub struct Developed {
    /// Pixels across.
    pub width: u32,
    /// Pixels down.
    pub height: u32,
    /// Row by row, from the top.
    pub rgb: Vec<u8>,
    /// Which part of the photo is left, also if this picture shows all of it.
    pub frame: Frame,
    /// How much of each pixel the mask covers that was asked for, 0 to 255.
    pub veil: Option<Vec<u8>>,
}

/// A part of a photo.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Frame {
    /// The full size of the photo as it stands after its quarter turns, in pixels.
    pub photo: (u32, u32),
    /// From the left, from the top, across and down, in shares of that.
    pub crop: [f32; 4],
    /// The same if nobody had set a crop or chosen a shape. Some cameras frame a RAW file themselves.
    pub own: [f32; 4],
    /// Where a place on this picture, or on all of the photo if that is shown, lies on the photo as it
    /// was held. For shares `x` and `y` of the picture it is `[0] * x + [1] * y + [2]` across and the
    /// same with the other three down, both in shares of the width of the photo. None if another program
    /// has corrected its perspective.
    pub place: Option<[f32; 6]>,
    /// How many masks of another program it has.
    pub others: u32,
}

/// Which picture is wanted.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct View {
    /// The longest side in pixels, or full size.
    pub long_side: Option<u32>,
    /// All of the photo as it leans, with black around it, and not only what the crop leaves.
    pub whole: bool,
    /// A sketch with all the pixels that were asked for, also if it takes longer than a step.
    pub fine: bool,
    /// Only this part of what the crop leaves, at its actual size: from the left, from the top, across
    /// and down, in shares of it.
    pub part: Option<[f32; 4]>,
    /// The number of a mask whose veil is wanted.
    pub veil: Option<u64>,
}

/// A photo in memory, ready to be developed again and again.
pub struct Photo {
    shot: Arc<Shot>,
    /// What there is instead of a file, if this is a small original.
    base: Option<Base>,
    kept: Kept,
    /// The same for sketches, which start from fewer pixels.
    kept_small: Kept,
    /// The latest ones, for the page and for the presets beside it.
    small: Vec<Small>,
    strokes: Strokes,
    planes: Planes,
    /// How long a sketch takes here for each of its pixels, in seconds.
    pace: f64,
}

/// What does not change while a photo is open.
pub(crate) struct Shot {
    /// Where every edit of it starts: what its camera meant by the samples, and for a picture
    /// nothing at all.
    pub(crate) start: Edit,
    /// The full size as it was held.
    pub(crate) pixels: (u32, u32),
    /// The part that the camera framed, if that is less.
    pub(crate) camera: Option<Crop>,
    /// The light that a RAW file was taken in.
    pub(crate) light: Option<TempTint>,
    /// What was read. A small original has none.
    pub(crate) file: Option<(Input, Facts)>,
}

/// A photo right before its light and colours, and what those have to know of it.
#[derive(Clone)]
pub(crate) struct Base {
    pub(crate) picture: Arc<WorkingImage>,
    pub(crate) input: FinishInput,
    pub(crate) profile: Profile,
}

/// What a small original is made of. That takes a while, so it can go to another thread.
pub struct Shrinking(Arc<Shot>, Base);

impl Shrinking {
    /// The small original, as a file.
    pub fn pack(&self) -> Result<Vec<u8>, Failure> {
        small::pack(&self.0, &self.1).map_err(Failure::NeedsOriginal)
    }
}

/// A photo at the size of its sketches, before any of the light and colour that a slider changes.
struct Small {
    /// What it was made from. The walk hands out the same one until a step before it changes.
    from: Arc<WorkingImage>,
    /// The longest side that was asked for, and the one that it got.
    asked: u32,
    side: u32,
    picture: WorkingImage,
}

/// A slider feels attached to the picture as long as a step takes no longer than this, in seconds.
const STEP: f64 = 0.022;
/// What a MacBook Air with an M5 needs for each pixel. Another Mac finds its own pace.
const PACE: f64 = 40e-9;
/// With fewer pixels nobody could judge a picture, however slow the processor is.
const FEWEST: f64 = 500.0;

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
        let (width, height) = facts.full();
        let light = match &facts.input {
            InputKind::Raw { white, .. } => *white,
            InputKind::Picture { .. } => None,
        };
        let (pixels, camera) = ((width as u32, height as u32), facts.camera());
        let shot = Shot { start, pixels, camera, light, file: Some((input, facts)) };
        Self::of_shot(Arc::new(shot), None, Strokes::default())
    }

    fn of_shot(shot: Arc<Shot>, base: Option<Base>, strokes: Strokes) -> Self {
        let (kept, kept_small, planes) = Default::default();
        Self { shot, base, kept, kept_small, small: Vec::new(), strokes, planes, pace: PACE }
    }

    /// Opens a small original. Its instructions are those of the photo, but it has no finished picture.
    pub fn restore(small: &[u8]) -> Result<Self, Failure> {
        let (shot, base) = small::unpack(small).map_err(Failure::Unreadable)?;
        Ok(Self::of_shot(Arc::new(shot), Some(base), Strokes::default()))
    }

    /// The photo as it is before every change, for a small original.
    pub fn shrink(&mut self) -> Result<Shrinking, Failure> {
        if self.base.is_some() {
            return Err(Failure::NeedsOriginal("this is a small original".into()));
        }
        let edit = Edit { white_balance: WhiteBalance::AsShot, ..self.shot.start.clone() };
        Ok(Shrinking(self.shot.clone(), self.base(&edit)?))
    }

    /// The photo after the steps before its light and colours, from fewer pixels than it has.
    fn base(&mut self, edit: &Edit) -> Result<Base, Failure> {
        match &self.base {
            Some(base) => Ok(base.clone()),
            None => walked(&self.shot, edit, &Purpose::Reduced, &mut self.kept_small),
        }
    }

    /// The same photo for another thread. It is in memory once, but each keeps its own steps.
    pub fn twin(&self) -> Self {
        Self::of_shot(self.shot.clone(), self.base.clone(), self.strokes.clone())
    }

    /// Keeps a stroke, also for the twin. If it is there already, these are more points of it.
    pub fn paint(&self, stroke: &Stroke) -> Result<(), Failure> {
        let refused = || Failure::NotDeveloped("this is no stroke".into());
        self.strokes.add(stroke).then_some(()).ok_or_else(refused)
    }

    /// The instructions of the engine for these values, as text to store. `before` is what was
    /// stored last, with the values that led to it. What Folium does not know in it goes on unchanged.
    /// Folium's masks are not in it (ADR 036), so those that are come from another program.
    pub fn instructions(
        &self,
        set: Adjustments,
        before: Option<&Before>,
    ) -> Result<String, Failure> {
        let unknown = |e: serde_json::Error| Failure::UnknownInstructions(e.to_string());
        let start = &self.shot.start;
        let mut edit = match before {
            Some(before) => read(&before.instructions)?,
            None => start.clone(),
        };
        // Who never touched these keeps them, also if another release of the engine starts otherwise.
        if before.is_some_and(|b| (b.adjustments.sharpness, set.sharpness) != (0, 0)) {
            edit.sharpen = start.sharpen;
            edit.output_sharpen = start.output_sharpen;
        }
        if before.is_some_and(|b| (b.adjustments.noise, set.noise) != (0, 0)) {
            edit.noise = start.noise.clone();
        }
        set.lay_over(&mut edit, self.shot.size(), self.shot.light);
        let mut text = serde_json::to_value(&edit).map_err(unknown)?;
        if let Some(Before { instructions: before, .. }) = before {
            let known = serde_json::to_value(read(before)?).map_err(unknown)?;
            let mut before: Value = serde_json::from_str(before).map_err(unknown)?;
            // Also what the engine does not know in a mask stays. In a list nothing else would say
            // what belongs together.
            if let Some(masks) = before.get_mut("adjustments").map(Value::take) {
                text["adjustments"] = masks;
            }
            keep_unknown(&mut text, before, &known);
        }
        serde_json::to_string(&text).map_err(unknown)
    }

    /// Develops the photo by these instructions and with these masks. A small original has only
    /// pictures that are to be made smaller anyway, and not as sharp.
    pub fn develop(
        &mut self,
        instructions: &str,
        masks: &[Mask],
        view: View,
    ) -> Result<Developed, Failure> {
        if self.base.is_some() {
            if view.part.is_some() || view.long_side.is_none() {
                return Err(Failure::NeedsOriginal("this is a small original".into()));
            }
            return self.sketch(instructions, masks, View { fine: true, ..view });
        }
        let mut edit = read(instructions)?;
        let (geometry, mut frame) = self.shot.decided(&edit.geometry, view.whole);
        frame.others = edit.adjustments.len() as u32;
        edit.geometry = geometry;
        let [x, y, w, h] = frame.crop;
        let framed = (w * frame.photo.0 as f32).max(h * frame.photo.1 as f32);
        if let Some([left, top, across, down]) = view.part {
            edit.geometry.crop =
                Some(Crop { x: x + left * w, y: y + top * h, w: across * w, h: down * h });
            edit.geometry.decided = true;
        } else if let Some(side) = view.long_side {
            sharpen_less(&mut edit, side as f32 / framed);
        }
        let settings = settings(view.long_side.filter(|_| view.part.is_none()));
        let purpose = Purpose::Export(Box::new(settings.clone()));
        let Base { picture, mut input, .. } = walked(&self.shot, &edit, &purpose, &mut self.kept)?;
        // What is kept in full size is made from the strokes themselves, by the engine alone.
        let is_final = view.long_side.is_none() && view.part.is_none();
        let painted = if is_final { Painted::Strokes } else { Painted::Planes(&mut self.planes) };
        Ready::of(masks, &self.strokes, painted, self.shot.aspect())
            .map_err(missing)?
            .lay_over(&mut edit.adjustments, &mut input.rasters);
        let rendered = finish::render(&picture, &edit, &input, &settings)
            .map_err(|e| Failure::NotDeveloped(e.to_string()))?;
        self.veiled(made(rendered, frame)?, masks, &edit.geometry, view.veil)
    }

    /// The same picture with what the mask `id` covers on it.
    fn veiled(
        &mut self,
        mut picture: Developed,
        masks: &[Mask],
        geometry: &Geometry,
        id: Option<u64>,
    ) -> Result<Developed, Failure> {
        let Some(mask) = masks.iter().find(|m| Some(m.id) == id) else { return Ok(picture) };
        let (w, h) = self.shot.size();
        let at = geometry.frame(w, h, None);
        let size = (picture.width, picture.height);
        let step = (at.size.0 / size.0 as f32, at.size.1 / size.1 as f32);
        let place = |x: u32, y: u32| {
            let across = at.origin.0 + (x as f32 + 0.5) * step.0;
            let down = at.origin.1 + (y as f32 + 0.5) * step.1;
            let (u, v) = geometry.to_source((across, down), w, h);
            (u / w, v / w)
        };
        let veil = veil(mask, &self.strokes, &mut self.planes, self.shot.aspect(), size, place);
        picture.veil = Some(veil.map_err(missing)?);
        Ok(picture)
    }

    /// The same quickly, while a slider moves: from a quarter or a ninth of the pixels of a RAW
    /// file, without the sharpening, and made small before the light and the colours instead of
    /// after them. Where the processor is too slow for a slider it has fewer pixels than asked for.
    pub fn sketch(
        &mut self,
        instructions: &str,
        masks: &[Mask],
        view: View,
    ) -> Result<Developed, Failure> {
        let mut edit = read(instructions)?;
        // For a small crop the engine would develop the whole RAW file each time.
        let (geometry, mut frame) = self.shot.decided(&edit.geometry, view.whole);
        frame.others = edit.adjustments.len() as u32;
        edit.geometry = Geometry::default();
        // The engine balances the colours early on. Doing that last keeps all steps before it.
        let wanted = std::mem::replace(&mut edit.white_balance, WhiteBalance::AsShot);
        let Base { picture: from, mut input, profile } = self.base(&edit)?;
        Ready::of(masks, &self.strokes, Painted::Planes(&mut self.planes), self.shot.aspect())
            .map_err(missing)?
            .lay_over(&mut edit.adjustments, &mut input.rasters);
        edit.geometry = geometry;
        let (width, height) = self.shot.size();
        let part = edit.geometry.frame(width, height, None).size;
        let place = self.small(from, view, part, width.max(height));
        let small = &self.small[place].picture;
        let started = Instant::now();
        // What was measured on the photo, such as where its shadows are, goes by the pixels it had.
        let (width, height) = (input.source.0 as f32, input.source.1 as f32);
        let cut = geometry::apply(small, &edit.geometry)
            .map_err(|e| Failure::NotDeveloped(e.to_string()))?;
        // A mask that is warmer starts from the light that the whole photo has then.
        let (cut, white) = match balanced(&cut, input.white.as_ref(), &wanted, profile.as_deref()) {
            Some((cut, white)) => (cut, Some(white)),
            None => (cut, input.white.take()),
        };
        let framed = edit.geometry.frame(width, height, None).size.0;
        sharpen_less(&mut edit, cut.width as f32 / framed);
        let loader = ForFrame { stores: &NoStores, own_curve: input.own_curve.clone() };
        let sketch = made(
            export::render_framed(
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
                white.as_ref(),
                None,
            ),
            frame,
        )?;
        let pixels = (cut.width * cut.height) as f64;
        // One that was slow by chance changes little.
        self.pace += (started.elapsed().as_secs_f64() / pixels - self.pace) / 4.0;
        self.veiled(sketch, masks, &edit.geometry, view.veil)
    }

    /// Where the small photo for a sketch of this size is. It is made if there is none. The sketch
    /// shows `part` of a photo with this `long` side, so a small part needs a larger photo.
    fn small(&mut self, from: Arc<WorkingImage>, view: View, part: (f32, f32), long: f32) -> usize {
        let (across, down) = (f64::from(part.0.max(part.1)), f64::from(part.0.min(part.1)));
        let share = across / f64::from(long);
        let has = from.width.max(from.height) as f64;
        let asked = (view.long_side.map_or(has, f64::from) / share).min(has).max(1.0) as u32;
        let in_time =
            if view.fine { f64::INFINITY } else { (STEP / self.pace * across / down).sqrt() };
        let side = (in_time.max(FEWEST) / share).min(f64::from(asked)) as u32;
        // Making another one takes longer than a step, so it has to be worth it.
        let is_good = |s: &Small| {
            let change = f64::from(side) / f64::from(s.side);
            Arc::ptr_eq(&s.from, &from) && s.asked == asked && (0.75..1.35).contains(&change)
        };
        if let Some(place) = self.small.iter().position(is_good) {
            return place;
        }
        self.small.retain(|s| Arc::ptr_eq(&s.from, &from) && s.asked != asked);
        if self.small.len() == 2 {
            self.small.remove(0);
        }
        let picture = fit(&from, Some(side)).unwrap_or_else(|| (*from).clone());
        self.small.push(Small { from, asked, side, picture });
        self.small.len() - 1
    }
}

impl Shot {
    /// The full size of the photo as it was held.
    fn size(&self) -> (f32, f32) {
        let (width, height) = self.pixels;
        (width as f32, height as f32)
    }

    /// Its height by its width.
    fn aspect(&self) -> f32 {
        let (width, height) = self.size();
        height / width
    }

    /// The crop is decided here, at the full size, for every picture of the photo. The engine would
    /// decide again at the size of each, and then take the middle for some that do fit (ADR 035).
    fn decided(&self, geometry: &Geometry, whole: bool) -> (Geometry, Frame) {
        let (w, h) = self.size();
        let mut geometry = geometry.decided_at(w, h, self.camera);
        let (across, down) = geometry.plane_size(w, h);
        let Crop { x, y, w: cw, h: ch } =
            geometry.crop.unwrap_or(Crop { x: 0.0, y: 0.0, w: 1.0, h: 1.0 });
        let plain = Geometry {
            crop: None,
            aspect: Aspect::Free,
            portrait: false,
            decided: false,
            ..geometry.clone()
        };
        let own = plain
            .decided_at(w, h, self.camera)
            .crop
            .map_or([0.0, 0.0, 1.0, 1.0], |c| [c.x, c.y, c.w, c.h]);
        let photo = (across as u32, down as u32);
        if whole {
            let all = geometry.bounds(w, h);
            geometry.crop = Some(Crop {
                x: all.origin.0 / across,
                y: all.origin.1 / down,
                w: all.size.0 / across,
                h: all.size.1 / down,
            });
            (geometry.past_edge, geometry.decided) = (true, true);
        }
        let place = place(&geometry, (w, h));
        (geometry, Frame { photo, crop: [x, y, cw, ch], own, place, others: 0 })
    }
}

/// How shares of what this frame leaves lead to the photo as it was held. See [`Frame::place`].
fn place(geometry: &Geometry, (w, h): (f32, f32)) -> Option<[f32; 6]> {
    let frame = geometry.frame(w, h, None);
    let at = |x: f32, y: f32| {
        let on_plane = (frame.origin.0 + x * frame.size.0, frame.origin.1 + y * frame.size.1);
        let (u, v) = geometry.to_source(on_plane, w, h);
        (u / w, v / w)
    };
    let (start, right, down, end) = (at(0.0, 0.0), at(1.0, 0.0), at(0.0, 1.0), at(1.0, 1.0));
    let is_flat = (right.0 + down.0 - start.0 - end.0).abs() < 1e-4
        && (right.1 + down.1 - start.1 - end.1).abs() < 1e-4;
    is_flat.then_some([
        right.0 - start.0,
        down.0 - start.0,
        start.0,
        right.1 - start.1,
        down.1 - start.1,
        start.1,
    ])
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

/// What the camera's colours mean. Only a RAW file has one.
pub(crate) type Profile = Option<Arc<CameraProfile>>;

/// The photo after all steps before its light and colours.
fn walked(shot: &Shot, edit: &Edit, purpose: &Purpose, kept: &mut Kept) -> Result<Base, Failure> {
    let missing = || Failure::NotDeveloped("there is no file".into());
    let (input, facts) = shot.file.as_ref().ok_or_else(missing)?;
    let steps = stages(edit, purpose, facts, None);
    let places = plan(&steps, purpose, false);
    let walked = walk(&steps, &places, input, kept, &mut NoModels, &mut None, &NoHold)
        .map_err(|e| Failure::NotDeveloped(format!("{e:?}")))?;
    let mut input = walked.finish_input();
    input.camera = shot.camera;
    match walked.buf {
        Buf::Working(picture) => Ok(Base { picture, input, profile: walked.meta.profile }),
        _ => Err(Failure::NotDeveloped("the engine stopped before the picture".into())),
    }
}

fn made(picture: Rendered, frame: Frame) -> Result<Developed, Failure> {
    let Rendered { width, height, pixels, .. } = picture;
    match pixels {
        Pixels::Eight(rgb) => Ok(Developed { width, height, rgb, frame, veil: None }),
        Pixels::Sixteen(_) => Err(Failure::NotDeveloped("the picture has 16 bits".into())),
    }
}

/// A picture in the light of its camera, balanced for another one, and that light. None if it is the
/// same light.
fn balanced(
    picture: &WorkingImage,
    shot: Option<&WhiteShift>,
    wanted: &WhiteBalance,
    profile: Option<&CameraProfile>,
) -> Option<(WorkingImage, WhiteShift)> {
    let shot = shot?;
    let light = match *wanted {
        WhiteBalance::AsShot => return None,
        WhiteBalance::Custom { temperature, tint } => TempTint { cct: temperature, duv: tint },
        WhiteBalance::Offset { .. } => picture_light(wanted, shot.global)?,
    };
    let turned = shot.to_temp_tint(light)?;
    let data = picture.data.as_chunks::<3>().0.par_iter().flat_map_iter(|&p| apply3(&turned, p));
    // A camera without colours has no light to balance.
    let is_grey = turned == [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    let white = match profile {
        Some(_) if is_grey => WhiteShift::neutral(light),
        Some(profile) => WhiteShift::new(profile.clone(), &white_balance_at(profile, light).ok()?),
        None => WhiteShift::picture(light),
    };
    Some((WorkingImage { data: data.collect(), ..*picture }, white))
}

fn missing(id: u64) -> Failure {
    Failure::NotDeveloped(format!("stroke {id} is missing"))
}

fn read(text: &str) -> Result<Edit, Failure> {
    let edit: Edit =
        serde_json::from_str(text).map_err(|e| Failure::UnknownInstructions(e.to_string()))?;
    if edit.version > greycard_edit::VERSION {
        return Err(Failure::UnknownInstructions("they were written by a newer engine".into()));
    }
    Ok(edit)
}

/// Sharpening is for the pixels of the finished picture. One that has only this `share` of them would
/// show too much of it.
fn sharpen_less(edit: &mut Edit, share: f32) {
    if share < 0.5 {
        edit.output_sharpen.amount = 0.0;
    } else if share < 1.0 {
        edit.output_sharpen.radius *= share;
    }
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
