//! Where photos were taken, against ADR 025.

use crate::located::{UNPLACED, record};
use crate::{Filter, Set, SqliteCatalog, Whereabouts, Within};
use folium_domain::{Criterion, Located, Position, Rule, VolumeId};
use folium_engine::inventory::{
    DriveEntry, DriveFile, DriveReader, PositionStore, ScanEnd, UnplacedFile, read_positions,
    read_rest, scan,
};
use folium_engine::ports::{ArchiveError, Revision};
use rusqlite::params;
use std::collections::BTreeMap;

const RIALTO: (f64, f64) = (47.921, -124.638);
const PARIS: (f64, f64) = (48.8566, 2.3522);

fn at((latitude, longitude): (f64, f64)) -> Located {
    Located::At(Position::new(latitude, longitude).unwrap())
}

/// Adds a file with a photo of its own, or one that is a companion of `lead`.
fn file(catalog: &SqliteCatalog, captured: &str, kind: i64, lead: Option<i64>) -> (i64, i64) {
    let db = &catalog.db;
    db.execute(
        "INSERT INTO captures (captured, kinds, lead_id) VALUES (?1, ?2, ?3)",
        params![captured, kind, lead],
    )
    .unwrap();
    let capture = db.last_insert_rowid();
    db.execute(
        "INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES (?1, 1, ?1, 'x', ?2)",
        params![capture, kind],
    )
    .unwrap();
    (capture, db.last_insert_rowid())
}

fn photo(catalog: &SqliteCatalog, captured: &str, located: Located) -> i64 {
    let (capture, asset) = file(catalog, captured, 2, None);
    record(&catalog.db, asset, located).unwrap();
    capture
}

fn name(catalog: &SqliteCatalog, capture: i64) -> String {
    match catalog.whereabouts(capture).unwrap() {
        Whereabouts::At(_, place) => place.name,
        other => format!("{other:?}"),
    }
}

fn found(catalog: &SqliteCatalog, filter: Filter) -> Vec<i64> {
    let mut found: Vec<_> =
        catalog.page(&filter, None, 1000).unwrap().into_iter().map(|e| e.capture).collect();
    found.sort();
    found
}

fn asked(rule: Criterion, undecided: bool) -> Filter {
    let set = Set::Rule(Rule::Is(rule));
    let within = vec![Within { set, undecided, archive: VolumeId::new("field") }];
    Filter { within, ..Filter::default() }
}

fn set(catalog: &SqliteCatalog, sql: &str) {
    catalog.db.execute_batch(sql).unwrap();
}

#[test]
fn a_photo_is_where_its_own_file_says_and_else_where_a_companion_does() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let (raw, raw_file) = file(&catalog, "2026-05-01T10:00:00", 1, None);
    let (jpeg, jpeg_file) = file(&catalog, "2026-05-01T10:00:00", 2, Some(raw));
    assert_eq!(name(&catalog, raw), "Unknown");
    record(&catalog.db, raw_file, Located::Nowhere).unwrap();
    assert_eq!(name(&catalog, raw), "Unknown", "the other file may say it");
    record(&catalog.db, jpeg_file, at(RIALTO)).unwrap();
    assert_eq!(name(&catalog, raw), "Rialto Beach");
    assert_eq!(name(&catalog, jpeg), "Rialto Beach", "a companion speaks for the photo");

    // Taken apart, each has what it says itself. Together again it is as before.
    set(&catalog, &format!("UPDATE captures SET lead_id = NULL WHERE id = {jpeg}"));
    assert_eq!([name(&catalog, raw), name(&catalog, jpeg)], ["Nowhere", "Rialto Beach"]);
    set(&catalog, &format!("UPDATE captures SET lead_id = {raw} WHERE id = {jpeg}"));
    assert_eq!(name(&catalog, raw), "Rialto Beach");

    // The own file comes first, unless it is gone.
    let (own, own_file) = file(&catalog, "2026-05-02T10:00:00", 1, None);
    let (_, other_file) = file(&catalog, "2026-05-02T10:00:00", 2, Some(own));
    record(&catalog.db, other_file, at(RIALTO)).unwrap();
    record(&catalog.db, own_file, at(PARIS)).unwrap();
    assert_eq!(name(&catalog, own), "Paris");
    set(&catalog, &format!("UPDATE assets SET departed = 1 WHERE id = {own_file}"));
    assert_eq!(name(&catalog, own), "Rialto Beach");
    set(&catalog, &format!("UPDATE assets SET departed = NULL WHERE id = {own_file}"));
    assert_eq!(name(&catalog, own), "Paris");

    // One that nobody read keeps the photo in doubt only while it is at hand.
    let (doubted, unread) = file(&catalog, "2026-05-03T10:00:00", 1, None);
    let (_, silent) = file(&catalog, "2026-05-03T10:00:00", 2, Some(doubted));
    record(&catalog.db, silent, Located::Nowhere).unwrap();
    assert_eq!(name(&catalog, doubted), "Unknown");
    set(&catalog, &format!("UPDATE assets SET departed = 1 WHERE id = {unread}"));
    assert_eq!(name(&catalog, doubted), "Nowhere");
    set(&catalog, &format!("UPDATE assets SET departed = NULL WHERE id = {unread}"));
    assert_eq!(name(&catalog, doubted), "Unknown");
}

#[test]
fn what_could_not_be_read_is_never_a_photo_without_a_position() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let none = photo(&catalog, "2026-05-01T10:00:00", Located::Nowhere);
    let broken = photo(&catalog, "2026-05-01T10:00:00", Located::Unclear);
    let (unread, asset) = file(&catalog, "2026-05-01T10:00:00", 2, None);
    let here = photo(&catalog, "2026-05-01T10:00:00", at(RIALTO));
    let position =
        |wanted, undecided| found(&catalog, asked(Criterion::Position(wanted), undecided));
    assert_eq!(position(false, false), [none]);
    assert_eq!(position(true, false), [here]);
    assert_eq!(position(true, true), [broken, unread]);
    let places = catalog.places(&Filter::default()).unwrap();
    assert_eq!((places.without, places.unknown, places.places.len()), (1, 2, 1));

    // A file that joins may know what the others do not.
    let doubted = photo(&catalog, "2026-05-01T10:00:00", Located::Nowhere);
    file(&catalog, "2026-05-01T10:00:00", 2, Some(doubted));
    assert_eq!(name(&catalog, doubted), "Unknown");

    // A companion that nobody can read for this keeps no photo in doubt.
    let (_, notes) = file(&catalog, "", 8, Some(unread));
    record(&catalog.db, asset, Located::Nowhere).unwrap();
    assert_eq!(name(&catalog, unread), "Nowhere");
    record(&catalog.db, notes, Located::Unclear).unwrap();
    assert_eq!(name(&catalog, unread), "Nowhere");
}

#[test]
fn a_later_reading_adds_and_takes_nothing_back() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let (capture, asset) = file(&catalog, "2026-05-01T10:00:00", 2, None);
    let state = |located| {
        record(&catalog.db, asset, located).unwrap();
        name(&catalog, capture)
    };
    assert_eq!(state(Located::Unclear), "Unknown");
    assert_eq!(state(at(RIALTO)), "Rialto Beach", "the drive may read better today");
    assert_eq!(state(Located::Unclear), "Rialto Beach");
    assert_eq!(state(Located::Nowhere), "Rialto Beach", "the same reader said something else");
    // An older reader said so, and this one knows more.
    set(&catalog, "UPDATE assets SET located_by = 0");
    assert_eq!(state(Located::Unclear), "Rialto Beach");
    set(&catalog, "UPDATE assets SET located_by = 0");
    assert_eq!(state(at(PARIS)), "Paris");
    set(&catalog, "UPDATE assets SET located_by = 0");
    assert_eq!(state(Located::Nowhere), "Nowhere");
}

#[test]
fn places_are_counted_once_and_near_is_another_place() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let time = |n: u32| format!("2026-05-{n:02}T10:00:00");
    let beach: Vec<_> = (1..=3).map(|n| photo(&catalog, &time(n), at(RIALTO))).collect();
    let town = photo(&catalog, &time(4), at((47.9504, -124.3855)));
    let near = photo(&catalog, &time(5), at((47.86, -124.25)));
    let sea = [(-40.01, -120.01), (-40.09, -120.09)].map(|p| photo(&catalog, &time(6), at(p)));
    let found_places = catalog.places(&Filter::default()).unwrap().places;
    let said: Vec<_> = found_places
        .iter()
        .map(|p| (p.place.name.as_str(), p.place.near, p.photos, p.capture))
        .collect();
    let near_name = name(&catalog, near);
    assert_eq!(
        said,
        [
            ("Rialto Beach", false, 3, beach[2]),
            ("", false, 2, sea[1]),
            ("Forks", false, 1, town),
            (&*near_name, true, 1, near)
        ]
    );
    // The position is the place's own and not a mean of the photos.
    let (latitude, longitude) = found_places[1].place.position.degrees();
    assert!((latitude + 40.05).abs() < 1e-6 && (longitude + 120.05).abs() < 1e-6);

    // The best photo stands for the place, and a filter counts for it too.
    catalog.mark(&beach[..1], crate::Mark::Rating(4)).unwrap();
    assert_eq!(catalog.places(&Filter::default()).unwrap().places[0].capture, beach[0]);
    catalog.mark(&beach[..1], crate::Mark::Judged(crate::Verdict::Reject)).unwrap();
    assert_eq!(catalog.places(&Filter::default()).unwrap().places[0].capture, beach[2]);
    catalog.mark(&beach[..1], crate::Mark::Judged(crate::Verdict::None)).unwrap();
    let before = Filter { before: Some("2026-05-03".into()), ..Filter::default() };
    let early = catalog.places(&before).unwrap().places;
    assert_eq!(early.iter().map(|p| p.photos).collect::<Vec<_>>(), [2]);

    let place = found_places[0].place.id;
    assert_eq!(catalog.place_named(place).unwrap().unwrap().name, "Rialto Beach");
    assert_eq!(found(&catalog, asked(Criterion::Place(place), false)), beach);
}

#[test]
fn a_word_finds_places_regions_and_countries_and_stays_a_rule() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let beach = photo(&catalog, "2026-05-01T10:00:00", at(RIALTO));
    let paris = photo(&catalog, "2026-05-02T10:00:00", at(PARIS));
    let nowhere = photo(&catalog, "2026-05-03T10:00:00", Located::Nowhere);
    let search = |text: &str| {
        let shown = found(&catalog, Filter { name: Some(text.into()), ..Filter::default() });
        // Saved as a rule it finds the same, and says of the rest that nobody knows.
        let rule = catalog.search_rule(text, &[]).unwrap().unwrap();
        let within = |undecided| {
            let archive = VolumeId::new("field");
            vec![Within { set: Set::Rule(rule.clone()), undecided, archive }]
        };
        let saved = found(&catalog, Filter { within: within(false), ..Filter::default() });
        assert_eq!(shown, saved, "{text}");
        shown
    };
    assert_eq!(search("rialto"), [beach]);
    assert_eq!(search("BEACH washington"), [beach]);
    assert_eq!(search("united"), [beach]);
    assert_eq!(search("france"), [paris]);
    assert_eq!(search("atlantis"), Vec::<i64>::new());
    // Only its whole name makes a word certain.
    let certain = |text: &str| {
        let words = catalog.sought(text).unwrap().into_iter();
        words.filter(|w| w.is_certain).map(|w| w.word).collect::<Vec<_>>()
    };
    assert_eq!(certain("the Rialto Beach in Washington"), ["rialto", "beach", "washington"]);
    assert_eq!(certain("sunny beach, united France"), ["france"]);
    // A word may be unfinished, and it begins where a word does.
    assert_eq!(search("fran"), [paris]);
    assert_eq!(search("ranc"), Vec::<i64>::new());
    assert_eq!(search("ILE-DE"), [paris], "the region is Île-de-France");
    let whole = |text: &str| found(&catalog, asked(Criterion::PlaceNamed(text.into()), false));
    assert_eq!(
        (whole("fran"), whole("fran*"), whole("France")),
        (vec![], vec![paris], vec![paris])
    );
    let elsewhere = Rule::None(vec![Rule::Is(Criterion::PlaceNamed("rialto".into()))]);
    let within = |undecided| {
        let set = Set::Rule(elsewhere.clone());
        vec![Within { set, undecided, archive: VolumeId::new("field") }]
    };
    let not_there = |undecided| Filter { within: within(undecided), ..Filter::default() };
    assert_eq!(found(&catalog, not_there(false)), [paris]);
    assert_eq!(found(&catalog, not_there(true)), [nowhere], "nobody knows where it was");
    let between = photo(&catalog, "2026-05-04T10:00:00", at((47.86, -124.25)));
    assert_eq!(search("near"), [between]);
}

#[test]
fn a_place_that_a_rule_is_about_keeps_its_name_without_photos() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let paris = photo(&catalog, "2026-05-02T10:00:00", at(PARIS));
    let beach = photo(&catalog, "2026-05-01T10:00:00", at(RIALTO));
    let known = |catalog: &SqliteCatalog| {
        catalog.known_places().unwrap().into_iter().map(|p| p.name).collect::<Vec<_>>()
    };
    assert_eq!(known(&catalog), ["Paris", "Rialto Beach"]);
    set(&catalog, &format!("UPDATE captures SET departed = 1 WHERE id IN ({paris}, {beach})"));
    assert!(known(&catalog).is_empty());
    let Whereabouts::At(_, place) = catalog.whereabouts(beach).unwrap() else { panic!() };
    let rule = Rule::Is(Criterion::Place(place.id));
    catalog.create_smart_album("By the sea", &rule, None).unwrap();
    assert_eq!(known(&catalog), ["Rialto Beach"]);
}

#[test]
fn photos_without_a_position_are_offered_by_time() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    photo(&catalog, "2026-05-01T23:30:00", at(RIALTO));
    photo(&catalog, "2026-05-09", at(RIALTO));
    let later = photo(&catalog, "2026-05-02T00:30:00", Located::Nowhere);
    let earlier = photo(&catalog, "2026-05-01T22:30:00", Located::Nowhere);
    photo(&catalog, "2026-05-02T00:30:01", Located::Nowhere);
    // Midnight stands for no time of the day.
    photo(&catalog, "2026-05-02", Located::Nowhere);
    photo(&catalog, "2026-05-09T00:20:00", Located::Nowhere);
    photo(&catalog, "", Located::Nowhere);
    photo(&catalog, "2026-05-01T23:31:00", Located::Unclear);
    photo(&catalog, "2026-05-01T23:31:00", at(PARIS));
    let place = catalog.places(&Filter::default()).unwrap().places[0].place.id;
    assert_eq!(catalog.count_by_time(&Filter::default(), place).unwrap(), 2);
    let with = Filter { place_or_time: Some(place), ..Filter::default() };
    let shown = found(&catalog, with);
    assert_eq!(shown.len(), 4);
    assert!(shown.contains(&later) && shown.contains(&earlier));
    assert_eq!(found(&catalog, asked(Criterion::Place(place), false)).len(), 2);
    let next_day = Filter { from: Some("2026-05-02".into()), ..Filter::default() };
    assert_eq!(catalog.count_by_time(&next_day, place).unwrap(), 1);
}

#[test]
fn only_files_on_this_drive_that_no_reader_of_today_read_are_read_again() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let mut assets = Vec::new();
    for n in 0..70 {
        let (_, asset) = file(&catalog, "2026-05-01T10:00:00", if n == 5 { 8 } else { 2 }, None);
        assets.push(asset);
    }
    set(
        &catalog,
        "INSERT INTO scans (id, volume, known_copies)
             VALUES (1, 'field', 0), (2, 'other', 0), (3, 'field', 0);
         INSERT INTO drive_files (volume, path, size, modified, look, asset_id)
             SELECT 'field', 'a/' || id, 1, 7, 3, id FROM assets;
         INSERT INTO drive_files (volume, path, size, modified, look, asset_id)
             SELECT 'field', 'again/' || id, 1, 7, 3, id FROM assets WHERE id = 1;
         UPDATE drive_files SET look = 1 WHERE asset_id = 2;
         UPDATE drive_files SET volume = 'other', look = 2 WHERE asset_id = 3;
         UPDATE drive_files SET problem = 'unreadable' WHERE asset_id = 4;
         UPDATE drive_files SET incomplete = 1 WHERE asset_id = 5;",
    );
    record(&catalog.db, 7, Located::Nowhere).unwrap();
    record(&catalog.db, 8, Located::Unclear).unwrap();
    let mut seen = Vec::<UnplacedFile>::new();
    loop {
        let more = catalog.next_unplaced(3, seen.last()).unwrap();
        if more.is_empty() {
            break;
        }
        // One of them was not the file that was listed, so nothing is noted.
        let notes: Vec<_> =
            more.iter().filter(|f| f.asset != 20).map(|f| (f.clone(), at(RIALTO))).collect();
        catalog.record_located(&notes).unwrap();
        seen.extend(more);
    }
    let expected: Vec<i64> =
        assets.into_iter().filter(|a| ![2, 3, 4, 5, 6, 7, 8].contains(a)).collect();
    assert_eq!(seen.iter().map(|f| f.asset).collect::<Vec<_>>(), expected);
    let DriveFile { path, revision } = &seen[1].file;
    assert_eq!((path.as_str(), revision.size, revision.modified), ("a/9", 1, 7));
    let again = catalog.next_unplaced(3, None).unwrap();
    assert_eq!(again.iter().map(|f| f.asset).collect::<Vec<_>>(), [20]);
}

#[test]
fn the_next_files_are_found_without_looking_at_the_whole_drive() {
    // A catalog has no statistics at first, and then SQLite guesses.
    let catalog = SqliteCatalog::in_memory().unwrap();
    let steps: Vec<String> = catalog
        .all(&format!("EXPLAIN QUERY PLAN {UNPLACED}"), params![1, 0, 0, 1, 64], |r| r.get(3))
        .unwrap();
    assert!(steps[0].contains("SEARCH a USING INDEX assets_by_reader"), "{steps:?}");
    assert!(!steps.iter().any(|step| step.starts_with("SCAN")), "{steps:?}");
}

/// A synthetic drive that can fail, change a file while it is read, or leave.
#[derive(Default)]
struct Shelf {
    files: BTreeMap<&'static str, (Vec<u8>, i64)>,
    broken: Option<&'static str>,
    edited_while_read: Option<&'static str>,
    requests: usize,
    leaves_after: Option<usize>,
}

impl Shelf {
    fn request(&mut self) -> Result<(), ArchiveError> {
        self.requests += 1;
        let gone = self.leaves_after.is_some_and(|n| self.requests > n);
        if gone { Err(ArchiveError::Unavailable) } else { Ok(()) }
    }
}

impl DriveReader for Shelf {
    fn list(
        &mut self,
        _: &VolumeId,
        after: Option<&str>,
        _: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        self.request()?;
        let later = self.files.iter().filter(|(path, _)| after.is_none_or(|a| **path > a));
        let entry = |(path, (bytes, modified)): (&&str, &(Vec<u8>, i64))| DriveEntry {
            path: (*path).into(),
            found: Ok(Revision { size: bytes.len() as u64, modified: *modified }),
        };
        Ok(later.map(entry).collect())
    }

    fn revision(&mut self, _: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        self.request()?;
        let (bytes, modified) = self.files.get(path).ok_or(ArchiveError::NotFound)?;
        Ok(Revision { size: bytes.len() as u64, modified: *modified })
    }

    fn read_at(
        &mut self,
        _: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        self.request()?;
        if self.broken == Some(path) {
            return Err(ArchiveError::Failed("the drive reported an error".into()));
        }
        let (bytes, modified) = self.files.get_mut(path).ok_or(ArchiveError::NotFound)?;
        if self.edited_while_read == Some(path) {
            *modified += 1;
        }
        let rest = &bytes[bytes.len().min(offset as usize)..];
        let count = rest.len().min(buffer.len());
        buffer[..count].copy_from_slice(&rest[..count]);
        Ok(count)
    }
}

fn boxed(name: &[u8], inside: &[&[u8]]) -> Vec<u8> {
    let inside = inside.concat();
    [&(inside.len() as u32 + 8).to_be_bytes()[..], name, &inside].concat()
}

/// A film that says where it was taken. `number` makes it a file of its own.
fn film(place: &str, number: u8) -> Vec<u8> {
    let length = (place.len() as u16).to_be_bytes();
    let said = boxed(b"\xA9xyz", &[&length, &[0x15, 0xC7], place.as_bytes()]);
    let movie = boxed(b"moov", &[&boxed(b"udta", &[&said])]);
    [boxed(b"ftyp", &[b"qt  "]), movie, boxed(b"free", &[&[number]])].concat()
}

/// Four films of which a catalog from before ADR 025 knows everything but the place.
fn before() -> (Shelf, SqliteCatalog, i64) {
    let files = [
        ("2026/a.MOV", (film("+47.9210-124.6380/", 1), 1)),
        ("2026/b.MOV", (film("+48.8566+002.3522/", 2), 1)),
        ("2026/c.MOV", (film("", 3), 1)),
        ("2026/d.MOV", (film("+47.9210-124.6380/", 4), 1)),
    ];
    let mut shelf = Shelf { files: files.into(), ..Shelf::default() };
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let volume = VolumeId::new("field");
    let ScanEnd::Listed(look) = scan(&mut shelf, &mut catalog, &volume, || false).unwrap() else {
        panic!("it can be listed");
    };
    let end = read_rest(&mut shelf, &mut catalog, &volume, look, || false).unwrap();
    assert_eq!(end, ScanEnd::Complete);
    assert_eq!(
        located(&catalog),
        [Some(2), Some(2), Some(1), Some(2)],
        "a new file is read at once"
    );
    set(
        &catalog,
        "UPDATE assets SET located = NULL, located_by = 0, latitude = NULL, longitude = NULL,
             place_id = NULL",
    );
    assert_eq!(located(&catalog), [None; 4]);
    (shelf, catalog, look)
}

fn located(catalog: &SqliteCatalog) -> Vec<Option<i64>> {
    let sql = "SELECT c.located FROM assets a JOIN captures c ON c.id = a.photo_id ORDER BY a.name";
    catalog.all(sql, [], |r| r.get(0)).unwrap()
}

/// Everything in the catalog but where photos were taken.
fn the_rest(catalog: &SqliteCatalog) -> Vec<String> {
    let tables: Vec<String> = catalog
        .all(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'asset_names_%'
             AND name NOT IN ('places', 'sqlite_sequence', 'sqlite_stat1', 'sqlite_stat4')
             ORDER BY name",
            [],
            |r| r.get(0),
        )
        .unwrap();
    let mut rows = Vec::new();
    for table in tables {
        let mut read = catalog.db.prepare(&format!("SELECT * FROM {table}")).unwrap();
        let names: Vec<String> = read.column_names().map(Into::into).collect();
        let own = ["located", "located_by", "latitude", "longitude", "place_id"];
        let found = read
            .query_map([], |r| {
                let mut row = table.clone();
                for (n, name) in names.iter().enumerate().filter(|(_, n)| !own.contains(&&***n)) {
                    row += &format!(" {name}={:?}", r.get_ref(n)?);
                }
                Ok(row)
            })
            .unwrap();
        rows.extend(found.map(|row| row.unwrap()));
    }
    rows
}

fn read(shelf: &mut Shelf, catalog: &mut SqliteCatalog, look: i64) -> ScanEnd {
    read_positions(shelf, catalog, &VolumeId::new("field"), look, || false).unwrap()
}

#[test]
fn a_catalog_from_before_learns_the_places_and_nothing_else_changes() {
    let (mut shelf, mut catalog, look) = before();
    let rest = the_rest(&catalog);
    assert!(rest.len() > 15, "{}", rest.len());
    shelf.broken = Some("2026/b.MOV");
    shelf.edited_while_read = Some("2026/d.MOV");
    assert_eq!(read(&mut shelf, &mut catalog, look), ScanEnd::Complete);
    // What cannot be read is no photo without a position, and its copy is as good as before.
    assert_eq!(located(&catalog), [Some(2), None, Some(1), None]);
    assert_eq!(the_rest(&catalog), rest);

    // It is not tried again. The one that changed is left to the next look.
    (shelf.broken, shelf.edited_while_read, shelf.requests) = (None, None, 0);
    assert_eq!(read(&mut shelf, &mut catalog, look), ScanEnd::Complete);
    assert_eq!(shelf.requests, 1);
    assert_eq!(located(&catalog), [Some(2), None, Some(1), None]);
    assert_eq!(the_rest(&catalog), rest);
}

#[test]
fn a_drive_that_leaves_or_is_needed_keeps_what_was_read() {
    let requests = {
        let (mut shelf, mut catalog, look) = before();
        shelf.requests = 0;
        read(&mut shelf, &mut catalog, look);
        shelf.requests
    };
    for moment in 0..requests {
        let (mut shelf, mut catalog, look) = before();
        let rest = the_rest(&catalog);
        (shelf.requests, shelf.leaves_after) = (0, Some(moment));
        let end = read(&mut shelf, &mut catalog, look);
        assert_eq!(end, ScanEnd::Drive(ArchiveError::Unavailable), "{moment}");
        shelf.leaves_after = None;
        assert_eq!(read(&mut shelf, &mut catalog, look), ScanEnd::Complete);
        assert_eq!(located(&catalog), [Some(2), Some(2), Some(1), Some(2)], "{moment}");
        assert_eq!(the_rest(&catalog), rest, "{moment}");
    }
    let (mut shelf, mut catalog, look) = before();
    let mut asked = 0;
    let stop = || {
        asked += 1;
        asked > 2
    };
    let end = read_positions(&mut shelf, &mut catalog, &VolumeId::new("field"), look, stop);
    assert_eq!(end.unwrap(), ScanEnd::Stopped);
    // The smallest file came into the catalog first.
    assert_eq!(located(&catalog), [Some(2), None, Some(1), None]);
}
