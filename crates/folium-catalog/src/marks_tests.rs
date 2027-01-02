//! Stars, flags, keywords, the Lightbox, pinned views and orders.

use crate::browse::kind_bit;
use crate::{Filter, Mark, Order, Outlook, Set, SqliteCatalog, Together, Verdict, Within};
use folium_domain::{Criterion, MediaKind, Rule, VolumeId};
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
    catalog.unmark(&before).unwrap();
    assert_eq!(shown(&catalog, Order::Newest), [(b, 2, false, false), (a, 0, false, false)]);

    // All or none of them.
    let revision = catalog.revision();
    assert!(catalog.mark(&[a, 999], Mark::Judged(Verdict::Pick)).is_err());
    assert!(catalog.mark(&[a], Mark::Rating(6)).is_err());
    assert_eq!(shown(&catalog, Order::Newest)[1], (a, 0, false, false));
    catalog.mark(&[a], Mark::Judged(Verdict::Pick)).unwrap();
    assert!(catalog.revision() > revision, "the grid notices");
}

/// PRODUCT.md and ADR 002: separating two files loses no rating, and joining them
/// hides none.
#[test]
fn a_pair_keeps_the_marks_of_both_files() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "a.RAF", "2026-01-01T10:00:00");
    let jpeg = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    catalog.mark(&[raw], Mark::Judged(Verdict::Pick)).unwrap();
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

/// Taking a mark back returns to each file what it had, not what the pair had showed.
#[test]
fn a_mark_on_a_pair_is_taken_back_from_each_file() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "a.RAF", "2026-01-01T10:00:00");
    let jpeg = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    catalog.mark(&[raw], Mark::Judged(Verdict::Pick)).unwrap();
    catalog.mark(&[jpeg], Mark::Judged(Verdict::Reject)).unwrap();
    catalog.mark(&[jpeg], Mark::Rating(3)).unwrap();
    let pairing = pair(&catalog, raw, jpeg);
    catalog.answer_pairing(pairing, true).unwrap();
    let verdict = catalog.mark(&[raw], Mark::Judged(Verdict::Reject)).unwrap();
    let stars = catalog.mark(&[raw], Mark::Rating(5)).unwrap();
    catalog.unmark(&stars).unwrap();
    catalog.unmark(&verdict).unwrap();
    let of = |catalog: &SqliteCatalog| -> Vec<_> {
        let mut page = catalog.page(&Filter::default(), None, 9).unwrap();
        page.sort_by_key(|e| e.capture);
        page.into_iter().map(|e| (e.capture, e.rating, e.flagged, e.rejected)).collect()
    };
    assert_eq!(of(&catalog), [(raw, 3, true, false)]);
    catalog.answer_pairing(pairing, false).unwrap();
    assert_eq!(of(&catalog), [(raw, 0, true, false), (jpeg, 3, false, true)]);

    // Both can be asked for, if they joined after the grid was drawn.
    catalog.answer_pairing(pairing, true).unwrap();
    let verdict = catalog.mark(&[raw, jpeg], Mark::Judged(Verdict::Reject)).unwrap();
    catalog.unmark(&verdict).unwrap();
    catalog.answer_pairing(pairing, false).unwrap();
    assert_eq!(of(&catalog), [(raw, 0, true, false), (jpeg, 3, false, true)]);

    // They can also have been separated in the meantime.
    catalog.answer_pairing(pairing, true).unwrap();
    let verdict = catalog.mark(&[raw], Mark::Judged(Verdict::None)).unwrap();
    catalog.answer_pairing(pairing, false).unwrap();
    catalog.unmark(&verdict).unwrap();
    assert_eq!(of(&catalog), [(raw, 0, true, false), (jpeg, 3, false, true)]);
}

/// Several photos have a mark only if all of them have it.
#[test]
fn some_of_several_photos_are_not_all_of_them() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let photos = [
        add(&catalog, "c.JPG", "2026-01-01T10:00:00"),
        add(&catalog, "a.JPG", "2026-01-02T10:00:00"),
        add(&catalog, "b.JPG", "2026-01-03T10:00:00"),
    ];
    catalog.mark(&photos[..1], Mark::Judged(Verdict::Reject)).unwrap();
    catalog.mark(&photos[1..2], Mark::Judged(Verdict::Pick)).unwrap();
    let sum = catalog.together(&photos, &archive()).unwrap();
    assert_eq!((sum.rejected, sum.rejects, sum.flagged, sum.picks), (false, 1, false, 1));

    let arranged = |filter: &Filter, order| catalog.arranged(filter, order, &photos).unwrap();
    assert_eq!(arranged(&Filter::default(), Order::Name), [photos[1], photos[2], photos[0]]);
    assert_eq!(arranged(&Filter::default(), Order::Newest), [photos[2], photos[1], photos[0]]);
    let kept = Rule::Is(Criterion::Rejected(false));
    let filter = Filter {
        within: vec![Within { set: Set::Rule(kept), undecided: false, archive: archive() }],
        ..Filter::default()
    };
    assert_eq!(arranged(&filter, Order::Oldest), photos[1..], "without what the view leaves out");
}

/// ADR 017: a rejection is a word about a photo, never both that and a flag, and nothing
/// else follows from it.
#[test]
fn a_rejection_and_a_flag_take_each_others_place() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let a = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let b = add(&catalog, "b.JPG", "2026-01-02T10:00:00");
    let verdicts = |catalog: &SqliteCatalog| -> Vec<_> {
        let page = catalog.page(&Filter::default(), None, 100).unwrap();
        page.into_iter().map(|e| (e.capture, e.flagged, e.rejected)).collect()
    };
    catalog.mark(&[a], Mark::Rating(4)).unwrap();
    catalog.mark(&[a], Mark::Judged(Verdict::Pick)).unwrap();
    let before = catalog.mark(&[a, b], Mark::Judged(Verdict::Reject)).unwrap();
    assert_eq!(before, [(a, Mark::Judged(Verdict::Pick)), (b, Mark::Judged(Verdict::None))]);
    assert_eq!(verdicts(&catalog), [(b, false, true), (a, false, true)], "both are still there");
    let tally = catalog.tally(&archive()).unwrap();
    assert_eq!((tally.photos, tally.flagged, tally.rejected), (2, 0, 2));
    assert!(catalog.together(&[a, b], &archive()).unwrap().rejected);
    assert_eq!(catalog.facts(a, &archive()).unwrap().rating, 4, "the stars stay");

    // One step takes both halves back.
    catalog.unmark(&before).unwrap();
    assert_eq!(verdicts(&catalog), [(b, false, false), (a, true, false)]);
    catalog.mark(&[b], Mark::Judged(Verdict::Reject)).unwrap();
    catalog.mark(&[b], Mark::Judged(Verdict::Pick)).unwrap();
    assert_eq!(verdicts(&catalog)[0], (b, true, false));
}

/// A flag on either file counts more than a rejection of the other.
#[test]
fn a_pair_is_rejected_only_if_no_file_is_flagged() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "a.RAF", "2026-01-01T10:00:00");
    let jpeg = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let pairing = pair(&catalog, raw, jpeg);
    let verdict = |catalog: &SqliteCatalog, capture| {
        let facts = catalog.facts(capture, &archive()).unwrap();
        (facts.flagged, facts.rejected)
    };
    catalog.mark(&[jpeg], Mark::Judged(Verdict::Reject)).unwrap();
    catalog.answer_pairing(pairing, true).unwrap();
    assert_eq!(verdict(&catalog, raw), (false, true));
    catalog.answer_pairing(pairing, false).unwrap();
    catalog.mark(&[raw], Mark::Judged(Verdict::Pick)).unwrap();
    catalog.answer_pairing(pairing, true).unwrap();
    assert_eq!(verdict(&catalog, raw), (true, false));
    catalog.answer_pairing(pairing, false).unwrap();
    assert_eq!(verdict(&catalog, raw), (true, false));
    assert_eq!(verdict(&catalog, jpeg), (false, true), "each has its own again");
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
        let selected = catalog.captures(&Filter::default(), order, 1, 9).unwrap();
        assert_eq!(selected, expected[1..], "{order:?}");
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
    catalog.mark(&[clip], Mark::Judged(Verdict::Pick)).unwrap();
    catalog.mark(&[clip], Mark::Gathered(true)).unwrap();
    catalog
        .db
        .execute_batch(
            "INSERT INTO sources (identity, label) VALUES ('s', 'Cloud');
             INSERT INTO feeds (source_id, provider, scope) VALUES (1, 'onedrive', 'whole');",
        )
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

/// AGENTS.md asks which files have only one known location. A card is emptied and used
/// again, so what was read from it is no second copy.
#[test]
fn a_memory_card_is_not_a_second_place() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let on_card = add(&catalog, "a.JPG", "2026-01-01T10:00:00");
    let in_cloud = add(&catalog, "b.JPG", "2026-01-02T10:00:00");
    catalog
        .db
        .execute_batch(
            "INSERT INTO sources (id, identity, label) VALUES (1, 'c', 'Card'), (2, 's', 'Cloud');
             INSERT INTO feeds (source_id, provider, scope) VALUES (2, 'onedrive', 'whole');
             INSERT INTO source_copies (source_id, path, size, modified, asset_id)
                 SELECT id, name, 1, 1, id FROM assets;
             INSERT INTO archive_copies (volume, path, asset_id, state)
                 SELECT 'field', name, id, 'verified' FROM assets;",
        )
        .unwrap();
    let only = Filter { only_on: Some(archive()), ..Filter::default() };
    assert_eq!(found(&catalog, &only), [on_card]);
    assert_eq!(catalog.single_locations().unwrap(), 1);
    let page = catalog.page(&Filter::default(), None, 9).unwrap();
    let alone: Vec<_> = page.iter().map(|e| (e.capture, e.single)).collect();
    assert_eq!(alone, [(in_cloud, false), (on_card, true)]);
    let bare = add(&catalog, "c.JPG", "2025-01-01T10:00:00");
    let order: Vec<_> = catalog
        .page_in_order(&Filter::default(), Order::Safety, 0, 9)
        .unwrap()
        .into_iter()
        .map(|e| e.capture)
        .collect();
    assert_eq!(order, [bare, on_card, in_cloud], "the least safe comes first");
    for (index, capture) in (0..).zip(order) {
        let place = catalog.place(&Filter::default(), Order::Safety, capture).unwrap();
        assert_eq!(place, Some(index));
    }
    let lasting = |capture: i64| -> Vec<bool> {
        let files = catalog.evidence(capture).unwrap();
        files[0].copies.iter().map(|copy| copy.lasting).collect()
    };
    assert_eq!((lasting(on_card), lasting(in_cloud)), (vec![false, true], vec![true, true]));
}

#[test]
fn a_search_finds_cameras_lenses_dates_and_kinds() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let lake = add(&catalog, "Lake/DSCF1.RAF", "2026-07-14T10:00:00");
    let boat = add(&catalog, "Lake/boat.MOV", "2026-07-15T10:00:00");
    let march = add(&catalog, "x/IMG_2.JPG", "2025-03-01T10:00:00");
    let undated = add(&catalog, "x/July.JPG", "");
    catalog
        .db
        .execute_batch(
            "UPDATE assets SET camera = 'FUJIFILM X-T5', lens = 'XF16-55mmF2.8 R LM WR'
             WHERE id = 1;",
        )
        .unwrap();
    catalog.set_keyword(&[march], "Morning light", true).unwrap();
    let find = |text: &str| {
        let found_by = found(&catalog, &Filter { name: Some(text.into()), ..Filter::default() });
        // A search can be kept as a Smart Album, which has to find the same.
        if let Some(rule) = catalog.search_rule(text, &[]).unwrap() {
            let within = Within { set: Set::Rule(rule), undecided: false, archive: archive() };
            let kept = Filter { within: vec![within], ..Filter::default() };
            assert_eq!(found(&catalog, &kept), found_by, "{text}");
        }
        found_by
    };
    assert_eq!(find("x-t5"), [lake]);
    assert_eq!(find("fujifilm 16-55"), [lake]);
    assert_eq!(find("july"), [boat, lake, undated], "a name counts as well");
    assert_eq!(find("lake july 2026 raw"), [lake]);
    assert_eq!(find("video"), [boat]);
    assert_eq!(find("photos"), [lake, march, undated]);
    assert_eq!(find("2025"), [march]);
    assert_eq!(find("2026-07"), [boat, lake]);
    assert_eq!(find("2026-07-15"), [boat]);
    assert_eq!(find("light morning"), [march], "the words can come in any order");
    assert!(find("lake 2025").is_empty(), "every word has to be there");
    for (text, before) in [
        ("2025", "2026"),
        ("2025-12", "2026-01"),
        ("2024-02-29", "2024-03-01"),
        ("2024-02-28", "2024-02-29"),
        ("2025-02-28", "2025-03-01"),
        ("2025-12-31", "2026-01-01"),
    ] {
        let Some(Rule::Any(any)) = catalog.search_rule(text, &[]).unwrap() else {
            panic!("{text}")
        };
        let taken = Criterion::Taken { from: text.into(), before: before.into() };
        assert!(any.contains(&Rule::Is(taken)), "{text}: {any:?}");
    }
    assert_eq!(find("  "), [boat, lake, march, undated]);
    assert!(find("\"").is_empty());
}

/// The grid keeps its place when a photo leaves it, so it asks where that photo would be.
#[test]
fn a_photo_has_a_place_even_where_it_is_not_shown() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let ids: Vec<_> = [("e", 3), ("d", 1), ("c", 2), ("b", 2), ("a", 0)]
        .iter()
        .map(|(name, day)| {
            let day = if *day == 0 { String::new() } else { format!("2026-01-0{day}T10:00:00") };
            add(&catalog, &format!("{name}.JPG"), &day)
        })
        .collect();
    catalog.mark(&[ids[2]], Mark::Rating(4)).unwrap();
    catalog.mark(&[ids[1], ids[3]], Mark::Gathered(true)).unwrap();
    let orders =
        [Order::Newest, Order::Oldest, Order::Added, Order::Rating, Order::Name, Order::Safety];
    for order in orders {
        let page = catalog.page_in_order(&Filter::default(), order, 0, 9).unwrap();
        for (index, entry) in page.iter().enumerate() {
            let place = catalog.place(&Filter::default(), order, entry.capture).unwrap();
            assert_eq!(place, Some(index as u64), "{order:?}");
        }
        // With one photo gone, its place belongs to the one that came after it.
        let gathered = Filter { gathered: true, ..Filter::default() };
        for (index, entry) in page.iter().enumerate() {
            let before = page[..index].iter().filter(|e| e.gathered).count() as u64;
            let place = catalog.place(&gathered, order, entry.capture).unwrap();
            assert_eq!(place, Some(before), "{order:?}");
        }
        assert_eq!(catalog.shown(&gathered, &ids).unwrap(), [ids[1], ids[3]]);
    }
    assert_eq!(catalog.place(&Filter::default(), Order::Newest, 999).unwrap(), None);
    let pairing = pair(&catalog, ids[0], ids[1]);
    catalog.answer_pairing(pairing, true).unwrap();
    assert_eq!(catalog.shown(&Filter::default(), &[ids[1]]).unwrap(), [ids[0]]);
}

/// The panel in the sidebar must not call everything queued.
#[test]
fn files_without_a_verified_copy_are_told_apart() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    for name in ["safe", "lost", "moving", "stopped", "never"] {
        add(&catalog, &format!("{name}.JPG"), "2026-01-01T10:00:00");
    }
    catalog
        .db
        .execute_batch(
            "INSERT INTO sources (id, identity, label) VALUES (1, 'c', 'Card');
             INSERT INTO batches (id, source_id, scope) VALUES (1, 1, 'everything'),
                 (2, 1, 'everything');
             INSERT INTO batch_items (batch_id, path, kind, state, asset_id) VALUES
                 (1, 'moving.JPG', 'image', 'awaiting-verification', 3),
                 (1, 'stopped.JPG', 'image', 'attention:checksum-mismatch', 4),
                 (1, 'unread1.JPG', 'image', 'pending', NULL),
                 (1, 'unread2.JPG', 'image', 'pending', NULL),
                 (1, 'gone.JPG', 'image', 'attention:source-missing', NULL),
                 (1, 'again.JPG', 'image', 'attention:source-unreadable', NULL),
                 (2, 'again.JPG', 'image', 'verified', 1);
             INSERT INTO archive_copies (volume, path, asset_id, state, loss) VALUES
                 ('field', 'safe', 1, 'verified', NULL), ('field', 'lost', 2, 'missing', 'open'),
                 ('field', 'stopped', 4, 'damaged', NULL);",
        )
        .unwrap();
    let outlook = catalog.outlook(&archive()).unwrap();
    assert_eq!(outlook, Outlook { queued: 3, missing: 1, unchecked: 0, attention: 3 });
}
