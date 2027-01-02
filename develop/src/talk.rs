//! How Folium and the helper talk: over two pipes, in messages of two parts. The first part is
//! JSON and says how long the second one is, which holds a photo or pixels.

use crate::{Adjustments, Before, Developed, Failure, Frame, Mask, Photo, Shrinking, Stroke, View};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::collections::VecDeque;
use std::io::{self, ErrorKind, Read, Write};
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, Sender, channel};

/// No JSON part is longer than this. Instructions with many masks are a few hundred kilobytes.
const LONGEST: u32 = 16 << 20;

/// What Folium wants. Its number comes back with the answer, so that an answer to something older
/// is known as such.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Request {
    /// Counts up.
    pub number: u64,
    /// The request itself.
    pub want: Want,
}

/// The requests.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Want {
    /// Open the photo in the second part, in place of the one before.
    Open {
        /// Whether it is a RAW file, by the catalog's word.
        is_raw: bool,
    },
    /// Open the small original in the second part, in place of the photo before.
    Restore,
    /// Make a small original of the photo that is open. Sliders do not wait for it.
    Shrink,
    /// Keep a stroke of the brush, or more points of one that is there. Values name it by its number.
    Paint(Stroke),
    /// Say what to store for these values, without a picture.
    Describe {
        /// What the sliders say.
        adjustments: Adjustments,
        /// What was stored last, if there is anything.
        before: Option<Before>,
    },
    /// Show these values quickly. If more of these wait, only the last one is answered with a
    /// picture.
    Show(Look),
    /// Show these values exactly, now that the slider rests. If more of these wait, only the last
    /// one is answered with a picture. Sliders do not wait for it.
    Settle(Look),
    /// Develop these values for good. This one is always answered.
    Finish(Look),
}

/// Values, and the size of the picture.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Look {
    /// What the sliders say.
    pub adjustments: Adjustments,
    /// What was stored last, if there is anything.
    pub before: Option<Before>,
    /// The longest side in pixels, or full size.
    pub long_side: Option<u32>,
    /// All of the photo, also what the crop takes away.
    #[serde(default)]
    pub whole: bool,
    /// A quick picture with all its pixels, also if it takes longer.
    #[serde(default)]
    pub fine: bool,
    /// Only this part of what the crop leaves, at its actual size: from the left, from the top, across
    /// and down, in shares of it. For a picture that is settled.
    #[serde(default)]
    pub part: Option<[f32; 4]>,
    /// The number of a mask, to get with the picture how much of each pixel it covers.
    #[serde(default)]
    pub veil: Option<u64>,
}

/// What comes back.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Answer {
    /// The number of the request.
    pub number: u64,
    /// The answer itself.
    pub got: Got,
}

/// The answers.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Got {
    /// The photo is open.
    Opened,
    /// The stroke is there.
    Painted,
    /// The second part is the small original.
    Shrunk {
        /// The engine that made it. Another one does not open it.
        release: String,
    },
    /// The second part has the pixels, 8 bits for each of red, green and blue in Display P3.
    Picture {
        /// Pixels across.
        width: u32,
        /// Pixels down.
        height: u32,
        /// What to store with this state.
        instructions: String,
        /// The engine that made it.
        release: String,
        /// Which part of the photo is left.
        frame: Frame,
        /// Whether one more byte for each pixel follows, with how much of it the mask covers.
        has_veil: bool,
    },
    /// What to store with these values.
    Described {
        /// The words of the engine.
        instructions: String,
        /// The engine that understands them.
        release: String,
    },
    /// Newer values came before anybody looked at these.
    PassedOver,
    /// There is no picture, and why.
    Failed(Failure),
}

/// Writes one message.
pub fn send(to: &mut impl Write, head: &impl Serialize, body: &[u8]) -> io::Result<()> {
    let head = serde_json::to_vec(head)?;
    let length = u32::try_from(head.len()).map_err(|_| ErrorKind::InvalidInput)?;
    to.write_all(&length.to_le_bytes())?;
    to.write_all(&(body.len() as u64).to_le_bytes())?;
    to.write_all(&head)?;
    to.write_all(body)?;
    to.flush()
}

/// Reads one message, or nothing if the other side has ended.
pub fn receive<T: DeserializeOwned>(from: &mut impl Read) -> io::Result<Option<(T, Vec<u8>)>> {
    let mut length = [0; 4];
    match from.read(&mut length[..1])? {
        0 => return Ok(None),
        _ => from.read_exact(&mut length[1..])?,
    }
    let length = u32::from_le_bytes(length);
    if length > LONGEST {
        return Err(ErrorKind::InvalidData.into());
    }
    let mut size = [0; 8];
    from.read_exact(&mut size)?;
    let size = u64::from_le_bytes(size);
    let mut head = vec![0; length as usize];
    from.read_exact(&mut head)?;
    // It grows with what really arrives, whatever the other side has announced.
    let mut body = Vec::new();
    if from.take(size).read_to_end(&mut body)? as u64 != size {
        return Err(ErrorKind::UnexpectedEof.into());
    }
    Ok(Some((serde_json::from_slice(&head)?, body)))
}

/// Answers until Folium closes its side. A slider does not wait for exact pictures, which are
/// made on a thread of their own. So answers can come in another order than their requests.
pub fn serve(mut from: impl Read + Send + 'static, to: impl Write + Send) -> io::Result<()> {
    let (requests, waiting) = channel();
    // It listens while a photo is developed, to know what is wanted by then.
    std::thread::spawn(move || {
        while let Some(request) = receive::<Request>(&mut from).transpose() {
            let over = request.is_err();
            if requests.send(request).is_err() || over {
                return;
            }
        }
    });
    let to = Mutex::new(to);
    std::thread::scope(|scope| {
        let (jobs, work) = channel();
        let exact = scope.spawn(|| develop_exactly(work, &to));
        let quick = develop_quickly(waiting, &jobs, &to);
        // What was asked for before the end is still answered.
        drop(jobs);
        quick.and(exact.join().unwrap_or_else(|_| Err(io::Error::other("it stopped"))))
    })
}

/// What is left to the other thread.
enum Job {
    Open(Box<Option<Photo>>),
    Shrink { number: u64, of: Box<Shrinking> },
    Make { number: u64, look: Box<Look>, is_final: bool },
}

fn develop_quickly(
    waiting: Receiver<io::Result<(Request, Vec<u8>)>>,
    jobs: &Sender<Job>,
    to: &Mutex<impl Write>,
) -> io::Result<()> {
    // Threads of its own, or a slider would stand in line behind the many parts of an exact picture.
    let threads = rayon::ThreadPoolBuilder::new().build().map_err(io::Error::other)?;
    let mut open: Option<Photo> = None;
    let mut next = Next::new(waiting);
    let is_show =
        |r: &io::Result<(Request, _)>| r.as_ref().is_ok_and(|r| matches!(r.0.want, Want::Show(_)));
    while let Some(message) = next.take() {
        let (Request { number, want }, body) = message?;
        let is_final = matches!(want, Want::Finish(_));
        let answer = match want {
            Want::Show(_) if next.has(is_show) => (Got::PassedOver, Vec::new()),
            Want::Show(look) => threads.install(|| picture(open.as_mut(), look, Photo::sketch)),
            Want::Open { .. } | Want::Restore => {
                // The one before goes first, to make room.
                drop(open.take());
                let photo = match want {
                    Want::Open { is_raw } => Photo::open(&body, is_raw),
                    _ => Photo::restore(&body),
                };
                let (got, photo) = match photo {
                    Ok(photo) => (Got::Opened, Some(photo)),
                    Err(failure) => (Got::Failed(failure), None),
                };
                // The other thread ends only after this one.
                let _ = jobs.send(Job::Open(Box::new(photo.as_ref().map(Photo::twin))));
                open = photo;
                (got, Vec::new())
            }
            Want::Shrink => {
                let nothing = || Failure::NotDeveloped("no photo is open".into());
                match threads.install(|| open.as_mut().ok_or_else(nothing)?.shrink()) {
                    Ok(of) => {
                        let _ = jobs.send(Job::Shrink { number, of: Box::new(of) });
                        continue;
                    }
                    Err(failure) => (Got::Failed(failure), Vec::new()),
                }
            }
            Want::Paint(stroke) => {
                let nothing = || Failure::NotDeveloped("no photo is open".into());
                match open.as_ref().ok_or_else(nothing).and_then(|photo| photo.paint(&stroke)) {
                    Ok(()) => (Got::Painted, Vec::new()),
                    Err(failure) => (Got::Failed(failure), Vec::new()),
                }
            }
            Want::Describe { adjustments, before } => {
                (describe(open.as_ref(), adjustments, before.as_ref()), Vec::new())
            }
            Want::Settle(look) | Want::Finish(look) => {
                let _ = jobs.send(Job::Make { number, look: Box::new(look), is_final });
                continue;
            }
        };
        reply(to, number, answer)?;
    }
    Ok(())
}

fn develop_exactly(waiting: Receiver<Job>, to: &Mutex<impl Write>) -> io::Result<()> {
    let mut open = None;
    let mut next = Next::new(waiting);
    let is_settle = |job: &Job| matches!(job, Job::Make { is_final: false, .. });
    while let Some(job) = next.take() {
        match job {
            Job::Open(photo) => open = *photo,
            Job::Shrink { number, of } => {
                let small = match of.pack() {
                    Ok(small) => (Got::Shrunk { release: crate::RELEASE.into() }, small),
                    Err(failure) => (Got::Failed(failure), Vec::new()),
                };
                reply(to, number, small)?;
            }
            Job::Make { number, is_final: false, .. } if next.has(is_settle) => {
                reply(to, number, (Got::PassedOver, Vec::new()))?;
            }
            Job::Make { number, look, .. } => {
                reply(to, number, picture(open.as_mut(), *look, Photo::develop))?;
            }
        }
    }
    Ok(())
}

fn reply(to: &Mutex<impl Write>, number: u64, (got, pixels): (Got, Vec<u8>)) -> io::Result<()> {
    let mut to = to.lock().map_err(|_| io::Error::other("it stopped"))?;
    send(&mut *to, &Answer { number, got }, &pixels)
}

fn describe(open: Option<&Photo>, set: Adjustments, before: Option<&Before>) -> Got {
    let nothing = || Failure::NotDeveloped("no photo is open".into());
    match open.ok_or_else(nothing).and_then(|photo| photo.instructions(set, before)) {
        Ok(instructions) => Got::Described { instructions, release: crate::RELEASE.into() },
        Err(failure) => Got::Failed(failure),
    }
}

type Develop = fn(&mut Photo, &str, &[Mask], View) -> Result<Developed, Failure>;

fn picture(open: Option<&mut Photo>, look: Look, develop: Develop) -> (Got, Vec<u8>) {
    try_picture(open, look, develop).unwrap_or_else(|f| (Got::Failed(f), Vec::new()))
}

fn try_picture(
    open: Option<&mut Photo>,
    look: Look,
    develop: Develop,
) -> Result<(Got, Vec<u8>), Failure> {
    let photo = open.ok_or_else(|| Failure::NotDeveloped("no photo is open".into()))?;
    let masks = look.adjustments.masks.clone();
    let instructions = photo.instructions(look.adjustments, look.before.as_ref())?;
    let Look { long_side, whole, fine, part, veil, .. } = look;
    let view = View { long_side, whole, fine, part, veil };
    let mut picture = develop(photo, &instructions, &masks, view)?;
    let release = crate::RELEASE.into();
    let Developed { width, height, frame, .. } = picture;
    let has_veil = picture.veil.is_some();
    picture.rgb.extend(picture.veil.into_iter().flatten());
    let got = Got::Picture { width, height, instructions, release, frame, has_veil };
    Ok((got, picture.rgb))
}

/// What waits, in its order, with a look at all that has come.
struct Next<T> {
    waiting: Receiver<T>,
    here: VecDeque<T>,
}

impl<T> Next<T> {
    fn new(waiting: Receiver<T>) -> Self {
        Self { waiting, here: VecDeque::new() }
    }

    fn take(&mut self) -> Option<T> {
        self.here.pop_front().or_else(|| self.waiting.recv().ok())
    }

    /// Whether one of this kind waits. Points of a stroke can come before it.
    fn has(&mut self, kind: impl Fn(&T) -> bool) -> bool {
        self.here.extend(self.waiting.try_iter());
        self.here.iter().any(kind)
    }
}
