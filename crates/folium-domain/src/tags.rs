//! The words that a model suggests for a photo (ADR 034): which of them Folium shows, and which are the same tag.

use alloc::borrow::ToOwned;
use alloc::string::String;
use alloc::vec::Vec;

/// The most suggestions for one photo.
pub const MOST_TAGS: usize = 8;

const COLOURS: [&str; 21] = [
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
const EMPTY: [&str; 13] = [
    "and",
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
/// What these say about somebody is not Folium's to say. In "African elephant" they say nothing about anybody.
const ABOUT_SOMEBODY: [&str; 60] = [
    "african",
    "american",
    "arab",
    "asian",
    "attractive",
    "bald",
    "beautiful",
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
/// The looks, belief or health of somebody, also without a word for a person.
const LOOKS: [&str; 19] = [
    "beard",
    "burka",
    "crutch",
    "hair",
    "haircut",
    "hairstyle",
    "headscarf",
    "hijab",
    "kippah",
    "moustache",
    "mustache",
    "niqab",
    "scar",
    "skin",
    "tattoo",
    "turban",
    "wheelchair",
    "wrinkle",
    "yarmulke",
];
/// Also those that look like several and are something else: a pair of glasses is no glass.
const IRREGULAR: [(&str, &str); 40] = [
    ("brownies", "brownie"),
    ("buses", "bus"),
    ("caches", "cache"),
    ("calves", "calf"),
    ("children", "child"),
    ("cookies", "cookie"),
    ("feet", "foot"),
    ("geese", "goose"),
    ("gentlemen", "gentleman"),
    ("glasses", "glasses"),
    ("halves", "half"),
    ("headaches", "headache"),
    ("heroes", "hero"),
    ("hoodies", "hoodie"),
    ("knives", "knife"),
    ("ladies", "lady"),
    ("leaves", "leaf"),
    ("lens", "lens"),
    ("lenses", "lens"),
    ("loaves", "loaf"),
    ("mangoes", "mango"),
    ("men", "man"),
    ("mice", "mouse"),
    ("movies", "movie"),
    ("people", "person"),
    ("potatoes", "potato"),
    ("prairies", "prairie"),
    ("scarves", "scarf"),
    ("selfies", "selfie"),
    ("shelves", "shelf"),
    ("shorts", "shorts"),
    ("smoothies", "smoothie"),
    ("teeth", "tooth"),
    ("tomatoes", "tomato"),
    ("tornadoes", "tornado"),
    ("volcanoes", "volcano"),
    ("wolves", "wolf"),
    ("women", "woman"),
    ("woods", "woods"),
    ("zombies", "zombie"),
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

/// A word of a search as the model would have said it: a baby was seen as a child.
#[must_use]
pub fn sought_tag(word: &str) -> String {
    let same = same_tag(word);
    let young = ["baby", "infant", "kid", "newborn", "toddler"];
    if young.contains(&same.as_str()) { "child".into() } else { same }
}

fn parts(word: &str) -> Vec<&str> {
    word.split([' ', '-']).filter(|part| !part.is_empty()).collect()
}

fn is_in(list: &[&str], part: &str) -> bool {
    list.contains(&one(part).as_str())
}

/// A word of a model in small letters, without what it says about a person. This is what may be kept:
/// everything else about it can be decided again later. `None` if nothing is left.
#[must_use]
pub fn without_persons(said: &str) -> Option<String> {
    let word = said.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase();
    // What a man has made is not one.
    let word = word.replace("man-made", "artificial").replace("man made", "artificial");
    if word.is_empty() || word.chars().count() > 60 {
        return None;
    }
    let parts = parts(&word);
    let is_somebody = |part: &str| is_in(&PERSON, part) || is_in(&CHILD, part);
    let last = parts.last()?;
    if is_in(&LOOKS, last) || parts.iter().all(|part| is_in(&ABOUT_SOMEBODY, part)) {
        return None;
    }
    if !parts.iter().any(|part| is_somebody(part)) {
        return Some(word);
    }
    // "Baby elephant" and "woman running" are about what comes after.
    let rest: Vec<&str> = parts.iter().copied().skip_while(|part| !is_somebody(part)).collect();
    let rest: Vec<&str> = rest.into_iter().skip_while(|part| is_somebody(part)).collect();
    let begins = ["and", "at", "by", "from", "in", "of", "on", "s", "with"];
    let says_more = rest.first().is_some_and(|part| !begins.contains(part))
        && !rest.iter().any(|part| is_somebody(part) || is_in(&ABOUT_SOMEBODY, part));
    if says_more {
        return Some(rest.join(" "));
    }
    Some(if parts.iter().any(|part| is_in(&CHILD, part)) { "child" } else { "person" }.into()).map(
        |one: String| match (one.as_str(), *last) {
            ("person", last)
                if last == "people" || IRREGULAR.iter().any(|(many, _)| *many == last) =>
            {
                "people".into()
            }
            _ => one,
        },
    )
}

/// The word as Folium suggests it. `None` if it is none for a photo.
fn plain(said: &str) -> Option<String> {
    let word = without_persons(said)?;
    let is_word = word.chars().all(|c| c.is_alphabetic() || c == ' ' || c == '-')
        && word.chars().filter(|c| c.is_alphabetic()).count() > 1;
    if !is_word || word.chars().count() > 30 || word.split(' ').count() > 3 {
        return None;
    }
    let says_little = |part: &&str| is_in(&COLOURS, part) || is_in(&EMPTY, part);
    (!parts(&word).iter().all(says_little)).then_some(word)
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
            ("dresses", "dress"),
            ("cookies", "cookie"),
            ("lenses", "lens"),
            ("people", "person"),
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
            ("glasses", "glass"),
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
        let said = [
            ("old man", "person"),
            ("Asian woman", "person"),
            ("Women", "people"),
            ("young people", "people"),
            ("little girl", "child"),
            ("bearded man with hat", "person"),
            ("woman with child", "child"),
            ("human", "person"),
            ("crowd", "crowd"),
            // What comes after is the thing.
            ("baby elephant", "elephant"),
            ("male lion", "lion"),
            ("kid goat", "goat"),
            ("woman running", "running"),
            ("man-made lake", "artificial lake"),
            // These are about things.
            ("African elephant", "african elephant"),
            ("American flag", "american flag"),
            ("Japanese garden", "japanese garden"),
            ("race car", "race car"),
            ("window blinds", "window blinds"),
            ("hair dryer", "hair dryer"),
            ("orange", "orange"),
            // Parts of other words say nothing.
            ("mango", "mango"),
            ("snowman", "snowman"),
            ("fatherland", "fatherland"),
        ];
        for (word, kept) in said {
            assert_eq!(tidy_tags([word]), [kept], "{word}");
            assert_eq!(without_persons(word).as_deref(), Some(kept), "{word}");
        }
        for word in ["fat", "pregnant", "blond hair", "dark skin", "wheelchair", "Beard", "hijab"] {
            assert_eq!(without_persons(word), None, "{word}");
        }
        assert_eq!(tidy_tags(["woman", "people", "men"]), ["person"]);
    }

    #[test]
    fn what_is_kept_can_be_judged_again() {
        for word in ["dogs", "green", "black and white", "12 mm", "very large old tree", "b2"] {
            assert_eq!(without_persons(word).as_deref(), Some(word));
        }
        assert_eq!(tidy_tags(["black and white", "green"]), Vec::<String>::new());
    }

    #[test]
    fn a_baby_is_found_as_a_child() {
        assert_eq!(sought_tag("Kids"), same_tag("children"));
        assert_eq!(sought_tag("people"), same_tag("person"));
        assert_eq!(sought_tag("cats"), "cat");
    }
}
