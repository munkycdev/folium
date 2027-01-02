//! Exports that wait (ADR 039).

use crate::{NewEdit, OrderStep, SqliteCatalog};
use folium_domain::{ContentDigest, ExportName};

/// A catalog with a photo and a version of it.
fn with_version(catalog: &mut SqliteCatalog) -> i64 {
    catalog
        .db
        .execute_batch(
            "INSERT INTO captures (captured, kinds) VALUES ('', folium_kind('A.RAF'));
             INSERT INTO assets (sha256, size, capture_id, name, kind)
             VALUES (1, 1, last_insert_rowid(), 'A.RAF', folium_kind('A.RAF'));",
        )
        .unwrap();
    let asset = catalog.db.last_insert_rowid();
    let new = NewEdit {
        format: 1,
        adjustments: "warm",
        instructions: "engine",
        release: "greycard 0",
        is_plain: false,
        strokes: &[],
    };
    catalog.store_edit(asset, new).unwrap();
    catalog.save_version(asset, "Warm").unwrap()
}

#[test]
fn an_order_waits_until_it_is_done_or_taken_back() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let edit = with_version(&mut catalog);
    catalog.order_export(edit, "/Prints", u64::MAX).unwrap();
    assert!(catalog.order_export(edit, "/Other", 1).is_err(), "one at a time");
    assert!(catalog.order_export(999, "/Prints", 1).is_err());
    let order = catalog.export_order(edit).unwrap().unwrap();
    assert_eq!((&*order.folder, order.number, order.is_paused), ("/Prints", u64::MAX, false));
    assert_eq!(catalog.export_orders().unwrap(), std::slice::from_ref(&order));
    assert!(catalog.put_version_away(edit).is_err(), "it would wait for ever");
    catalog.note_export(order.id, OrderStep::Withdrawn).unwrap();
    assert!(catalog.export_orders().unwrap().is_empty());
    for step in [OrderStep::Again, OrderStep::Done, OrderStep::Withdrawn] {
        assert!(catalog.note_export(order.id, step).is_err(), "it is over");
    }
    catalog.order_export(edit, "/Other", 2).unwrap();
    let second = catalog.export_order(edit).unwrap().unwrap();
    catalog.note_export(second.id, OrderStep::Done).unwrap();
    assert_eq!(catalog.export_order(edit).unwrap(), None);
    catalog.put_version_away(edit).unwrap();
    assert!(catalog.order_export(edit, "/Prints", 1).is_err(), "it is no version any more");
}

#[test]
fn what_was_begun_is_known_after_a_restart_and_what_broke_waits_for_somebody() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.sqlite");
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let edit = with_version(&mut catalog);
    catalog.order_export(edit, "/Prints", 7).unwrap();
    let id = catalog.export_order(edit).unwrap().unwrap().id;
    let (first, second) =
        (ExportName::new("A.RAF", "Warm", 0), ExportName::new("A.RAF", "Warm", 1));
    let digest = ContentDigest::of(b"picture");
    catalog.note_export(id, OrderStep::Writing(&first, ContentDigest::of(b"old"))).unwrap();
    catalog.note_export(id, OrderStep::Writing(&second, digest)).unwrap();
    drop(catalog);
    let mut catalog = SqliteCatalog::open(&path).unwrap();
    let order = catalog.export_order(edit).unwrap().unwrap();
    assert_eq!(order.begun, Some((second.clone(), digest)));
    assert!(!order.is_paused);
    catalog.note_export(id, OrderStep::Broken).unwrap();
    assert!(catalog.export_order(edit).unwrap().unwrap().is_paused);
    catalog.note_export(id, OrderStep::Again).unwrap();
    let order = catalog.export_order(edit).unwrap().unwrap();
    assert_eq!((order.is_paused, order.begun), (false, Some((second, digest))));
}

#[test]
fn after_a_recovery_point_every_order_waits_for_somebody() {
    let folder = tempfile::tempdir().unwrap();
    let mut catalog = SqliteCatalog::open(&folder.path().join("catalog.sqlite")).unwrap();
    let waits = with_version(&mut catalog);
    catalog.order_export(waits, "/Prints", 7).unwrap();
    let point = catalog.save_recovery_point(folder.path()).unwrap();
    let id = catalog.export_order(waits).unwrap().unwrap().id;
    catalog.note_export(id, OrderStep::Done).unwrap();
    let restored = folder.path().join("restored.sqlite");
    drop(SqliteCatalog::restore(&point.path, &restored).unwrap());
    let mut again = SqliteCatalog::open(&restored).unwrap();
    assert!(again.export_order(waits).unwrap().unwrap().is_paused);
    assert!(catalog.export_orders().unwrap().is_empty());
    // What somebody asks for in the restored catalog does not pause with the next start.
    again.note_export(id, OrderStep::Again).unwrap();
    drop(again);
    let mut again = SqliteCatalog::open(&restored).unwrap();
    assert!(!again.export_order(waits).unwrap().unwrap().is_paused);
    again.note_export(id, OrderStep::Withdrawn).unwrap();
    again.order_export(waits, "/Prints", 7).unwrap();
    drop(again);
    let again = SqliteCatalog::open(&restored).unwrap();
    assert!(!again.export_order(waits).unwrap().unwrap().is_paused, "it is newer than the copy");
    // After another recovery point it does.
    let second = again.save_recovery_point(folder.path()).unwrap();
    let twice = folder.path().join("twice.sqlite");
    let twice = SqliteCatalog::restore(&second.path, &twice).unwrap();
    assert!(twice.export_order(waits).unwrap().unwrap().is_paused);
}

#[test]
fn a_restore_that_was_cut_off_pauses_them_with_the_next_start() {
    let folder = tempfile::tempdir().unwrap();
    let mut catalog = SqliteCatalog::open(&folder.path().join("catalog.sqlite")).unwrap();
    let waits = with_version(&mut catalog);
    catalog.order_export(waits, "/Prints", 7).unwrap();
    let point = catalog.save_recovery_point(folder.path()).unwrap();
    // Only the copy was made, and nothing after it.
    let cut_off = folder.path().join("catalog-2.sqlite");
    crate::recovery::restore_file(&point.path, &cut_off, &crate::recovery::CATALOG).unwrap();
    let catalog = SqliteCatalog::open(&cut_off).unwrap();
    assert!(catalog.export_order(waits).unwrap().unwrap().is_paused);
}
