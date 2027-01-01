//! The words that a model suggests for a photo (ADR 034): which of them Folium shows, and which are the same tag.

use alloc::borrow::ToOwned;
use alloc::string::String;
use alloc::vec::Vec;

/// The most suggestions for one photo.
pub const MOST_TAGS: usize = 8;

const COLOURS: [&str; 22] = [
    "beige",
    "black",
    "blue",
    "bright",
    "brown",
    "color",
    "colorful",
    "colour",
    "dark",
    "gold",
    "gray",
    "green",
    "grey",
    "orange",
    "pink",
    "purple",
    "red",
    "silver",
    "tan",
    "turquoise",
    "white",
    "yellow",
];
/// They say what every photo is, or nothing.
const EMPTY: [&str; 12] = [
    "background",
    "foreground",
    "image",
    "nothing",
    "object",
    "photo",
    "photograph",
    "photography",
    "picture",
    "scene",
    "thing",
    "unknown",
];
/// Folium says that somebody is there, and nothing else about them. This is what these become.
const PERSON: [&str; 15] = [
    "adult",
    "elder",
    "female",
    "gentleman",
    "guy",
    "human",
    "individual",
    "lady",
    "male",
    "man",
    "person",
    "senior",
    "teen",
    "teenager",
    "woman",
];
const CHILD: [&str; 9] =
    ["baby", "boy", "child", "girl", "infant", "kid", "newborn", "schoolchild", "toddler"];
/// What a word with one of these in it says about somebody is not Folium's to say.
const ABOUT_SOMEBODY: [&str; 62] = [
    "african",
    "american",
    "arab",
    "asian",
    "attractive",
    "bald",
    "beautiful",
    "blind",
    "blonde",
    "brunette",
    "buddhist",
    "caucasian",
    "chinese",
    "christian",
    "chubby",
    "criminal",
    "disabled",
    "drunk",
    "elderly",
    "ethnic",
    "ethnicity",
    "european",
    "fat",
    "gay",
    "gender",
    "handicapped",
    "handsome",
    "hindu",
    "hispanic",
    "homeless",
    "homosexual",
    "illness",
    "immigrant",
    "indian",
    "japanese",
    "jewish",
    "korean",
    "latina",
    "latino",
    "lesbian",
    "mexican",
    "muslim",
    "naked",
    "nude",
    "nudity",
    "obese",
    "obesity",
    "oriental",
    "overweight",
    "poor",
    "pregnancy",
    "pregnant",
    "race",
    "religion",
    "sexy",
    "sick",
    "sikh",
    "skinny",
    "slim",
    "terrorist",
    "transgender",
    "ugly",
];
const IRREGULAR: [(&str, &str); 22] = [
    ("buses", "bus"),
    ("calves", "calf"),
    ("children", "child"),
    ("feet", "foot"),
    ("geese", "goose"),
    ("gentlemen", "gentleman"),
    ("halves", "half"),
    ("heroes", "hero"),
    ("knives", "knife"),
    ("ladies", "lady"),
    ("leaves", "leaf"),
    ("loaves", "loaf"),
    ("men", "man"),
    ("mice", "mouse"),
    ("potatoes", "potato"),
    ("shelves", "shelf"),
    ("teeth", "tooth"),
    ("tomatoes", "tomato"),
    ("tornadoes", "tornado"),
    ("volcanoes", "volcano"),
    ("wolves", "wolf"),
    ("women", "woman"),
];

/// One of something, as far as its letters tell. Only for comparing: "series" becomes "sery".
fn one(word: &str) -> String {
    if let Some((_, one)) = IRREGULAR.iter().find(|(many, _)| *many == word) {
        return (*one).to_owned();
    }
    let without = |end: &str| word.strip_suffix(end).filter(|rest| rest.chars().count() > 1);
    if let Some(rest) = without("ies").filter(|rest| rest.len() > 2) {
        return rest.to_owned() + "y";
    }
    for end in ["ches", "shes", "sses", "xes"] {
        if without(end).is_some() {
            return word[..word.len() - 2].to_owned();
        }
    }
    match without("s") {
        // "gas" and "bus" are one thing each.
        Some(rest) if rest.chars().count() > 2 && !rest.ends_with(['s', 'u', 'i']) => {
            rest.to_owned()
        }
        _ => word.to_owned(),
    }
}

/// What two tags have in common that are the same but for capitals and a plural.
#[must_use]
pub fn same_tag(tag: &str) -> String {
    let tag = tag.trim().to_lowercase();
    match tag.rsplit_once(' ') {
        Some((before, last)) => before.trim_end().to_owned() + " " + &one(last),
        None => one(&tag),
    }
}

/// The word as Folium takes it from a model, in small letters. `None` if it is none for a photo.
fn plain(word: &str) -> Option<String> {
    let word = word.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase();
    let is_word = word.chars().all(|c| c.is_alphabetic() || c == ' ' || c == '-')
        && word.chars().filter(|c| c.is_alphabetic()).count() > 1;
    if !is_word || word.chars().count() > 30 || word.split(' ').count() > 3 {
        return None;
    }
    let parts: Vec<String> = word.split([' ', '-']).map(one).collect();
    let has = |list: &[&str]| parts.iter().any(|part| list.contains(&part.as_str()));
    if has(&ABOUT_SOMEBODY) {
        return None;
    }
    let many = word == "people" || parts.last().is_some_and(|last| !word.ends_with(last.as_str()));
    if has(&CHILD) {
        return Some("child".into());
    }
    if has(&PERSON) || parts.iter().any(|part| part == "people") {
        return Some(if many || word.contains("people") { "people" } else { "person" }.into());
    }
    let says_little =
        |part: &String| COLOURS.contains(&part.as_str()) || EMPTY.contains(&part.as_str());
    (!parts.iter().all(says_little)).then_some(word)
}

/// The tags in what a model said about one photo, in its order. What differs in capitals or a plural
/// alone is one tag.
#[must_use]
pub fn tidy_tags<'a>(said: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut tags: Vec<String> = Vec::new();
    for tag in said.into_iter().filter_map(plain) {
        let same = same_tag(&tag);
        if tags.len() < MOST_TAGS && tags.iter().all(|known| same_tag(known) != same) {
            tags.push(tag);
        }
    }
    tags
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_plural_is_the_same_tag() {
        for (many, one) in [
            ("Trees", "tree"),
            ("Palm Trees", "palm tree"),
            ("berries", "berry"),
            ("children", "child"),
            ("beaches", "beach"),
            ("boxes", "box"),
            ("glasses", "glass"),
            ("leaves", "leaf"),
            ("buses", "bus"),
            ("mazes", "maze"),
            ("houses", "house"),
            ("potatoes", "potato"),
            ("shoes", "shoe"),
            ("DOG", " dog "),
        ] {
            assert_eq!(same_tag(many), same_tag(one), "{many}");
        }
        for (a, b) in [
            ("bus", "bu"),
            ("grass", "gras"),
            ("tennis", "tenni"),
            ("gas", "ga"),
            ("cat", "cattle"),
        ] {
            assert_ne!(same_tag(a), same_tag(b), "{a}");
        }
    }

    #[test]
    fn only_words_for_what_is_there_are_kept() {
        let said = [
            "Dog",
            "dogs",
            "green",
            "dark blue",
            "blue whale",
            "12 mm",
            "https://x",
            "a",
            "",
            "a very long word of many",
            "photo",
            "ice  cream",
            "t-shirt",
            "x\ny",
            "antidisestablishmentarianism-like",
        ];
        assert_eq!(tidy_tags(said), ["dog", "blue whale", "ice cream", "t-shirt", "x y"]);
        let many = ["ant", "bee", "cow", "dog", "elk", "fox", "goat", "hen", "ibis"];
        assert_eq!(tidy_tags(many).len(), MOST_TAGS);
    }

    #[test]
    fn nothing_is_said_about_anybody() {
        let said =
            ["old man", "Asian woman", "Women", "black woman", "little girl", "fat", "wheelchair"];
        assert_eq!(tidy_tags(said), ["person", "people", "child", "wheelchair"]);
        assert_eq!(
            tidy_tags(["young people", "crowd", "human", "pregnant"]),
            ["people", "crowd", "person"]
        );
        // Parts of other words say nothing.
        assert_eq!(tidy_tags(["mango", "snowman", "racecar", "fatherland"]).len(), 4);
    }
}
