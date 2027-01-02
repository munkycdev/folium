//! People by name (ADR 045).

use crate::tagging_tests::{add, join};
use crate::{FaceLook, FaceProgress, Filter, FoundFace, NewName, SeenFace, SqliteCatalog};
use folium_domain::{FacePlace, FaceWord, PictureShape};
use std::time::{Duration, Instant};

const SHAPE: PictureShape = PictureShape { width: 480, height: 320 };
const LARGE: PictureShape = PictureShape { width: 2560, height: 1707 };
const NOBODY: [(i64, bool); 0] = [];

fn at(x: u32) -> FacePlace {
    FacePlace::new(x, 1000, 1000, 2000).unwrap()
}

fn seen(photo: i64, x: u32) -> SeenFace {
    SeenFace { photo, file: photo, face: Some((SHAPE, at(x))) }
}

fn name(name: &str) -> NewName {
    NewName { name: name.into(), apart: String::new() }
}

/// Faces at these places, with numbers made of the file and the place.
fn look(catalog: &mut SqliteCatalog, asset: i64, faces: &[u32]) {
    let faces =
        faces.iter().map(|x| FoundFace { number: format!("{asset}-{x}"), place: at(*x) }).collect();
    catalog.store_faces(&FaceLook { asset, is_large: false, shape: SHAPE, faces }).unwrap();
}

fn group(catalog: &mut SqliteCatalog, groups: &[(&str, &[(i64, u32)])]) {
    let all: Vec<(String, Option<String>)> = groups
        .iter()
        .flat_map(|(group, faces)| {
            faces.iter().map(|(asset, x)| (format!("{asset}-{x}"), Some((*group).to_owned())))
        })
        .collect();
    catalog.store_face_groups(&all).unwrap();
}

/// A catalog with so many photos on days of their own, each with a face on the left that macOS holds for one person.
fn with(photos: u32) -> (SqliteCatalog, Vec<i64>) {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    catalog.suggest_people(true);
    catalog.set_face_mark("m1").unwrap();
    let all: Vec<i64> = (1..=photos)
        .map(|day| add(&mut catalog, &format!("{day}.JPG"), &format!("2026-01-{day:02}T10:00:00")))
        .collect();
    all.iter().for_each(|photo| look(&mut catalog, *photo, &[1000]));
    let faces: Vec<(i64, u32)> = all.iter().map(|photo| (*photo, 1000)).collect();
    group(&mut catalog, &[("g1", &faces)]);
    (catalog, all)
}

fn is(catalog: &mut SqliteCatalog, person: i64, photo: i64) -> i64 {
    catalog.answer_faces(&[(seen(photo, 1000), FaceWord::Is(person))]).unwrap()
}

#[test]
fn a_group_is_asked_about_and_then_suggests_who_it_is() {
    let (mut catalog, all) = with(5);
    let questions = catalog.face_questions(10, 3).unwrap();
    assert_eq!(questions.len(), 1);
    assert_eq!((questions[0].faces, questions[0].photos), (5, 5));
    assert!(questions[0].about.is_empty());
    assert_eq!(questions[0].shown, [seen(all[0], 1000), seen(all[1], 1000), seen(all[3], 1000)]);

    let anna = catalog.add_person(&name(" Anna ")).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap(), NOBODY);
    let click = catalog
        .answer_faces(&[
            (seen(all[0], 1000), FaceWord::Is(anna)),
            (seen(all[1], 1000), FaceWord::IsNot(anna)),
        ])
        .unwrap();
    let now = [(all[4], false), (all[3], false), (all[2], false), (all[0], true)];
    assert_eq!(catalog.photos_with(anna).unwrap(), now);
    assert!(catalog.face_questions(10, 3).unwrap().is_empty());
    let people = catalog.people().unwrap();
    assert_eq!((people[0].name.name.as_str(), people[0].photos, people[0].maybe), ("Anna", 1, 3));
    assert_eq!(people[0].cover, Some(seen(all[0], 1000)));
    assert_eq!(catalog.maybe_faces(anna, 2).unwrap(), [seen(all[4], 1000), seen(all[3], 1000)]);

    // Suggestions off.
    catalog.suggest_people(false);
    assert_eq!(catalog.photos_with(anna).unwrap(), [(all[0], true)]);
    catalog.suggest_people(true);

    // Undo and redo.
    catalog.take_back_faces(click, true).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap(), NOBODY);
    assert_eq!(catalog.face_questions(10, 3).unwrap(), questions);
    catalog.take_back_faces(click, false).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap(), now);
}

#[test]
fn a_group_of_several_people_suggests_nobody_and_is_asked_about() {
    let (mut catalog, all) = with(6);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    let tom = catalog.add_person(&name("Tom")).unwrap();
    is(&mut catalog, anna, all[0]);
    let click = is(&mut catalog, tom, all[1]);
    assert_eq!(catalog.photos_with(anna).unwrap(), [(all[0], true)]);
    let questions = catalog.face_questions(10, 12).unwrap();
    assert_eq!((questions[0].about.clone(), questions[0].faces), (vec![anna, tom], 4));
    catalog.take_back_faces(click, true).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap().len(), 6);

    // Three were not Anna, and only one was.
    for photo in &all[1..4] {
        catalog.answer_faces(&[(seen(*photo, 1000), FaceWord::IsNot(anna))]).unwrap();
    }
    assert_eq!(catalog.photos_with(anna).unwrap(), [(all[0], true)]);
    assert_eq!(catalog.face_questions(10, 12).unwrap()[0].faces, 5);
}

#[test]
fn a_stranger_is_left_alone() {
    let (mut catalog, all) = with(5);
    let click = catalog.answer_faces(&[(seen(all[0], 1000), FaceWord::LeftOut)]).unwrap();
    assert!(catalog.face_questions(10, 12).unwrap().is_empty());
    catalog.take_back_faces(click, true).unwrap();
    assert_eq!(catalog.face_questions(10, 12).unwrap().len(), 1);
}

#[test]
fn a_burst_is_one_moment() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    catalog.suggest_people(true);
    catalog.set_face_mark("m1").unwrap();
    let all: Vec<i64> = (10..20)
        .map(|second| {
            add(&mut catalog, &format!("{second}.JPG"), &format!("2026-01-01T10:00:{second}"))
        })
        .collect();
    all.iter().for_each(|photo| look(&mut catalog, *photo, &[1000]));
    let faces: Vec<(i64, u32)> = all.iter().map(|photo| (*photo, 1000)).collect();
    group(&mut catalog, &[("g1", &faces)]);
    assert!(catalog.face_questions(10, 12).unwrap().is_empty());
}

#[test]
fn nobody_is_suggested_twice_in_a_photo() {
    let (mut catalog, all) = with(3);
    look(&mut catalog, all[0], &[1000, 5000]);
    group(
        &mut catalog,
        &[("g1", &[(all[0], 1000), (all[0], 5000), (all[1], 1000), (all[2], 1000)])],
    );
    let anna = catalog.add_person(&name("Anna")).unwrap();
    is(&mut catalog, anna, all[0]);
    let faces = catalog.people_in(all[0]).unwrap().faces;
    assert_eq!((faces[0].person, faces[1].person, faces[1].maybe), (Some(anna), None, None));
    assert_eq!(catalog.people_in(all[1]).unwrap().faces[0].maybe, Some(anna));
}

#[test]
fn answers_outlive_new_groups_larger_pictures_and_an_emptied_collection() {
    let (mut catalog, all) = with(4);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    is(&mut catalog, anna, all[0]);
    // The large picture comes, and the face has another number and no group of its own yet.
    let face =
        FoundFace { number: "new".into(), place: FacePlace::new(1040, 1010, 980, 2010).unwrap() };
    let new = FaceLook { asset: all[1], is_large: true, shape: LARGE, faces: vec![face.clone()] };
    catalog.store_faces(&new).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap().len(), 4, "it keeps its old group");
    catalog.store_faces(&FaceLook { asset: all[0], ..new }).unwrap();
    assert_eq!(catalog.people_in(all[0]).unwrap().faces[0].person, Some(anna));
    // macOS groups anew.
    group(&mut catalog, &[("g7", &[(all[2], 1000)]), ("g8", &[(all[3], 1000)])]);
    assert_eq!(catalog.photos_with(anna).unwrap(), [(all[0], true)]);
    // Its collection is gone. The places are still known, but the groups are not.
    catalog.set_face_mark("m2").unwrap();
    assert_eq!(catalog.people_in(all[0]).unwrap().faces[0].person, Some(anna));
    assert_eq!(catalog.face_progress().unwrap(), FaceProgress { seen: 0, waiting: 4 });
    assert_eq!(catalog.next_for_faces(&[]).unwrap().unwrap().asset, all[3]);
}

#[test]
fn a_picture_is_looked_at_once_and_again_when_it_is_large() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    assert!(catalog.next_for_faces(&[]).is_err(), "nobody has said where the faces are kept");
    catalog.set_face_mark("m1").unwrap();
    let a = add(&mut catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&mut catalog, "b.JPG", "2026-01-02T10:00:00");
    // A video has a picture too.
    let film = add(&mut catalog, "c.MOV", "2026-01-03T10:00:00");
    let next = |catalog: &mut SqliteCatalog, visible: &[i64]| {
        catalog.next_for_faces(visible).unwrap().map(|next| (next.asset, next.is_large))
    };
    assert_eq!(next(&mut catalog, &[a]), Some((a, false)));
    assert_eq!(next(&mut catalog, &[]), Some((film, false)));
    look(&mut catalog, film, &[]);
    assert_eq!(next(&mut catalog, &[]), Some((b, false)));
    look(&mut catalog, b, &[]);
    assert!(!catalog.should_group_faces(true).unwrap(), "there was no face");
    assert_eq!(next(&mut catalog, &[b]), Some((a, false)));
    catalog.put_off_faces(a, Duration::from_secs(60)).unwrap();
    assert_eq!(next(&mut catalog, &[a, b]), None);
    catalog.store_preview(b, Some(b"large")).unwrap();
    assert_eq!(next(&mut catalog, &[]), Some((b, true)));
    let faces = vec![FoundFace { number: "1".into(), place: at(0) }];
    catalog.store_faces(&FaceLook { asset: b, is_large: true, shape: LARGE, faces }).unwrap();
    assert_eq!(next(&mut catalog, &[]), None);
    assert!(!catalog.should_group_faces(false).unwrap());
    assert!(catalog.should_group_faces(true).unwrap());
    catalog.store_face_groups(&[("1".into(), None)]).unwrap();
    assert!(!catalog.should_group_faces(true).unwrap());
}

#[test]
fn a_raw_and_its_jpeg_share_an_answer_and_keep_it_apart() {
    let (mut catalog, all) = with(3);
    let raw = add(&mut catalog, "1.ARW", "2026-01-01T10:00:00");
    join(&catalog, raw, all[0]);
    look(&mut catalog, raw, &[1000]);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    let shown = catalog.people_in(raw).unwrap().faces[0].seen;
    assert_eq!(
        (shown.photo, shown.file),
        (raw, all[0]),
        "the picture of the JPEG is the one that is seen"
    );
    let click = catalog.answer_faces(&[(shown, FaceWord::Is(anna))]).unwrap();
    assert_eq!(catalog.people_in(raw).unwrap().faces[0].person, Some(anna));
    assert_eq!(catalog.people_in(raw).unwrap().faces.len(), 1, "and not once more without a face");
    // They are separated.
    catalog.db.execute("UPDATE captures SET lead_id = NULL WHERE id = ?1", [all[0]]).unwrap();
    assert_eq!(catalog.people_in(all[0]).unwrap().faces[0].person, Some(anna));
    let alone = catalog.people_in(raw).unwrap().faces;
    assert_eq!((alone[0].person, alone[1].person, alone[1].seen.face), (None, Some(anna), None));
    // Undo takes it off both.
    catalog.take_back_faces(click, true).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap(), NOBODY);
}

#[test]
fn a_newer_version_asks_and_follows_what_is_taken_back() {
    let (mut catalog, all) = with(2);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    let click = is(&mut catalog, anna, all[0]);
    group(&mut catalog, &[]);
    for _ in 0..2 {
        super::people::hand_on(&catalog.db, all[0], all[1], None).unwrap();
    }
    let rows: i64 =
        catalog.db.query_row("SELECT count(*) FROM face_answers_beside", [], |r| r.get(0)).unwrap();
    assert_eq!(rows, 1);
    let face = catalog.people_in(all[1]).unwrap().faces[0];
    assert_eq!((face.person, face.maybe), (None, Some(anna)));
    catalog.take_back_faces(click, true).unwrap();
    assert_eq!(catalog.people_in(all[1]).unwrap().faces[0].maybe, None);
    catalog.take_back_faces(click, false).unwrap();
    // A word about the newer one counts more, also if the source is read again.
    catalog.answer_faces(&[(seen(all[1], 1000), FaceWord::IsNot(anna))]).unwrap();
    super::people::hand_on(&catalog.db, all[0], all[1], None).unwrap();
    assert_eq!(catalog.people_in(all[1]).unwrap().faces[0].maybe, None);
    // What was said after the earlier one had gone its own way is not handed on.
    catalog.db.execute("UPDATE captures SET captured = captured", []).unwrap();
    super::people::hand_on(&catalog.db, all[1], all[0], Some(0)).unwrap();
    assert_eq!(catalog.people_in(all[0]).unwrap().faces[0].person, Some(anna));
}

#[test]
fn somebody_without_a_face_can_be_taken_out_of_a_photo() {
    let (mut catalog, all) = with(4);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    is(&mut catalog, anna, all[0]);
    look(&mut catalog, all[0], &[]);
    let found = catalog.people_in(all[0]).unwrap();
    assert!(found.is_looked_at);
    let whole = found.faces[0].seen;
    assert_eq!((found.faces.len(), whole.face, found.faces[0].person), (1, None, Some(anna)));
    catalog.answer_faces(&[(whole, FaceWord::IsNot(anna))]).unwrap();
    assert!(catalog.people_in(all[0]).unwrap().faces.is_empty());
    look(&mut catalog, all[0], &[1000]);
    assert_eq!(catalog.people_in(all[0]).unwrap().faces[0].person, None);
}

#[test]
fn two_of_one_name_are_joined_and_parted() {
    let (mut catalog, all) = with(4);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    let other = catalog.add_person(&NewName { name: "Anna".into(), apart: "aunt".into() }).unwrap();
    let third = catalog.add_person(&name("Annie")).unwrap();
    group(&mut catalog, &[]);
    is(&mut catalog, anna, all[0]);
    is(&mut catalog, other, all[1]);
    is(&mut catalog, third, all[2]);
    let parted = catalog.join_people(other, anna).unwrap();
    assert_eq!(parted, other);
    assert_eq!(catalog.photos_with(anna).unwrap(), [(all[1], true), (all[0], true)]);
    assert!(catalog.join_people(anna, other).is_err(), "no circle");
    catalog.join_people(other, third).unwrap();
    assert_eq!(catalog.people().unwrap().len(), 1);
    assert_eq!(catalog.photos_with(third).unwrap().len(), 3);
    catalog.part_people(anna).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap().len(), 2);
    catalog.part_people(other).unwrap();
    assert_eq!(catalog.photos_with(other).unwrap(), [(all[1], true)]);
    assert_eq!(catalog.people().unwrap().len(), 3);
}

#[test]
fn a_name_is_taken_off_and_comes_back() {
    let (mut catalog, all) = with(4);
    let anna = catalog.add_person(&name("Anna")).unwrap();
    is(&mut catalog, anna, all[0]);
    catalog.take_person_off(anna, true).unwrap();
    assert!(catalog.people().unwrap().is_empty());
    assert_eq!(catalog.photos_with(anna).unwrap(), NOBODY);
    assert!(catalog.face_questions(10, 12).unwrap().is_empty(), "that would ask again");
    catalog.take_person_off(anna, false).unwrap();
    assert_eq!(catalog.photos_with(anna).unwrap().len(), 4);
    let before = catalog.rename_person(anna, &name("Anne")).unwrap();
    assert_eq!(before, name("Anna"));
    assert_eq!(catalog.people().unwrap()[0].name, name("Anne"));
    assert!(catalog.rename_person(anna, &name("  ")).is_err());
}

#[test]
fn an_erased_name_is_in_no_file_of_the_catalog() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.sqlite");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let mut people = Vec::new();
    for index in 0..60 {
        people.push(catalog.add_person(&name(&format!("Zebulon{index} Quagmire"))).unwrap());
    }
    for person in &people {
        catalog
            .rename_person(*person, &name(&format!("Wilhelmina{person} Ottoline Quagmire")))
            .unwrap();
    }
    for pair in people.windows(2) {
        catalog.join_people(pair[0], pair[1]).unwrap();
    }
    catalog.erase_person(people[7]).unwrap();
    let holds = |text: &str| {
        std::fs::read_dir(folder.path()).unwrap().any(|file| {
            let bytes = std::fs::read(file.unwrap().path()).unwrap();
            bytes.windows(text.len()).any(|part| part == text.as_bytes())
        })
    };
    assert!(holds("history is kept"), "the search finds what is there");
    assert!(!holds("Quagmire") && !holds("Ottoline"));
    assert!(catalog.rename_person(people[0], &name("Zebulon")).is_err());
    let back = catalog.db.execute("UPDATE people SET name = 'Zebulon' WHERE id = 1", []);
    assert!(back.is_err());
    assert!(catalog.people().unwrap().is_empty());
}

#[test]
fn answers_survive_a_new_start_and_are_never_changed() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.sqlite");
    let (a, anna) = {
        let mut catalog = SqliteCatalog::open(&path).unwrap();
        catalog.set_face_mark("m1").unwrap();
        let a = add(&mut catalog, "a.JPG", "2026-01-01T10:00:00");
        look(&mut catalog, a, &[1000]);
        let anna = catalog.add_person(&name("Anna")).unwrap();
        is(&mut catalog, anna, a);
        (a, anna)
    };
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let before = catalog.revision();
    assert_eq!(catalog.photos_with(anna).unwrap(), [(a, true)]);
    assert_eq!(catalog.revision(), before, "working it out changes nothing in the library");
    let change = "UPDATE face_answers SET answer = 'is not'";
    assert!(catalog.db.execute(change, []).is_err());
    catalog.set_face_mark("m1").unwrap();
    assert_eq!(catalog.next_for_faces(&[]).unwrap(), None);
}

/// Run by hand: `cargo test --release -p folium-catalog a_large_library_of_faces -- --ignored --nocapture`.
#[test]
#[ignore = "takes a minute, and measures"]
fn a_large_library_of_faces() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    catalog.suggest_people(true);
    catalog.set_face_mark("m1").unwrap();
    let photos = 100_000;
    catalog
        .db
        .execute_batch(&format!(
            "CREATE TEMP TABLE numbers AS WITH RECURSIVE n(value) AS (SELECT 1 UNION ALL SELECT value + 1 FROM n WHERE value < {photos})
                 SELECT value FROM n;
             INSERT INTO captures (id, captured, kinds) SELECT value, strftime('%Y-%m-%dT%H:%M:%S', 1000000000 + value * 5000, 'unixepoch'), 1
                 FROM temp.numbers;
             INSERT INTO assets (id, sha256, size, capture_id, photo_id, name, kind, thumbnail)
                 SELECT value, value, 1, value, value, value || '.JPG', 1, 1 FROM temp.numbers;
             INSERT INTO thumbnails.face_looks (asset_id, sha256, mark, is_large, wide, high, grouped, faces)
                 SELECT value, value, 'm1', 1, 480, 320, 1, 'f' || value || ' g' || (value % 400) || ' 1000 1000 1000 2000'
                 FROM temp.numbers;"
        ))
        .unwrap();
    let timed = |what: &str, work: &mut dyn FnMut()| {
        let start = Instant::now();
        work();
        println!("{what}: {:?}", start.elapsed());
    };
    timed("everything", &mut || assert_eq!(catalog.face_questions(1000, 12).unwrap().len(), 400));
    timed("all questions again", &mut || _ = catalog.face_questions(1000, 12).unwrap());
    let anna = catalog.add_person(&name("Anna")).unwrap();
    timed("after a new person", &mut || _ = catalog.people().unwrap());
    timed("a click", &mut || _ = is(&mut catalog, anna, 1));
    timed("and what follows", &mut || assert_eq!(catalog.photos_with(anna).unwrap().len(), 250));
    timed("one photo", &mut || _ = catalog.people_in(5).unwrap());
}

#[test]
fn a_view_of_a_person_has_the_confirmed_photos_alone() {
    let (mut catalog, all) = with(4);
    let (anna, other) =
        (catalog.add_person(&name("Anna")).unwrap(), catalog.add_person(&name("Annie")).unwrap());
    is(&mut catalog, anna, all[0]);
    let found = |catalog: &SqliteCatalog, person| {
        catalog.count_files(&Filter { person: Some(person), ..Filter::default() }).unwrap()
    };
    assert_eq!((found(&catalog, anna), found(&catalog, other)), (1, 0));
    // Whoever is joined is found under both numbers, so that a view that is open stays right.
    let parted = catalog.join_people(anna, other).unwrap();
    assert_eq!((found(&catalog, anna), found(&catalog, other)), (1, 1));
    assert_eq!(catalog.people().unwrap()[0].joined, [(anna, name("Anna"))]);
    catalog.part_people(parted).unwrap();
    assert_eq!((found(&catalog, anna), found(&catalog, other)), (1, 0));
    catalog.take_person_off(anna, true).unwrap();
    assert_eq!(catalog.people_off().unwrap(), [(anna, name("Anna"))]);
    catalog.erase_person(anna).unwrap();
    assert_eq!((found(&catalog, anna), catalog.people_off().unwrap().len()), (0, 0));
}

#[test]
fn a_title_for_guests_is_checked_for_names() {
    let (mut catalog, _) = with(1);
    catalog.add_person(&name("Anna Lee")).unwrap();
    let tom = catalog.add_person(&name("Tom")).unwrap();
    let has = |text: &str| catalog.names_somebody(text).unwrap();
    assert!(has("With ANNA lee, 2026") && has("Tom's boat") && has("Toms boat") && has("tom"));
    assert!(!has("Anna") && !has("Tomorrow") && !has("Atoms") && !has(""));
    catalog.erase_person(tom).unwrap();
    assert!(!catalog.names_somebody("Tom").unwrap());
}

#[test]
fn a_search_finds_people_by_name() {
    let (mut catalog, all) = with(4);
    let found = |catalog: &SqliteCatalog, text: &str| {
        catalog.count_files(&Filter { name: Some(text.into()), ..Filter::default() }).unwrap()
    };
    let sought = |catalog: &SqliteCatalog, text: &str| {
        catalog.people_sought(&Filter { name: Some(text.into()), ..Filter::default() }).unwrap()
    };
    let anna = catalog.add_person(&name("Anna Lee")).unwrap();
    is(&mut catalog, anna, all[0]);
    assert_eq!((found(&catalog, "anna"), found(&catalog, "LEE an")), (4, 4));
    assert_eq!(found(&catalog, "nna"), 0, "a name is found by how its words begin");
    assert_eq!(sought(&catalog, "anna lee"), (vec![anna], 3));
    assert_eq!(sought(&catalog, "a"), (vec![], 0));
    assert!(catalog.sought("anna").unwrap()[0].is_certain, "no near word takes its place");
    catalog.suggest_people(false);
    assert_eq!((found(&catalog, "anna"), sought(&catalog, "anna")), (1, (vec![anna], 0)));
    let annie = catalog.add_person(&name("Annie")).unwrap();
    catalog.join_people(annie, anna).unwrap();
    assert_eq!(sought(&catalog, "annie"), (vec![anna], 0));
    assert_eq!(found(&catalog, "annie"), 1);
    catalog.take_person_off(anna, true).unwrap();
    assert_eq!((found(&catalog, "anna"), found(&catalog, "annie")), (0, 0));
}
