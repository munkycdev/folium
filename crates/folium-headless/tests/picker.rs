//! Looking at the photos of a card before choosing (ADR 018, part 3). The picker reads,
//! approves nothing and leaves nothing behind.

use folium_catalog::SqliteCatalog;
use folium_domain::{CardId, ItemId, MountId, VolumeId};
use folium_engine::ports::{Catalog, SourceError};
use folium_engine::{Decision, Engine, Step};
use folium_testkit::library::mixed_card;
use folium_testkit::synthetic::{SyntheticFile, SyntheticMac};

type Rig = Engine<SyntheticMac, SyntheticMac, SqliteCatalog>;
const RAW: &str = "DCIM/100_FUJI/DSCF8001.RAF";

fn rig() -> (SyntheticMac, Rig) {
    let mac = SyntheticMac::default();
    mac.attach_archive(Some("field"));
    let catalog = SqliteCatalog::in_memory().unwrap();
    let engine = Engine::new(mac.clone(), mac.clone(), catalog, VolumeId::new("field"), 1 << 16);
    (mac, engine)
}

fn insert(mac: &SyntheticMac, engine: &mut Rig, name: &str) -> MountId {
    let files = mixed_card().into_iter();
    let files = files.map(|(name, bytes)| SyntheticFile { name, bytes, captured: None }).collect();
    mac.insert_card(name, files);
    engine.card_mounted(MountId::new(name), CardId::new(name), name.to_owned()).unwrap();
    MountId::new(name)
}

fn date(engine: &mut Rig, mount: &MountId, item: &str) -> Result<Option<String>, SourceError> {
    let facts = engine.facts_for_picker(mount, &ItemId::new(item))?;
    Ok(facts.captured.map(|time| time.to_string()))
}

#[test]
fn an_open_picker_reads_dates_and_leaves_nothing_behind() {
    let (mac, mut engine) = rig();
    let mount = insert(&mac, &mut engine, "a");
    assert_eq!(date(&mut engine, &mount, RAW), Err(SourceError::Gone), "it is not open");
    assert_eq!(engine.open_picker(&mount).unwrap().len(), 25);
    assert_eq!(date(&mut engine, &mount, RAW).unwrap().unwrap(), "2026-12-24T08:12:00");
    assert_eq!(date(&mut engine, &mount, "DCIM/100_FUJI/DSCF8020.JPG").unwrap(), None);
    assert_eq!(date(&mut engine, &mount, "not listed.JPG"), Err(SourceError::NotFound));
    assert_eq!(mac.looked_at().len(), 2);
    engine.close_picker(&mount);
    while engine.step().unwrap() == Step::Worked {}
    assert!(engine.look_into(&mount, &ItemId::new(RAW), 0, &mut [0]).is_err(), "it is closed");
    assert!(engine.catalog().latest_batch(&CardId::new("a")).unwrap().is_none());
    assert_eq!((mac.trace_json().as_str(), mac.files_on("field")), ("[]", 0));
}

#[test]
fn closing_ends_a_reading_that_has_begun() {
    let (mac, mut engine) = rig();
    let mount = insert(&mac, &mut engine, "a");
    engine.open_picker(&mount).unwrap();
    let raw = ItemId::new(RAW);
    let mut part = [0; 16];
    assert_eq!(engine.look_into(&mount, &raw, 0, &mut part), Ok(16));
    assert_eq!((&part, mac.looked_at().len()), (b"FUJIFILMCCD-RAW ", 1));
    assert_eq!(engine.look_into(&mount, &raw, 16, &mut part), Ok(16));
    assert_eq!(mac.looked_at().len(), 1, "it is opened once");
    engine.close_picker(&mount);
    assert_eq!(engine.look_into(&mount, &raw, 32, &mut part), Err(SourceError::Gone));
}

#[test]
fn a_choice_ends_the_looking_and_covers_nothing_else() {
    let (mac, mut engine) = rig();
    let mount = insert(&mac, &mut engine, "a");
    engine.open_picker(&mount).unwrap();
    let chosen = vec![ItemId::new(RAW), ItemId::new(RAW)];
    engine.decide(&mount, Decision::ImportSelected(chosen)).unwrap();
    assert!(engine.look_into(&mount, &ItemId::new(RAW), 0, &mut [0]).is_err());
    while engine.step().unwrap() == Step::Worked {}
    assert_eq!(mac.files_on("field"), 1);
}

#[test]
fn another_card_does_not_touch_an_open_picker() {
    let (mac, mut engine) = rig();
    let mount = insert(&mac, &mut engine, "a");
    engine.open_picker(&mount).unwrap();
    let other = insert(&mac, &mut engine, "b");
    assert!(date(&mut engine, &mount, RAW).is_ok(), "one that comes");
    engine.decide(&other, Decision::NotNow).unwrap();
    engine.card_removed(&other).unwrap();
    assert!(date(&mut engine, &mount, RAW).is_ok(), "one that goes");
    let other = insert(&mac, &mut engine, "b");
    engine.open_picker(&other).unwrap();
    assert!(date(&mut engine, &mount, RAW).is_err(), "there is one picker");
    mac.eject_card("b");
    engine.card_removed(&other).unwrap();
    assert!(date(&mut engine, &other, RAW).is_err());
}

#[test]
fn a_file_that_changed_since_the_list_is_not_shown() {
    let (mac, mut engine) = rig();
    let mount = insert(&mac, &mut engine, "a");
    engine.open_picker(&mount).unwrap();
    mac.shift_card_dates(1);
    assert_eq!(date(&mut engine, &mount, RAW), Err(SourceError::NotFound));
}
