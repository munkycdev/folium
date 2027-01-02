//! Small originals (ADR 038). Their content is made up here.

use crate::{Mark, NewEdit, SqliteCatalog, Verdict, WithoutSmall};
use folium_domain::VolumeId;
use rusqlite::params;

const ENGINE: &str = "engine 1";

/// Adds a photo with these files, all of them on the drive.
fn add(catalog: &SqliteCatalog, day: u32, files: &[&str]) -> (i64, Vec<i64>) {
    let db = &catalog.db;
    let captured = format!("2026-01-{day:02}T10:00:00");
    let mut lead = None;
    let mut assets = Vec::new();
    for name in files {
        db.execute(
            "INSERT INTO captures (captured, kinds, lead_id) VALUES (?1, folium_kind(?2), ?3)",
            params![captured, name, lead],
        )
        .unwrap();
        let capture = db.last_insert_rowid();
        lead = lead.or(Some(capture));
        db.execute(
            "INSERT INTO assets (sha256, size, capture_id, name, kind)
             VALUES ('sum ' || ?2, 1, ?1, ?2, folium_kind(?2))",
            params![capture, name],
        )
        .unwrap();
        let asset = db.last_insert_rowid();
        db.execute(
            "INSERT INTO archive_copies (volume, path, asset_id, state, created, verified_at)
             VALUES ('drive', ?2, ?1, 'verified', 1, 0)",
            params![asset, name],
        )
        .unwrap();
        assets.push(asset);
    }
    (lead.unwrap(), assets)
}

fn next(catalog: &SqliteCatalog, passed: &[i64]) -> Option<i64> {
    let found = catalog.next_small_original(&VolumeId::new("drive"), ENGINE, passed).unwrap();
    found.map(|f| f.asset)
}

fn keep(catalog: &mut SqliteCatalog, asset: i64, small: Option<&[u8]>) {
    catalog.keep_small_original(asset, ENGINE, small).unwrap();
}

fn edit(catalog: &mut SqliteCatalog, asset: i64) {
    let new = NewEdit {
        format: 1,
        adjustments: "1",
        instructions: "engine",
        release: ENGINE,
        is_plain: false,
        strokes: &[],
    };
    catalog.store_edit(asset, new).unwrap();
}

#[test]
fn photos_that_matter_come_first_and_each_once() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let (plain, _) = add(&catalog, 9, &["a.RAF"]);
    let (stars, star) = add(&catalog, 1, &["b.RAF"]);
    let (_, edited) = add(&catalog, 8, &["c.RAF", "c.JPG"]);
    let (old, old_pick) = add(&catalog, 2, &["d.JPG"]);
    let (new, new_pick) = add(&catalog, 3, &["e.RAF", "e.JPG"]);
    let (light, lit) = add(&catalog, 1, &["f.JPG", "f.RAF"]);
    let (video, _) = add(&catalog, 4, &["g.MOV"]);
    assert_eq!(next(&catalog, &[]), None, "nobody cares for these yet");
    catalog.mark(&[plain], Mark::Rating(3)).unwrap();
    catalog.mark(&[stars], Mark::Rating(4)).unwrap();
    catalog.mark(&[old, new], Mark::Judged(Verdict::Pick)).unwrap();
    catalog.mark(&[light, video], Mark::Gathered(true)).unwrap();
    edit(&mut catalog, edited[1]);

    // Of a pair it is the RAW file, or the one that was edited.
    let all = [lit[1], new_pick[0], old_pick[0], star[0], edited[1]];
    assert_eq!(
        next(&catalog, &[lit[1], new_pick[0]]),
        Some(old_pick[0]),
        "these could not be read"
    );
    for (place, asset) in all.into_iter().enumerate() {
        assert_eq!(next(&catalog, &[]), Some(asset), "{place}");
        // One of them cannot have any, and is not tried again.
        keep(&mut catalog, asset, (place != 2).then_some(b"small"));
    }
    assert_eq!(next(&catalog, &[]), None);
    assert_eq!(catalog.small_original(lit[1], ENGINE).unwrap().unwrap(), b"small");
    assert_eq!(catalog.small_original(old_pick[0], ENGINE).unwrap(), None);
    assert_eq!(catalog.have_small_originals(new, ENGINE).unwrap(), [new_pick[0]]);
    assert_eq!(catalog.have_small_originals(old, ENGINE).unwrap(), [0i64; 0]);

    let found = catalog.next_small_original(&VolumeId::new("drive"), "engine 2", &[]).unwrap();
    assert_eq!(
        found,
        Some(WithoutSmall { photo: light, asset: lit[1], is_raw: true }),
        "another engine"
    );
    assert_eq!(catalog.small_original(lit[1], "engine 2").unwrap(), None);
    let away = catalog.next_small_original(&VolumeId::new("other"), "engine 2", &[]).unwrap();
    assert_eq!(away, None, "another drive cannot give them");
}

#[test]
fn it_belongs_to_the_content_it_was_made_of() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let (_, a) = add(&catalog, 1, &["a.RAF"]);
    keep(&mut catalog, a[0], Some(b"right"));
    catalog.db.execute("UPDATE thumbnails.small_originals SET sha256 = 'old'", []).unwrap();
    assert_eq!(catalog.small_original(a[0], ENGINE).unwrap(), None, "a restored catalog");
}

#[test]
fn they_and_the_previews_leave_each_other_room() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let (_, a) = add(&catalog, 1, &["a.RAF"]);
    let (_, b) = add(&catalog, 2, &["b.RAF"]);
    let large = 1 << 40;
    assert!(catalog.has_room(large).unwrap() && catalog.has_room_for_small(large).unwrap());
    assert!(!catalog.has_room_for_small(0).unwrap() && !catalog.has_room(0).unwrap());
    // A megabyte of one leaves the other what it had.
    keep(&mut catalog, a[0], Some(&vec![1; 1_000_000]));
    assert!(!catalog.has_room_for_small(10_000_000).unwrap());
    assert!(catalog.has_room_for_small(20_000_000).unwrap());
    assert!(catalog.has_room(10_000_000).unwrap(), "the previews have taken nothing");
    catalog.store_preview(b[0], Some(&vec![1; 3_000_000])).unwrap();
    assert!(!catalog.has_room(10_000_000).unwrap());
    assert!(catalog.has_room_for_small(20_000_000).unwrap(), "nor does a preview take theirs");
}

#[test]
fn none_is_kept_in_memory_when_their_file_cannot_be_used() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("catalog.db");
    let catalog = SqliteCatalog::open(&file).unwrap();
    assert!(catalog.has_room_for_small(1 << 40).unwrap());
    // As `attach` does it then.
    catalog.db.execute_batch("DETACH thumbnails; ATTACH ':memory:' AS thumbnails").unwrap();
    assert!(!catalog.has_room_for_small(1 << 40).unwrap());
}
