//! The colours of photos (ADR 041).

use crate::browse::kind_bit;
use crate::colours::measure as look_at;
use crate::{Filter, Set, SqliteCatalog, Within, rules};
use folium_domain::{Answer, Colour, Criterion, MediaKind, Rule, VolumeId};
use rusqlite::params;

const TEAL: [u8; 4] = [0, 128, 128, 255];
const MOSS: [u8; 4] = [46, 107, 46, 255];
const WHITE: [u8; 4] = [255; 4];

/// Adds a photo, or a file beside the photo `lead`.
fn add(catalog: &mut SqliteCatalog, name: &str, lead: Option<i64>) -> i64 {
    let kind = kind_bit(MediaKind::of(name));
    let db = &catalog.db;
    db.execute(
        "INSERT INTO captures (captured, kinds, lead_id) VALUES ('2026-01-01T10:00:00', ?1, ?2)",
        params![kind, lead],
    )
    .unwrap();
    let photo = db.last_insert_rowid();
    db.execute(
        "INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES (?1, 1, ?1, ?2, ?3)",
        params![photo, name, kind],
    )
    .unwrap();
    db.execute("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)", params![photo, name])
        .unwrap();
    photo
}

fn add_with_picture(catalog: &mut SqliteCatalog, name: &str) -> i64 {
    let photo = add(catalog, name, None);
    catalog.store_thumbnail(photo, Some(name.as_bytes())).unwrap();
    photo
}

fn pixels(parts: &[([u8; 4], usize)]) -> Option<Vec<u8>> {
    Some(parts.iter().flat_map(|(pixel, count)| pixel.repeat(*count)).collect())
}

fn measure(catalog: &mut SqliteCatalog, pictures: &[(i64, Option<Vec<u8>>)]) {
    let measured: Vec<_> = pictures
        .iter()
        .map(|(file, pixels)| (*file, pixels.as_deref().and_then(|all| look_at(all, 10))))
        .collect();
    catalog.store_colours(&measured).unwrap();
}

fn with(colour: Colour) -> Rule {
    Rule::Is(Criterion::Colour(colour))
}

fn without(colour: Colour) -> Rule {
    Rule::None(vec![with(colour)])
}

fn found(catalog: &SqliteCatalog, rule: Rule) -> Vec<i64> {
    let archive = VolumeId::new("archive");
    let within = vec![Within { set: Set::Rule(rule), undecided: false, archive }];
    let filter = Filter { within, ..Filter::default() };
    let mut found: Vec<_> =
        catalog.page(&filter, None, 100).unwrap().into_iter().map(|e| e.capture).collect();
    found.sort_unstable();
    found
}

fn waiting(catalog: &SqliteCatalog) -> Vec<i64> {
    catalog.pictures_to_measure().unwrap().into_iter().map(|p| p.asset).collect()
}

#[test]
fn a_photo_has_every_colour_that_covers_a_fifth_of_it() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let names = ["both.JPG", "little.JPG", "unknown.JPG", "broken.JPG"];
    let [both, little, unknown, broken] = names.map(|name| add_with_picture(&mut catalog, name));
    assert_eq!(waiting(&catalog), [both, little, unknown, broken]);
    assert_eq!(catalog.pictures_to_measure().unwrap()[0].jpeg, b"both.JPG");
    let measured = [
        (both, pixels(&[(TEAL, 20), (MOSS, 30), (WHITE, 50)])),
        (little, pixels(&[(TEAL, 19), (MOSS, 81)])),
        (broken, None),
    ];
    measure(&mut catalog, &measured);
    assert_eq!(waiting(&catalog), [unknown], "one that cannot be opened is not tried again");
    assert_eq!(catalog.without_colours().unwrap(), 1);
    assert_eq!(found(&catalog, with(Colour::Teal)), [both]);
    assert_eq!(found(&catalog, with(Colour::Moss)), [both, little]);
    assert_eq!(found(&catalog, with(Colour::Blue)), [0_i64; 0]);
    assert_eq!(found(&catalog, without(Colour::Teal)), [little], "nobody knows it of the others");
    let volume = VolumeId::new("archive");
    for (photo, rule, answer) in [
        (both, with(Colour::Teal), Answer::Yes),
        (little, with(Colour::Teal), Answer::No),
        (unknown, with(Colour::Teal), Answer::Unknown),
        (broken, without(Colour::Teal), Answer::Unknown),
    ] {
        assert_eq!(rule.judge(&catalog.facts(photo, &volume).unwrap()), answer, "{photo}");
    }
}

#[test]
fn one_file_of_a_photo_is_enough_and_a_companion_says_nothing() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add_with_picture(&mut catalog, "a.RAF");
    let jpeg = add(&mut catalog, "a.JPG", Some(raw));
    add(&mut catalog, "a.xmp", Some(raw));
    catalog.store_thumbnail(jpeg, Some(b"jpeg")).unwrap();
    measure(&mut catalog, &[(raw, pixels(&[(TEAL, 1)]))]);
    assert_eq!(catalog.without_colours().unwrap(), 0, "the photo is known by one of its files");
    measure(&mut catalog, &[(jpeg, pixels(&[(MOSS, 1)]))]);
    assert_eq!(found(&catalog, with(Colour::Teal)), [raw]);
    assert_eq!(found(&catalog, with(Colour::Moss)), [raw]);
    assert_eq!(found(&catalog, without(Colour::Blue)), [raw]);
}

#[test]
fn the_page_has_every_colour_of_the_library_with_its_best_photo() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let names = ["a.JPG", "b.JPG", "c.JPG", "d.JPG"];
    let [some, most, best, moss] = names.map(|name| add_with_picture(&mut catalog, name));
    let pair = add(&mut catalog, "b.RAF", Some(most));
    let measured = [
        (some, pixels(&[(TEAL, 30), (WHITE, 70)])),
        (most, pixels(&[(TEAL, 90), (WHITE, 10)])),
        (pair, pixels(&[(TEAL, 95), (WHITE, 5)])),
        (moss, pixels(&[(MOSS, 1)])),
    ];
    measure(&mut catalog, &measured);
    let all = Filter::default();
    let told = |catalog: &SqliteCatalog, filter: &Filter| -> Vec<_> {
        let found = catalog.colours(filter).unwrap();
        found.into_iter().map(|f| (f.colour, f.photos, f.capture)).collect()
    };
    assert_eq!(told(&catalog, &all), [(Colour::Moss, 1, moss), (Colour::Teal, 2, most)]);
    measure(&mut catalog, &[(best, pixels(&[(TEAL, 30), (WHITE, 70)]))]);
    catalog.db.execute("UPDATE captures SET rating = 5 WHERE id = ?1", [best]).unwrap();
    assert_eq!(told(&catalog, &all)[1], (Colour::Teal, 3, best), "stars count more");
    catalog.db.execute("UPDATE captures SET rejected = 1 WHERE id = ?1", [best]).unwrap();
    assert_eq!(told(&catalog, &all)[1].2, most);
    let named = Filter { name: Some("a.JPG".into()), ..Filter::default() };
    let narrowed = [(Colour::Moss, 0, moss), (Colour::Teal, 1, some)];
    assert_eq!(told(&catalog, &named), narrowed, "a colour does not vanish from the page");
}

#[test]
fn a_photo_without_any_picture_is_not_waited_for() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let photo = add(&mut catalog, "a.JPG", None);
    assert_eq!(catalog.without_colours().unwrap(), 1, "its picture may still come");
    catalog.store_thumbnail(photo, None).unwrap();
    assert_eq!((catalog.without_colours().unwrap(), waiting(&catalog)), (0, vec![]));
}

#[test]
fn a_better_picture_is_measured_again_only_if_the_first_could_not_be() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let [good, bad] = ["a.JPG", "b.JPG"].map(|name| add_with_picture(&mut catalog, name));
    measure(&mut catalog, &[(good, pixels(&[(TEAL, 1)])), (bad, None)]);
    for photo in [good, bad] {
        catalog.store_thumbnail(photo, Some(b"better")).unwrap();
    }
    assert_eq!(waiting(&catalog), [bad]);
}

#[test]
fn the_window_hears_of_it_once_and_the_catalog_keeps_it() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.sqlite");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let photo = add_with_picture(&mut catalog, "a.JPG");
    let before = catalog.revision();
    measure(&mut catalog, &[(photo, pixels(&[(TEAL, 1)]))]);
    assert_eq!(catalog.revision(), before);
    catalog.release();
    assert_ne!(catalog.revision(), before);
    let rule = Rule::All(vec![with(Colour::Teal), without(Colour::Violet)]);
    let album = catalog.create_smart_album("Lakes", &rule, None).unwrap();
    drop(catalog);
    let catalog = SqliteCatalog::open(&path).unwrap();
    assert_eq!(rules::load(&catalog.db, album).unwrap(), rule);
    assert_eq!(found(&catalog, rule), [photo]);
}

#[test]
fn a_question_about_a_colour_reads_only_its_index() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    for (colour, all) in Colour::ALL.into_iter().zip([true, false].into_iter().cycle()) {
        let name = colour.as_str();
        let mut values = Vec::new();
        let asked = rules::condition(&with(colour), &VolumeId::new("archive"), all, &mut values);
        assert!(values.is_empty());
        let sql = format!("EXPLAIN QUERY PLAN SELECT c.id FROM captures c WHERE {asked}");
        let plan: Vec<String> = catalog.all(&sql, [], |r| r.get(3)).unwrap();
        let index = format!("SCAN a USING COVERING INDEX assets_by_{name}");
        assert_eq!(plan.iter().filter(|step| **step == index).count(), 2, "{plan:?}");
    }
}
