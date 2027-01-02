//! Measures browsing on a large synthetic catalog (ADR 010).
//!
//! `cargo run --release -p folium-catalog --features synthetic --example scale -- 1000000`
//!
//! The catalog holds a RAW and JPEG pair for most captures, spread over twenty
//! years. One in a hundred was deleted at its source (ADR 022), and one in a hundred is edited
//! (ADR 023). No media files are
//! involved. Results depend on the machine.

use folium_catalog::{
    Cursor, Filter, NearWords, NewEdit, NextPreview, Order, Seen, Set, SqliteCatalog, TagLook,
    Unit, Within,
};
use folium_domain::{Bounds, Colour, Criterion, MediaKind, Rule, VolumeId, YearDay};
use folium_engine::feeds::FeedStore;
use folium_engine::inventory::{DriveEntry, DriveStore, PositionStore, Wanted};
use folium_engine::ports::Revision;
use std::error::Error;
use std::time::{Duration, Instant};

/// The drive returns with every known file but five (ADR 018).
fn look_again(
    mut catalog: SqliteCatalog,
    captures: u32,
    field: &VolumeId,
) -> Result<SqliteCatalog, Box<dyn Error>> {
    let known = |n: &u32| !n.is_multiple_of(1000) && n % 100 != 7;
    let file = |path: String, size: u32| DriveEntry {
        path,
        found: Ok(Revision { size: size.into(), modified: 1 }),
    };
    let mut drive: Vec<DriveEntry> = Vec::new();
    for i in 1..=captures {
        let video = i.is_multiple_of(10);
        if known(&i) {
            let kind = if video { "MOV" } else { "RAF" };
            drive.push(file(format!("DCIM/DSCF{i:06}.{kind}"), 50_000_000 + i));
        }
        if !video && known(&(i + captures)) {
            drive.push(file(format!("DCIM/DSCF{i:06}.JPG"), 9_000_000 + i));
        }
    }
    drive.sort_by(|a, b| a.path.cmp(&b.path));
    drive.drain(500..505);
    let started = Instant::now();
    let look = catalog.open_look(field)?;
    let mut pages = Vec::new();
    for page in drive.chunks(1000) {
        let step = Instant::now();
        catalog.record_listing(look, page)?;
        pages.push(step.elapsed());
    }
    report("record a page of the drive", &pages);
    let step = Instant::now();
    assert!(catalog.complete_look(look)?);
    report("compare the drive with the catalog", &[step.elapsed()]);
    let step = Instant::now();
    assert_eq!(catalog.lost_at_once(look)?, 5);
    assert_eq!(catalog.next_unread(look, &Wanted::Doubtful)?, None);
    assert_eq!(catalog.queue_lost(field)?, 0);
    report("find what is lost", &[step.elapsed()]);
    println!("look at {} files: {:.1?} in all", drive.len(), started.elapsed());
    Ok(catalog)
}

fn main() -> Result<(), Box<dyn Error>> {
    let captures: u32 = std::env::args().nth(1).map_or(Ok(100_000), |n| n.parse())?;
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("catalog.db");
    let started = Instant::now();
    SqliteCatalog::open(&path)?.fill_synthetic(captures)?;
    let size = std::fs::metadata(&path)?.len() / (1 << 20);
    println!("{captures} captures written in {:.1?}, {size} MiB", started.elapsed());

    let started = Instant::now();
    let catalog = SqliteCatalog::open(&path)?;
    report("open the catalog", &[started.elapsed()]);

    let all = Filter::default();
    let field = VolumeId::new("field");
    let videos = Filter { kind: Some(MediaKind::Video), ..all.clone() };
    let name = Filter { name: Some("DSCF004242".into()), ..all.clone() };
    let common = Filter { name: Some("dscf".into()), ..all.clone() };
    let gap = Filter { unarchived_on: Some(field.clone()), ..all.clone() };
    let raw_gap = Filter { kind: Some(MediaKind::Raw), ..gap.clone() };

    measure("first page of 200", || catalog.page(&all, None, 200).map(|p| p.len()))?;
    let middle = Cursor::before("2016-06-15");
    measure("jump to a date, 200", || catalog.page(&all, Some(&middle), 200).map(|p| p.len()))?;
    measure("first page of videos", || catalog.page(&videos, None, 200).map(|p| p.len()))?;
    measure("search a file name", || catalog.page(&name, None, 200).map(|p| p.len()))?;
    measure("search a name most files have", || catalog.page(&common, None, 200).map(|p| p.len()))?;
    for (text, words) in [("camera", "x-t5"), ("camera, month and kind", "x-t5 july raw")] {
        let filter = Filter { name: Some(words.into()), ..all.clone() };
        measure(&format!("search a {text}"), || catalog.page(&filter, None, 200).map(|p| p.len()))?;
        measure(&format!("search a {text}, by day"), || {
            catalog.timeline(&filter, Unit::Day).map(|t| t.len())
        })?;
    }
    measure("search a place", || {
        let filter = Filter { name: Some("place 42".into()), ..all.clone() };
        catalog.page(&filter, None, 200).map(|p| p.len())
    })?;
    measure("every place on the map", || catalog.places(&all).map(|p| p.places.len()))?;
    measure("photos without colours", || catalog.without_colours().map(|n| n as usize))?;
    measure("every colour", || catalog.colours(&all).map(|colours| colours.len()))?;
    measure("every trip", || catalog.trips(&all).map(|trips| trips.len()))?;
    for (what, order) in [("first", Order::Newest), ("best", Order::Rating)] {
        let page = catalog.page_in_order(&all, order, 0, 200)?;
        let taken: Vec<&str> = page.iter().filter_map(|photo| photo.captured.as_deref()).collect();
        measure(&format!("the series of the {what} page"), || {
            catalog.in_series(taken.iter().copied()).map(|s| s.len())
        })?;
    }
    let summer =
        Filter { from: Some("2016-06".into()), before: Some("2016-09".into()), ..all.clone() };
    measure("the places of one summer", || catalog.places(&summer).map(|p| p.places.len()))?;
    let asked = |criterion| Filter {
        within: vec![Within {
            set: Set::Rule(Rule::Is(criterion)),
            undecided: false,
            archive: field.clone(),
        }],
        ..all.clone()
    };
    for (what, filter) in [
        ("with a colour", asked(Criterion::Colour(Colour::Blue))),
        ("with a rare colour", asked(Criterion::Colour(Colour::Violet))),
        ("at a place", asked(Criterion::Place(42))),
        ("at a place or near in time", Filter { place_or_time: Some(42), ..all.clone() }),
        ("in a country", asked(Criterion::PlaceNamed("country 4".into()))),
        ("without a position", asked(Criterion::Position(false))),
    ] {
        measure(&format!("photos {what}"), || catalog.page(&filter, None, 200).map(|p| p.len()))?;
        measure(&format!("days of photos {what}"), || {
            catalog.timeline(&filter, Unit::Day).map(|t| t.len())
        })?;
    }
    measure("count what is near in time", || catalog.count_by_time(&all, 42).map(|n| n as usize))?;
    measure("names of places for a rule", || catalog.known_places().map(|p| p.len()))?;
    measure("next files to read a position from", || {
        catalog.next_unplaced(1, None).map(|files| files.len())
    })?;
    for order in [Order::Newest, Order::Rating, Order::Name] {
        measure(&format!("place of a photo, {order:?}"), || {
            catalog.place(&all, order, 4242).map(|p| p.unwrap_or_default())
        })?;
    }
    for order in [Order::Newest, Order::Name] {
        measure(&format!("select everything, {order:?}"), || {
            catalog.captures(&all, order, 0, u32::MAX).map(|p| p.len())
        })?;
    }
    let every = catalog.captures(&all, Order::Newest, 0, u32::MAX)?;
    for order in [Order::Newest, Order::Name] {
        measure(&format!("arrange five photos, {order:?}"), || {
            catalog.arranged(&all, order, &every[4242..4247]).map(|p| p.len())
        })?;
    }
    measure("which of all are still shown", || catalog.shown(&all, &every).map(|p| p.len()))?;
    let gone = Filter { departed: true, ..all.clone() };
    measure("what was deleted at its source", || catalog.page(&gone, None, 200).map(|p| p.len()))?;
    measure("how much was deleted there", || catalog.departed().map(|d| d.photos))?;
    measure("what waits for the archive", || catalog.outlook(&field).map(|o| o.attention))?;
    measure("files missing from the archive", || catalog.page(&gap, None, 200).map(|p| p.len()))?;
    measure("RAW missing from the archive", || catalog.page(&raw_gap, None, 200).map(|p| p.len()))?;
    measure("date strip by month", || catalog.timeline(&all, Unit::Month).map(|t| t.len()))?;
    measure("date strip by day", || catalog.timeline(&all, Unit::Day).map(|t| t.len()))?;
    measure("date strip, videos by month", || {
        catalog.timeline(&videos, Unit::Month).map(|t| t.len())
    })?;
    measure("archive coverage", || catalog.coverage(&field).map(|c| c.verified))?;
    measure("files with one location", || catalog.single_locations())?;
    let edited = catalog.captures(&all, Order::Newest, 0, 1)?[0];
    measure("which edit shows a photo", || {
        catalog.preferred(edited).map(|e| e.map_or(0, |e| e.id))
    })?;
    measure("edits without a finished picture", || catalog.unfinished().map(|e| e.len()))?;
    measure("finished pictures without a small one", || {
        catalog.next_without_copies().map(|e| e.is_some())
    })?;
    let room = 1 << 50;
    let mut writer = catalog;
    // Nothing can be read from this volume, so every capture is looked at.
    let nowhere = VolumeId::new("nowhere");
    let mut each = vec![];
    for _ in 0..500 {
        let step = Instant::now();
        let next = writer.next_preview(&field, room)?;
        each.push(step.elapsed());
        match next {
            NextPreview::Make(job) => writer.store_preview(job.asset, Some(b"picture"))?,
            NextPreview::Look => {}
            NextPreview::Nothing => break,
        }
    }
    report("find a preview to make", &each);
    let (mut steps, started) = (vec![], Instant::now());
    loop {
        let step = Instant::now();
        let next = writer.next_preview(&nowhere, room)?;
        steps.push(step.elapsed());
        if next == NextPreview::Nothing {
            break;
        }
    }
    println!("look for previews to make: {:.1?} in all", started.elapsed());
    report("  one step of it", &steps);
    let catalog = writer;
    let is = Rule::Is;
    let camera = || is(Criterion::Camera("FUJIFILM X-T5".into()));
    let bright = Bounds { low: Some(3200.0), high: None };
    let december = Criterion::TimeOfYear {
        from: YearDay { month: 12, day: 17 },
        to: YearDay { month: 12, day: 23 },
    };
    let raw = is(Criterion::Kind(MediaKind::Raw));
    for (name, rule) in [
        ("a week of every year", is(december.clone())),
        ("one camera", camera()),
        ("not one camera", Rule::None(vec![camera()])),
        (
            "RAW, high ISO, in one week",
            Rule::All(vec![raw, is(Criterion::Iso(bright)), is(december)]),
        ),
    ] {
        let set = Set::Rule(rule);
        let within = Some(Within { set: set.clone(), undecided: false, archive: field.clone() });
        let filter = Filter { within: within.into_iter().collect(), ..all.clone() };
        measure(&format!("rule: {name}, first page"), || {
            catalog.page(&filter, None, 200).map(|p| p.len())
        })?;
        measure(&format!("rule: {name}, count"), || {
            catalog.count(&set, &field).map(|found| found.captures)
        })?;
    }
    measure("discoveries", || {
        catalog.discoveries(YearDay { month: 12, day: 20 }, &field).map(|d| d.len())
    })?;
    let catalog = look_again(catalog, captures, &field)?;
    let mut catalog = catalog;
    let file = catalog.editable_files(&field, &[], edited)?[0].asset;
    let mut steps = vec![];
    for _ in 0..200 {
        let step = Instant::now();
        let new = NewEdit {
            format: 1,
            adjustments: "{}",
            instructions: "{}",
            release: "greycard 0",
            is_plain: false,
            strokes: &[],
        };
        catalog.store_edit(file, new)?;
        catalog.undo_edit(file)?;
        steps.push(step.elapsed());
    }
    report("store a state and undo it", &steps);
    tags(&mut catalog, captures)?;
    drop(catalog);
    let mut catalog = SqliteCatalog::open(&path)?;
    let started = Instant::now();
    catalog.show_suggested_tags(true)?;
    report("put all suggestions in order", &[started.elapsed()]);
    let started = Instant::now();
    let point = catalog.save_recovery_point(dir.path())?;
    report("save and check a recovery point", &[started.elapsed()]);
    let started = Instant::now();
    SqliteCatalog::restore(&point.path, &dir.path().join("restored.db"))?;
    report("restore and open it", &[started.elapsed()]);
    Ok(())
}

/// A model has looked at every photo and found six things in it (ADR 034).
fn tags(catalog: &mut SqliteCatalog, captures: u32) -> Result<(), Box<dyn Error>> {
    const KINDS: [&str; 8] = ["tree", "bird", "boat", "road", "house", "flower", "cloud", "dog"];
    catalog.show_suggested_tags(true)?;
    let mut steps = Vec::new();
    for photo in 1..=captures {
        let thing = |n: u32| {
            let n = photo.wrapping_mul(2_654_435_761).rotate_left(n * 5) % 1600;
            let letter = |n: u32| char::from(b'a' + (n % 26) as u8);
            format!("{}{} {}", letter(n / 8), letter(n / 208), KINDS[(n % 8) as usize])
        };
        let words = (0..6).map(thing).collect();
        let look = TagLook {
            asset: photo.into(),
            model: "m".into(),
            side: 1024,
            seen: Seen::Words(words),
        };
        let step = Instant::now();
        catalog.store_look(&look)?;
        steps.push(step.elapsed());
    }
    report("keep what the model said of a photo", &steps);
    let filter = |word: &str| Filter { name: Some(word.into()), ..Filter::default() };
    for (what, word) in [("rare", "qc boat"), ("common", "dog"), ("begun", "do")] {
        let filter = filter(word);
        measure(&format!("search a {what} suggestion"), || {
            catalog.page(&filter, None, 200).map(|p| p.len())
        })?;
        measure(&format!("search a {what} suggestion, by day"), || {
            catalog.timeline(&filter, Unit::Day).map(|t| t.len())
        })?;
    }
    measure("what the words of a search are", || {
        catalog.sought("the puppy by the sea").map(|t| t.len())
    })?;
    measure("whether anything has a word", || catalog.has_word("puppy"))?;
    measure("every word of the library", || catalog.words_of_library().map(|t| t.len()))?;
    let near = |word: &str, near: &str| NearWords { word: word.into(), near: vec![near.into()] };
    let wide = Filter {
        near: vec![near("puppy", "dog"), near("vessel", "boat")],
        ..filter("puppy vessel")
    };
    measure("search with near words", || catalog.page(&wide, None, 200).map(|p| p.len()))?;
    measure("search with near words, by day", || {
        catalog.timeline(&wide, Unit::Day).map(|t| t.len())
    })?;
    measure("suggestions for a photo", || catalog.suggested_tags(&[42]).map(|t| t.len()))?;
    let many: Vec<i64> = (1..=5000).collect();
    measure("suggestions for 5,000 photos", || catalog.suggested_tags(&many).map(|t| t.len()))?;
    measure("how far the looking is", || catalog.tag_progress().map(|t| t.seen))?;
    measure("the next photo to look at", || catalog.next_to_see(&[]).map(|t| t.is_some()))?;
    measure("only suggested", || catalog.only_suggested(&filter("dog")).map(|t| t.photos.len()))?;
    catalog.set_keyword(&many, "aa dog", true)?;
    let started = Instant::now();
    catalog.take_off_keyword(&many, "aa dog")?;
    report("take a keyword off 5,000 photos", &[started.elapsed()]);
    measure("search after that", || catalog.page(&filter("dog"), None, 200).map(|p| p.len()))?;
    Ok(())
}

fn measure<T: std::fmt::Display, E>(
    name: &str,
    mut run: impl FnMut() -> Result<T, E>,
) -> Result<(), E> {
    let mut times = Vec::new();
    let mut last = None;
    for _ in 0..5 {
        let started = Instant::now();
        last = Some(run()?);
        times.push(started.elapsed());
    }
    report(&format!("{name} ({})", last.expect("ran")), &times);
    Ok(())
}

fn report(name: &str, times: &[Duration]) {
    let mut sorted = times.to_vec();
    sorted.sort();
    println!("{name:48} first {:>9.1?}  median {:>9.1?}", times[0], sorted[sorted.len() / 2]);
}
