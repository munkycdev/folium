//! Near words in a search (ADR 043).

use crate::tagging_tests::{found, with, words};
use crate::{Filter, NearWords, Order, Set, SqliteCatalog, Within};
use folium_domain::VolumeId;

fn near(word: &str, near: &[&str]) -> NearWords {
    NearWords { word: word.into(), near: near.iter().map(ToString::to_string).collect() }
}

fn wider(text: &str, near: Vec<NearWords>) -> Filter {
    Filter { near, ..words(text) }
}

fn all(catalog: &SqliteCatalog, filter: &Filter) -> Vec<i64> {
    catalog.captures(filter, Order::Oldest, 0, 99).unwrap()
}

#[test]
fn little_words_do_not_hide_a_photo() {
    let (catalog, all) = with(&[("1.JPG", &["dog", "snow"]), ("2.JPG", &["dog"])]);
    assert_eq!(found(&catalog, "the dog in the snow"), [all[0]]);
    assert!(found(&catalog, "dog without snow").is_empty());
}

#[test]
fn a_near_word_finds_keywords_and_suggestions_by_whole_words() {
    let (mut catalog, photos) = with(&[
        ("1.JPG", &["dog", "sea"]),
        ("2.JPG", &["dogwood", "sea"]),
        ("3.JPG", &["dogs", "sea"]),
        ("4.JPG", &["sea"]),
        ("5.JPG", &["dog"]),
        ("6.JPG", &["dog", "sea"]),
    ]);
    catalog.set_keyword(&[photos[3]], "Guide dog", true).unwrap();
    catalog.refuse_suggested_tag(&[photos[5]], "dog").unwrap();
    let filter = wider("the Puppy, by the sea", vec![near("puppy", &["dog"])]);
    assert_eq!(all(&catalog, &filter), [photos[0], photos[2], photos[3]]);
    assert_eq!(catalog.place(&filter, Order::Oldest, photos[3]).unwrap(), Some(2));
    assert_eq!(catalog.count_files(&filter).unwrap(), 3);
    assert!(all(&catalog, &words("puppy sea")).is_empty());
    catalog.show_suggested_tags(false).unwrap();
    assert!(all(&catalog, &filter).is_empty(), "the sea was only suggested");
    assert_eq!(all(&catalog, &wider("puppy", vec![near("puppy", &["dog"])])), [photos[3]]);
}

#[test]
fn an_album_of_near_words_has_the_photos_once_their_words_are_kept() {
    let (mut catalog, photos) =
        with(&[("1.JPG", &["dog", "sea"]), ("2.JPG", &["dog"]), ("3.JPG", &["cat", "sea"])]);
    let filter = wider("the puppy by the sea", vec![near("puppy", &["dog", "cat"])]);
    let shown = all(&catalog, &filter);
    assert_eq!(shown, [photos[0], photos[2]]);
    let only = catalog.only_suggested(&filter).unwrap();
    assert_eq!((only.photos.len(), only.tags), (2, vec!["Dog".into(), "Cat".into(), "Sea".into()]));
    let rule = catalog.search_rule("the puppy by the sea", &filter.near).unwrap().unwrap();
    catalog.keep_found(&filter).unwrap();
    let set = Set::Rule(rule);
    let within = vec![Within { set, undecided: false, archive: VolumeId::new("x") }];
    assert_eq!(all(&catalog, &Filter { within, ..Filter::default() }), shown);
}

#[test]
fn only_a_whole_word_is_certain() {
    let (mut catalog, photos) = with(&[("DSCF1.JPG", &["car"]), ("DSCF2.JPG", &["sea"])]);
    catalog
        .db
        .execute_batch(
            "UPDATE assets SET camera = 'Fujifilm X-T5', lens = 'Sea Lens' WHERE id = 1;",
        )
        .unwrap();
    catalog.set_keyword(&[photos[0]], "Old red-car", true).unwrap();
    let sought = |text: &str| {
        let words = catalog.sought(text).unwrap().into_iter();
        words
            .map(|w| (catalog.has_word(&w.word).unwrap(), w))
            .map(|(known, w)| (w.word, w.is_certain, known))
            .collect::<Vec<_>>()
    };
    let word = |word: &str, certain, known| (word.to_owned(), certain, known);
    assert_eq!(
        sought("The Puppy puppy in May 2019, lens car fujifilm fuji dscf1"),
        [
            word("puppy", false, false),
            word("may", true, false),
            word("2019", true, false),
            word("lens", true, true),
            word("car", false, true),
            word("fujifilm", true, true),
            word("fuji", false, true),
            word("dscf1", true, true),
        ]
    );
    assert!(sought("dog without people").is_empty());
    assert_eq!(catalog.words_of_library().unwrap(), ["car", "old", "red", "sea"]);
}

#[test]
fn near_is_what_is_hardly_farther_than_the_nearest() {
    let near = |search: &str, all: &[(&str, Option<f64>)]| {
        let search: Vec<String> = search.split(' ').map(Into::into).collect();
        let (others, far): (Vec<String>, Vec<_>) =
            all.iter().map(|(other, far)| ((*other).to_owned(), *far)).unzip();
        crate::near_words(&search, &others, &[far]).remove(0)
    };
    let of_puppy = [
        ("rabbit", Some(1.0)),
        ("cat", Some(0.83)),
        ("Puppies", Some(0.3)),
        ("puppy", Some(0.0)),
        ("selfie", None),
        ("dog", Some(0.79)),
        ("wolf", Some(0.88)),
    ];
    assert_eq!(near("puppy", &of_puppy), ["dog", "cat"]);
    assert_eq!(near("puppy dogs", &of_puppy), ["cat", "wolf"]);
    assert_eq!(near("kids", &[("child", Some(0.5)), ("family", Some(0.7))]), ["family"]);
    assert!(near("happy", &[("birthday", Some(1.0))]).is_empty());
    let (search, others) =
        (["puppy", "may", "kitten"].map(String::from), ["cat", "dog"].map(String::from));
    let rows = [vec![Some(0.83), Some(0.79)], vec![], vec![Some(0.5), Some(0.8)]];
    assert_eq!(crate::near_words(&search, &others, &rows), [vec!["dog"], vec![], vec!["cat"]]);
    let many: Vec<_> = ["a1", "b1", "c1", "d1", "e1"].map(|other| (other, Some(0.8))).into();
    assert_eq!(near("x", &many), ["a1", "b1", "c1", "d1"]);
}
