//! What the words of a search are, and which words of the library they could stand for (ADR 043).

use crate::browse::MONTHS;
use crate::{Filter, Result, SqliteCatalog};
use folium_domain::{is_denial, plain_words, same_tag, sought_tag, sought_words};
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
}

const KINDS: [&str; 7] = ["raw", "photo", "photos", "image", "images", "video", "videos"];

/// How far another word may be, in the measure of macOS's list of word meanings, and how much farther than the
/// nearest. Tried with 130 words of searches and 314 of photos.
const REACH: (f64, f64) = (0.93, 0.08);
/// The most that take the place of one word.
const MOST_NEAR: usize = 4;

/// The words that count as well as each one of a `search`: of `others`, the nearest first. `distances` has a row for
/// each word of the search, which is empty for a certain one, and there is none for a word that the list does not know.
#[must_use]
pub fn near_words(
    search: &[String],
    others: &[String],
    distances: &[Vec<Option<f64>>],
) -> Vec<Vec<String>> {
    // It is no news that a word is near itself, its plural or what it means anyway. And if "cat" counted as "dog",
    // a search for both would find every cat.
    let own: Vec<_> = search.iter().flat_map(|word| [same_tag(word), sought_tag(word)]).collect();
    let far = |row: usize, at: usize| distances[row].get(at).copied().flatten();
    // For the same reason it can count as one of them only: a cat is no puppy if there is a kitten in the search.
    let is_nearest = |row: usize, at: usize, distance: f64| {
        (0..distances.len())
            .filter(|other| *other != row)
            .filter_map(|other| far(other, at).map(|far| (far, other)))
            .all(|(far, other)| (distance, row) < (far, other))
    };
    (0..distances.len())
        .map(|row| {
            let mut all: Vec<(f64, &String)> = (others.iter().enumerate())
                .filter_map(|(at, other)| Some((at, other, far(row, at)?)))
                .filter(|(_, other, distance)| {
                    *distance <= REACH.0 && !own.contains(&same_tag(other))
                })
                .filter(|(at, _, distance)| is_nearest(row, *at, *distance))
                .map(|(_, other, distance)| (distance, other))
                .collect();
            all.sort_by(|a, b| a.0.total_cmp(&b.0).then_with(|| a.1.cmp(b.1)));
            let nearest = all.first().map_or(0.0, |one| one.0);
            let within = all.into_iter().take_while(|one| one.0 <= nearest + REACH.1);
            within.take(MOST_NEAR).map(|one| one.1.clone()).collect()
        })
        .collect()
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
            all.push(SoughtWord {
                is_certain: self.is_certain(&word)? || places.contains(plain_words(&word).as_str()),
                word,
            });
        }
        Ok(all)
    }

    /// Whether anything in the library has a word of a search.
    pub fn has_word(&self, word: &str) -> Result<bool> {
        let alone = Filter { name: Some(word.into()), ..Filter::default() };
        Ok(!self.page(&alone, None, 1)?.is_empty())
    }

    /// Only whole words count.
    fn is_certain(&self, word: &str) -> Result<bool> {
        if MONTHS.contains(&word)
            || KINDS.contains(&word)
            || word.contains(|c: char| c.is_numeric())
        {
            return Ok(true);
        }
        if self.is_name(word)? {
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
