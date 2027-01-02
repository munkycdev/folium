//! What the words of a search are, and which words of the library they could stand for (ADR 043).

use crate::browse::MONTHS;
use crate::{Filter, Result, SqliteCatalog};
use folium_domain::{is_denial, plain_words, same_tag, sought_words};
use std::collections::BTreeSet;

/// Words that count as well as one of a search.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NearWords {
    /// The word of the search, in small letters.
    pub word: String,
    /// Whole words of keywords and suggested tags.
    pub near: Vec<String>,
}

/// A word of a search.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SoughtWord {
    /// In small letters.
    pub word: String,
    /// It is a date, a place, a camera, a lens or a kind of file. No other word can take its place.
    pub is_certain: bool,
    /// Something in the library has it.
    pub is_known: bool,
}

const KINDS: [&str; 7] = ["raw", "photo", "photos", "image", "images", "video", "videos"];

/// How far another word may be, in the measure of macOS's list of word meanings, and how much farther than the
/// nearest. Tried with 130 words of searches and 314 of photos.
const REACH: (f64, f64) = (0.93, 0.08);
/// The most that take the place of one word.
const MOST_NEAR: usize = 4;

/// The words that count as well as `word`: of `others`, which are `distances` away from it, the nearest first.
/// A word that the list does not know has no distance.
#[must_use]
pub fn near_words(word: &str, others: &[String], distances: &[Option<f64>]) -> Vec<String> {
    let mut all: Vec<(f64, &String)> = others
        .iter()
        .zip(distances)
        .filter_map(|(other, distance)| Some(((*distance)?, other)))
        // It is no news that a word is near itself and its plural.
        .filter(|(distance, other)| *distance <= REACH.0 && same_tag(other) != same_tag(word))
        .collect();
    all.sort_by(|a, b| a.0.total_cmp(&b.0).then_with(|| a.1.cmp(b.1)));
    let nearest = all.first().map_or(0.0, |one| one.0);
    let within = all.into_iter().take_while(|one| one.0 <= nearest + REACH.1);
    within.take(MOST_NEAR).map(|one| one.1.clone()).collect()
}

/// What counts as well as a word.
pub(crate) fn near<'a>(all: &'a [NearWords], word: &str) -> &'a [String] {
    let word = word.to_lowercase();
    all.iter().find(|one| one.word == word).map_or(&[], |one| &one.near)
}

impl SqliteCatalog {
    /// The words of a search, each once. None for a search that asks for what is not there, because nothing
    /// about it may be guessed.
    pub fn sought(&self, text: &str) -> Result<Vec<SoughtWord>> {
        let mut all: Vec<SoughtWord> = Vec::new();
        if is_denial(text) {
            return Ok(all);
        }
        let places = self.places_named(text)?;
        for typed in sought_words(text) {
            let word = typed.to_lowercase();
            if all.iter().any(|known| known.word == word) {
                continue;
            }
            let alone = Filter { name: Some(typed.into()), ..Filter::default() };
            all.push(SoughtWord {
                is_certain: self.is_certain(&word)? || places.contains(plain_words(&word).as_str()),
                is_known: !self.page(&alone, None, 1)?.is_empty(),
                word,
            });
        }
        Ok(all)
    }

    /// Only whole words count.
    fn is_certain(&self, word: &str) -> Result<bool> {
        if MONTHS.contains(&word)
            || KINDS.contains(&word)
            || word.contains(|c: char| c.is_numeric())
        {
            return Ok(true);
        }
        for column in ["camera", "lens"] {
            let names = self.names_of(column)?;
            if names.iter().any(|name| name.split_whitespace().any(|w| w.to_lowercase() == word)) {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// The single words of all keywords and suggested tags that photos have, in small letters.
    pub fn words_of_library(&self) -> Result<Vec<String>> {
        let mut names = self.known_keywords()?;
        names.extend(self.names_of_suggestions()?);
        let words: BTreeSet<String> = names
            .iter()
            .flat_map(|name| name.split([' ', '-']))
            .filter(|word| word.chars().count() > 2 && word.chars().all(char::is_alphabetic))
            .map(str::to_lowercase)
            .collect();
        // "Trees" and "tree" are one word here.
        let mut seen = BTreeSet::new();
        Ok(words.into_iter().filter(|word| seen.insert(same_tag(word))).collect())
    }
}
