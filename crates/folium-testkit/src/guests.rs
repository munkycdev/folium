//! Plays the site that shows shared albums to guests (ADR 030). It keeps to what `web/src/Folium.Web/Publishing` does, but
//! without signatures: whoever asks here is the Mac.

use folium_domain::{ContentDigest, GuestPicture, InviteCode};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};

/// What an answer consists of.
pub type Reply = (u16, Vec<u8>);

/// What guests can see of the site, and what it has been told so far.
#[derive(Clone, Default)]
pub struct PretendSite {
    /// The texts of all entries. The first has the number 1.
    pub journal: Vec<String>,
    /// Every picture by its checksum.
    pub pictures: BTreeMap<String, Vec<u8>>,
    /// Every request, in short.
    pub asked: Vec<String>,
}

/// What counts after all entries.
#[derive(Default)]
struct Counts {
    live: BTreeMap<String, Value>,
    shut: BTreeSet<String>,
    /// The album of each invitation, and whether it was taken back.
    invitations: BTreeMap<String, (String, bool)>,
    codes: BTreeMap<String, String>,
}

fn refused(status: u16, why: &str, next: usize) -> Reply {
    (status, json!({ "refused": why, "next": next }).to_string().into_bytes())
}

impl PretendSite {
    /// `GET /publish/journal`
    pub fn look(&mut self) -> Reply {
        self.asked.push("look".into());
        (200, json!({ "next": self.journal.len() + 1 }).to_string().into_bytes())
    }

    /// `GET /publish/journal/{number}`
    pub fn read(&mut self, number: u64) -> Reply {
        self.asked.push(format!("read {number}"));
        match self.journal.get(number as usize - 1) {
            Some(text) => (200, sealed(text).into_bytes()),
            None => refused(404, "there is no such entry", self.journal.len() + 1),
        }
    }

    /// `PUT /publish/journal/{number}`
    pub fn add_entry(&mut self, number: u64, text: &str) -> Reply {
        let entry: Value = serde_json::from_str(text).expect("an entry is JSON");
        self.asked.push(format!("{} {number}", entry["kind"].as_str().unwrap_or_default()));
        let next = self.journal.len() + 1;
        if (number as usize) < next {
            return if self.journal[number as usize - 1] == text {
                refused(200, "", next)
            } else {
                refused(409, "that number is taken", next)
            };
        }
        if number as usize > next {
            return refused(409, "that number is not next", next);
        }
        if let Some(why) = self.fault(&entry, number) {
            return refused(400, &why, next);
        }
        self.journal.push(text.into());
        refused(201, "", next + 1)
    }

    /// `GET /publish/pictures/{checksum}`
    pub fn picture(&mut self, checksum: &str) -> Reply {
        self.asked.push("get picture".into());
        match self.pictures.get(checksum) {
            Some(picture) => (200, picture.clone()),
            None => refused(404, "there is no such picture", 0),
        }
    }

    /// `PUT /publish/pictures/{checksum}`
    pub fn add_picture(&mut self, checksum: &str, picture: &[u8]) -> Reply {
        self.asked.push("picture".into());
        if ContentDigest::of(picture).to_string() != checksum {
            return refused(400, "the picture has another checksum", 0);
        }
        if GuestPicture::whole(picture.into()).is_err() {
            return refused(400, "the file has a part that a guest picture must not have", 0);
        }
        let is_new = self.pictures.insert(checksum.into(), picture.into()).is_none();
        (if is_new { 201 } else { 200 }, vec![])
    }

    /// The title of the album that this code opens now.
    pub fn sees(&self, code: &InviteCode) -> Option<String> {
        let counts = self.counts();
        let (album, is_revoked) =
            counts.invitations.get(counts.codes.get(&code.hash().to_string())?)?;
        let edition =
            counts.live.get(album).filter(|_| !is_revoked && !counts.shut.contains(album))?;
        edition["title"].as_str().map(String::from)
    }

    /// The titles of all albums that are live, also those that nobody has a code for.
    pub fn live(&self) -> Vec<String> {
        let counts = self.counts();
        let is_open = |(album, _): &(&String, &Value)| !counts.shut.contains(*album);
        let live = counts.live.iter().filter(is_open);
        live.filter_map(|(_, edition)| edition["title"].as_str().map(String::from)).collect()
    }

    fn counts(&self) -> Counts {
        let mut counts = Counts::default();
        for text in &self.journal {
            // The site passes over what it can't read.
            let Ok(entry) = serde_json::from_str::<Value>(text) else { continue };
            let album = entry["album"].as_str().unwrap_or_default().to_owned();
            let id = entry["invitation"]["id"].as_str().unwrap_or_default().to_owned();
            match entry["kind"].as_str() {
                Some("live") => drop(counts.live.insert(album, entry["edition"].clone())),
                Some("closed") => {
                    counts.live.remove(&album);
                    counts
                        .invitations
                        .values_mut()
                        .filter(|(of, _)| *of == album)
                        .for_each(|(_, is_revoked)| *is_revoked = true);
                }
                Some("invited") => {
                    let code = entry["invitation"]["codeHash"].as_str().unwrap_or_default();
                    counts.codes.insert(code.into(), id.clone());
                    counts.invitations.insert(id, (album, false));
                }
                Some("revoked") => drop(counts.invitations.insert(id, (album, true))),
                _ => {
                    counts.live.remove(&album);
                    counts.shut.insert(album);
                }
            }
        }
        counts
    }

    fn fault(&self, entry: &Value, number: u64) -> Option<String> {
        let counts = self.counts();
        let album = entry["album"].as_str()?;
        let id = entry["invitation"]["id"].as_str().unwrap_or_default();
        if entry["number"] != number || entry["form"] != 1 {
            return Some("the entry was signed for another number".into());
        }
        match entry["kind"].as_str() {
            Some("live") => {
                for photo in entry["edition"]["pictures"].as_array()? {
                    for size in ["small", "large"] {
                        let picture = photo[size].as_str()?;
                        if !self.pictures.contains_key(picture) {
                            return Some(format!("picture {picture} is not there"));
                        }
                    }
                }
                None
            }
            Some("revoked") => counts
                .invitations
                .get(id)
                .is_none_or(|(of, _)| of != album)
                .then(|| "that album has no such invitation".into()),
            Some("closed") if counts.shut.contains(album) => None,
            Some("closed" | "invited") if !counts.live.contains_key(album) => {
                Some("that album is not live".into())
            }
            Some("closed" | "invited") => None,
            _ => Some("this site does not know such an entry".into()),
        }
    }
}

/// A text as the site keeps it, with a signature that says nothing.
pub fn sealed(text: &str) -> String {
    const SIGNS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::from("folium-entry-1.0123456789abcdef.");
    for three in text.as_bytes().chunks(3) {
        let all = three.iter().fold(0_u32, |all, byte| all << 8 | u32::from(*byte))
            << (8 * (3 - three.len()));
        for place in 0..=three.len() {
            out.push(char::from(SIGNS[(all >> (18 - 6 * place) & 63) as usize]));
        }
    }
    out + ".c2lnbmVk"
}

/// A JPEG of this size as a program would write it: with a time and a place in front of a picture that says nothing.
/// Another `look` gives another picture.
pub fn picture(width: u16, height: u16, look: u8) -> Vec<u8> {
    let part = |kind: u8, content: &[u8]| {
        [&[0xFF, kind], &(content.len() as u16 + 2).to_be_bytes()[..], content].concat()
    };
    let [w, h] = [width, height].map(u16::to_be_bytes);
    [
        vec![0xFF, 0xD8],
        part(0xE1, b"Exif\0\0 2026:01:01 47.5 N 123.3 W"),
        part(0xDB, &[1; 65]),
        part(0xC0, &[8, h[0], h[1], w[0], w[1], 1, 1, 0x11, 0]),
        part(0xC4, &[0; 17]),
        part(0xDA, &[1, 1, 0, 0, 63, 0]),
        vec![look, 1, 2, 3, 0xFF, 0xD9],
    ]
    .concat()
}
