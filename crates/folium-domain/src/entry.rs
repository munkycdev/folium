//! What the journal of the site says about shared albums, one entry after another (ADR 030). The site reads the
//! same in `web/src/Folium.Web/Publishing/Entry.cs`.

use crate::ContentDigest;
use alloc::{format, string::String, vec::Vec};
use core::fmt::{self, Write as _};

/// The longest title, counted as the site counts.
pub const LONGEST_TITLE: usize = 200;
/// The longest introduction.
pub const LONGEST_INTRODUCTION: usize = 4000;
/// The most photos of an album.
pub const MOST_PHOTOS: usize = 1000;

/// A photo of an edition. Its address says nothing about the file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedPhoto {
    /// Stays the same in every edition of the album.
    pub address: String,
    /// Width and height of the large picture.
    pub size: (u32, u32),
    /// The picture for the wall.
    pub small: ContentDigest,
    /// The picture that fills the screen.
    pub large: ContentDigest,
}

/// What guests of an album see: exactly what was approved, in this order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Edition {
    /// One line.
    pub title: String,
    /// Plain text, whose lines stay.
    pub introduction: String,
    /// The address of the photo at the top.
    pub cover: String,
    /// The photos in their order.
    pub photos: Vec<SharedPhoto>,
}

/// Why an album cannot be shared as it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unfit {
    /// Guests have to know what they open.
    NoTitle,
    /// The title is too long.
    LongTitle,
    /// The introduction is too long.
    LongIntroduction,
    /// There is no photo in it.
    NoPhotos,
    /// There are too many.
    ManyPhotos,
    /// A photo is in it twice.
    Twice,
    /// The cover is not in it.
    NoCover,
}

impl fmt::Display for Unfit {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NoTitle => f.write_str("Give the album a title."),
            Self::LongTitle => {
                write!(f, "This title is too long. It can have {LONGEST_TITLE} characters.")
            }
            Self::LongIntroduction => {
                write!(
                    f,
                    "This introduction is too long. It can have {LONGEST_INTRODUCTION} characters."
                )
            }
            Self::NoPhotos => f.write_str("Choose at least one photo."),
            Self::ManyPhotos => write!(f, "A shared album has at most {MOST_PHOTOS} photos."),
            Self::Twice => f.write_str("A photo is in this album twice."),
            Self::NoCover => f.write_str("Choose the cover from the photos of the album."),
        }
    }
}

impl core::error::Error for Unfit {}

/// A title as guests get it: one line, without signs that nobody sees.
#[must_use]
pub fn tidy_title(title: &str) -> String {
    let words = title.split(|c: char| c.is_whitespace() || c.is_control());
    words.filter(|word| !word.is_empty()).collect::<Vec<_>>().join(" ")
}

/// An introduction as guests get it. Its lines stay.
#[must_use]
pub fn tidy_introduction(text: &str) -> String {
    let text = text.replace("\r\n", "\n").replace(['\r', '\u{2028}', '\u{2029}'], "\n");
    let seen: String =
        text.replace('\t', " ").chars().filter(|c| *c == '\n' || !c.is_control()).collect();
    seen.trim().into()
}

/// Whether an album can have these words. They are measured as they are, so tidy them first.
pub fn check_words(title: &str, introduction: &str) -> Result<(), Unfit> {
    let length = |text: &str| text.encode_utf16().count();
    Err(if title.trim().is_empty() {
        Unfit::NoTitle
    } else if length(title) > LONGEST_TITLE {
        Unfit::LongTitle
    } else if length(introduction) > LONGEST_INTRODUCTION {
        Unfit::LongIntroduction
    } else {
        return Ok(());
    })
}

impl Edition {
    /// What the site would refuse, before anything is sent.
    pub fn check(&self) -> Result<(), Unfit> {
        check_words(&self.title, &self.introduction)?;
        let mut addresses: Vec<&str> = self.photos.iter().map(|p| p.address.as_str()).collect();
        addresses.sort_unstable();
        addresses.dedup();
        Err(if self.photos.is_empty() {
            Unfit::NoPhotos
        } else if self.photos.len() > MOST_PHOTOS {
            Unfit::ManyPhotos
        } else if addresses.len() < self.photos.len() {
            Unfit::Twice
        } else if !addresses.contains(&self.cover.as_str()) {
            Unfit::NoCover
        } else {
            return Ok(());
        })
    }
}

/// What an entry says about its album.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Said {
    /// Guests with a code see this edition from now on.
    Live(Edition),
    /// Nobody sees the album, and its invitations have ended.
    Closed,
    /// The code with this checksum opens the album.
    Invited {
        /// The address of the invitation.
        invitation: String,
        /// The checksum of its code.
        code: ContentDigest,
    },
    /// This invitation opens nothing any more.
    Revoked {
        /// The address of the invitation.
        invitation: String,
    },
}

/// One entry of the journal.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    /// Its place in the journal. The first one has the number 1.
    pub number: u64,
    /// The address of the album.
    pub album: String,
    /// What it says.
    pub said: Said,
}

impl Entry {
    /// The text that is signed and sent.
    #[must_use]
    pub fn to_text(&self) -> String {
        let (number, album) = (self.number, quoted(&self.album));
        let said = match &self.said {
            Said::Live(edition) => {
                let photo = |p: &SharedPhoto| {
                    format!(
                        "{{\"id\":{},\"width\":{},\"height\":{},\"small\":\"{}\",\"large\":\"{}\"}}",
                        quoted(&p.address),
                        p.size.0,
                        p.size.1,
                        p.small,
                        p.large
                    )
                };
                format!(
                    "\"live\",\"edition\":{{\"title\":{},\"introduction\":{},\"cover\":{},\"pictures\":[{}]}}",
                    quoted(&edition.title),
                    quoted(&edition.introduction),
                    quoted(&edition.cover),
                    edition.photos.iter().map(photo).collect::<Vec<_>>().join(",")
                )
            }
            Said::Closed => "\"closed\"".into(),
            Said::Invited { invitation, code } => format!(
                "\"invited\",\"invitation\":{{\"id\":{},\"codeHash\":\"{code}\"}}",
                quoted(invitation)
            ),
            Said::Revoked { invitation } => {
                format!("\"revoked\",\"invitation\":{{\"id\":{}}}", quoted(invitation))
            }
        };
        format!("{{\"form\":1,\"number\":{number},\"album\":{album},\"kind\":{said}}}")
    }
}

/// A text in JSON.
fn quoted(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c.is_control() => drop(write!(out, "\\u{:04x}", u32::from(c))),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// The text of an entry as the site keeps it, between its key and its signature. This does not check the signature, and
/// the site hands out an entry as it is. So whoever fetches it has to check it with the public key.
#[must_use]
pub fn unsealed(seal: &str) -> Option<String> {
    let mut parts = seal.split('.');
    let (form, _key, text, _signature) =
        (parts.next()?, parts.next()?, parts.next()?, parts.next()?);
    if form != "folium-entry-1" || parts.next().is_some() {
        return None;
    }
    let value = |sign: u8| {
        Some(match sign {
            b'A'..=b'Z' => sign - b'A',
            b'a'..=b'z' => sign - b'a' + 26,
            b'0'..=b'9' => sign - b'0' + 52,
            b'-' => 62,
            b'_' => 63,
            _ => return None,
        })
    };
    let mut bytes = Vec::with_capacity(text.len() / 4 * 3 + 2);
    for signs in text.as_bytes().chunks(4) {
        let mut all = 0;
        for place in 0..4 {
            all = all << 6 | u32::from(signs.get(place).map_or(Some(0), |sign| value(*sign))?);
        }
        // Two signs hold one byte, three hold two, and one alone holds none.
        bytes.extend_from_slice(all.to_be_bytes()[1..].get(..signs.len().checked_sub(2)? + 1)?);
    }
    String::from_utf8(bytes).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloc::vec;

    /// The tests of the site read the same lines (`JournalTests.cs`), so both sides mean the same.
    const KNOWN: &str = include_str!("fixtures/guests/entries.txt");

    fn known() -> [Entry; 4] {
        let photo = |address: &str, size, small: &[u8], large: &[u8]| SharedPhoto {
            address: address.into(),
            size,
            small: ContentDigest::of(small),
            large: ContentDigest::of(large),
        };
        let edition = Edition {
            title: "Rialto \"Beach\" \\ für Zoë 🌊".into(),
            introduction: "First line\nand a second one.\u{85}<b>&amp;</b>".into(),
            cover: "photo2222222".into(),
            photos: vec![
                photo("photo1111111", (2048, 1365), b"1 small", b"1 large"),
                photo("photo2222222", (1365, 2048), b"2 small", b"2 large"),
            ],
        };
        let invitation = String::from("invitation11");
        let code = crate::InviteCode::known("MOSS-7K2M-Q9X4-HT3B".into()).hash();
        [
            Said::Live(edition),
            Said::Invited { invitation: invitation.clone(), code },
            Said::Revoked { invitation },
            Said::Closed,
        ]
        .map({
            let mut number = 0;
            move |said| {
                number += 1;
                Entry { number, album: "album1111111".into(), said }
            }
        })
    }

    #[test]
    fn an_entry_reads_as_the_site_expects_it() {
        let texts: Vec<String> = known().iter().map(Entry::to_text).collect();
        assert_eq!(texts, KNOWN.lines().collect::<Vec<_>>());
    }

    #[test]
    fn what_the_site_would_refuse_is_said_before() {
        let [Entry { said: Said::Live(good), .. }, ..] = known() else { panic!() };
        assert_eq!(good.check(), Ok(()));
        let with = |change: &dyn Fn(&mut Edition)| {
            let mut edition = good.clone();
            change(&mut edition);
            edition.check()
        };
        assert_eq!(with(&|e| e.title = " \u{3000}".into()), Err(Unfit::NoTitle));
        assert_eq!(with(&|e| e.title = "é".repeat(200)), Ok(()));
        assert_eq!(with(&|e| e.title = "é".repeat(201)), Err(Unfit::LongTitle));
        // The site counts such a sign as two.
        assert_eq!(with(&|e| e.title = "🌊".repeat(101)), Err(Unfit::LongTitle));
        assert_eq!(with(&|e| e.introduction = "a".repeat(4001)), Err(Unfit::LongIntroduction));
        assert_eq!(with(&|e| e.photos.clear()), Err(Unfit::NoPhotos));
        assert_eq!(with(&|e| e.photos = vec![e.photos[0].clone(); 1001]), Err(Unfit::ManyPhotos));
        assert_eq!(with(&|e| e.photos = vec![e.photos[1].clone(); 2]), Err(Unfit::Twice));
        assert_eq!(with(&|e| e.cover = "photo3333333".into()), Err(Unfit::NoCover));
    }

    #[test]
    fn a_title_is_one_line_and_an_introduction_keeps_its_lines() {
        assert_eq!(tidy_title("  A day\n\tat the\0 sea "), "A day at the sea");
        assert_eq!(
            tidy_introduction(" One\r\ntwo\rthree\0\n\nfour\t! \n"),
            "One\ntwo\nthree\n\nfour !"
        );
    }

    #[test]
    fn a_sealed_entry_can_be_read() {
        let read = |text: &str| unsealed(&format!("folium-entry-1.0123456789abcdef.{text}.sig"));
        for (text, plain) in [
            ("", ""),
            ("YQ", "a"),
            ("YWI", "ab"),
            ("YWJj", "abc"),
            ("w7_Dvg", "ÿþ"),
            ("4oC-", "\u{203e}"),
        ] {
            assert_eq!(read(text).as_deref(), Some(plain), "{text}");
        }
        for bad in ["Y", "YWJjZ", "YW+j", "YQ==", "_w", "YW Jj"] {
            assert_eq!(read(bad), None, "{bad}");
        }
        for bad in ["", "folium-entry-1.a.YQ", "folium-entry-2.a.YQ.b", "folium-entry-1.a.YQ.b.c"] {
            assert_eq!(unsealed(bad), None, "{bad}");
        }
    }
}
