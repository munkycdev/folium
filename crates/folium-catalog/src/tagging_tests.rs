//! Suggested tags (ADR 034).

use crate::browse::kind_bit;
use crate::{Filter, Seen, SqliteCatalog, SuggestedTag, TagLook, TagProgress};
use folium_domain::MediaKind;
use rusqlite::params;
use std::time::Duration;

const NONE: [i64; 0] = [];

/// Adds a photo with one file and a small picture.
pub(crate) fn add(catalog: &mut SqliteCatalog, name: &str, captured: &str) -> i64 {
    let kind = kind_bit(MediaKind::of(name));
    let db = &catalog.db;
    db.execute("INSERT INTO captures (captured, kinds) VALUES (?1, ?2)", params![captured, kind])
        .unwrap();
    let photo = db.last_insert_rowid();
    db.execute(
        "INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES (?1, 1, ?1, ?2, ?3)",
        params![photo, name, kind],
    )
    .unwrap();
    db.execute("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)", params![photo, name])
        .unwrap();
    catalog.store_thumbnail(photo, Some(name.as_bytes())).unwrap();
    photo
}

fn see(catalog: &mut SqliteCatalog, asset: i64, words: &[&str]) {
    let seen = Seen::Words(words.iter().map(ToString::to_string).collect());
    catalog.store_look(&TagLook { asset, model: "m".into(), side: 480, seen }).unwrap();
}

/// A catalog that shows suggestions, with these photos, the latest last.
pub(crate) fn with(photos: &[(&str, &[&str])]) -> (SqliteCatalog, Vec<i64>) {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    catalog.show_suggested_tags(true).unwrap();
    let mut all = Vec::new();
    for (day, (name, words)) in photos.iter().enumerate() {
        let photo = add(&mut catalog, name, &format!("2026-01-{:02}T10:00:00", day + 1));
        see(&mut catalog, photo, words);
        all.push(photo);
    }
    (catalog, all)
}

fn tags(catalog: &SqliteCatalog, photos: &[i64]) -> Vec<String> {
    catalog.suggested_tags(photos).unwrap().into_iter().map(|s| s.tag).collect()
}

pub(crate) fn words(text: &str) -> Filter {
    Filter { name: Some(text.into()), ..Filter::default() }
}

pub(crate) fn found(catalog: &SqliteCatalog, text: &str) -> Vec<i64> {
    catalog.page(&words(text), None, 100).unwrap().into_iter().map(|e| e.capture).collect()
}

pub(crate) fn join(catalog: &SqliteCatalog, lead: i64, other: i64) {
    catalog.db.execute("UPDATE captures SET lead_id = ?1 WHERE id = ?2", [lead, other]).unwrap();
}

#[test]
fn a_suggestion_is_kept_or_refused_and_both_can_be_taken_back() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog", "beach", "palm trees"])]);
    let a = all[0];
    assert_eq!(tags(&catalog, &all), ["Dog", "Beach", "Palm trees"]);
    assert_eq!(catalog.keep_suggested_tag(&all, "Dog").unwrap(), [a]);
    assert_eq!(catalog.keywords(a).unwrap(), ["Dog"]);
    assert_eq!(tags(&catalog, &all), ["Beach", "Palm trees"]);
    // Undo.
    catalog.set_keyword(&[a], "Dog", false).unwrap();
    assert_eq!(tags(&catalog, &all), ["Dog", "Beach", "Palm trees"]);

    assert_eq!(catalog.refuse_suggested_tag(&all, "Palm tree").unwrap(), [a]);
    assert_eq!(catalog.refuse_suggested_tag(&all, "Palm tree").unwrap(), NONE);
    assert_eq!(tags(&catalog, &all), ["Dog", "Beach"]);
    assert_eq!(found(&catalog, "palm"), NONE);
    assert_eq!(catalog.keep_suggested_tag(&all, "Palm trees").unwrap(), NONE);
    // The same answer of the model does not bring it back.
    see(&mut catalog, a, &["palm tree", "sea"]);
    assert_eq!(tags(&catalog, &all), ["Sea"]);
    catalog.forget_tag_answer(&[a], "Palm tree").unwrap();
    assert_eq!(tags(&catalog, &all), ["Palm tree", "Sea"]);
}

#[test]
fn suggestions_use_the_photographers_spelling() {
    let (mut catalog, all) = with(&[("a.JPG", &["trees"]), ("b.JPG", &["tree"])]);
    assert_eq!(tags(&catalog, &all), ["Tree"]);
    let c = add(&mut catalog, "c.JPG", "2026-02-01T10:00:00");
    catalog.set_keyword(&[c], "TREES", true).unwrap();
    assert_eq!(tags(&catalog, &all), ["TREES"]);
    catalog.keep_suggested_tag(&all, "TREES").unwrap();
    assert_eq!(catalog.known_keywords().unwrap(), ["TREES"]);
    assert_eq!(tags(&catalog, &all), Vec::<String>::new());
}

#[test]
fn several_photos_show_what_most_of_them_have() {
    let (mut catalog, all) =
        with(&[("a.JPG", &["dog", "sea"]), ("b.JPG", &["dog", "sky"]), ("c.JPG", &["sea", "dog"])]);
    let said = |tag: &str, photos| SuggestedTag { tag: tag.into(), photos };
    assert_eq!(catalog.suggested_tags(&all).unwrap(), [said("Dog", 3), said("Sea", 2)]);
    assert_eq!(catalog.keep_suggested_tag(&all, "Sea").unwrap(), [all[0], all[2]]);
    assert_eq!(catalog.keywords(all[1]).unwrap(), Vec::<String>::new());
}

#[test]
fn a_search_finds_whole_words_and_otherwise_beginnings() {
    let (mut catalog, all) =
        with(&[("1.JPG", &["cat"]), ("2.JPG", &["cattle"]), ("3.JPG", &["plant", "fire truck"])]);
    let (cat, cattle, truck) = (all[0], all[1], all[2]);
    assert_eq!(found(&catalog, "cat"), [cat]);
    assert_eq!(found(&catalog, "Cats"), [cat]);
    assert_eq!(found(&catalog, "ca"), [cattle, cat]);
    assert_eq!(found(&catalog, "ant"), NONE);
    assert_eq!(found(&catalog, "trucks"), [truck]);
    assert_eq!(found(&catalog, "fire plant"), [truck]);
    catalog.refuse_suggested_tag(&[cat], "cat").unwrap();
    assert_eq!(found(&catalog, "cat"), NONE);
    catalog.show_suggested_tags(false).unwrap();
    assert_eq!(found(&catalog, "cattle"), NONE);
    assert_eq!(tags(&catalog, &[cattle]), Vec::<String>::new());
    catalog.show_suggested_tags(true).unwrap();
    assert_eq!(found(&catalog, "cattle"), [cattle]);
}

#[test]
fn a_search_says_what_an_album_would_not_have_and_can_keep_it() {
    let (mut catalog, all) = with(&[
        ("1.JPG", &["dog", "sea"]),
        ("2.JPG", &["dogs"]),
        ("dog.JPG", &["sea"]),
        ("4.JPG", &["dog"]),
    ]);
    catalog.set_keyword(&[all[3]], "Dog", true).unwrap();
    assert_eq!(catalog.only_suggested(&words("dog")).unwrap().photos, [all[1], all[0]]);
    let kept = catalog.keep_found(&words("dog")).unwrap();
    assert_eq!(kept, [("Dog".to_owned(), vec![all[0], all[1]])]);
    assert_eq!(catalog.only_suggested(&words("dog")).unwrap().photos, NONE);
    assert_eq!(catalog.keywords(all[2]).unwrap(), Vec::<String>::new());
}

#[test]
fn the_latest_photos_come_first_and_each_once() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let old = add(&mut catalog, "old.JPG", "2025-01-01T10:00:00");
    let film = add(&mut catalog, "film.MOV", "2026-01-01T10:00:00");
    let new = add(&mut catalog, "new.JPG", "2026-02-01T10:00:00");
    let gone = add(&mut catalog, "gone.JPG", "2026-03-01T10:00:00");
    catalog.db.execute("UPDATE captures SET departed = 1 WHERE id = ?1", [gone]).unwrap();
    assert_eq!(catalog.tag_progress().unwrap(), TagProgress { seen: 0, waiting: 3 });
    let first = catalog.next_to_see(&[old]).unwrap().unwrap();
    assert_eq!((first.asset, first.jpeg.as_slice()), (old, b"old.JPG".as_slice()));
    see(&mut catalog, old, &[]);
    // A look that failed is asked for again.
    for _ in 0..2 {
        assert_eq!(catalog.next_to_see(&[old]).unwrap().unwrap().asset, new);
    }
    let refused = TagLook { asset: new, model: "m".into(), side: 480, seen: Seen::Refused };
    catalog.store_look(&refused).unwrap();
    assert_eq!(catalog.next_to_see(&[new]).unwrap().unwrap().asset, film);
    see(&mut catalog, film, &["boat"]);
    assert_eq!(catalog.next_to_see(&[]).unwrap(), None);
    assert_eq!(catalog.tag_progress().unwrap(), TagProgress { seen: 3, waiting: 0 });
    // It is back.
    catalog.db.execute("UPDATE captures SET departed = NULL WHERE id = ?1", [gone]).unwrap();
    assert_eq!(catalog.next_to_see(&[]).unwrap().unwrap().asset, gone);
}

#[test]
fn a_picture_that_is_put_off_does_not_hold_up_the_others() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&mut catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&mut catalog, "b.JPG", "2026-01-02T10:00:00");
    let next = |catalog: &mut SqliteCatalog, visible: &[i64]| {
        catalog.next_to_see(visible).unwrap().map(|p| p.asset)
    };
    assert_eq!(next(&mut catalog, &[]), Some(b));
    catalog.put_off_look(b, Duration::from_secs(60)).unwrap();
    assert_eq!(next(&mut catalog, &[b]), Some(a));
    see(&mut catalog, a, &["dog"]);
    assert_eq!(next(&mut catalog, &[b]), None);
    // It has another turn.
    catalog.put_off_look(b, Duration::ZERO).unwrap();
    assert_eq!(next(&mut catalog, &[]), Some(b));
    assert_eq!(catalog.tag_progress().unwrap(), TagProgress { seen: 1, waiting: 1 });
}

#[test]
fn a_pair_is_one_photo_and_each_file_keeps_its_own_words() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog"])]);
    let (jpeg, raw) = (all[0], add(&mut catalog, "a.RAF", "2026-01-01T10:00:00"));
    join(&catalog, raw, jpeg);
    assert_eq!(catalog.tag_progress().unwrap(), TagProgress { seen: 1, waiting: 0 });
    assert_eq!(tags(&catalog, &[raw]), ["Dog"]);
    assert_eq!(tags(&catalog, &[jpeg]), ["Dog"]);
    assert_eq!(found(&catalog, "dog"), [raw]);
    catalog.refuse_suggested_tag(&[raw], "Dog").unwrap();
    catalog.db.execute("UPDATE captures SET lead_id = NULL WHERE id = ?1", [jpeg]).unwrap();
    assert_eq!(tags(&catalog, &[jpeg]), Vec::<String>::new(), "a no goes to both");
    assert_eq!(catalog.next_to_see(&[]).unwrap().unwrap().asset, raw);
}

#[test]
fn a_new_version_takes_over_what_was_refused() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog", "sea"]), ("a2.JPG", &["dog", "sea"])]);
    let (old, new) = (all[0], all[1]);
    catalog.refuse_suggested_tag(&[old], "dog").unwrap();
    catalog.refuse_suggested_tag(&[old, new], "sea").unwrap();
    catalog.db.execute("UPDATE tag_answers SET changed_at = 100", []).unwrap();
    catalog.forget_tag_answer(&[new], "sea").unwrap();
    super::tagging::hand_on(&catalog.db, old, new, None).unwrap();
    assert_eq!(tags(&catalog, &[new]), ["Sea"], "the later word counts");
}

#[test]
fn the_words_are_there_after_a_restart_and_not_for_other_bytes() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.sqlite");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    catalog.show_suggested_tags(true).unwrap();
    let a = add(&mut catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&mut catalog, "b.JPG", "2026-01-02T10:00:00");
    let before = catalog.revision();
    see(&mut catalog, a, &["old man", "dog", "green"]);
    see(&mut catalog, b, &["dog"]);
    assert_eq!(catalog.revision(), before, "the window hears of it later");
    catalog.release();
    assert_ne!(catalog.revision(), before);
    let kept: String =
        catalog.db.query_row("SELECT words FROM thumbnails.looks", [], |r| r.get(0)).unwrap();
    assert_eq!(kept, "person\ndog\ngreen");
    catalog.db.execute("UPDATE assets SET sha256 = 'x' WHERE id = ?1", [b]).unwrap();
    drop(catalog);
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    catalog.show_suggested_tags(true).unwrap();
    assert_eq!(tags(&catalog, &[a]), ["Person", "Dog"]);
    assert_eq!(found(&catalog, "dog"), [a]);
    assert_eq!(catalog.tag_progress().unwrap().seen, 1);
    // Recovery points hold what was said and not what the model said.
    catalog.refuse_suggested_tag(&[a], "dog").unwrap();
    let point = catalog.save_recovery_point(folder.path()).unwrap();
    let mut restored =
        SqliteCatalog::restore(&point.path, &folder.path().join("new.sqlite")).unwrap();
    restored.show_suggested_tags(true).unwrap();
    see(&mut restored, a, &["dog", "sea"]);
    assert_eq!(tags(&restored, &[a]), ["Sea"]);
}

#[test]
fn a_keyword_that_was_taken_off_is_told_apart_from_a_refusal() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog", "sea"])]);
    assert_eq!(catalog.refuse_suggested_tag(&all, "Dog").unwrap(), all);
    for name in ["Dog", "Sea"] {
        catalog.set_keyword(&all, name, true).unwrap();
    }
    // It was refused already, so taking this back must not take that back.
    let dog = catalog.take_off_keyword(&all, "Dog").unwrap();
    assert_eq!(dog, crate::TookOff { photos: all.clone(), answered: NONE.to_vec() });
    let sea = catalog.take_off_keyword(&all, "Sea").unwrap();
    assert_eq!(sea, crate::TookOff { photos: all.clone(), answered: all.clone() });
    assert_eq!(catalog.keywords(all[0]).unwrap(), Vec::<String>::new());
    assert_eq!(tags(&catalog, &all), Vec::<String>::new());
    let answers: String = catalog
        .db
        .query_row("SELECT group_concat(answer) FROM tag_answers", [], |r| r.get(0))
        .unwrap();
    assert_eq!(answers, "no,off");
    catalog.forget_tag_answer(&sea.answered, "sea").unwrap();
    assert_eq!(tags(&catalog, &all), ["Sea"]);
}

#[test]
fn a_keyword_comes_off_together_with_its_suggestion_or_not_at_all() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog"])]);
    catalog.keep_suggested_tag(&all, "Dog").unwrap();
    catalog
        .db
        .execute_batch(
            "CREATE TEMP TRIGGER full BEFORE INSERT ON tag_answers
             BEGIN SELECT RAISE(ABORT, 'full'); END;",
        )
        .unwrap();
    catalog.take_off_keyword(&all, "Dog").unwrap_err();
    assert_eq!(catalog.keywords(all[0]).unwrap(), ["Dog"]);
}

#[test]
fn taking_back_leaves_what_the_other_file_of_a_pair_said_before() {
    let (mut catalog, all) = with(&[("a.JPG", &["dog"]), ("a.RAF", &["dog"])]);
    let (jpeg, raw) = (all[0], all[1]);
    catalog.refuse_suggested_tag(&[jpeg], "Dog").unwrap();
    join(&catalog, raw, jpeg);
    catalog.set_keyword(&[raw], "Dog", true).unwrap();
    let off = catalog.take_off_keyword(&[raw], "Dog").unwrap();
    assert_eq!((&off.photos, &off.answered), (&vec![raw], &vec![raw]));
    catalog.forget_tag_answer(&off.answered, "Dog").unwrap();
    assert_eq!(tags(&catalog, &[raw]), Vec::<String>::new(), "the JPEG said no before");
}

#[test]
fn a_photo_that_has_the_keyword_in_another_spelling_is_left_alone() {
    let (mut catalog, all) =
        with(&[("1.JPG", &["tree"]), ("2.JPG", &["tree"]), ("3.JPG", &["tree"])]);
    catalog.set_keyword(&[all[2]], "trees", true).unwrap();
    assert_eq!(catalog.suggested_tags(&all).unwrap()[0].photos, 2);
    assert_eq!(catalog.keep_suggested_tag(&all, "Tree").unwrap(), all[..2]);
    assert_eq!(catalog.keywords(all[2]).unwrap(), ["trees"]);
}

#[test]
fn a_search_in_the_plural_leads_to_an_album_that_has_the_photos() {
    for keeps_first in [true, false] {
        let (mut catalog, all) = with(&[("1.JPG", &["dog"]), ("2.JPG", &["cat"])]);
        assert_eq!(found(&catalog, "dogs"), [all[0]]);
        let only = catalog.only_suggested(&words("dogs")).unwrap();
        assert_eq!((only.photos, only.tags), (vec![all[0]], vec!["Dog".to_owned()]));
        if keeps_first {
            catalog.keep_found(&words("dogs")).unwrap();
            assert_eq!(catalog.only_suggested(&words("dogs")).unwrap().photos, NONE);
        }
        let rule = catalog.search_rule("dogs", &[]).unwrap().unwrap();
        // The album waits for a keyword that comes later.
        catalog.keep_suggested_tag(&[all[0]], "Dog").unwrap();
        let filter = Filter {
            within: vec![crate::Within {
                set: crate::Set::Rule(rule),
                undecided: false,
                archive: folium_domain::VolumeId::new("x"),
            }],
            ..Filter::default()
        };
        let album: Vec<i64> =
            catalog.page(&filter, None, 9).unwrap().into_iter().map(|e| e.capture).collect();
        assert_eq!(album, [all[0]]);
    }
}

#[test]
fn an_album_has_what_is_kept_later_whatever_the_search_and_the_number() {
    for (text, before, later, chip) in [
        ("mount", "mountain", "sea", "Mountain"),
        ("palm", "palm trees", "palm tree", "Palm trees"),
    ] {
        let (mut catalog, all) = with(&[("1.JPG", &[before]), ("2.JPG", &[])]);
        let rule = catalog.search_rule(text, &[]).unwrap().unwrap();
        let album = catalog.create_smart_album("Later", &rule, None).unwrap();
        see(&mut catalog, all[1], &[later]);
        assert_eq!(tags(&catalog, &[all[0]]), [chip]);
        catalog.keep_suggested_tag(&[all[0]], chip).unwrap();
        let archive = folium_domain::VolumeId::new("x");
        assert_eq!(
            catalog.judge(album, all[0], &archive).unwrap(),
            folium_domain::Answer::Yes,
            "{text}"
        );
    }
}

#[test]
fn a_kept_child_is_found_by_kids_without_suggestions() {
    let (mut catalog, all) = with(&[("1.JPG", &["baby"])]);
    catalog.keep_found(&words("kids")).unwrap();
    catalog.show_suggested_tags(false).unwrap();
    assert_eq!(found(&catalog, "kids"), [all[0]]);
}

#[test]
fn what_is_kept_says_its_names_first() {
    let (mut catalog, all) =
        with(&[("1.JPG", &["cat"]), ("2.JPG", &["castle", "dog"]), ("3.JPG", &["cattle", "cat"])]);
    catalog.refuse_suggested_tag(&[all[1]], "castle").unwrap();
    let only = catalog.only_suggested(&words("ca")).unwrap();
    assert_eq!((only.photos.len(), only.tags), (2, vec!["Cat".into(), "Cattle".into()]));
}

#[test]
fn a_failed_write_gives_no_tag_to_another_photo() {
    let (mut catalog, all) = with(&[("1.JPG", &["sea"]), ("2.JPG", &[])]);
    catalog
        .db
        .execute_batch(
            "CREATE TEMP TRIGGER full BEFORE INSERT ON temp.tagged WHEN NEW.at = 1
             BEGIN SELECT RAISE(ABORT, 'full'); END;",
        )
        .unwrap();
    let seen = Seen::Words(vec!["dog".into(), "house".into()]);
    let look = TagLook { asset: all[1], model: "m".into(), side: 480, seen };
    catalog.store_look(&look).unwrap_err();
    see(&mut catalog, all[1], &["cat"]);
    assert_eq!(tags(&catalog, &[all[1]]), ["Cat"]);
    assert_eq!(tags(&catalog, &[all[0]]), ["Sea"]);
    assert_eq!(found(&catalog, "dog"), NONE);
}

#[test]
fn many_answers_slow_nothing_down() {
    let (mut catalog, mut all) = with(&[]);
    for n in 0..1500 {
        all.push(add(&mut catalog, &format!("{n}.JPG"), "2026-01-01T10:00:00"));
    }
    catalog.set_keyword(&all, "dog", true).unwrap();
    let start = std::time::Instant::now();
    assert_eq!(catalog.take_off_keyword(&all, "dog").unwrap().answered.len(), 1500);
    see(&mut catalog, all[0], &["cat"]);
    assert_eq!(found(&catalog, "cat"), [all[0]]);
    // It was 1,500 times as many steps before. This machine needs 0.1 s.
    assert!(start.elapsed() < Duration::from_secs(3), "{:?}", start.elapsed());
}
