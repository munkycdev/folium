//! Albums, Smart Albums and Explore, against the acceptance checks of ADR 005.

use crate::{Choice, Filter, Found, Mark, Set, SqliteCatalog, Theme, Verdict, Within, rules};
use folium_domain::{
    Answer, Bounds, Criterion, Located, MediaKind, Position, Rule, VolumeId, YearDay,
};
use rusqlite::params;
use std::path::Path;

fn archive() -> VolumeId {
    VolumeId::new("field")
}

/// A small, repeatable source of chance.
struct Chance(u64);

impl Chance {
    fn below(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % limit as u64) as usize
    }

    fn pick<T: Clone>(&mut self, from: &[T]) -> T {
        from[self.below(from.len())].clone()
    }
}

/// A file as the catalog would know it after an import or a scan.
#[derive(Clone, Default)]
struct File {
    name: String,
    camera: Option<&'static str>,
    lens: Option<&'static str>,
    iso: Option<u32>,
    aperture: Option<f64>,
    exposure: Option<f64>,
    archived: bool,
    source: Option<&'static str>,
    /// What reading it for its position showed, if it was.
    located: Option<Located>,
}

fn named(name: &str) -> File {
    File { name: name.into(), ..File::default() }
}

/// Adds a capture with its files. Companions are joined to the first.
fn add(catalog: &SqliteCatalog, captured: &str, files: &[File]) -> i64 {
    let db = &catalog.db;
    let kind = |file: &File| crate::browse::kind_bit(MediaKind::of(&file.name));
    let kinds = files.iter().map(kind).fold(0, |all, kind| all | kind);
    let mut lead = None;
    for file in files {
        db.execute(
            "INSERT INTO captures (captured, kinds, lead_id) VALUES (?1, ?2, ?3)",
            params![captured, if lead.is_none() { kinds } else { kind(file) }, lead],
        )
        .unwrap();
        let capture = db.last_insert_rowid();
        lead = lead.or(Some(capture));
        db.execute(
            "INSERT INTO assets (sha256, size, capture_id, name, kind, camera, lens, iso, aperture,
                 exposure) VALUES (?1, 1, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                capture,
                file.name,
                kind(file),
                file.camera,
                file.lens,
                file.iso,
                file.aperture,
                file.exposure
            ],
        )
        .unwrap();
        let asset = db.last_insert_rowid();
        if let Some(located) = file.located {
            crate::located::record(db, asset, located).unwrap();
        }
        if let Some(source) = file.source {
            db.execute(
                "INSERT INTO sources (identity, label) VALUES (?1, ?1) ON CONFLICT DO NOTHING",
                [source],
            )
            .unwrap();
            db.execute(
                "INSERT INTO source_copies (source_id, path, size, modified, asset_id)
                 SELECT id, ?2, 1, 1, ?3 FROM sources WHERE identity = ?1",
                params![source, file.name, asset],
            )
            .unwrap();
        }
        if file.archived {
            db.execute(
                "INSERT INTO archive_copies (volume, path, asset_id, state)
                 VALUES ('field', ?1, ?2, 'verified')",
                params![format!("{capture}/{}", file.name), asset],
            )
            .unwrap();
        }
    }
    lead.unwrap()
}

fn members(catalog: &SqliteCatalog, set: &Set, undecided: bool) -> Vec<i64> {
    let within = vec![Within { set: set.clone(), undecided, archive: archive() }];
    let page = catalog.page(&Filter { within, ..Filter::default() }, None, 10_000).unwrap();
    let mut found: Vec<_> = page.into_iter().map(|entry| entry.capture).collect();
    found.sort();
    found
}

fn is(criterion: Criterion) -> Rule {
    Rule::Is(criterion)
}

fn camera(name: &str) -> Rule {
    is(Criterion::Camera(name.into()))
}

const CAMERAS: [&str; 3] = ["FUJIFILM X-T5", "iPhone 17 Pro", "Canon EOS R5"];
const LENSES: [&str; 2] = ["XF16-55mmF2.8", "XF90mmF2"];
const KEYWORDS: [&str; 3] = ["Sea", "Fog", "never used"];
const SOURCES: [&str; 2] = ["card-a", "onedrive"];
/// Rialto Beach, Paris and the open sea.
const SPOTS: [(f64, f64); 3] = [(47.921, -124.638), (48.8566, 2.3522), (-40.0, -120.0)];
const MOMENTS: [&str; 7] = [
    "",
    "2025-12-31T23:10:00",
    "2026-01-01T00:20:00",
    "2026-02-29T12:00:00",
    "2026-06-15T04:00:00",
    "2026-06-15T21:59:59",
    "2026-12-20T09:30:00",
];

fn random_file(chance: &mut Chance, number: usize) -> File {
    let kind = chance.pick(&["RAF", "JPG", "MOV", "XMP"]);
    let folder = chance.pick(&["Trips", "dcim"]);
    let known = |chance: &mut Chance| chance.below(3) > 0;
    File {
        name: format!("{folder}/F{number}.{kind}"),
        camera: known(chance).then(|| chance.pick(&CAMERAS)),
        lens: known(chance).then(|| chance.pick(&LENSES)),
        iso: known(chance).then(|| chance.pick(&[100, 400, 6400])),
        aperture: known(chance).then(|| chance.pick(&[2.0, 2.8, 8.0])),
        exposure: known(chance).then(|| chance.pick(&[1.0 / 250.0, 1.0 / 3.0, 2.0])),
        archived: chance.below(2) == 0,
        source: known(chance).then(|| chance.pick(&SOURCES)),
        located: known(chance).then(|| {
            let spots = SPOTS.map(|(n, e)| Located::At(Position::new(n, e).unwrap()));
            chance.pick(&[Located::Unclear, Located::Nowhere, spots[0], spots[1], spots[2]])
        }),
    }
}

fn random_criterion(chance: &mut Chance) -> Criterion {
    let bounds = |chance: &mut Chance, values: &[f64]| {
        let mut ends = [chance.pick(values), chance.pick(values)];
        ends.sort_by(f64::total_cmp);
        let open = chance.below(3);
        Bounds { low: (open != 1).then_some(ends[0]), high: (open != 2).then_some(ends[1]) }
    };
    let day = |chance: &mut Chance| YearDay {
        month: 1 + chance.below(12) as u8,
        day: 1 + chance.below(31) as u8,
    };
    match chance.below(19) {
        16 => Criterion::Place(1 + chance.below(4) as i64),
        17 => Criterion::PlaceNamed(
            chance
                .pick(&["beach", "France PARIS", "nowhere", "fra*", "wash* bea*", "ranc*"])
                .into(),
        ),
        18 => Criterion::Position(chance.below(2) == 0),
        12 => Criterion::Rating(bounds(chance, &[0.0, 2.0, 5.0])),
        13 => Criterion::Flagged(chance.below(2) == 0),
        15 => Criterion::Rejected(chance.below(2) == 0),
        14 => Criterion::Keyword(chance.pick(&KEYWORDS).into()),
        0 => Criterion::Kind(chance.pick(&[MediaKind::Raw, MediaKind::Image, MediaKind::Video])),
        1 => Criterion::Name(chance.pick(&["trips", "F1", ".xmp", "100%_"]).into()),
        2 => Criterion::Camera(chance.pick(&CAMERAS).into()),
        3 => Criterion::Lens(chance.pick(&LENSES).into()),
        4 => Criterion::Iso(bounds(chance, &[100.0, 200.0, 6400.0])),
        5 => Criterion::Aperture(bounds(chance, &[2.0, 2.8, 8.0])),
        6 => Criterion::Exposure(bounds(chance, &[0.004, 0.3333, 1.0])),
        7 => Criterion::Archived(chance.below(2) == 0),
        8 => Criterion::Source(chance.pick(&SOURCES).into()),
        9 => {
            let (from, before) = chance.pick(&[
                ("2026", ""),
                ("", "2026-06-15"),
                ("2025-12-31T23:10:00", "2026-06-15T04:00:00"),
                ("2025-12-31", "2026-06-15T05"),
                ("2026-02", "2026-03"),
            ]);
            Criterion::Taken { from: from.into(), before: before.into() }
        }
        10 => Criterion::TimeOfYear { from: day(chance), to: day(chance) },
        _ => {
            let from = chance.below(24) as u8;
            Criterion::TimeOfDay { from, to: (from + 1 + chance.below(22) as u8) % 24 }
        }
    }
}

fn random_rule(chance: &mut Chance, levels: usize) -> Rule {
    if levels == 1 || chance.below(3) == 0 {
        return is(random_criterion(chance));
    }
    let parts = (0..1 + chance.below(3)).map(|_| random_rule(chance, levels - 1)).collect();
    match chance.below(3) {
        0 => Rule::All(parts),
        1 => Rule::Any(parts),
        _ => Rule::None(parts),
    }
}

#[test]
fn the_catalog_and_the_rules_agree() {
    // Each on a catalog of its own, side by side.
    std::thread::scope(|scope| {
        for part in 0..4 {
            scope.spawn(move || compare_with_rules(20_261_225 + part, 375));
        }
    });
}

fn compare_with_rules(seed: u64, amount: usize) {
    let mut chance = Chance(seed);
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let captures: Vec<_> = (0..150)
        .map(|number| {
            let files = 1 + chance.below(3);
            let files: Vec<_> = (0..files).map(|_| random_file(&mut chance, number)).collect();
            add(&catalog, chance.pick(&MOMENTS), &files)
        })
        .collect();
    for &capture in &captures {
        // Any of the files may be the one that was marked.
        let file = (capture + chance.below(2) as i64).min(captures[captures.len() - 1]);
        catalog.mark(&[file], Mark::Rating(chance.below(6) as u8)).unwrap();
        let verdict = chance.pick(&[Verdict::None, Verdict::Pick, Verdict::Reject]);
        catalog.mark(&[file], Mark::Judged(verdict)).unwrap();
        if chance.below(2) == 0 {
            catalog.set_keyword(&[file], chance.pick(&["SEA", "fog"]), true).unwrap();
        }
    }
    // A companion alone is no photo, so no rule finds it.
    let facts: Vec<_> = captures
        .iter()
        .map(|&c| (c, catalog.facts(c, &archive()).unwrap()))
        .filter(|(_, facts)| facts.files.iter().any(|f| f.kind != MediaKind::Sidecar))
        .collect();
    let mut seen = [0; 3];
    for _ in 0..amount {
        let rule = random_rule(&mut chance, 4);
        let with = |wanted| -> Vec<i64> {
            facts.iter().filter(|(_, f)| rule.judge(f) == wanted).map(|(c, _)| *c).collect()
        };
        let set = Set::Rule(rule.clone());
        assert_eq!(members(&catalog, &set, false), with(Answer::Yes), "{rule:?}");
        assert_eq!(members(&catalog, &set, true), with(Answer::Unknown), "{rule:?}");
        // Counting asks the same in another way.
        let found = catalog.count(&set, &archive()).unwrap();
        let expected = [Answer::Yes, Answer::Unknown].map(|answer| with(answer).len() as u64);
        assert_eq!([found.captures, found.undecided], expected, "{rule:?}");
        for (seen, answer) in seen.iter_mut().zip([Answer::Yes, Answer::Unknown, Answer::No]) {
            *seen += usize::from(!with(answer).is_empty());
        }
        rules::store(&catalog.db, stored(&catalog), &rule).unwrap();
        assert_eq!(rules::load(&catalog.db, stored(&catalog)).unwrap(), rule);
    }
    assert!(seen.iter().all(|&count| count > amount / 3), "every answer is exercised: {seen:?}");
}

/// A Smart Album whose rule the test above keeps changing.
fn stored(catalog: &SqliteCatalog) -> i64 {
    catalog
        .db
        .execute(
            "INSERT INTO collections (id, kind, name) VALUES (1, 'smart', 'x')
             ON CONFLICT DO NOTHING",
            [],
        )
        .unwrap();
    1
}

/// ADR 005: include one non-match, exclude one match, edit the rule, restart,
/// and undo each. Membership is checked at every step.
#[test]
fn the_photographers_word_outlives_the_rule() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.db");
    let open = || SqliteCatalog::open(Path::new(&path)).unwrap();
    let mut catalog = open();
    let fuji = |name: &str| File { camera: Some(CAMERAS[0]), ..named(name) };
    let phone = |name: &str| File { camera: Some(CAMERAS[1]), ..named(name) };
    let a = add(&catalog, "2026-05-01T10:00:00", &[fuji("a.RAF")]);
    let b = add(&catalog, "2026-05-02T10:00:00", &[fuji("b.RAF")]);
    let c = add(&catalog, "2026-05-03T10:00:00", &[phone("c.JPG")]);
    let d = add(&catalog, "2026-05-04T10:00:00", &[named("d.JPG")]);
    let id = catalog.create_smart_album(" Fuji ", &camera(CAMERAS[0]), None).unwrap();
    let set = Set::Collection(id);
    assert_eq!(catalog.collections().unwrap()[0].name, "Fuji");
    assert_eq!(members(&catalog, &set, false), [a, b]);
    assert_eq!(members(&catalog, &set, true), [d], "it names no camera");
    assert_eq!(catalog.count(&set, &archive()).unwrap(), Found { captures: 2, undecided: 1 });

    // A new match joins by itself, once.
    let e = add(&catalog, "2026-05-05T10:00:00", &[fuji("e.RAF"), fuji("e.JPG")]);
    assert_eq!(members(&catalog, &set, false), [a, b, e]);

    let included = catalog.choose(id, &[c, d], Choice::Include).unwrap();
    let excluded = catalog.choose(id, &[a], Choice::Exclude).unwrap();
    assert_eq!(included, [(c, Choice::None), (d, Choice::None)]);
    assert_eq!(members(&catalog, &set, false), [b, c, d, e]);
    assert!(members(&catalog, &set, true).is_empty(), "the photographer decided");
    assert_eq!(catalog.judge(id, a, &archive()).unwrap(), Answer::Yes, "the rule itself is kept");

    catalog.change_rule(id, None, &camera(CAMERAS[1])).unwrap();
    drop(catalog);
    let mut catalog = open();
    assert_eq!(catalog.rule(id).unwrap(), Some(camera(CAMERAS[1])));
    assert_eq!(members(&catalog, &set, false), [c, d]);
    catalog.change_rule(id, None, &camera(CAMERAS[0])).unwrap();
    assert_eq!(members(&catalog, &set, false), [b, c, d, e]);

    catalog.choose_each(id, &excluded).unwrap();
    assert_eq!(members(&catalog, &set, false), [a, b, c, d, e]);
    catalog.choose_each(id, &included).unwrap();
    assert_eq!(members(&catalog, &set, false), [a, b, e]);
    assert_eq!(members(&catalog, &set, true), [d]);
    // An exception is only for one album.
    catalog.choose(id, &[a], Choice::Exclude).unwrap();
    let twin = catalog.create_smart_album("Twin", &camera(CAMERAS[0]), None).unwrap();
    assert_eq!(members(&catalog, &Set::Collection(twin), false), [a, b, e]);
}

/// ADR 005: only the JPEG is on the archive, and the RAW is still found.
#[test]
fn a_pair_with_a_missing_raw_is_still_a_gap() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let pair = [named("a.RAF"), File { archived: true, ..named("a.JPG") }];
    let a = add(&catalog, "2026-05-01T10:00:00", &pair);
    add(&catalog, "2026-05-01T10:00:00", &[File { archived: true, ..named("b.RAF") }]);
    let copies = |catalog: &SqliteCatalog| -> Vec<(i64, String)> {
        catalog
            .all("SELECT id, state FROM archive_copies ORDER BY id", [], |r| {
                Ok((r.get(0)?, r.get(1)?))
            })
            .unwrap()
    };
    let before = copies(&catalog);
    let raw = || is(Criterion::Kind(MediaKind::Raw));
    let rule = Rule::All(vec![raw(), is(Criterion::Archived(false))]);
    assert_eq!(members(&catalog, &Set::Rule(rule), false), [a]);
    let rule = Rule::All(vec![raw(), is(Criterion::Archived(true))]);
    assert_eq!(members(&catalog, &Set::Rule(rule), false).len(), 1);
    assert_eq!(copies(&catalog), before, "asking changes no verification");
}

/// Only a verified copy on the archive drive is an archived file, and only a source
/// that still has a file is where it is.
#[test]
fn a_rule_believes_only_what_is_established() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let file = |name| File { source: Some("card-a"), archived: true, ..named(name) };
    let [safe, unread, elsewhere, gone] =
        ["a.RAF", "b.RAF", "c.RAF", "d.RAF"].map(|name| add(&catalog, "", &[file(name)]));
    let change = |sql: &str, capture: i64| {
        let of = format!("{sql} WHERE asset_id = (SELECT id FROM assets WHERE capture_id = ?1)");
        assert_eq!(catalog.db.execute(&of, [capture]).unwrap(), 1);
    };
    change("UPDATE archive_copies SET state = 'awaiting-verification'", unread);
    change("UPDATE archive_copies SET volume = 'other'", elsewhere);
    change("UPDATE source_copies SET available = 0", gone);
    let archived = |wanted| Set::Rule(is(Criterion::Archived(wanted)));
    assert_eq!(members(&catalog, &archived(true), false), [safe, gone]);
    assert_eq!(members(&catalog, &archived(false), false), [unread, elsewhere]);
    let on_card = Set::Rule(is(Criterion::Source("card-a".into())));
    assert_eq!(members(&catalog, &on_card, false), [safe, unread, elsewhere]);
}

/// Files find their photo however they came to it: in a catalog from an earlier
/// version, by moving to another photo, and by a pair being joined or separated.
#[test]
fn files_are_judged_with_the_photo_they_belong_to() {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("catalog.db");
    let old = rusqlite::Connection::open(&path).unwrap();
    crate::add_functions(&old).unwrap();
    crate::MIGRATIONS[..3].iter().for_each(|migration| old.execute_batch(migration).unwrap());
    old.execute_batch(
        "PRAGMA user_version = 3;
         INSERT INTO captures (id, captured, kinds) VALUES (1, '', 3);
         INSERT INTO captures (id, captured, kinds, lead_id) VALUES (2, '', 2, 1);
         INSERT INTO captures (id, captured, kinds) VALUES (3, '', 2);
         INSERT INTO assets (sha256, size, capture_id, name, kind) VALUES
             (1, 1, 1, 'a.RAF', 1), (2, 1, 2, 'old.JPG', 2), (3, 1, 3, 'other.JPG', 2);",
    )
    .unwrap();
    drop(old);
    let catalog = SqliteCatalog::open(&path).unwrap();
    let find = |name: &str| {
        let rule = Rule::All(vec![is(Criterion::Name(name.into()))]);
        members(&catalog, &Set::Rule(rule), false)
    };
    assert_eq!(find("old"), [1], "known before the upgrade");
    let change = |sql: &str| assert_eq!(catalog.db.execute(sql, []).unwrap(), 1);
    change("UPDATE captures SET lead_id = NULL WHERE id = 2");
    assert_eq!(find("old"), [2], "separated");
    change("UPDATE captures SET lead_id = 3 WHERE id = 2");
    assert_eq!(find("old"), [3], "joined with another");
    change("UPDATE assets SET capture_id = 1 WHERE name = 'other.JPG'");
    assert_eq!(find("other"), [1], "moved");
}

#[test]
fn an_album_holds_what_was_put_there() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let raw = add(&catalog, "2026-05-01T10:00:00", &[named("a.RAF")]);
    let jpeg = add(&catalog, "2026-05-01T10:00:00", &[named("a.JPG")]);
    let other = add(&catalog, "", &[named("b.JPG")]);
    let id = catalog.create_album("Harbour", &[jpeg, other]).unwrap();
    let set = Set::Collection(id);
    assert_eq!(members(&catalog, &set, false), [jpeg, other]);
    assert!(members(&catalog, &set, true).is_empty());
    // The two become one photo. It is in the album because its JPEG was.
    let join = "UPDATE captures SET lead_id = ?1 WHERE id = ?2";
    catalog.db.execute(join, [raw, jpeg]).unwrap();
    assert_eq!(members(&catalog, &set, false), [raw, other]);
    let before = catalog.choose(id, &[raw], Choice::None).unwrap();
    assert_eq!(before, [(raw, Choice::Include)]);
    assert_eq!(members(&catalog, &set, false), [other], "both halves left together");
    catalog.choose_each(id, &before).unwrap();
    assert_eq!(members(&catalog, &set, false), [raw, other]);

    assert!(catalog.choose(id, &[raw], Choice::Exclude).is_err());
    assert!(catalog.change_rule(id, None, &camera("x")).is_err());
    assert!(catalog.create_album("  ", &[]).is_err());
    assert!(catalog.create_smart_album("Empty", &Rule::All(vec![]), None).is_err());
    assert!(catalog.rename_collection(99, "Nowhere").is_err());
    assert_eq!(catalog.collections().unwrap().len(), 1, "a refused album leaves nothing");
    let smart = catalog.create_smart_album("Fuji", &camera("x"), None).unwrap();
    for (name, rule) in [("  ", camera("y")), ("Canon", Rule::Any(vec![]))] {
        assert!(catalog.change_rule(smart, Some(name), &rule).is_err());
        assert_eq!(catalog.collections().unwrap()[1].name, "Fuji");
        assert_eq!(catalog.rule(smart).unwrap(), Some(camera("x")), "half a change is none");
    }
    catalog.put_collection_away(id, true).unwrap();
    assert!(catalog.collections().unwrap()[0].put_away);
    catalog.put_collection_away(id, false).unwrap();
    assert_eq!(members(&catalog, &set, false), [raw, other], "back as it was");
}

#[test]
fn a_rule_from_a_newer_folium_is_refused_and_kept() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    add(&catalog, "", &[named("a.RAF")]);
    let id = catalog.create_smart_album("People", &camera("x"), None).unwrap();
    catalog.db.execute("UPDATE rule_parts SET part = 'person'", []).unwrap();
    assert!(catalog.rule(id).is_err());
    let within = Within { set: Set::Collection(id), undecided: false, archive: archive() };
    let filter = Filter { within: vec![within], ..Filter::default() };
    assert!(catalog.page(&filter, None, 9).is_err(), "it does not guess");
    // One condition of several is no better.
    let known = is(Criterion::Archived(true));
    let id = catalog
        .create_smart_album("Her", &Rule::All(vec![camera("y"), known.clone(), known]), None)
        .unwrap();
    catalog.db.execute("UPDATE rule_parts SET part = 'person' WHERE text = 'y'", []).unwrap();
    assert!(catalog.rule(id).is_err());
}

/// ADR 005: save a discovery, inspect its rule, and see a new match join once. A
/// dismissed one stays away on the same evidence.
#[test]
fn a_discovery_is_saved_or_dismissed() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let today = YearDay { month: 1, day: 2 };
    let around = ["2023-12-31", "2024-01-05", "2026-01-02"];
    for (number, day) in around.iter().cycle().take(6).enumerate() {
        add(&catalog, &format!("{day}T10:00:0{number}"), &[named("winter.RAF")]);
    }
    add(&catalog, "2025-01-06T10:00:00", &[named("too late.RAF")]);
    for number in 0..12 {
        add(&catalog, &format!("2025-07-01T10:00:{number:02}"), &[named("wedding.RAF")]);
    }
    for number in 0..5 {
        let night = File { exposure: Some(8.0), ..named("stars.RAF") };
        add(&catalog, &format!("2025-08-0{}T23:00:00", number + 1), &[night]);
    }
    let found = catalog.discoveries(today, &archive()).unwrap();
    let keys: Vec<_> = found.iter().map(|d| (d.key.as_str(), d.captures)).collect();
    assert_eq!(keys, [("days:01-02", 6), ("day:2025-07-01", 12), ("long-exposures", 5)]);
    assert_eq!(found[0].theme, Theme::TimeOfYear { day: today, years: 3 });
    let day = Criterion::Taken { from: "2025-07-01".into(), before: "2025-07-02".into() };
    assert_eq!(found[1].rule, is(day));

    let id = catalog.create_smart_album("Winters", &found[0].rule, Some(&found[0].key)).unwrap();
    assert_eq!(catalog.rule(id).unwrap().as_ref(), Some(&found[0].rule));
    let set = Set::Collection(id);
    let before = members(&catalog, &set, false);
    let new = add(&catalog, "2027-01-01T10:00:00", &[named("new.RAF"), named("new.JPG")]);
    assert_eq!(members(&catalog, &set, false), [before, vec![new]].concat());

    let keys = |catalog: &SqliteCatalog| -> Vec<String> {
        let found = catalog.discoveries(today, &archive()).unwrap();
        found.into_iter().map(|d| d.key).collect()
    };
    catalog.dismiss_discovery("long-exposures", 5, true).unwrap();
    assert_eq!(keys(&catalog), ["day:2025-07-01"], "one is saved and one dismissed");
    let night = || File { exposure: Some(8.0), ..named("more.RAF") };
    add(&catalog, "2025-08-06T23:00:00", &[night()]);
    add(&catalog, "2025-08-07T23:00:00", &[night()]);
    assert_eq!(keys(&catalog), ["day:2025-07-01"], "two more are no news");
    add(&catalog, "2025-08-08T23:00:00", &[night()]);
    assert_eq!(keys(&catalog), ["day:2025-07-01", "long-exposures"], "half as many again are");
    catalog.dismiss_discovery("long-exposures", 8, true).unwrap();
    catalog.dismiss_discovery("long-exposures", 8, false).unwrap();
    assert_eq!(keys(&catalog).len(), 2, "taken back");
}

#[test]
fn a_lens_is_a_theme_when_it_is_neither_rare_nor_always_there() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    for number in 0..20 {
        let lens = Some(LENSES[usize::from(number % 3 == 0)]);
        let year = 2020 + number % 4;
        add(
            &catalog,
            &format!("{year}-03-{:02}T10:00:00", number + 1),
            &[File { lens, ..named("a.RAF") }],
        );
    }
    let today = YearDay { month: 9, day: 9 };
    let found = catalog.discoveries(today, &archive()).unwrap();
    let themes: Vec<_> = found.into_iter().map(|d| d.theme).collect();
    let lens = |name: &str| Theme::Lens { name: name.into(), years: 4 };
    assert_eq!(themes, [lens(LENSES[0]), lens(LENSES[1])]);
    assert_eq!(catalog.lenses().unwrap(), LENSES);
}

#[test]
fn every_day_of_a_leap_year_has_neighbours() {
    let day = |month, day| YearDay { month, day };
    use super::collections::{next_day, shifted};
    assert_eq!(shifted(day(1, 2), -3), day(12, 30));
    assert_eq!(shifted(day(12, 30), 3), day(1, 2));
    assert_eq!(shifted(day(3, 1), -1), day(2, 29));
    let next = ["2024-02-28", "2025-02-28", "2025-04-30", "2025-12-31"].map(next_day);
    assert_eq!(next, ["2024-02-29", "2025-03-01", "2025-05-01", "2026-01-01"]);
}

/// ADR 022: what is gone from everywhere is offered nowhere, and is back with one of its files.
#[test]
fn names_of_what_is_gone_are_not_offered() {
    let mut catalog = SqliteCatalog::in_memory().unwrap();
    let shot = |name, camera| File { camera: Some(camera), lens: Some(camera), ..named(name) };
    let day = "2026-12-20T09:30:00";
    let gone = add(&catalog, day, &[shot("A.RAF", "Old"), shot("A.JPG", "Old")]);
    let kept = add(&catalog, day, &[shot("B.RAF", "New")]);
    let half = add(&catalog, day, &[File { archived: true, ..named("C.JPG") }, named("C.RAF")]);
    let suggest = |lead: i64, other: i64| {
        let db = &catalog.db;
        db.execute(
            "INSERT INTO pairings (lead_id, other_id, basis, decision)
             VALUES (?1, ?2, 'test', 'suggested')",
            [lead, other],
        )
        .unwrap();
    };
    suggest(gone, kept);
    suggest(kept, gone);
    assert_eq!(catalog.cameras().unwrap(), ["Old", "New"]);
    assert_eq!(catalog.waiting_suggestions().unwrap(), (2, 2));
    let unarchived = Set::Rule(is(Criterion::Archived(false)));
    assert_eq!(members(&catalog, &unarchived, false), [gone, kept, half]);

    let leave = |names: &str| {
        let sql = format!("UPDATE assets SET departed = 1 WHERE name IN ({names})");
        catalog.db.execute(&sql, []).unwrap();
    };
    leave("'A.RAF', 'C.RAF'");
    assert_eq!(catalog.cameras().unwrap(), ["Old", "New"]);
    leave("'A.JPG'");
    assert_eq!(
        (catalog.cameras().unwrap(), catalog.lenses().unwrap()),
        (vec!["New".into()], vec!["New".into()])
    );
    assert_eq!(catalog.names_of("camera").unwrap(), ["New"]);
    assert_eq!(catalog.waiting_suggestions().unwrap(), (0, 0));
    assert!(catalog.suggestions(9).unwrap().is_empty());
    assert_eq!(members(&catalog, &unarchived, false), [kept], "the RAW that is gone is no gap");
    let gap = Filter { unarchived_on: Some(archive()), ..Filter::default() };
    assert_eq!(catalog.page(&gap, None, 9).unwrap().len(), 1);
    assert_eq!(catalog.confirm_suggestions(9).unwrap(), 0);
}

/// With thousands of gaps the question is asked in another way, and has the same answer.
#[test]
fn what_is_gone_is_no_gap_among_thousands_either() {
    let catalog = SqliteCatalog::in_memory().unwrap();
    let day = "2026-12-20T09:30:00";
    add(&catalog, day, &[File { archived: true, ..named("C.JPG") }, named("C.RAF")]);
    catalog
        .db
        .execute_batch(
            "UPDATE assets SET departed = 1 WHERE name = 'C.RAF';
             CREATE TEMP TABLE n AS WITH RECURSIVE s(i) AS
                 (SELECT 11 UNION ALL SELECT i + 1 FROM s WHERE i < 10020) SELECT i FROM s;
             INSERT INTO captures (id, captured, kinds) SELECT i, '2020-01-01T10:00:00', 2 FROM n;
             INSERT INTO assets (id, sha256, size, capture_id, name, kind)
                 SELECT i, i, 1, i, i || '.JPG', 2 FROM n;",
        )
        .unwrap();
    let gap = Filter { unarchived_on: Some(archive()), ..Filter::default() };
    assert_eq!(catalog.page(&gap, None, 20_000).unwrap().len(), 10_010);
}
