//! Measures browsing on a large synthetic catalog (ADR 010).
//!
//! `cargo run --release -p folium-catalog --features synthetic --example scale -- 1000000`
//!
//! The catalog holds a RAW and JPEG pair for most captures, spread over twenty
//! years. No media files are involved. Results depend on the machine.

use folium_catalog::{Cursor, Filter, SqliteCatalog, Unit};
use folium_domain::{MediaKind, VolumeId};
use std::error::Error;
use std::time::{Duration, Instant};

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
    measure("files missing from the archive", || catalog.page(&gap, None, 200).map(|p| p.len()))?;
    measure("RAW missing from the archive", || catalog.page(&raw_gap, None, 200).map(|p| p.len()))?;
    measure("date strip by month", || catalog.timeline(&all, Unit::Month).map(|t| t.len()))?;
    measure("date strip by day", || catalog.timeline(&all, Unit::Day).map(|t| t.len()))?;
    measure("date strip, videos by month", || {
        catalog.timeline(&videos, Unit::Month).map(|t| t.len())
    })?;
    measure("archive coverage", || catalog.coverage(&field).map(|c| c.verified))?;
    measure("files with one location", || catalog.single_locations())?;
    let started = Instant::now();
    let point = catalog.save_recovery_point(dir.path())?;
    report("save and check a recovery point", &[started.elapsed()]);
    let started = Instant::now();
    SqliteCatalog::restore(&point.path, &dir.path().join("restored.db"))?;
    report("restore and open it", &[started.elapsed()]);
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
