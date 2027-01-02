//! Edits of a photo, as the catalog keeps them. The words of the engine are made up here.

use crate::{Edit, Filter, NewEdit, SqliteCatalog, Stroke};
use folium_domain::ContentDigest;
use rusqlite::params;
use std::fs::File;
use std::io::Write;

fn add(catalog: &SqliteCatalog, name: &str) -> i64 {
    let db = &catalog.db;
    db.execute("INSERT INTO captures (captured, kinds) VALUES ('', folium_kind(?1))", [name])
        .unwrap();
    let id = db.last_insert_rowid();
    db.execute(
        "INSERT INTO assets (sha256, size, capture_id, name, kind)
         VALUES (?1, 1, ?1, ?2, folium_kind(?2))",
        params![id, name],
    )
    .unwrap();
    assert_eq!(db.last_insert_rowid(), id, "each photo has one file with its number");
    id
}

fn folder(name: &str) -> std::path::PathBuf {
    let folder = std::env::temp_dir().join(format!("folium-edits-{name}-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    folder
}

fn new(value: &str) -> NewEdit<'_> {
    let is_plain = value == "plain";
    NewEdit {
        format: 1,
        adjustments: value,
        instructions: "engine",
        release: "greycard 0",
        is_plain,
        strokes: &[],
    }
}

/// Where it stands, and whether it can go back and forward.
fn at(catalog: &SqliteCatalog, asset: i64) -> (String, bool, bool) {
    let draft = catalog.draft(asset).unwrap();
    (draft.edit.map_or("original".into(), |e| e.adjustments), draft.can_undo, draft.can_redo)
}

fn is(value: &str, undo: bool, redo: bool) -> (String, bool, bool) {
    (value.into(), undo, redo)
}

#[test]
fn steps_go_back_to_the_original_and_forward_again_also_after_a_restart() {
    let folder = folder("steps");
    let path = folder.join("steps.folium");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let a = add(&catalog, "a.RAF");
    assert_eq!(at(&catalog, a), is("original", false, false));
    for value in ["1", "2", "3"] {
        catalog.store_edit(a, new(value)).unwrap();
    }
    assert_eq!(at(&catalog, a), is("3", true, false));
    catalog.undo_edit(a).unwrap();
    drop(catalog);

    let mut catalog = SqliteCatalog::open(&path).unwrap();
    assert_eq!(at(&catalog, a), is("2", true, true));
    for (value, undo) in [("1", true), ("original", false), ("original", false)] {
        catalog.undo_edit(a).unwrap();
        assert_eq!(at(&catalog, a), is(value, undo, true));
    }
    for (value, redo) in [("1", true), ("2", true), ("3", false), ("3", false)] {
        catalog.redo_edit(a).unwrap();
        assert_eq!(at(&catalog, a), is(value, true, redo));
    }
}

#[test]
fn a_change_after_an_undo_starts_a_branch_and_loses_nothing() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    let first = catalog.store_edit(a, new("1")).unwrap();
    catalog.store_edit(a, new("2")).unwrap();
    let old = catalog.store_edit(a, new("3")).unwrap();
    catalog.undo_edit(a).unwrap();
    catalog.undo_edit(a).unwrap();
    catalog.store_edit(a, new("other")).unwrap();
    assert_eq!(at(&catalog, a), is("other", true, false), "Redo does not lead to the old branch");
    catalog.undo_edit(a).unwrap();
    assert_eq!(catalog.draft(a).unwrap().edit.unwrap().id, first);
    catalog.redo_edit(a).unwrap();
    assert_eq!(at(&catalog, a), is("other", true, false));
    // The old branch is still there, for a version or to go to.
    catalog.open_edit(a, old).unwrap();
    assert_eq!(at(&catalog, a), is("3", true, false));
    catalog.undo_edit(a).unwrap();
    assert_eq!(at(&catalog, a), is("other", true, true), "and Undo leads back to this one");
}

/// A look at an old version must not cost the work of an hour.
#[test]
fn opening_a_version_is_a_step_that_can_be_taken_back() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    let first = catalog.store_edit(a, new("1")).unwrap();
    assert_eq!(catalog.save_version(a, "Print").unwrap(), first);
    for value in ["2", "3", "4"] {
        catalog.store_edit(a, new(value)).unwrap();
    }
    let opened = catalog.open_edit(a, first).unwrap().edit.unwrap();
    assert_eq!((opened.version, opened.name.as_deref()), (first, Some("Print")));
    assert_eq!(catalog.versions(a).unwrap().len(), 1, "it is the same one");
    // A choice and a name are about the version, whose finished picture there is.
    catalog.prefer(a, Some(opened.id)).unwrap();
    assert_eq!(catalog.preferred(a).unwrap().unwrap().id, first);
    catalog.name_version(opened.id, "Large print").unwrap();
    assert_eq!(catalog.versions(a).unwrap()[0].name.as_deref(), Some("Large print"));
    // Saved again under another name it is a second one.
    let second = catalog.save_version(a, "Web").unwrap();
    let names: Vec<_> = catalog.versions(a).unwrap().into_iter().map(|e| (e.id, e.name)).collect();
    assert_eq!(names, [(first, Some("Large print".into())), (second, Some("Web".into()))]);
    // The version is one, whichever of its states is named.
    catalog.keep_rendition(opened.id, "greycard 0", (6, 4), b"print").unwrap();
    assert_eq!(catalog.rendition(first).unwrap(), catalog.rendition(opened.id).unwrap());
    catalog.put_version_away(opened.id).unwrap();
    assert_eq!(catalog.versions(a).unwrap().len(), 1);
    for value in ["4", "3", "2", "1", "original"] {
        catalog.undo_edit(a).unwrap();
        assert_eq!(at(&catalog, a).0, value);
    }
    assert!(catalog.save_version(a, "Nothing").is_err());
    // A name takes away no step, neither back nor forward.
    catalog.redo_edit(a).unwrap();
    assert_eq!(at(&catalog, a), is("1", true, true));
    catalog.name_version(first, "Print").unwrap();
    catalog.save_version(a, "Third").unwrap();
    assert_eq!(at(&catalog, a), is("1", true, true));
    assert_eq!(catalog.versions(a).unwrap().len(), 3);
}

#[test]
fn versions_have_names_and_can_be_put_away_and_return() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    let (one, two) =
        (catalog.store_edit(a, new("1")).unwrap(), catalog.store_edit(a, new("2")).unwrap());
    let names = |catalog: &SqliteCatalog| -> Vec<String> {
        catalog.versions(a).unwrap().into_iter().filter_map(|e: Edit| e.name).collect()
    };
    assert!(names(&catalog).is_empty());
    catalog.name_version(two, "Print").unwrap();
    catalog.name_version(one, " Soft ").unwrap();
    assert_eq!(names(&catalog), ["Soft", "Print"]);
    catalog.name_version(two, "Large print").unwrap();
    catalog.put_version_away(one).unwrap();
    assert_eq!(names(&catalog), ["Large print"]);
    assert_eq!(catalog.edit(one).unwrap().unwrap().adjustments, "1", "the state is still there");
    catalog.name_version(one, "Soft").unwrap();
    assert_eq!(names(&catalog), ["Soft", "Large print"]);
    assert!(catalog.name_version(one, "  ").is_err());
}

#[test]
fn the_catalog_shows_the_latest_choice_among_the_files_of_a_photo() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let (raw, jpeg) = (add(&catalog, "a.RAF"), add(&catalog, "a.JPG"));
    let shown = |catalog: &SqliteCatalog, photo| {
        catalog.preferred(photo).unwrap().map(|e: Edit| e.adjustments)
    };
    let of_raw = catalog.store_edit(raw, new("raw")).unwrap();
    let of_jpeg = catalog.store_edit(jpeg, new("jpeg")).unwrap();
    assert_eq!(shown(&catalog, raw), None, "an edit alone changes nothing in the Catalog");
    catalog.prefer(jpeg, Some(of_jpeg)).unwrap();
    catalog.prefer(raw, Some(of_raw)).unwrap();
    // The two become one photo, and are parted again.
    catalog.db.execute("UPDATE captures SET lead_id = ?1 WHERE id = ?2", [raw, jpeg]).unwrap();
    assert_eq!(shown(&catalog, raw).as_deref(), Some("raw"));
    assert_eq!(shown(&catalog, jpeg).as_deref(), Some("raw"), "asked by either of its captures");
    catalog.prefer(jpeg, None).unwrap();
    assert_eq!(shown(&catalog, raw), None, "the original is a choice as well");
    catalog.db.execute("UPDATE captures SET lead_id = NULL WHERE id = ?1", [jpeg]).unwrap();
    assert_eq!(shown(&catalog, raw).as_deref(), Some("raw"));
    assert_eq!(shown(&catalog, jpeg), None);
}

#[test]
fn nothing_points_to_a_state_of_another_file_and_no_state_changes() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let (a, b) = (add(&catalog, "a.RAF"), add(&catalog, "b.RAF"));
    let edit = catalog.store_edit(a, new("1")).unwrap();
    assert!(catalog.open_edit(b, edit).is_err());
    assert!(catalog.prefer(b, Some(edit)).is_err());
    assert_eq!(at(&catalog, b), is("original", false, false));
    assert_eq!(catalog.preferred(b).unwrap(), None);
    catalog.name_version(edit, "Print").unwrap();
    catalog.prefer(a, Some(edit)).unwrap();
    catalog.keep_rendition(edit, "greycard 0", (3, 2), b"picture").unwrap();
    for (table, value) in [
        ("edits", "adjustments = '2'"),
        ("drafts", "edit_id = NULL"),
        ("versions", "name = 'Web'"),
        ("preferences", "edit_id = NULL"),
        ("renditions", "file = 'other.jpg'"),
    ] {
        let refused = catalog.db.execute(&format!("UPDATE {table} SET {value}"), []);
        assert!(refused.unwrap_err().to_string().contains("history stays"), "{table}");
    }
    // A step that fails leaves no state behind, so the page can store both again.
    catalog
        .db
        .execute_batch(
            "CREATE TEMP TRIGGER full BEFORE INSERT ON main.drafts
             BEGIN SELECT raise(ABORT, 'disk full'); END",
        )
        .unwrap();
    assert!(catalog.store_edit(a, new("2")).is_err());
    catalog.db.execute_batch("DROP TRIGGER temp.full").unwrap();
    assert_eq!(at(&catalog, a), is("1", true, false));
    let states: i64 = catalog.db.query_row("SELECT count(*) FROM edits", [], |r| r.get(0)).unwrap();
    assert_eq!(states, 1);
}

#[test]
fn only_the_first_edit_and_a_choice_are_news_for_the_window() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    let is_marked =
        |catalog: &SqliteCatalog| catalog.page(&Filter::default(), None, 9).unwrap()[0].edited;
    let mut before = catalog.revision();
    let mut news = |catalog: &SqliteCatalog| {
        let now = catalog.revision();
        std::mem::replace(&mut before, now) != now
    };
    assert!(!is_marked(&catalog));
    let edit = catalog.store_edit(a, new("1")).unwrap();
    assert!(news(&catalog) && is_marked(&catalog));
    for _ in 0..100 {
        catalog.store_edit(a, new("2")).unwrap();
    }
    catalog.undo_edit(a).unwrap();
    catalog.redo_edit(a).unwrap();
    assert!(!news(&catalog), "a hundred steps ask nothing");
    catalog.prefer(a, Some(edit)).unwrap();
    assert!(news(&catalog));
    catalog.store_edit(a, new("plain")).unwrap();
    assert!(is_marked(&catalog), "the Catalog still shows an edit");
    catalog.prefer(a, None).unwrap();
    assert!(news(&catalog) && !is_marked(&catalog), "all sliders are back at nothing");
    catalog.undo_edit(a).unwrap();
    assert!(news(&catalog) && is_marked(&catalog));
}

#[test]
fn finished_pictures_are_kept_beside_the_catalog_and_missed_by_name() {
    let folder = folder("pictures");
    let path = folder.join("pictures.folium");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let a = add(&catalog, "a.RAF");
    let one = catalog.store_edit(a, new("1")).unwrap();
    let two = catalog.store_edit(a, new("2")).unwrap();
    let next = |catalog: &SqliteCatalog| catalog.unfinished().unwrap().first().map(|e| e.id);
    assert_eq!(next(&catalog), None, "a state on the way needs none");
    catalog.name_version(one, "Print").unwrap();
    catalog.prefer(a, Some(two)).unwrap();
    assert_eq!((next(&catalog), catalog.rendition(two).unwrap()), (Some(two), None));
    // A power cut left an unfinished file under the very name.
    let kept = folder.join("Finished edits");
    std::fs::create_dir(&kept).unwrap();
    let name = ContentDigest::of(b"second").to_string();
    File::create_new(kept.join(format!("{name}.jpg"))).unwrap().write_all(b"sec").unwrap();
    catalog.keep_rendition(two, "greycard 0", (6, 4), b"second").unwrap();
    assert_eq!(next(&catalog), Some(one));
    catalog.keep_rendition(one, "greycard 0", (6, 4), b"first").unwrap();
    assert_eq!(next(&catalog), None);
    assert_eq!(std::fs::read(kept.join(format!("{name}.jpg"))).unwrap(), b"sec", "it stays");
    // The same picture again needs no other file.
    catalog.keep_rendition(two, "greycard 1", (6, 4), b"second").unwrap();
    assert_eq!(std::fs::read_dir(&kept).unwrap().count(), 3);
    assert!(catalog.keep_rendition(99, "greycard 1", (6, 4), b"nobody's").is_err());
    let point = catalog.save_recovery_point(&folder).unwrap();
    assert_eq!(point.pictures_missing, 0);
    drop(catalog);

    // Only the catalog came along to another folder.
    let elsewhere = self::folder("elsewhere");
    let copy = elsewhere.join("copy.folium");
    let catalog = SqliteCatalog::restore(&point.path, &copy).unwrap();
    assert_eq!(catalog.rendition(two).unwrap(), None, "said, and not made up");
    assert_eq!(catalog.save_recovery_point(&elsewhere).unwrap().pictures_missing, 2);
    assert_eq!(catalog.unfinished().unwrap().len(), 2, "they can be made again");
    // Two damaged files with the right names are no pictures either.
    let theirs = elsewhere.join("Finished edits");
    std::fs::create_dir(&theirs).unwrap();
    let place = |name: String, bytes: &[u8]| {
        File::create_new(theirs.join(name)).unwrap().write_all(bytes).unwrap();
    };
    place(format!("{name}-2.jpg"), b"sEcond");
    place(format!("{}.jpg", ContentDigest::of(b"first")), b"fir");
    drop(catalog);
    let mut catalog = SqliteCatalog::open(&copy).unwrap();
    assert_eq!(next(&catalog), Some(one), "the short one is noticed without reading it");
    assert!(catalog.is_finished(two).unwrap());
    // It is noticed as well when a later state is asked for that is the same.
    catalog.open_edit(a, one).unwrap();
    let same = catalog.open_edit(a, two).unwrap().edit.unwrap().id;
    assert_ne!(same, two);
    assert_eq!(catalog.rendition(same).unwrap(), None);
    assert_eq!(next(&catalog), Some(two), "and the other one when it is read");
    assert!(!catalog.is_finished(two).unwrap() && !catalog.is_finished(same).unwrap());
    for other in 3..20 {
        place(format!("{name}-{other}.jpg"), b"a disk that was full many times");
    }
    catalog.keep_rendition(two, "greycard 0", (6, 4), b"second").unwrap();
    assert_eq!(catalog.rendition(two).unwrap().unwrap(), b"second");
    assert!(catalog.is_finished(two).unwrap() && catalog.is_finished(same).unwrap());
    assert_eq!(next(&catalog), Some(one));
    drop(catalog);
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    // The grid shows the small picture of the choice, and the large view the finished one.
    catalog.store_thumbnail(a, Some(b"small original")).unwrap();
    assert_eq!(catalog.thumbnail(a).unwrap().unwrap(), b"small original", "until there is one");
    let before = catalog.revision();
    let copies = |catalog: &mut SqliteCatalog| {
        let mut made = vec![];
        while let Some(finished) = catalog.next_without_copies().unwrap() {
            let picture = finished.read().unwrap();
            let [small, large] = [&b"small "[..], b"large "].map(|word| [word, &picture].concat());
            catalog.store_edit_copies(finished.edit, Some(&small), Some(&large)).unwrap();
            made.push(finished.edit);
        }
        made
    };
    assert_eq!(copies(&mut catalog), [two, one]);
    assert_eq!(catalog.revision(), before);
    let shown = |catalog: &SqliteCatalog| {
        let entry = catalog.page(&Filter::default(), None, 9).unwrap().remove(0);
        (entry.shows, catalog.thumbnail(a).unwrap().unwrap(), catalog.preview(a).unwrap())
    };
    let choice = |edit, name: &[u8]| {
        (Some(edit), [b"small ", name].concat(), Some([b"large ", name].concat()))
    };
    assert_eq!(shown(&catalog), choice(two, b"second"));
    // The small pictures are of another catalog, in which this number was another state.
    catalog.db.execute("UPDATE thumbnails.edits SET sha256 = 'other'", []).unwrap();
    assert_eq!((shown(&catalog).1, shown(&catalog).2), (b"small original".to_vec(), None));
    assert_eq!(copies(&mut catalog), [two, one]);
    assert_eq!(shown(&catalog), choice(two, b"second"));
    // It was finished again, and the grid follows as well.
    catalog.keep_rendition(two, "greycard 2", (6, 4), b"newer").unwrap();
    assert_eq!((shown(&catalog).1, shown(&catalog).2), (b"small original".to_vec(), None));
    assert_eq!(copies(&mut catalog), [two]);
    assert_eq!(shown(&catalog), choice(two, b"newer"));
    catalog.keep_rendition(two, "greycard 0", (6, 4), b"second").unwrap();
    catalog.prefer(a, Some(one)).unwrap();
    assert_eq!(shown(&catalog), choice(one, b"first"));
    catalog.prefer(a, None).unwrap();
    assert_eq!(shown(&catalog), (None, b"small original".to_vec(), None));
    assert_eq!(catalog.rendition(two).unwrap().unwrap(), b"second");
    assert_eq!(catalog.rendition(one).unwrap().unwrap(), b"first");
}

#[test]
fn only_a_version_and_the_choice_need_a_finished_picture() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    let one = catalog.store_edit(a, new("1")).unwrap();
    let two = catalog.store_edit(a, new("2")).unwrap();
    let needed = |catalog: &SqliteCatalog| {
        catalog.unfinished().unwrap().into_iter().map(|e| e.id).collect::<Vec<_>>()
    };
    catalog.name_version(one, "Print").unwrap();
    catalog.prefer(a, Some(two)).unwrap();
    assert_eq!(needed(&catalog), [two, one]);
    catalog.put_version_away(one).unwrap();
    assert_eq!(needed(&catalog), [two]);
    catalog.prefer(a, None).unwrap();
    assert_eq!(needed(&catalog), [0; 0]);
}

fn stroke(id: i64, points: &[i32]) -> Stroke {
    let points = points.to_vec();
    Stroke { id, radius: 2500, softness: 50, strength: 100, takes_away: false, points }
}

/// A state of format 4 whose masks name these strokes.
fn painted(masks: &[&[i64]]) -> String {
    let masks: Vec<String> =
        masks.iter().map(|s| format!(r#"{{"id":1,"strokes":{s:?}}}"#)).collect();
    format!(r#"{{"masks":[{}]}}"#, masks.join(","))
}

#[test]
fn a_stroke_is_stored_once_with_the_first_state_that_names_it() {
    let folder = folder("strokes");
    let path = folder.join("strokes.folium");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let (a, b) = (add(&catalog, "a.RAF"), add(&catalog, "b.RAF"));
    let largest = (1 << 53) - 1;
    let long: Vec<i32> = (-500..500).collect();
    let (first, second) = (stroke(largest, &[-5, 70_000, 9, 9]), stroke(7, &long));
    let mut store = |asset, adjustments: &str, strokes: &[Stroke]| {
        catalog.store_edit(asset, NewEdit { format: 4, strokes, ..new(adjustments) })
    };
    store(a, &painted(&[&[largest]]), std::slice::from_ref(&first)).unwrap();
    // The next state names both and brings one. To bring the other again changes nothing.
    store(a, &painted(&[&[largest, 7], &[7]]), &[second.clone(), first.clone()]).unwrap();
    store(a, &painted(&[&[7]]), &[]).unwrap();
    // No state is stored that could not be drawn again, and a stroke is never another one.
    let before = store(a, &painted(&[&[7, 8]]), &[]).unwrap_err();
    assert!(before.to_string().contains("not stored"), "{before}");
    assert!(store(b, &painted(&[&[7]]), &[]).is_err());
    assert!(store(b, &painted(&[&[7]]), std::slice::from_ref(&second)).is_err());
    assert!(store(a, &painted(&[&[7]]), &[stroke(7, &[1, 2])]).is_err());
    for bad in [stroke(9, &[]), stroke(9, &[1, 2, 3]), stroke(9, &[0; 1002]), stroke(0, &[1, 2])] {
        assert!(store(a, &painted(&[]), &[bad]).is_err());
    }
    assert!(store(a, &painted(&[&[9]]), &[Stroke { radius: 0, ..stroke(9, &[1, 2]) }]).is_err());
    drop(catalog);

    let mut catalog = SqliteCatalog::open(&path).unwrap();
    assert_eq!(catalog.strokes(a).unwrap(), [second, first]);
    assert_eq!(catalog.strokes(b).unwrap(), []);
    assert_eq!(at(&catalog, a), is(&painted(&[&[7]]), true, false));
    assert_eq!(
        catalog.undo_edit(a).unwrap().edit.unwrap().adjustments,
        painted(&[&[largest, 7], &[7]])
    );
    let refused = catalog.db.execute("UPDATE strokes SET radius = 1", []).unwrap_err();
    assert!(refused.to_string().contains("history stays"));
}

#[test]
fn a_stroke_is_not_kept_without_its_state() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.RAF");
    catalog
        .db
        .execute_batch(
            "CREATE TEMP TRIGGER full BEFORE INSERT ON main.drafts
             BEGIN SELECT raise(ABORT, 'disk full'); END",
        )
        .unwrap();
    let (state, strokes) = (painted(&[&[7]]), [stroke(7, &[1, 2])]);
    let new = NewEdit { format: 4, strokes: &strokes, ..new(&state) };
    assert!(catalog.store_edit(a, new).is_err());
    assert_eq!(catalog.strokes(a).unwrap(), []);
    catalog.db.execute_batch("DROP TRIGGER temp.full").unwrap();
    catalog.store_edit(a, new).unwrap();
    assert_eq!(catalog.strokes(a).unwrap(), strokes);
}
