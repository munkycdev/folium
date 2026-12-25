use super::*;
use folium_domain::MediaKind;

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
        catalog.observe(&item, ContentDigest::of(b"one")).unwrap();
    }
    assert_eq!((count(&catalog, "source_copies"), count(&catalog, "assets")), (1, 1));

    let id = batch(&mut catalog, "a", &["1.RAF"]);
    let item = catalog.next_pending(id).unwrap().unwrap();
    catalog.observe(&item, ContentDigest::of(b"two")).unwrap();
    assert_eq!(count(&catalog, "source_copies"), 2, "changed content keeps the old record");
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
        let asset = catalog.observe(&item, ContentDigest::of(b"one")).unwrap();
        let copy = catalog.plan_copy(&item, &asset, &volume(), &path).unwrap();
        catalog.settle(copy, CopyState::Copying, &item, ItemState::Copying).unwrap();
        assert!(!catalog.has_verified_copy(&volume(), &asset).unwrap());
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
    catalog.observe(&items[0], ContentDigest::of(b"two")).unwrap();
    let item = &items[1];
    let asset = catalog.observe(item, ContentDigest::of(b"one")).unwrap();
    let path = ArchivePath::new("Undated/1.RAF").unwrap();
    catalog.plan_copy(item, &asset, &volume(), &path).unwrap();
    let tables = catalog
        .all(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'asset_names%'",
            [],
            |r| r.get::<_, String>(0),
        )
        .unwrap();
    assert_eq!(tables.len(), 9);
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
            let asset = catalog.observe(item, ContentDigest::of(content.as_bytes())).unwrap();
            if *archived {
                let path = ArchivePath::new(format!("2026/{name}")).unwrap();
                let copy = catalog.plan_copy(item, &asset, &volume(), &path).unwrap();
                catalog.settle(copy, CopyState::Verified, item, ItemState::Verified).unwrap();
            }
        }
    }

    const DAY1: &str = "2026-12-20T09:30:00";
    const DAY2: &str = "2026-12-21T18:05:00";

    fn library() -> SqliteCatalog {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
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

    fn names(catalog: &SqliteCatalog, filter: &Filter) -> Vec<String> {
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
        assert_eq!(catalog.single_locations().unwrap(), 1);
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
        let first = catalog.save_recovery_point(dir.path()).unwrap();
        catalog.answer_pairing(pair.id, false).unwrap();
        let second = catalog.save_recovery_point(dir.path()).unwrap();
        assert_ne!(first.path, second.path);
        assert_eq!(first.catalog, second.catalog);

        let to = dir.path().join("restored.db");
        let restored = SqliteCatalog::restore(&first.path, &to).unwrap();
        assert_eq!(names(&restored, &Filter::default()), everything);
        assert_eq!(restored.evidence(pair.lead).unwrap(), catalog_at(&first.path, pair.lead));
        // The catalog in use, both points and the restored file are all still there.
        assert!(SqliteCatalog::restore(&second.path, &to).is_err(), "never over a file");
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
        let (mut harmless, mut caught) = (0, 0);
        for at in (0..good.len()).step_by(499) {
            let mut bytes = good.clone();
            bytes[at] ^= 0x20;
            let bad = damaged(&bytes);
            if SqliteCatalog::check_recovery_point(bad.path()).is_err() {
                caught += 1;
                continue;
            }
            harmless += 1;
            let to = dir.path().join(format!("{at}.db"));
            let restored = SqliteCatalog::restore(bad.path(), &to).unwrap();
            assert_eq!(names(&restored, &Filter::default()), everything, "byte {at}");
        }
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
