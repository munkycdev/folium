//! Stars, flags, keywords, the Lightbox, pinned views and orders.

use crate::browse::kind_bit;
use crate::{Filter, Mark, Order, SqliteCatalog, Together};
use folium_domain::{MediaKind, VolumeId};
use rusqlite::params;

fn archive() -> VolumeId {
    VolumeId::new("field")
}

/// Adds a photo with one file.
fn add(catalog: &SqliteCatalog, name: &str, captured: &str) -> i64 {
    let db = &catalog.db;
    let kind = kind_bit(MediaKind::of(name));
    db.execute("INSERT INTO captures (captured, kinds) VALUES (?1, ?2)", params![captured, kind])
        .unwrap();
    let capture = db.last_insert_rowid();
    db.execute(
        "INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES (?1, 1, ?1, ?2, ?3)",
        params![capture, name, kind],
    )
    .unwrap();
    db.execute("INSERT INTO asset_names (rowid, name) VALUES (?1, ?2)", params![capture, name])
        .unwrap();
    capture
}

/// Suggests a pair, as matching files do.
fn pair(catalog: &SqliteCatalog, lead: i64, other: i64) -> i64 {
    catalog
        .db
        .execute(
            "INSERT INTO pairings (lead_id, other_id, basis, decision)
             VALUES (?1, ?2, 'test', 'suggested')",
            [lead, other],
        )
        .unwrap();
    catalog.db.last_insert_rowid()
}

fn shown(catalog: &SqliteCatalog, order: Order) -> Vec<(i64, u8, bool, bool)> {
    let page = catalog.page_in_order(&Filter::default(), order, 0, 100).unwrap();
    page.into_iter().map(|e| (e.capture, e.rating, e.flagged, e.gathered)).collect()
}

fn found(catalog: &SqliteCatalog, filter: &Filter) -> Vec<i64> {
    catalog.page(filter, None, 100).unwrap().into_iter().map(|e| e.capture).collect()
}

#[test]
fn marks_can_be_changed_and_taken_back() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&catalog, "b.JPG", "2026-01-02T10:00:00");
    catalog.mark(&[b], Mark::Rating(2)).unwrap();
    let before = catalog.mark(&[a, b], Mark::Rating(5)).unwrap();
    assert_eq!(before, [(a, Mark::Rating(0)), (b, Mark::Rating(2))]);
    assert_eq!(shown(&catalog, Order::Newest), [(b, 5, false, false), (a, 5, false, false)]);
    catalog.mark_each(&before).unwrap();
    assert_eq!(shown(&catalog, Order::Newest), [(b, 2, false, false), (a, 0, false, false)]);

    // All or none of them.
    let revision = catalog.revision();
    assert!(catalog.mark(&[a, 999], Mark::Flagged(true)).is_err());
    assert!(catalog.mark(&[a], Mark::Rating(6)).is_err());
    assert_eq!(shown(&catalog, Order::Newest)[1], (a, 0, false, false));
    catalog.mark(&[a], Mark::Flagged(true)).unwrap();
    assert!(catalog.revision() > revision, "the grid notices");
}

/// PRODUCT.md and ADR 002: separating two files loses no rating, and joining them
/// hides none.
#[test]
fn a_pair_keeps_the_marks_of_both_files() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "a.RAF", "2026-01-01T10:00:00");
    let jpeg = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    catalog.mark(&[raw], Mark::Flagged(true)).unwrap();
    catalog.mark(&[jpeg], Mark::Rating(4)).unwrap();
    catalog.mark(&[jpeg], Mark::Gathered(true)).unwrap();
    catalog.set_keyword(&[jpeg], "Sea", true).unwrap();
    let pairing = pair(&catalog, raw, jpeg);
    catalog.answer_pairing(pairing, true).unwrap();
    assert_eq!(shown(&catalog, Order::Newest), [(raw, 4, true, true)]);
    assert_eq!(catalog.keywords(raw).unwrap(), ["Sea"]);

    catalog.answer_pairing(pairing, false).unwrap();
    let mut apart = shown(&catalog, Order::Newest);
    apart.sort();
    assert_eq!(apart, [(raw, 0, true, false), (jpeg, 4, false, true)]);

    // What is said while they are together is said about both. A click on a tile
    // that was drawn before they joined counts for the photo they became.
    catalog.answer_pairing(pairing, true).unwrap();
    catalog.mark(&[jpeg], Mark::Rating(1)).unwrap();
    assert_eq!(shown(&catalog, Order::Newest), [(raw, 1, true, true)]);
    catalog.answer_pairing(pairing, false).unwrap();
    assert!(shown(&catalog, Order::Newest).iter().all(|entry| entry.1 == 1));
}

#[test]
fn keywords_are_found_by_search() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&catalog, "seagull.JPG", "2026-01-02T10:00:00");
    assert_eq!(catalog.set_keyword(&[a], " Seaside ", true).unwrap(), [a]);
    assert!(catalog.set_keyword(&[a], "SEASIDE", true).unwrap().is_empty(), "it has it already");
    assert!(catalog.set_keyword(&[a], " ", true).is_err());
    let sea = Filter { name: Some("sea".into()), ..Filter::default() };
    assert_eq!(found(&catalog, &sea), [b, a], "a name and a keyword");
    let short = Filter { name: Some("id".into()), ..Filter::default() };
    assert_eq!(found(&catalog, &short), [a]);
    assert_eq!(catalog.known_keywords().unwrap(), ["Seaside"]);

    assert_eq!(catalog.set_keyword(&[a, b], "seaside", false).unwrap(), [a]);
    assert_eq!(found(&catalog, &sea), [b]);
    assert!(
        catalog.keywords(a).unwrap().is_empty() && catalog.known_keywords().unwrap().is_empty()
    );
}

#[test]
fn every_order_shows_every_photo_once() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let c = add(&catalog, "z/C.JPG", "2026-01-02T10:00:00");
    let undated = add(&catalog, "x/a.JPG", "");
    let b = add(&catalog, "y/B.JPG", "2026-01-03T10:00:00");
    catalog.mark(&[c], Mark::Rating(3)).unwrap();
    for (order, expected) in [
        (Order::Newest, [b, c, undated]),
        (Order::Oldest, [c, b, undated]),
        (Order::Added, [b, undated, c]),
        (Order::Rating, [c, b, undated]),
        (Order::Name, [undated, b, c]),
    ] {
        let page = |skip, limit| -> Vec<_> {
            let page = catalog.page_in_order(&Filter::default(), order, skip, limit).unwrap();
            page.into_iter().map(|entry| entry.capture).collect()
        };
        assert_eq!(page(0, 9), expected, "{order:?}");
        assert_eq!(page(1, 1), expected[1..2], "{order:?}");
    }
}

#[test]
fn the_sidebar_counts_photos_and_not_files() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "a.RAF", "2026-01-01T10:00:00");
    let jpeg = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let clip = add(&catalog, "b.MOV", "2026-01-02T10:00:00");
    let pairing = pair(&catalog, raw, jpeg);
    catalog.answer_pairing(pairing, true).unwrap();
    catalog.mark(&[raw], Mark::Rating(3)).unwrap();
    catalog.mark(&[clip], Mark::Flagged(true)).unwrap();
    catalog.mark(&[clip], Mark::Gathered(true)).unwrap();
    catalog
        .db
        .execute_batch("INSERT INTO sources (identity, label) VALUES ('s', 'Cloud');")
        .unwrap();
    for asset in [raw, jpeg] {
        catalog
            .db
            .execute(
                "INSERT INTO source_copies (source_id, path, size, modified, asset_id)
                 VALUES (1, ?1, 1, 1, ?1)",
                [asset],
            )
            .unwrap();
    }
    for (asset, volume) in [(raw, "field"), (clip, "field"), (jpeg, "other")] {
        catalog
            .db
            .execute(
                "INSERT INTO archive_copies (volume, path, asset_id, state)
                 VALUES (?2, ?1, ?1, 'verified')",
                params![asset, volume],
            )
            .unwrap();
    }
    let tally = catalog.tally(&archive()).unwrap();
    assert_eq!((tally.photos, tally.raw, tally.videos), (2, 1, 1));
    assert_eq!((tally.flagged, tally.unrated, tally.gathered), (1, 1, 1));
    assert_eq!(tally.archived, 2);
    assert_eq!(tally.sources, [("s".into(), "Cloud".into(), 1)]);

    catalog.set_keyword(&[jpeg], "Lake", true).unwrap();
    catalog.set_keyword(&[clip], "Boats", true).unwrap();
    let both = catalog.together(&[raw, clip], &archive()).unwrap();
    assert_eq!((both.photos, both.videos, both.files, both.verified), (2, 1, 3, 2));
    assert_eq!((both.flagged, both.gathered, both.rating), (false, false, None));
    assert_eq!(both.keywords, ["Boats", "Lake"]);
    let one = catalog.together(&[clip], &archive()).unwrap();
    assert_eq!((one.flagged, one.gathered, one.rating), (true, true, Some(0)));
    assert_eq!(catalog.together(&[], &archive()).unwrap(), Together::default());

    let gathered = Filter { gathered: true, ..Filter::default() };
    assert_eq!(found(&catalog, &gathered), [clip]);
    assert_eq!(catalog.count_files(&gathered).unwrap(), 1);
    assert_eq!(catalog.count_files(&Filter::default()).unwrap(), 3, "a pair has two");
    let only = Filter { only_on: Some(archive()), ..Filter::default() };
    assert_eq!(found(&catalog, &only), [clip], "the RAW is in the cloud as well");

    let page = catalog.page(&Filter::default(), None, 9).unwrap();
    assert_eq!((page[0].source.as_deref(), page[0].archived_on.as_deref()), (None, Some("field")));
    let places = (page[1].source.as_deref(), page[1].archived_on.is_some());
    assert_eq!(places, (Some("Cloud"), true), "each of its files is on some drive");
}

#[test]
fn a_pinned_view_can_be_put_away_and_brought_back() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let id = catalog.pin("Best", "{}").unwrap();
    assert_eq!(catalog.pins().unwrap()[0].name, "Best");
    catalog.put_pin_away(id, true).unwrap();
    assert!(catalog.pins().unwrap().is_empty());
    catalog.put_pin_away(id, false).unwrap();
    assert_eq!(catalog.pins().unwrap()[0].view, "{}");
    assert!(catalog.put_pin_away(99, true).is_err());
}
