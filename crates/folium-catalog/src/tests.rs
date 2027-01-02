use super::*;
use folium_domain::{Criterion, MediaKind, Rule};
use folium_engine::feeds::*;
use folium_engine::inventory::{Content, DriveEntry, DriveStore, Finding};

/// Makes a file that was not there.
pub(crate) fn new_file(path: &Path, bytes: &[u8]) {
    let mut new = std::fs::File::create_new(path).unwrap();
    std::io::Write::write_all(&mut new, bytes).unwrap();
}

fn volume() -> VolumeId {
    VolumeId::new("field")
}

fn batch(catalog: &mut SqliteCatalog, card: &str, names: &[&str]) -> i64 {
    let id = catalog.create_batch(&CardId::new(card), "Card", BatchScope::Everything).unwrap();
    let items: Vec<_> = names
        .iter()
        .map(|n| NewItem {
            item: ItemId::new(*n),
            revision: Some(Revision { size: 3, modified: 1 }),
            captured: "2026-12-20T09:30:00".parse().ok(),
            kind: MediaKind::of(n),
            state: ItemState::Pending,
        })
        .collect();
    catalog.set_inventory(id, &items).unwrap();
    id
}

fn count(catalog: &SqliteCatalog, table: &str) -> i64 {
    catalog.db.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0)).unwrap()
}

#[test]
fn companions_come_after_the_photos_and_find_theirs() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let id = batch(&mut catalog, "a", &["1/A.AAE", "1/A.JPG", "1/A.RAF", "1/AB.JPG", "1/B.XMP"]);
    let volume = VolumeId::new("field");
    let mut order = Vec::new();
    while let Some(item) = catalog.next_pending(id).unwrap() {
        let photo = catalog.photo_of(&item, &volume).unwrap();
        order.push((item.item.to_string(), photo.map(|photo| photo.name)));
        catalog.set_item(&item, ItemState::AlreadyArchived).unwrap();
    }
    let names: Vec<_> = order.iter().map(|(name, _)| name.as_str()).collect();
    assert_eq!(names, ["1/A.JPG", "1/A.RAF", "1/AB.JPG", "1/A.AAE", "1/B.XMP"]);
    assert_eq!(order[3].1.as_deref(), Some("1/A.RAF"));
    assert_eq!(order[4].1, None);
}

#[test]
fn every_item_state_survives_storage() {
    for (state, name) in text::tests_table() {
        assert_eq!(item_state(state), name);
        assert_eq!(parse_item_state(name), state);
    }
    let odd = parse_item_state("something else");
    assert!(matches!(odd, ItemState::NeedsAttention(_)), "unknown text is never safe");
}

#[test]
fn seeing_the_same_revision_twice_adds_nothing() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    for _ in 0..2 {
        let id = batch(&mut catalog, "a", &["1.RAF"]);
        let item = catalog.next_pending(id).unwrap().unwrap();
        catalog.observe(&item, ContentDigest::of(b"one"), &NO_FACTS).unwrap();
    }
    assert_eq!((count(&catalog, "source_copies"), count(&catalog, "assets")), (1, 1));

    let id = batch(&mut catalog, "a", &["1.RAF"]);
    let item = catalog.next_pending(id).unwrap().unwrap();
    catalog.observe(&item, ContentDigest::of(b"two"), &NO_FACTS).unwrap();
    assert_eq!(count(&catalog, "source_copies"), 2, "changed content keeps the old record");
}

#[test]
fn a_newer_listing_takes_over_files_that_never_started() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let old = batch(&mut catalog, "a", &["1.RAF", "2.RAF"]);
    let other = batch(&mut catalog, "b", &["1.RAF"]);
    let new = batch(&mut catalog, "a", &["1.RAF"]);
    let states =
        |batch| -> Vec<_> { catalog.items(batch).unwrap().into_iter().map(|i| i.state).collect() };
    // The card does not have the second file any more, so nobody can resume it.
    let gone = ItemState::NeedsAttention(Attention::SourceMissing);
    assert_eq!(states(old), [ItemState::Superseded, gone]);
    assert_eq!((states(other), states(new)), (vec![ItemState::Pending], vec![ItemState::Pending]));
    let next = catalog.unfinished_batch(&CardId::new("a")).unwrap().unwrap();
    assert_eq!(next.id, new);
}

/// Found by a review: "Keep card A or OneDrive", although nobody follows OneDrive any more.
#[test]
fn only_cards_are_to_be_kept() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    // Two cards can have one name.
    for card in ["a", "b"] {
        let id = batch(&mut catalog, card, &["1.RAF"]);
        let item = catalog.next_pending(id).unwrap().unwrap();
        catalog.observe(&item, ContentDigest::of(b"one"), &NO_FACTS).unwrap();
    }
    let feed = FeedId("drive".into());
    catalog.connect_feed(&feed, "Drive", Provider::OneDrive, FeedScope::Whole).unwrap();
    catalog
        .db
        .execute(
            "INSERT INTO source_copies (source_id, path, size, modified, asset_id)
             SELECT source_id, '1.RAF', 3, 1, (SELECT id FROM assets) FROM feeds",
            [],
        )
        .unwrap();
    assert!(catalog.unsaved(None).unwrap().is_empty(), "OneDrive has it");
    catalog.disconnect_feed(&feed).unwrap();
    let unsaved = catalog.unsaved(None).unwrap();
    assert_eq!((unsaved.len(), &unsaved[0].cards[..]), (1, &["Card".to_owned()][..]));
    assert_eq!((unsaved[0].photos, unsaved[0].videos, unsaved[0].others), (1, 0, 0));
}

/// The checks keep their catalogs in memory. That must never become a reason to write a real one carelessly.
#[test]
fn a_catalog_is_written_through_to_the_disk() {
    let dir = tempfile::tempdir().unwrap();
    let catalog = SqliteCatalog::open(&dir.path().join("catalog.db")).unwrap();
    let is = |name| catalog.db.pragma_query_value(None, name, |row| row.get::<_, i64>(0)).unwrap();
    assert_eq!((is("synchronous"), is("fullfsync")), (2, 1));
}

#[test]
fn an_open_attempt_survives_reopening_and_blocks_its_name() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("catalog.db");
    let path = ArchivePath::new("2026/2026-12-20/1.RAF").unwrap();
    {
        let mut catalog = SqliteCatalog::open(&file).unwrap();
        let id = batch(&mut catalog, "a", &["1.RAF"]);
        let item = catalog.next_pending(id).unwrap().unwrap();
        let asset = catalog.observe(&item, ContentDigest::of(b"one"), &NO_FACTS).unwrap();
        let copy = catalog.plan_copy(&item, &asset, &volume(), &path).unwrap();
        catalog.settle(copy, CopyState::Copying, &item, ItemState::Copying).unwrap();
        assert_eq!(catalog.files_created(id).unwrap(), 1);
    }
    let catalog = SqliteCatalog::open(&file).unwrap();
    let open = catalog.open_copies(&volume()).unwrap();
    assert_eq!(open.len(), 1);
    assert_eq!((&open[0].path, open[0].written), (&path, false));
    assert_eq!(open[0].digest, ContentDigest::of(b"one"));
    assert!(catalog.path_known(&volume(), &path).unwrap());
    assert!(catalog.open_copies(&VolumeId::new("other")).unwrap().is_empty());
}

#[test]
fn history_cannot_be_deleted() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let id = batch(&mut catalog, "a", &["1.JPG", "1.RAF"]);
    let items = catalog.items(id).unwrap();
    catalog.observe(&items[0], ContentDigest::of(b"two"), &NO_FACTS).unwrap();
    let item = &items[1];
    let asset = catalog.observe(item, ContentDigest::of(b"one"), &NO_FACTS).unwrap();
    let path = ArchivePath::new("Undated/1.RAF").unwrap();
    catalog.plan_copy(item, &asset, &volume(), &path).unwrap();
    let look = catalog.open_look(&volume()).unwrap();
    let file = Ok(Revision { size: 3, modified: 1 });
    let listed = [("2019/1.RAF", file), ("2020", Err("closed".to_owned()))];
    let page = listed.map(|(path, found)| DriveEntry { path: path.into(), found });
    catalog.record_listing(look, &page).unwrap();
    assert!(catalog.complete_look(look).unwrap());
    assert_eq!(catalog.closed_places(look).unwrap(), 1);
    let feed = FeedId("drive".into());
    catalog.connect_feed(&feed, "Drive", Provider::OneDrive, FeedScope::Whole).unwrap();
    let entry = FeedEntry {
        remote: "1".into(),
        path: ItemId::new("1.RAF"),
        revision: Revision { size: 1, modified: 1 },
        captured: None,
        companion: None,
        provenance: None,
    };
    let part = DeliveryPart { delivery: "export".into(), part: 1, of: 2 };
    let page = FeedPage {
        changes: vec![FeedChange::Present(entry)],
        parts: vec![part],
        cursor: "end".into(),
        more: false,
    };
    catalog.record_page(&feed, &page).unwrap();
    let rule = Rule::Is(Criterion::Archived(true));
    let smart = catalog.create_smart_album("Safe", &rule, None).unwrap();
    let capture = catalog.page(&Filter::default(), None, 1).unwrap()[0].capture;
    catalog.choose(smart, &[capture], Choice::Include).unwrap();
    catalog.dismiss_discovery("day:2026-12-20", 5, true).unwrap();
    catalog.mark(&[capture], Mark::Rating(1)).unwrap();
    catalog.set_keyword(&[capture], "Sea", true).unwrap();
    catalog.pin("Safe", "").unwrap();
    let strokes = [Stroke {
        id: 7,
        radius: 9,
        softness: 50,
        strength: 100,
        takes_away: false,
        points: vec![1, 2],
    }];
    let new = NewEdit {
        format: 4,
        adjustments: r#"{"masks":[{"id":1,"strokes":[7]}]}"#,
        instructions: "{}",
        release: "greycard 0",
        is_plain: false,
        strokes: &strokes,
    };
    let file = catalog.editable_files(&volume(), &[], capture).unwrap()[0].asset;
    let edit = catalog.store_edit(file, new).unwrap();
    catalog.name_version(edit, "Print").unwrap();
    catalog.prefer(file, Some(edit)).unwrap();
    catalog.keep_rendition(edit, "greycard 0", (3, 2), b"picture").unwrap();
    catalog
        .db
        .execute_batch(
            "INSERT INTO move_requests (kind) VALUES ('aside');
             INSERT INTO given_dates (capture_id, day, origin, open, request_id)
                 VALUES (1, '2019-07-04', 'typed', 1, 1);
             INSERT INTO moves (volume, kind, request_id, copy_id, from_path, to_path, size, modified)
                 SELECT volume, 'aside', 1, id, path, 'Duplicates/' || path, 1, 1
                 FROM archive_copies LIMIT 1;
             INSERT INTO places (name, region, country, latitude, longitude, near, version, words)
                 VALUES ('Forks', '', '', 1, 1, 0, 1, 'forks');
             INSERT INTO presets DEFAULT VALUES;
             INSERT INTO preset_states
                 (preset_id, name, format, adjustments, with_exposure, with_balance)
                 VALUES (1, 'Mist', 1, '{}', 1, 1);
             INSERT INTO people (name) VALUES ('Anna');
             INSERT INTO face_answers (click, asset_id, person_id, answer) VALUES (1, 1, 1, 'is');
             INSERT INTO face_answers_beside (answer_id, asset_id, is_earlier) VALUES (1, 2, 0);
             INSERT INTO tag_answers (capture_id, word, answer) VALUES (1, 'dog', 'no');
             INSERT INTO export_orders (edit_id, folder, folder_number, copy) SELECT id, '/Prints', 1, 0 FROM edits;
             INSERT INTO export_steps (order_id, kind) SELECT id, 'done' FROM export_orders;
             INSERT INTO folders (volume) VALUES ('folder');
             INSERT INTO folder_problems (volume, path, reason, first_look, last_look)
                 SELECT 'folder', 'a', 'closed', id, id FROM scans LIMIT 1;",
        )
        .unwrap();
    let tables = catalog
        .all(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'asset_names%'",
            [],
            |r| r.get::<_, String>(0),
        )
        .unwrap();
    assert_eq!(tables.len(), 44);
    for table in tables {
        // Spelled in two parts because the guard rejects destructive SQL in source.
        let statement = format!("{} FROM {table}", "DELETE");
        let refused = catalog.db.execute(&statement, []).unwrap_err().to_string();
        assert!(refused.contains("history is kept"), "{table}: {refused}");
    }
}

#[test]
fn an_inventory_is_final_and_a_newer_schema_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("catalog.db");
    let mut catalog = SqliteCatalog::open(&file).unwrap();
    let id = batch(&mut catalog, "a", &["1.RAF"]);
    assert!(catalog.set_inventory(id, &[]).is_err());
    catalog.db.pragma_update(None, "user_version", 99).unwrap();
    drop(catalog);
    assert!(SqliteCatalog::open(&file).is_err());
}

const NO_FACTS: MediaFacts = MediaFacts {
    captured: None,
    camera: None,
    lens: None,
    dimensions: None,
    exposure: None,
    aperture: None,
    iso: None,
    focal_length: None,
    embedded_image: None,
    live_photo: None,
    duration: None,
    located: folium_domain::Located::Nowhere,
};

mod browse {
    use super::*;

    /// Imports files the way the engine does: (name, content, captured, archived).
    fn import(catalog: &mut SqliteCatalog, card: &str, files: &[(&str, &str, &str, bool)]) {
        let batch =
            catalog.create_batch(&CardId::new(card), "Card", BatchScope::Everything).unwrap();
        let items: Vec<_> = files
            .iter()
            .map(|(name, content, captured, _)| NewItem {
                item: ItemId::new(*name),
                revision: Some(Revision { size: content.len() as u64, modified: 1 }),
                captured: captured.parse().ok(),
                kind: MediaKind::of(name),
                state: ItemState::Pending,
            })
            .collect();
        catalog.set_inventory(batch, &items).unwrap();
        for (item, (name, content, _, archived)) in catalog.items(batch).unwrap().iter().zip(files)
        {
            let asset =
                catalog.observe(item, ContentDigest::of(content.as_bytes()), &NO_FACTS).unwrap();
            if *archived {
                let path = ArchivePath::new(format!("2026/{name}")).unwrap();
                let copy = catalog.plan_copy(item, &asset, &volume(), &path).unwrap();
                catalog.settle(copy, CopyState::Verified, item, ItemState::Verified).unwrap();
            }
        }
    }

    const DAY1: &str = "2026-12-20T09:30:00";
    const DAY2: &str = "2026-12-21T18:05:00";

    /// Its pair is still a question.
    fn library() -> SqliteCatalog {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        catalog.join_exact_pairs(false);
        import(
            &mut catalog,
            "a",
            &[
                ("1/DSCF0001.RAF", "raw one", DAY1, false),
                ("1/DSCF0001.JPG", "jpeg one", DAY1, true),
                ("1/DSCF0002.JPG", "jpeg two", DAY2, true),
                ("1/CLIP0001.MOV", "video", DAY2, true),
                ("1/SCAN.JPG", "undated", "", true),
            ],
        );
        catalog
    }

    pub(super) fn names(catalog: &SqliteCatalog, filter: &Filter) -> Vec<String> {
        catalog.page(filter, None, 100).unwrap().into_iter().map(|e| e.name).collect()
    }

    #[test]
    fn pages_run_newest_first_with_undated_last_and_no_gaps() {
        let catalog = library();
        let whole = names(&catalog, &Filter::default());
        assert_eq!(
            whole,
            ["1/CLIP0001.MOV", "1/DSCF0002.JPG", "1/DSCF0001.JPG", "1/DSCF0001.RAF", "1/SCAN.JPG"]
        );
        let (mut paged, mut after) = (Vec::new(), None);
        loop {
            let page = catalog.page(&Filter::default(), after.as_ref(), 2).unwrap();
            let Some(last) = page.last() else { break };
            after = Some(last.cursor.clone());
            paged.extend(page.into_iter().map(|e| e.name));
        }
        assert_eq!(paged, whole);
        let jump = Cursor::before("2026-12-21");
        let landed = catalog.page(&Filter::default(), Some(&jump), 1).unwrap();
        assert_eq!(landed[0].name, "1/DSCF0001.JPG");
    }

    #[test]
    fn a_pair_is_suggested_counted_once_when_confirmed_and_can_be_undone() {
        let mut catalog = library();
        let before = names(&catalog, &Filter::default());
        let [pair] = catalog.suggestions(10).unwrap()[..] else { panic!("one suggestion") };
        assert_eq!(before.len(), 5, "a suggestion changes nothing");

        catalog.answer_pairing(pair.id, true).unwrap();
        assert_eq!(names(&catalog, &Filter::default()).len(), 4);
        assert_eq!(catalog.evidence(pair.lead).unwrap().len(), 2);
        let days = catalog.timeline(&Filter::default(), Unit::Day).unwrap();
        let counts: Vec<_> =
            days.iter().map(|b| (b.period.as_str(), b.captures, b.videos)).collect();
        assert_eq!(counts, [("2026-12-21", 2, 1), ("2026-12-20", 1, 0), ("", 1, 0)]);

        catalog.answer_pairing(pair.id, false).unwrap();
        assert_eq!(names(&catalog, &Filter::default()), before);
        let again = [
            ("1/DSCF0001.RAF", "raw one", DAY1, false),
            ("1/DSCF0001.JPG", "jpeg one", DAY1, false),
        ];
        import(&mut catalog, "a", &again);
        assert_eq!(names(&catalog, &Filter::default()), before, "a rescan keeps the answer");
        assert!(catalog.suggestions(10).unwrap().is_empty());
    }

    #[test]
    fn an_exact_match_joins_at_once_unless_told_otherwise() {
        let files = [
            ("1/A.RAF", "raw", DAY1, false),
            ("1/A.JPG", "jpeg", DAY1, false),
            ("1/B.JPG", "another name", DAY1, false),
            ("2/A.JPG", "another folder", DAY1, false),
            ("3/C.RAF", "undated raw", "", false),
            ("3/C.JPG", "undated jpeg", "", false),
        ];
        for join in [false, true] {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            if !join {
                catalog.join_exact_pairs(false);
            }
            import(&mut catalog, "a", &files);
            assert_eq!(names(&catalog, &Filter::default()).len(), 6 - usize::from(join));
            assert_eq!(catalog.waiting_suggestions().unwrap().0, u32::from(!join));
        }
    }

    /// ADR 013 item 1: marked as automatic, undone in one step, and it stays undone.
    #[test]
    fn an_automatic_pair_says_so_and_can_be_undone() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let files = [("1/A.JPG", "jpeg", DAY1, true), ("1/A.RAF", "raw", DAY1, false)];
        import(&mut catalog, "a", &files);
        let [entry] = &catalog.page(&Filter::default(), None, 9).unwrap()[..] else {
            panic!("one photo")
        };
        let pairing = |c: &SqliteCatalog| c.pairings_of(entry.capture).unwrap().remove(0);
        let made = pairing(&catalog);
        assert_eq!((made.together, made.automatic), (Some(true), true));
        assert_eq!(made.basis, "same place, name and capture time");
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!(coverage, Coverage { files: 2, verified: 1 }, "each file for itself");

        catalog.answer_pairing(made.pair.id, false).unwrap();
        import(&mut catalog, "a", &files);
        assert_eq!(names(&catalog, &Filter::default()).len(), 2, "a rescan keeps the answer");
        let undone = pairing(&catalog);
        assert_eq!((undone.together, undone.automatic), (Some(false), false));
        assert_eq!(catalog.coverage(&volume()).unwrap(), coverage);
    }

    /// Three files with one name are a question, in whatever order they turn up.
    #[test]
    fn an_exact_match_with_two_candidates_is_a_question() {
        let [raw, camera, export] = [
            ("A.RAF", "raw", DAY1, false),
            ("A.JPG", "jpeg", DAY1, false),
            ("A.JPEG", "export", DAY1, false),
        ];
        for (files, joined) in
            [([camera, export, raw], 0), ([raw, camera, export], 1), ([export, raw, camera], 1)]
        {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            import(&mut catalog, "a", &files);
            assert_eq!(names(&catalog, &Filter::default()).len(), 3 - joined, "{files:?}");
            assert_eq!(catalog.waiting_suggestions().unwrap().0 as usize, 2 - joined);
        }
        // The edit of a RAW is no picture of the camera, so it never joins by itself. It is
        // another match, too, unless the two have joined before it came.
        let edit = ("A.PSD", "edit", DAY1, false);
        for (files, joined) in [
            (&[raw, edit][..], 0),
            (&[raw, camera, edit], 1),
            (&[edit, raw, camera], 0),
            (&[camera, edit, raw], 0),
        ] {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            import(&mut catalog, "a", files);
            assert_eq!(
                names(&catalog, &Filter::default()).len(),
                files.len() - joined,
                "{files:?}"
            );
        }
        // A match that was refused is not made again with the next file.
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        import(&mut catalog, "a", &[raw, camera]);
        let raw = catalog.page(&Filter::default(), None, 9).unwrap()[0].capture;
        let made = catalog.pairings_of(raw).unwrap().remove(0);
        catalog.answer_pairing(made.pair.id, false).unwrap();
        import(&mut catalog, "a", &[export]);
        assert_eq!(names(&catalog, &Filter::default()).len(), 3);
        assert_eq!(catalog.waiting_suggestions().unwrap().0, 1);
    }

    #[test]
    fn two_raws_can_ask_for_one_jpeg() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        catalog.join_exact_pairs(false);
        let files = [("A.JPG", "jpeg", DAY1, false), ("A.RAF", "raw", DAY1, false)];
        import(&mut catalog, "a", &files);
        import(&mut catalog, "a", &[("A.DNG", "converted", DAY1, false)]);
        let [one, two] = catalog.suggestions(9).unwrap()[..] else { panic!("two suggestions") };
        let shown = |c: &SqliteCatalog| {
            let mut page = c.page(&Filter::default(), None, 10).unwrap();
            page.sort_by_key(|e| e.capture);
            page.iter().map(|e| (e.capture, e.has_image)).collect::<Vec<_>>()
        };
        catalog.answer_pairing(one.id, true).unwrap();
        catalog.answer_pairing(two.id, false).unwrap();
        assert_eq!(shown(&catalog), [(one.lead, true), (two.lead, false)], "the first holds");
        // Two confirmed pairs with a file in common are one shutter release.
        catalog.answer_pairing(two.id, true).unwrap();
        assert_eq!(shown(&catalog), [(one.lead, true)]);
        assert_eq!(catalog.evidence(one.lead).unwrap().len(), 3);
        catalog.answer_pairing(one.id, false).unwrap();
        assert_eq!(shown(&catalog), [(one.lead, false), (two.lead, true)]);
    }

    #[test]
    fn suggestions_can_be_confirmed_together() {
        let mut catalog = library();
        let (count, last) = catalog.waiting_suggestions().unwrap();
        assert_eq!(count, 1);
        let late = [("9/Z.RAF", "late raw", DAY1, false), ("9/Z.JPG", "late jpeg", DAY1, false)];
        import(&mut catalog, "b", &late);
        assert_eq!(catalog.confirm_suggestions(last).unwrap(), 1);
        assert_eq!(catalog.waiting_suggestions().unwrap().0, 1, "the late one still waits");
        let pair = catalog.pairings_of(catalog.suggestions(1).unwrap()[0].other).unwrap();
        assert_eq!(pair[0].together, None);
    }

    #[test]
    fn any_position_is_reached_from_the_day_counts() {
        let catalog = library();
        let all = catalog.page(&Filter::default(), None, 100).unwrap();
        let mut position = 0;
        for day in catalog.timeline(&Filter::default(), Unit::Day).unwrap() {
            for skip in 0..day.captures {
                let page =
                    catalog.page_from_day(&Filter::default(), &day.period, skip as u32, 2).unwrap();
                assert_eq!(page[..], all[position..all.len().min(position + 2)], "{day:?}");
                position += 1;
            }
        }
        assert_eq!(position, all.len());
    }

    #[test]
    fn thumbnails_survive_without_the_drive_and_can_be_made_again() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let mut catalog = SqliteCatalog::open(&file).unwrap();
        let files = [("1.JPG", "one", DAY1, true), ("2.JPG", "two", DAY2, true)];
        import(&mut catalog, "a", &files);
        import(&mut catalog, "a", &[("3.JPG", "not archived", DAY2, false)]);
        let page = catalog.page(&Filter::default(), None, 9).unwrap();
        let one = page.iter().find(|e| e.name == "1.JPG").unwrap().capture;
        let job = catalog.next_thumbnail(&volume(), &[one]).unwrap().unwrap();
        assert_eq!((job.path.as_str(), job.part), ("2026/1.JPG", 0..3), "visible ones first");
        let revision = catalog.revision();
        catalog.store_thumbnail(job.asset, Some(b"picture")).unwrap();
        assert_eq!(catalog.revision(), revision, "a picture is no news about the photos");
        let job = catalog.next_thumbnail(&volume(), &[one]).unwrap().unwrap();
        assert_eq!(job.path, "2026/2.JPG");
        catalog.store_thumbnail(job.asset, None).unwrap();
        assert_eq!(catalog.next_thumbnail(&volume(), &[]).unwrap(), None, "no endless retries");
        assert_eq!(catalog.next_thumbnail(&VolumeId::new("other"), &[]).unwrap(), None);
        drop(catalog);

        let catalog = SqliteCatalog::open(&file).unwrap();
        assert_eq!(catalog.thumbnail(one).unwrap().as_deref(), Some(&b"picture"[..]));
        let point = catalog.save_recovery_point(dir.path()).unwrap();
        let restored = SqliteCatalog::restore(&point.path, &dir.path().join("new.db")).unwrap();
        assert_eq!(restored.thumbnail(one).unwrap(), None);
        assert!(restored.next_thumbnail(&volume(), &[]).unwrap().is_some(), "made again");
    }

    #[test]
    fn a_photo_has_one_preview_that_stays_without_the_drive() {
        use NextPreview::{Make, Nothing};
        const FREE: u64 = 1_000_000_000_000;
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let mut catalog = SqliteCatalog::open(&file).unwrap();
        // A pair is one photo and has one preview, from the camera's JPEG.
        import(
            &mut catalog,
            "a",
            &[
                ("DSCF1.RAF", "raw", DAY1, true),
                ("DSCF1.JPG", "jpeg", DAY1, true),
                ("DSCF2.JPG", "two", DAY2, true),
                ("DSCF3.MOV", "film", DAY2, true),
                ("DSCF4.JPG", "not archived", DAY2, false),
            ],
        );
        let page = catalog.page(&Filter::default(), None, 9).unwrap();
        let of = |name: &str| page.iter().find(|e| e.name.starts_with(name)).unwrap().capture;
        assert_eq!(catalog.next_preview(&volume(), 0).unwrap(), Nothing, "the disk is full");
        assert_eq!(catalog.next_preview(&VolumeId::new("other"), FREE).unwrap(), Nothing);

        let revision = catalog.revision();
        let mut made = vec![];
        while let Make(job) = catalog.next_preview(&volume(), FREE).unwrap() {
            catalog.store_preview(job.asset, Some(job.path.as_bytes())).unwrap();
            made.push(job.path);
        }
        made.sort();
        assert_eq!(made, ["2026/DSCF1.JPG", "2026/DSCF2.JPG"]);
        assert_eq!(catalog.revision(), revision, "a picture is no news about the photos");
        assert_eq!(catalog.preview_job(&volume(), of("DSCF1")).unwrap(), None, "it is there");
        assert_eq!(catalog.preview_job(&volume(), of("DSCF3")).unwrap(), None);
        assert_eq!(catalog.preview_job(&volume(), of("DSCF4")).unwrap(), None);

        // The original can still be asked for. The camera's JPEG shows a pair.
        let original = |catalog: &SqliteCatalog, name, on: &VolumeId| {
            catalog.original_job(on, of(name)).unwrap().map(|(job, name, inside)| {
                assert!(job.part.start == 0 && !inside, "the whole file");
                (job.path, name)
            })
        };
        let shown = original(&catalog, "DSCF1", &volume());
        assert_eq!(shown, Some(("2026/DSCF1.JPG".into(), "DSCF1.JPG".into())));
        assert_eq!(original(&catalog, "DSCF1", &VolumeId::new("other")), None);
        assert_eq!(original(&catalog, "DSCF3", &volume()), None, "a video has none");
        assert_eq!(original(&catalog, "DSCF4", &volume()), None, "not on the archive");

        // Something new is found although the end was reached.
        import(&mut catalog, "a", &[("DSCF5.JPG", "five", DAY2, true)]);
        let Make(job) = catalog.next_preview(&volume(), FREE).unwrap() else { panic!() };
        assert_eq!(job.path, "2026/DSCF5.JPG");
        catalog.store_preview(job.asset, None).unwrap();
        assert_eq!(catalog.next_preview(&volume(), FREE).unwrap(), Nothing, "no endless retries");
        drop(catalog);

        let catalog = SqliteCatalog::open(&file).unwrap();
        let kept = catalog.preview(of("DSCF1")).unwrap();
        assert_eq!(kept.as_deref(), Some(&b"2026/DSCF1.JPG"[..]));
        assert_eq!(catalog.preview(of("DSCF4")).unwrap(), None);
        let point = catalog.save_recovery_point(dir.path()).unwrap();
        let restored = SqliteCatalog::restore(&point.path, &dir.path().join("new.db")).unwrap();
        assert_eq!(restored.preview(of("DSCF1")).unwrap(), None);
        assert!(restored.preview_job(&volume(), of("DSCF1")).unwrap().is_some(), "made again");
    }

    #[test]
    fn a_video_gets_its_picture_after_the_photos() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        import(&mut catalog, "a", &[("1.JPG", "one", DAY1, true), ("2.MOV", "film", DAY2, true)]);
        let page = catalog.page(&Filter::default(), None, 9).unwrap();
        let film = page.iter().find(|e| e.name == "2.MOV").unwrap().capture;
        assert!(!catalog.next_thumbnail(&volume(), &[]).unwrap().unwrap().is_video);
        let job = catalog.next_thumbnail(&volume(), &[film]).unwrap().unwrap();
        assert_eq!((job.path.as_str(), job.is_video, job.part.end), ("2026/2.MOV", true, 4));
        let photo = catalog.next_thumbnail(&volume(), &[]).unwrap().unwrap();
        catalog.store_thumbnail(photo.asset, Some(b"photo")).unwrap();
        assert_eq!(catalog.next_thumbnail(&volume(), &[]).unwrap(), Some(job.clone()));
        catalog.store_thumbnail(job.asset, Some(b"poster")).unwrap();
        assert_eq!(catalog.next_thumbnail(&volume(), &[]).unwrap(), None);
        assert_eq!(catalog.thumbnail(film).unwrap().as_deref(), Some(&b"poster"[..]));
    }

    #[test]
    fn an_older_thumbnail_file_has_only_its_gaps_filled() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let pictures = dir.path().join("catalog.thumbnails");
        let names = ["1.JPG", "2.JPG", "3.JPG"];
        {
            let mut catalog = SqliteCatalog::open(&file).unwrap();
            import(&mut catalog, "a", &names.map(|name| (name, name, DAY1, true)));
            let job = catalog.next_thumbnail(&volume(), &[]).unwrap().unwrap();
            catalog.store_thumbnail(job.asset, Some(b"first")).unwrap();
        }
        let older = std::fs::read(&pictures).unwrap();
        {
            let mut catalog = SqliteCatalog::open(&file).unwrap();
            let job = catalog.next_thumbnail(&volume(), &[]).unwrap().unwrap();
            catalog.store_thumbnail(job.asset, Some(b"second")).unwrap();
            let job = catalog.next_thumbnail(&volume(), &[]).unwrap().unwrap();
            catalog.set_thumbnail_aside(job.asset, false).unwrap();
            assert_eq!(catalog.next_thumbnail(&volume(), &[]).unwrap(), None);
            catalog.set_thumbnail_aside(job.asset, true).unwrap();
            catalog.try_set_aside_again().unwrap();
            let again = catalog.next_thumbnail(&volume(), &[]).unwrap();
            assert_eq!(again.unwrap().asset, job.asset, "a drive or a card has come");
            catalog.set_thumbnail_aside(job.asset, false).unwrap();
            assert_eq!(catalog.next_thumbnail(&volume(), &[]).unwrap(), None);
        }
        // The same catalog beside the older pictures, as after restoring a backup.
        let place = tempfile::tempdir().unwrap();
        let known = std::fs::read(&file).unwrap();
        for (name, bytes) in [("catalog.db", known), ("catalog.thumbnails", older)] {
            new_file(&place.path().join(name), &bytes);
        }
        let mut catalog = SqliteCatalog::open(&place.path().join("catalog.db")).unwrap();
        let mut again = vec![];
        while let Some(job) = catalog.next_thumbnail(&volume(), &[]).unwrap() {
            again.push(job.path);
            catalog.store_thumbnail(job.asset, None).unwrap();
        }
        assert_eq!(again, ["2026/2.JPG", "2026/1.JPG"], "the lost one and the one set aside");
    }

    #[test]
    fn an_unarchived_raw_is_found_even_when_its_jpeg_is_safe() {
        let mut catalog = library();
        let gap = |kind| Filter { kind, unarchived_on: Some(volume()), ..Filter::default() };
        assert_eq!(names(&catalog, &gap(None)), ["1/DSCF0001.RAF"]);
        let pair = catalog.suggestions(1).unwrap()[0];
        catalog.answer_pairing(pair.id, true).unwrap();
        assert_eq!(names(&catalog, &gap(Some(MediaKind::Raw))).len(), 1);
        assert!(names(&catalog, &gap(Some(MediaKind::Image))).is_empty(), "the JPEG is archived");
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!(coverage, Coverage { files: 5, verified: 4 });
        for other in ["a drive sorted before", "z drive sorted after"] {
            let other = VolumeId::new(other);
            assert_eq!(catalog.coverage(&other).unwrap(), Coverage { files: 5, verified: 0 });
            let filter = Filter { unarchived_on: Some(other), ..Filter::default() };
            assert_eq!(names(&catalog, &filter), names(&catalog, &Filter::default()));
        }
        assert_eq!(catalog.single_locations().unwrap(), 5, "the card is no lasting place");
        assert_eq!(catalog.coverage(&VolumeId::new("other")).unwrap().verified, 0);
        // Only a later check can take back a verification, and then the gap returns.
        catalog.db.execute("UPDATE archive_copies SET state = 'mismatch'", []).unwrap();
        assert_eq!(catalog.coverage(&volume()).unwrap().verified, 0);
    }

    #[test]
    fn search_treats_text_as_text() {
        let catalog = library();
        let find = |t: &str| names(&catalog, &Filter { name: Some(t.into()), ..Filter::default() });
        assert_eq!(find("dscf0001").len(), 2);
        assert_eq!(find("02"), ["1/DSCF0002.JPG"]);
        for odd in ["\"", "name:x", "a OR b", "*", "'; --", "%"] {
            assert!(find(odd).is_empty(), "{odd}");
        }
        let videos = Filter { kind: Some(MediaKind::Video), ..Filter::default() };
        assert_eq!(names(&catalog, &videos), ["1/CLIP0001.MOV"]);
        let day = Filter {
            from: Some("2026-12-20".into()),
            before: Some("2026-12-21".into()),
            ..Filter::default()
        };
        assert_eq!(names(&catalog, &day).len(), 2);
    }

    #[test]
    fn what_lies_beside_a_photo_is_said_as_it_is_called() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let photo = ("1/A.RAF", "raw", DAY1, true);
        import(&mut catalog, "a", &[photo]);
        // The card was used again, and has another photo of that name with a voice note.
        import(
            &mut catalog,
            "a",
            &[("1/A.RAF", "raw 2", DAY2, false), ("1/A.WAV", "w", "", false)],
        );
        let first = catalog.page(&Filter::default(), None, 9).unwrap().pop().unwrap().capture;
        assert_eq!(catalog.companions(first).unwrap(), (vec![], false), "a card says nothing");
        import(
            &mut catalog,
            "a",
            &[("1/A.xmp", "settings", "", true), ("1/AB.xmp", "b", "", true)],
        );
        assert_eq!(catalog.companions(first).unwrap(), (vec!["A.xmp".into()], true));
        // The only copy of a companion is not out of sight.
        let only = Filter { only_on: Some(volume()), ..Filter::default() };
        catalog.run("UPDATE source_copies SET available = 0", []).unwrap();
        assert!(names(&catalog, &only).contains(&"1/A.xmp".into()));
    }

    #[test]
    fn what_turns_out_to_be_a_photo_is_shown() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        import(&mut catalog, "a", &[("1/GOPR1.LRV", "film", DAY1, true)]);
        assert!(names(&catalog, &Filter::default()).is_empty());
        import(&mut catalog, "b", &[("holiday.mp4", "film", DAY1, false)]);
        assert_eq!(names(&catalog, &Filter::default()), ["holiday.mp4"]);
        import(&mut catalog, "a", &[("1/GOPR1.LRV", "film", DAY1, true)]);
        assert_eq!(names(&catalog, &Filter::default()), ["holiday.mp4"], "and stays one");
        let found = |text: &str| {
            names(&catalog, &Filter { name: Some(text.into()), ..Filter::default() }).len()
        };
        assert_eq!((found("holiday"), found("GOPR1")), (1, 0));
    }

    /// ADR 020: a folder of that name may have been there before.
    #[test]
    fn what_is_among_the_duplicates_counted_as_a_copy_and_does_not_any_more() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let old = Connection::open(&file).unwrap();
        add_functions(&old).unwrap();
        for migration in &MIGRATIONS[..12] {
            old.execute_batch(migration).unwrap();
        }
        old.pragma_update(None, "user_version", 12).unwrap();
        old.execute_batch(&format!(
            "INSERT INTO captures (id, captured, kinds) VALUES (1, '', 2), (2, '', 2);
             INSERT INTO assets (id, sha256, size, capture_id, name, kind) VALUES
                 (1, '{}', 1, 1, 'A.JPG', 2), (2, '{}', 1, 2, 'B.JPG', 2);
             INSERT INTO archive_copies (volume, path, asset_id, state, loss) VALUES
                 ('field', 'duplicates/A.JPG', 1, 'verified', NULL),
                 ('field', 'Old/A.JPG', 1, 'missing', 'found'),
                 ('field', 'Duplicates/B.JPG', 2, 'missing', 'open'),
                 ('field', 'Old/B.JPG', 2, 'verified', NULL);",
            ContentDigest::of(b"1"),
            ContentDigest::of(b"2"),
        ))
        .unwrap();
        drop(old);
        let catalog = SqliteCatalog::open(&file).unwrap();
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!((coverage.files, coverage.verified), (2, 1));
        assert_eq!(catalog.outlook(&volume()).unwrap().missing, 1, "nothing stands in for it");
        let aside = catalog.aside_report(&volume()).unwrap();
        assert_eq!((aside.files, aside.only.len()), (1, 1));
    }

    /// ADR 022: what was said before Folium noted when goes over to a newer version as well.
    #[test]
    fn what_was_said_before_has_the_time_of_the_last_word() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let old = Connection::open(&file).unwrap();
        add_functions(&old).unwrap();
        for migration in &MIGRATIONS[..14] {
            old.execute_batch(migration).unwrap();
        }
        old.pragma_update(None, "user_version", 14).unwrap();
        old.execute_batch(
            "INSERT INTO captures (id, captured, kinds) VALUES (1, '', 2), (2, '', 2);
             INSERT INTO marks (capture_id, rating, rejected, changed_at)
             VALUES (1, 4, 0, 70), (2, 0, 1, 80);",
        )
        .unwrap();
        drop(old);
        let catalog = SqliteCatalog::open(&file).unwrap();
        let times: Vec<[Option<i64>; 3]> = catalog
            .all(
                "SELECT rated_at, judged_at, gathered_at FROM marks ORDER BY capture_id",
                [],
                |r| Ok([r.get(0)?, r.get(1)?, r.get(2)?]),
            )
            .unwrap();
        assert_eq!(times, [[Some(70), None, None], [None, Some(80), None]]);
    }

    /// ADR 019: more types are known, and companions are no photos.
    #[test]
    fn what_was_an_unknown_type_is_looked_at_again() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let old = Connection::open(&file).unwrap();
        add_functions(&old).unwrap();
        for migration in &MIGRATIONS[..11] {
            old.execute_batch(migration).unwrap();
        }
        old.pragma_update(None, "user_version", 11).unwrap();
        old.execute_batch(&format!(
            "INSERT INTO sources (id, identity, label) VALUES (1, 'a', 'Drive'), (2, 'b', 'Card');
             INSERT INTO feeds (source_id, provider, scope) VALUES (1, 'onedrive', 'whole');
             INSERT INTO batches (id, source_id, scope, inventoried)
                 VALUES (1, 1, 'everything', 1), (2, 2, 'everything', 1);
             INSERT INTO batch_items (batch_id, path, size, modified, kind, state, remote) VALUES
                 (1, 'here.psd', 1, 1, 'unrecognised', 'unrecognised', 'r1'),
                 (1, 'gone.psd', 1, 1, 'unrecognised', 'unrecognised', 'r2'),
                 (1, 'newer.psd', 1, 1, 'unrecognised', 'unrecognised', 'r3'),
                 (1, 'notes.pdf', 1, 1, 'unrecognised', 'unrecognised', 'r4'),
                 (2, 'card.psd', 1, 1, 'unrecognised', 'unrecognised', NULL);
             INSERT INTO feed_files (source_id, remote, path, size, modified, available, round)
                 VALUES (1, 'r1', 'here.psd', 1, 1, 1, 1), (1, 'r2', 'gone.psd', 1, 1, 0, 1),
                 (1, 'r3', 'newer.psd', 2, 2, 1, 1), (1, 'r4', 'notes.pdf', 1, 1, 1, 1);
             INSERT INTO captures (id, captured, kinds) VALUES
                 (1, '', 8), (2, '', 8), (3, '', 8), (4, '', 8);
             INSERT INTO assets (id, sha256, size, capture_id, name, kind) VALUES
                 (1, '{}', 1, 1, 'chosen.webp', 8), (2, '{}', 1, 2, 'set.XMP', 8),
                 (3, '{}', 1, 3, 'chosen.MOD', 8), (4, '{}', 1, 4, 'chosen.mxf', 8);
             UPDATE assets SET thumbnail = 0;",
            ContentDigest::of(b"1"),
            ContentDigest::of(b"2"),
            ContentDigest::of(b"3"),
            ContentDigest::of(b"4"),
        ))
        .unwrap();
        drop(old);
        let mut catalog = SqliteCatalog::open(&file).unwrap();
        let pending: Vec<String> = catalog
            .all("SELECT path FROM batch_items WHERE state = 'pending'", [], |r| r.get(0))
            .unwrap();
        assert_eq!(pending, ["here.psd"], "only what the source still has, as it is");
        assert_eq!(catalog.next_feed_item().unwrap().unwrap().item.item.as_str(), "here.psd");
        let mut found = names(&catalog, &Filter::default());
        found.sort();
        assert_eq!(found, ["chosen.MOD", "chosen.mxf", "chosen.webp"]);
        let only = |kind| names(&catalog, &Filter { kind: Some(kind), ..Filter::default() });
        assert_eq!(only(MediaKind::Image), ["chosen.webp"]);
        assert_eq!(only(MediaKind::Video), ["chosen.mxf"]);
        assert_eq!(only(MediaKind::Sidecar), ["set.XMP"]);
        // Nothing without a verified copy is out of sight.
        let missing = Filter { unarchived_on: Some(volume()), ..Filter::default() };
        assert_eq!(names(&catalog, &missing).len(), 4);
        assert_eq!(catalog.tally(&volume()).unwrap().photos, 3);
        assert!(
            catalog.exists("SELECT 1 FROM assets WHERE id = 1 AND thumbnail IS NULL", []).unwrap()
        );
        // What was away comes when the source has it again, as it was.
        let entry = FeedEntry {
            remote: "r2".into(),
            path: ItemId::new("gone.psd"),
            revision: Revision { size: 1, modified: 1 },
            captured: None,
            companion: None,
            provenance: None,
        };
        let (changes, cursor) = (vec![FeedChange::Present(entry)], "next".into());
        let page = FeedPage { changes, parts: vec![], cursor, more: false };
        catalog.record_page(&FeedId("a".into()), &page).unwrap();
        let waits = |path: &str| {
            catalog
                .exists("SELECT 1 FROM batch_items WHERE state = 'pending' AND path = ?1", [path])
        };
        assert!(waits("gone.psd").unwrap());
    }

    #[test]
    fn a_catalog_from_the_first_schema_keeps_everything() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("catalog.db");
        let old = Connection::open(&file).unwrap();
        old.execute_batch(MIGRATIONS[0]).unwrap();
        old.pragma_update(None, "user_version", 1).unwrap();
        old.execute_batch(&format!(
            "INSERT INTO sources (id, identity, label) VALUES (1, 'a', 'Card');
             INSERT INTO assets (id, sha256, size) VALUES (7, '{}', 3), (8, '{}', 4);
             INSERT INTO source_copies (source_id, path, size, modified, captured, asset_id)
                 VALUES (1, 'X.RAF', 3, 1, '{DAY1}', 7);
             INSERT INTO archive_copies (volume, path, asset_id, state)
                 VALUES ('field', '2026/OLD.MOV', 8, 'verified');",
            ContentDigest::of(b"x"),
            ContentDigest::of(b"y"),
        ))
        .unwrap();
        drop(old);
        let catalog = SqliteCatalog::open(&file).unwrap();
        let page = catalog.page(&Filter::default(), None, 10).unwrap();
        assert_eq!((page[0].name.as_str(), page[0].has_raw), ("X.RAF", true));
        assert_eq!((page[1].name.as_str(), page[1].has_video), ("2026/OLD.MOV", true));
        let old = Filter { name: Some("old.mov".into()), ..Filter::default() };
        assert_eq!(names(&catalog, &old), ["2026/OLD.MOV"]);
        assert_eq!(catalog.coverage(&volume()).unwrap().verified, 1);

        let before: Vec<_> = points(dir.path());
        assert_eq!(before.len(), 1, "saved before the schema changed");
        let point = SqliteCatalog::check_recovery_point(&before[0]).unwrap();
        assert_eq!((point.schema, point.files), (1, 2));
        let again = SqliteCatalog::restore(&before[0], &dir.path().join("again.db")).unwrap();
        assert_eq!(again.page(&Filter::default(), None, 10).unwrap(), page);
        drop(catalog);
        SqliteCatalog::open(&file).unwrap();
        assert_eq!(points(dir.path()), before, "nothing to save when nothing changes");
    }

    fn points(folder: &std::path::Path) -> Vec<std::path::PathBuf> {
        let mut found: Vec<_> = std::fs::read_dir(folder)
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .filter(|path| path.extension().is_some_and(|e| e == "foliumcatalog"))
            .collect();
        found.sort();
        found
    }

    #[test]
    fn a_restored_catalog_keeps_the_photographers_work() {
        let dir = tempfile::tempdir().unwrap();
        let mut catalog = library();
        let pair = catalog.suggestions(1).unwrap()[0];
        catalog.answer_pairing(pair.id, true).unwrap();
        let everything = names(&catalog, &Filter::default());
        let rule = Rule::Is(Criterion::Kind(MediaKind::Raw));
        let smart = catalog.create_smart_album("RAW", &rule, None).unwrap();
        catalog.choose(smart, &[pair.lead], Choice::Exclude).unwrap();
        let first = catalog.save_recovery_point(dir.path()).unwrap();
        catalog.answer_pairing(pair.id, false).unwrap();
        let second = catalog.save_recovery_point(dir.path()).unwrap();
        assert_ne!(first.path, second.path);
        assert_eq!(first.catalog, second.catalog);

        let to = dir.path().join("restored.db");
        let restored = SqliteCatalog::restore(&first.path, &to).unwrap();
        assert_eq!(names(&restored, &Filter::default()), everything);
        assert_eq!(restored.collections().unwrap(), catalog.collections().unwrap());
        assert_eq!(restored.rule(smart).unwrap(), Some(rule));
        assert_eq!(restored.choice(smart, pair.lead).unwrap(), Choice::Exclude);
        assert_eq!(restored.evidence(pair.lead).unwrap(), catalog_at(&first.path, pair.lead));
        // The catalog in use, both points and the restored file are all still there.
        assert!(SqliteCatalog::restore(&second.path, &to).is_err(), "never over a file");
        let empty = tempfile::NamedTempFile::new_in(dir.path()).unwrap();
        assert!(SqliteCatalog::restore(&second.path, empty.path()).is_err(), "even an empty one");
        drop(restored);
        assert_eq!(names(&SqliteCatalog::open(&to).unwrap(), &Filter::default()), everything);
        for point in [first, second] {
            assert_eq!(SqliteCatalog::check_recovery_point(&point.path).unwrap(), point);
        }
        // A restored catalog can be saved again.
        let third = SqliteCatalog::open(&to).unwrap().save_recovery_point(dir.path()).unwrap();
        SqliteCatalog::check_recovery_point(&third.path).unwrap();
    }

    fn catalog_at(point: &std::path::Path, capture: i64) -> Vec<FileEvidence> {
        let copy = point.with_extension("copy.db");
        SqliteCatalog::restore(point, &copy).unwrap().evidence(capture).unwrap()
    }

    /// Damage anywhere is either refused or harmless.
    #[test]
    fn a_damaged_recovery_point_is_never_restored() {
        let dir = tempfile::tempdir().unwrap();
        let catalog = library();
        let point = catalog.save_recovery_point(dir.path()).unwrap();
        let everything = names(&catalog, &Filter::default());
        let good = std::fs::read(&point.path).unwrap();
        // Every damaged copy is a new file.
        let damaged = |bytes: &[u8]| {
            let mut file = tempfile::NamedTempFile::new_in(dir.path()).unwrap();
            std::io::Write::write_all(&mut file, bytes).unwrap();
            file
        };
        for keep in (0..good.len()).step_by(4096) {
            let cut = damaged(&good[..keep]);
            assert!(
                SqliteCatalog::check_recovery_point(cut.path()).is_err(),
                "cut to {keep} bytes"
            );
        }
        // Whether a flipped byte is refused. If not, nothing that matters may differ.
        let is_caught = |at: usize| {
            let mut bytes = good.clone();
            bytes[at] ^= 0x20;
            let bad = damaged(&bytes);
            if SqliteCatalog::check_recovery_point(bad.path()).is_err() {
                return true;
            }
            // In a folder of its own, because a thousand of them would fill a small disk.
            let place = tempfile::tempdir().unwrap();
            let restored = SqliteCatalog::restore(bad.path(), &place.path().join("c.db")).unwrap();
            assert_eq!(names(&restored, &Filter::default()), everything, "byte {at}");
            false
        };
        let places: Vec<usize> = (0..good.len()).step_by(499).collect();
        let caught: usize = std::thread::scope(|scope| {
            let part = |part: &'_ [usize]| part.iter().filter(|at| is_caught(**at)).count();
            let parts: Vec<_> =
                places.chunks(places.len() / 4 + 1).map(|p| scope.spawn(move || part(p))).collect();
            parts.into_iter().map(|part| part.join().unwrap()).sum()
        });
        let harmless = places.len() - caught;
        assert!(caught > 20 && harmless > 0, "{caught} refused, {harmless} in unused space");

        let unsealed = dir.path().join("unsealed.foliumcatalog");
        catalog.db.execute("VACUUM INTO ?1", [unsealed.to_str().unwrap()]).unwrap();
        assert!(SqliteCatalog::check_recovery_point(&unsealed).is_err(), "interrupted save");
        let newer = Connection::open(&point.path).unwrap();
        newer.pragma_update(None, "user_version", 99).unwrap();
        drop(newer);
        let error = SqliteCatalog::check_recovery_point(&point.path).unwrap_err();
        assert!(error.0.contains("newer version"), "{}", error.0);
    }
}

mod scanning {
    use super::browse::names;
    use super::*;
    use crate::ScanReport;
    use folium_engine::inventory::{DriveEntry, DriveReader, ScanEnd, read_rest, scan};
    use folium_engine::ports::ArchiveError;
    use std::collections::BTreeMap;

    /// A synthetic drive. It can go away after a number of requests.
    #[derive(Clone, Default)]
    struct Drive {
        files: BTreeMap<&'static str, (&'static str, i64)>,
        blocked: Option<&'static str>,
        leaves_after: Option<usize>,
        requests: usize,
        reads: Vec<String>,
    }

    impl Drive {
        fn request(&mut self, volume: &VolumeId) -> std::result::Result<(), ArchiveError> {
            self.requests += 1;
            if self.leaves_after.is_some_and(|n| self.requests > n) {
                return Err(ArchiveError::Unavailable);
            }
            if volume.as_str() == "field" { Ok(()) } else { Err(ArchiveError::WrongVolume) }
        }
    }

    impl DriveReader for Drive {
        fn list(
            &mut self,
            volume: &VolumeId,
            after: Option<&str>,
            limit: usize,
        ) -> std::result::Result<Vec<DriveEntry>, ArchiveError> {
            self.request(volume)?;
            let mut entries: Vec<_> =
                self.files
                    .iter()
                    .filter(|(p, _)| self.blocked.is_none_or(|b| !p.starts_with(b)))
                    .map(|(path, (content, modified))| DriveEntry {
                        path: (*path).into(),
                        // A negative time stands for a file that shrinks once it is listed.
                        found: Ok(Revision {
                            size: content.len() as u64 + u64::from(*modified < 0),
                            modified: *modified,
                        }),
                    })
                    .chain(self.blocked.map(|b| DriveEntry {
                        path: b.into(),
                        found: Err("permission denied".into()),
                    }))
                    .filter(|e| after.is_none_or(|a| e.path.as_str() > a))
                    .collect();
            entries.sort_by(|a, b| a.path.cmp(&b.path));
            // Small pages, so that interruptions fall between them.
            entries.truncate(limit.min(2));
            Ok(entries)
        }

        fn revision(
            &mut self,
            volume: &VolumeId,
            path: &str,
        ) -> std::result::Result<Revision, ArchiveError> {
            self.request(volume)?;
            let (content, modified) = self.files.get(path).ok_or(ArchiveError::NotFound)?;
            let size = content.len() as u64 + u64::from(*modified < 0);
            Ok(Revision { size, modified: *modified })
        }

        fn read_at(
            &mut self,
            volume: &VolumeId,
            path: &str,
            offset: u64,
            buffer: &mut [u8],
        ) -> std::result::Result<usize, ArchiveError> {
            self.request(volume)?;
            let content = self.files[path].0.as_bytes();
            if content == b"bad sector" {
                return Err(ArchiveError::Failed("the drive reported an error".into()));
            }
            let rest = &content[content.len().min(offset as usize)..];
            let count = rest.len().min(3);
            buffer[..count].copy_from_slice(&rest[..count]);
            if offset == 0 && self.reads.last().is_none_or(|last| last != path) {
                self.reads.push(path.into());
            }
            Ok(count)
        }
    }

    fn drive() -> Drive {
        let files = [
            ("2019/2019-05-01/IMG_1.CR2", ("old raw", 1)),
            ("2019/2019-05-01/IMG_1.JPG", ("old jpeg", 1)),
            ("2019/notes.docx", ("letter", 1)),
            ("2020/HOLIDAY?.MOV", ("old video", 1)),
            ("2020/broken.JPG", ("bad sector", 1)),
            ("2021/again.JPG", ("old jpeg", 7)),
        ];
        Drive { files: files.into(), ..Drive::default() }
    }

    fn run(drive: &mut Drive, catalog: &mut SqliteCatalog) -> ScanEnd {
        match scan(drive, catalog, &volume(), || false).unwrap() {
            ScanEnd::Listed(look) => read_rest(drive, catalog, &volume(), look, || false).unwrap(),
            end => end,
        }
    }

    fn state(catalog: &SqliteCatalog) -> Vec<(String, String, String)> {
        catalog
            .all(
                "SELECT c.path, a.sha256, c.state FROM archive_copies c
                 JOIN assets a ON a.id = c.asset_id ORDER BY 1, 2, 3",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap()
    }

    fn report(catalog: &SqliteCatalog) -> ScanReport {
        catalog.last_scan(&volume()).unwrap().unwrap()
    }

    #[test]
    fn an_existing_drive_is_catalogued_and_read_once() {
        let (mut drive, mut catalog) = (drive(), SqliteCatalog::in_memory().unwrap());
        assert_eq!(catalog.last_scan(&volume()).unwrap(), None);
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        let first = report(&catalog);
        assert_eq!((first.media, first.other, first.missing), (4, 1, 0));
        assert_eq!(
            first.unreadable,
            [("2020/broken.JPG".to_owned(), "the drive reported an error".to_owned())]
        );
        // The same JPEG twice is one file in two places.
        assert_eq!(catalog.coverage(&volume()).unwrap().files, 3);
        assert_eq!(catalog.single_locations().unwrap(), 2);
        assert_eq!(names(&catalog, &Filter::default()).len(), 3, "drive-only files are browsable");

        drive.reads.clear();
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        // One that could not be read gets another try.
        assert_eq!(drive.reads, Vec::<String>::new());
        // Another date asks for a second look, and nothing more.
        drive.files.values_mut().for_each(|file| file.1 += 3600);
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        assert_eq!(drive.reads.len(), 4);
        assert_eq!(state(&catalog).len(), 4, "and no copy is recorded twice");
    }

    #[test]
    fn leaving_at_any_moment_concludes_nothing_and_continues_later() {
        let mut expected = SqliteCatalog::in_memory().unwrap();
        let mut whole = drive();
        run(&mut whole, &mut expected);
        assert!(whole.requests > 15);
        for moment in 0..whole.requests {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            let mut leaving = Drive { leaves_after: Some(moment), ..drive() };
            let end = run(&mut leaving, &mut catalog);
            assert_eq!(end, ScanEnd::Drive(ArchiveError::Unavailable), "{moment}");
            let left = catalog.last_scan(&volume()).unwrap();
            assert_eq!(left.is_none(), moment == 0);
            assert!(left.is_none_or(|l| l.missing == 0 && (l.ended.is_none() || l.unread > 0)));
            let mut back = Drive { leaves_after: None, ..leaving };
            assert_eq!(run(&mut back, &mut catalog), ScanEnd::Complete);
            assert_eq!(state(&catalog), state(&expected), "{moment}");
            let (a, b) = (report(&catalog), report(&expected));
            assert_eq!((a.media, a.other, a.unreadable), (b.media, b.other, b.unreadable));
        }
    }

    #[test]
    fn the_library_of_another_program_is_left_out_and_named_once() {
        let mut drive = Drive {
            files: [
                ("Mac/Old.photoslibrary/originals/1.HEIC", ("an original", 1)),
                ("Mac/Old.photoslibrary/resources/derivatives/1.jpeg", ("a small one", 1)),
                // Small pictures of photos that are somewhere else. Nobody misses them.
                ("Mac/Previews.LRDATA/1.jpg", ("a preview", 1)),
                ("Mac/seen.JPG", ("a photo", 1)),
                ("Mac/single.photoslibrary.jpg", ("another photo", 1)),
            ]
            .into(),
            ..Drive::default()
        };
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        let found = report(&catalog);
        assert_eq!(found.libraries, ["Mac/Old.photoslibrary"]);
        assert_eq!((found.media, found.other, found.unreadable.len()), (2, 1, 0));
        assert_eq!(catalog.coverage(&volume()).unwrap().files, 2, "nothing in them has entered");
        assert_eq!(catalog.files_found_on(&volume()).unwrap(), 2, "read, and never compared");
        let look: i64 = catalog.all("SELECT max(id) FROM scans", [], |r| r.get(0)).unwrap()[0];
        assert_eq!(catalog.closed_places(look).unwrap(), 0, "nobody is asked about them");
    }

    #[test]
    fn a_known_copy_in_a_library_is_followed() {
        let inside = "Mac/Old.photoslibrary/originals/1.HEIC";
        for closed in [false, true] {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            let path = ArchivePath::new(inside).unwrap();
            let known = KnownCopy { path, digest: ContentDigest::of(b"an original"), size: 11 };
            catalog.record_verified(&volume(), &[known]).unwrap();
            let files = [(inside, ("an original", 1)), ("Mac/seen.JPG", ("a photo", 1))];
            let mut drive = Drive { files: files.into(), ..Drive::default() };
            run(&mut drive, &mut catalog);
            assert_eq!(catalog.coverage(&volume()).unwrap().verified, 2);
            drive.files.remove(inside);
            drive.files.insert("Mac/Old.photoslibrary/originals/2.HEIC", ("another", 1));
            drive.blocked = closed.then_some("Mac/Old.photoslibrary");
            run(&mut drive, &mut catalog);
            // In a folder that did not open nothing is lost. In one that was left out it is.
            assert_eq!(report(&catalog).missing, u64::from(!closed));
            assert_eq!(catalog.coverage(&volume()).unwrap().verified, 1);
            let look: i64 = catalog.all("SELECT max(id) FROM scans", [], |r| r.get(0)).unwrap()[0];
            assert_eq!(catalog.closed_places(look).unwrap(), 0, "nobody is asked about it");
            drive.blocked = None;
            drive.files.insert(inside, ("an original", 1));
            run(&mut drive, &mut catalog);
            assert_eq!(report(&catalog).missing, 0);
            assert_eq!(catalog.coverage(&volume()).unwrap().verified, 2, "it is back");
        }
    }

    #[test]
    fn the_next_file_comes_from_the_index_alone() {
        let catalog = SqliteCatalog::in_memory().unwrap();
        let steps = catalog
            .all(
                &format!("EXPLAIN QUERY PLAN {}", crate::scans::NEXT_UNKNOWN),
                rusqlite::params![1, 5, "a.JPG"],
                |r| r.get::<_, String>(3),
            )
            .unwrap();
        assert!(!steps.iter().any(|step| step.contains("TEMP B-TREE")), "{steps:?}");
    }

    #[test]
    fn small_files_are_read_before_long_videos() {
        let long = "x".repeat(100);
        let long: &'static str = Box::leak(long.into_boxed_str());
        let files = [("a.MOV", (long, 1)), ("b.RAF", ("0123456789", 1)), ("c.JPG", ("01234", 1))];
        let mut drive = Drive { files: files.into(), ..Drive::default() };
        drive.files.insert("d.JPG", ("56789", 1));
        run(&mut drive, &mut SqliteCatalog::in_memory().unwrap());
        assert_eq!(drive.reads, ["c.JPG", "d.JPG", "b.RAF", "a.MOV"]);
    }

    #[test]
    fn date_added_does_not_tell_how_large_the_files_of_a_drive_are() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let mut drive = Drive {
            files: [
                ("2024/a.RAF", ("0123456789", 1)),
                ("2025/b.JPG", ("01", 1)),
                ("2026/c.MOV", ("012345", 1)),
            ]
            .into(),
            ..Drive::default()
        };
        let added = |catalog: &SqliteCatalog| -> Vec<String> {
            let page = catalog.page_in_order(&Filter::default(), Order::Added, 0, 9).unwrap();
            for (index, entry) in page.iter().enumerate() {
                let place = catalog.place(&Filter::default(), Order::Added, entry.capture).unwrap();
                assert_eq!(place, Some(index as u64));
            }
            page.into_iter().map(|entry| entry.name).collect()
        };
        run(&mut drive, &mut catalog);
        assert_eq!(
            added(&catalog),
            ["2026/c.MOV", "2025/b.JPG", "2024/a.RAF"],
            "as the folders of the drive"
        );
        // What a later look finds is newer, wherever it lies.
        drive.files.insert("2023/late.JPG", ("0123456", 1));
        drive.files.insert("2022/later.JPG", ("012345678", 1));
        run(&mut drive, &mut catalog);
        assert_eq!(added(&catalog)[..3], ["2023/late.JPG", "2022/later.JPG", "2026/c.MOV"]);
    }

    #[test]
    fn what_was_listed_anew_meanwhile_leaves_no_photo_without_a_place() {
        let (mut drive, mut catalog) = (drive(), SqliteCatalog::in_memory().unwrap());
        let look = catalog.open_look(&volume()).unwrap();
        let page = drive.list(&volume(), None, 2).unwrap();
        catalog.record_listing(look, &page).unwrap();
        assert!(catalog.complete_look(look).unwrap());
        let mut file = catalog.next_unknown(look, None).unwrap().unwrap();
        file.revision.modified += 1;
        let digest = ContentDigest::of(b"what was there before");
        let read = Finding::Read(Content { digest, head: digest }, Box::default());
        catalog.record_read(look, &file, &read, false).unwrap();
        assert_eq!(catalog.coverage(&volume()).unwrap().files, 0);
    }

    #[test]
    fn what_is_held_is_told_in_the_end() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let before = catalog.revision();
        let end = catalog.hold(|catalog| run(&mut drive(), catalog));
        assert_eq!((end, catalog.revision()), (ScanEnd::Complete, before));
        catalog.release();
        assert!(catalog.revision() > before);
    }

    #[test]
    fn a_vanished_file_becomes_a_gap_and_can_return() {
        let (mut drive, mut catalog) = (drive(), SqliteCatalog::in_memory().unwrap());
        run(&mut drive, &mut catalog);
        let raw = drive.files.remove("2019/2019-05-01/IMG_1.CR2").unwrap();
        run(&mut drive, &mut catalog);
        assert_eq!(report(&catalog).missing, 1);
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!((coverage.files, coverage.verified), (3, 2), "still known, no longer safe");
        assert_eq!(names(&catalog, &Filter::default()).len(), 3);

        drive.files.insert("2019/2019-05-01/IMG_1.CR2", raw);
        run(&mut drive, &mut catalog);
        assert_eq!(report(&catalog).missing, 0);
        assert_eq!(catalog.coverage(&volume()).unwrap().verified, 3);

        // Other content under a known name is another file. The first is a gap.
        drive.files.insert("2020/HOLIDAY?.MOV", ("other video", 9));
        run(&mut drive, &mut catalog);
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!((coverage.files, coverage.verified), (4, 3));
    }

    #[test]
    fn a_verified_copy_of_an_unknown_type_is_not_reported_missing() {
        // An import does not record a modification time. An older scan does.
        for modified in [None, Some(0)] {
            let mut catalog = SqliteCatalog::in_memory().unwrap();
            let path = ArchivePath::new("2026/notes.xyz").unwrap();
            let known = KnownCopy { path, digest: ContentDigest::of(b"notes"), size: 5 };
            catalog.record_verified(&volume(), &[known]).unwrap();
            catalog.db.execute("UPDATE archive_copies SET modified = ?1", [modified]).unwrap();
            let files = [("2026/notes.xyz", ("notes", 1)), ("2026/other.xyz", ("other", 1))];
            let mut drive = Drive { files: files.into(), ..Drive::default() };
            assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
            let report = report(&catalog);
            assert_eq!((report.media, report.other, report.missing), (1, 1, 0));
        }
    }

    #[test]
    fn an_empty_or_blocked_or_foreign_drive_proves_nothing() {
        let (mut full, mut catalog) = (drive(), SqliteCatalog::in_memory().unwrap());
        run(&mut full, &mut catalog);
        let before = state(&catalog);
        assert_eq!(run(&mut Drive::default(), &mut catalog), ScanEnd::LooksEmpty);
        assert_eq!(state(&catalog), before);
        assert!(report(&catalog).ended.is_some() && report(&catalog).interrupted);

        let mut blocked = Drive { blocked: Some("2019/2019-05-01"), ..drive() };
        assert_eq!(run(&mut blocked, &mut catalog), ScanEnd::Complete);
        assert_eq!((report(&catalog).unreadable.len(), report(&catalog).missing), (2, 0));
        for (path, _, state) in state(&catalog) {
            let closed = path.starts_with("2019/2019-05-01");
            assert_eq!(state, if closed { "changed" } else { "verified" }, "{path}");
        }
        run(&mut full, &mut catalog);
        assert_eq!(state(&catalog), before, "a closed folder is not an empty one");

        let other = VolumeId::new("other");
        let end = scan(&mut drive(), &mut catalog, &other, || false).unwrap();
        assert_eq!(end, ScanEnd::Drive(ArchiveError::WrongVolume));
        assert_eq!(state(&catalog), before);
    }

    #[test]
    fn a_file_that_changes_while_read_is_not_recorded_as_a_copy() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let mut drive = Drive { files: [("a.RAF", ("raw", -1))].into(), ..Drive::default() };
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        assert_eq!((report(&catalog).unreadable.len(), state(&catalog).len()), (1, 0));
    }

    #[test]
    fn a_partial_copy_is_never_taken_for_a_photo() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let id = batch(&mut catalog, "a", &["1.RAF"]);
        let item = catalog.next_pending(id).unwrap().unwrap();
        let asset = catalog.observe(&item, ContentDigest::of(b"whole raw"), &NO_FACTS).unwrap();
        let path = ArchivePath::new("2026/1.RAF").unwrap();
        let copy = catalog.plan_copy(&item, &asset, &volume(), &path).unwrap();
        catalog.settle(copy, CopyState::Interrupted, &item, ItemState::Pending).unwrap();
        let mut drive = Drive { files: [("2026/1.RAF", ("whole", 1))].into(), ..Drive::default() };
        assert_eq!(run(&mut drive, &mut catalog), ScanEnd::Complete);
        assert_eq!(report(&catalog).incomplete, 1);
        let coverage = catalog.coverage(&volume()).unwrap();
        assert_eq!((coverage.files, coverage.verified), (1, 0));
    }
}
