//! How Folium and the helper talk: over two pipes, in messages of two parts. The first part is
//! JSON and says how long the second one is, which holds a photo or pixels.

use crate::{Adjustments, Developed, Failure, Photo};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::io::{self, ErrorKind, Read, Write};
use std::sync::mpsc::{Receiver, channel};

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
    /// Show these values quickly. If more of these wait, only the last one is answered with a
    /// picture.
    Show(Look),
    /// Develop these values for good. This one is always answered.
    Finish(Look),
}

/// Values, and the size of the picture.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Look {
    /// What the sliders say.
    pub adjustments: Adjustments,
    /// The instructions stored last, if there are any.
    pub before: Option<String>,
    /// The longest side in pixels, or full size.
    pub long_side: Option<u32>,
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

/// Answers until Folium closes its side.
pub fn serve(mut from: impl Read + Send + 'static, mut to: impl Write) -> io::Result<()> {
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
    let mut open: Option<Photo> = None;
    let mut next = Next { waiting, taken: None };
    while let Some((request, body)) = next.take()? {
        let is_old = matches!(request.want, Want::Show(_)) && next.shows_newer()?;
        let (got, pixels) = match request.want {
            _ if is_old => (Got::PassedOver, Vec::new()),
            Want::Open { is_raw } => {
                open = None;
                match Photo::open(&body, is_raw) {
                    Ok(photo) => {
                        open = Some(photo);
                        (Got::Opened, Vec::new())
                    }
                    Err(failure) => (Got::Failed(failure), Vec::new()),
                }
            }
            Want::Show(look) => picture(open.as_mut(), look, Photo::sketch),
            Want::Finish(look) => picture(open.as_mut(), look, Photo::develop),
        };
        send(&mut to, &Answer { number: request.number, got }, &pixels)?;
    }
    Ok(())
}

type Develop = fn(&mut Photo, &str, Option<u32>) -> Result<Developed, Failure>;

fn picture(open: Option<&mut Photo>, look: Look, develop: Develop) -> (Got, Vec<u8>) {
    try_picture(open, look, develop).unwrap_or_else(|f| (Got::Failed(f), Vec::new()))
}

fn try_picture(
    open: Option<&mut Photo>,
    look: Look,
    develop: Develop,
) -> Result<(Got, Vec<u8>), Failure> {
    let photo = open.ok_or_else(|| Failure::NotDeveloped("no photo is open".into()))?;
    let instructions = photo.instructions(look.adjustments, look.before.as_deref())?;
    let picture = develop(photo, &instructions, look.long_side)?;
    let release = crate::RELEASE.into();
    let got = Got::Picture { width: picture.width, height: picture.height, instructions, release };
    Ok((got, picture.rgb))
}

type Message = (Request, Vec<u8>);

/// The requests in their order, with a look at the one that follows.
struct Next {
    waiting: Receiver<io::Result<Message>>,
    taken: Option<Message>,
}

impl Next {
    fn take(&mut self) -> io::Result<Option<Message>> {
        match self.taken.take() {
            Some(message) => Ok(Some(message)),
            None => self.waiting.recv().ok().transpose(),
        }
    }

    /// Whether the next request is for a picture that takes the place of this one.
    fn shows_newer(&mut self) -> io::Result<bool> {
        if self.taken.is_none() {
            self.taken = self.waiting.try_recv().ok().transpose()?;
        }
        Ok(self.taken.as_ref().is_some_and(|(request, _)| matches!(request.want, Want::Show(_))))
    }
}
