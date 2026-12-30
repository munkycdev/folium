//! The code that opens a shared album (ADR 030).

use crate::ContentDigest;
use alloc::string::String;
use core::fmt;

/// Signs that nobody mistakes for another one.
const SIGNS: &[u8; 30] = b"23456789ABCDEFGHJKMNPQRSTVWXYZ";
/// The word in front tells two codes apart at a glance. The signs behind it are what keeps guests out.
const WORDS: [&str; 32] = [
    "ALDER", "AMBER", "ASPEN", "BIRCH", "BROOK", "CEDAR", "CLIFF", "CLOVER", "CORAL", "DELTA",
    "DUNE", "ELDER", "FERN", "FJORD", "GROVE", "HAZEL", "HEATH", "JUNIPER", "LAGOON", "LARCH",
    "MAPLE", "MEADOW", "MOSS", "PEBBLE", "PINE", "PRAIRIE", "REED", "RIVER", "SPRUCE", "SUMMIT",
    "TIDE", "WILLOW",
];
const LENGTH: usize = 12;

/// A word and twelve signs, such as `CEDAR-7K2M-Q9X4-HT3B`. Who has it can see the album.
#[derive(Clone, PartialEq, Eq)]
pub struct InviteCode(String);

impl InviteCode {
    /// How many bytes [`InviteCode::from_chance`] takes.
    pub const CHANCE: usize = 64;

    /// A code from bytes that nobody can foresee. In one of a trillion trillion times they do not
    /// give one, and then it needs others.
    #[must_use]
    pub fn from_chance(chance: &[u8; Self::CHANCE]) -> Option<Self> {
        let (word, signs) = chance.split_first()?;
        let mut code = String::from(WORDS[usize::from(*word) % WORDS.len()]);
        // The last sixteen of 256 would make some signs likelier than others.
        let mut signs = signs.iter().filter(|byte| **byte < 240);
        for place in 0..LENGTH {
            if place % 4 == 0 {
                code.push('-');
            }
            code.push(char::from(SIGNS[usize::from(*signs.next()?) % SIGNS.len()]));
        }
        Some(Self(code))
    }

    /// One that was made earlier.
    #[must_use]
    pub fn known(code: String) -> Self {
        Self(code)
    }

    /// The text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// What the site keeps of it. Only letters and digits count. O is 0, and I and L are 1. The site does the
    /// same with what a guest types, so this may never change.
    #[must_use]
    pub fn hash(&self) -> ContentDigest {
        let plain = |sign: u8| match sign.to_ascii_uppercase() {
            b'O' => b'0',
            b'I' | b'L' => b'1',
            other => other,
        };
        let signs = self.0.bytes().filter(u8::is_ascii_alphanumeric).map(plain);
        ContentDigest::of(&signs.collect::<alloc::vec::Vec<u8>>())
    }
}

/// A code opens an album, so it does not end up in a report by accident.
impl fmt::Debug for InviteCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("InviteCode(…)")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloc::{format, string::ToString};

    #[test]
    fn the_hash_is_the_one_that_the_site_makes() {
        let hash = |code: &str| InviteCode::known(code.into()).hash();
        // The same example is in web/tests/Folium.Web.Tests/GuestTests.cs.
        assert_eq!(hash("MOSS-7K2M-Q9X4-HT3B"), ContentDigest::of(b"M0SS7K2MQ9X4HT3B"));
        assert_eq!(hash(" moss 7k2mq9x4 ht3b"), hash("MOSS-7K2M-Q9X4-HT3B"));
        assert_eq!(hash("LILO"), ContentDigest::of(b"1110"));
    }

    #[test]
    fn a_code_is_a_word_and_twelve_signs() {
        let mut chance = [0; InviteCode::CHANCE];
        for (at, byte) in chance.iter_mut().enumerate() {
            *byte = at as u8;
        }
        chance[0] = 5;
        assert_eq!(InviteCode::from_chance(&chance).unwrap().as_str(), "CEDAR-3456-789A-BCDE");
        // These would favour some signs, so they are passed over.
        chance[1] = 255;
        chance[2] = 240;
        assert_eq!(InviteCode::from_chance(&chance).unwrap().as_str(), "CEDAR-5678-9ABC-DEFG");
        assert_eq!(InviteCode::from_chance(&[250; InviteCode::CHANCE]), None);
    }

    #[test]
    fn a_code_is_not_in_a_report() {
        let code = InviteCode::from_chance(&[7; InviteCode::CHANCE]).unwrap();
        assert!(!format!("{code:?}").contains(&code.as_str().to_string()));
    }
}
