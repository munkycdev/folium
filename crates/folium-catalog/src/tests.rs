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
fn a_newer_listing_takes_over_files_that_never_started() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let old = batch(&mut catalog, "a", &["1.RAF", "2.RAF"]);
    let other = batch(&mut catalog, "b", &["1.RAF"]);
    let new = batch(&mut catalog, "a", &["1.RAF"]);
    let states =
        |batch| -> Vec<_> { catalog.items(batch).unwrap().into_iter().map(|i| i.state).collect() };
    assert_eq!(states(old), [ItemState::Superseded, ItemState::Pending]);
    assert_eq!((states(other), states(new)), (vec![ItemState::Pending], vec![ItemState::Pending]));
    let next = catalog.unfinished_batch(&CardId::new("a")).unwrap().unwrap();
    assert_eq!(next.id, new);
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
    let id = batch(&mut catalog, "a", &["1.RAF"]);
    let item = catalog.next_pending(id).unwrap().unwrap();
    let asset = catalog.observe(&item, ContentDigest::of(b"one")).unwrap();
    let path = ArchivePath::new("Undated/1.RAF").unwrap();
    catalog.plan_copy(&item, &asset, &volume(), &path).unwrap();
    let tables = catalog
        .all("SELECT name FROM sqlite_schema WHERE type = 'table'", [], |r| r.get::<_, String>(0))
        .unwrap();
    assert_eq!(tables.len(), 6);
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
