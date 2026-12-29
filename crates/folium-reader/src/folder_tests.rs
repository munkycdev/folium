use super::*;
use crate::folder::Asks;
use std::fs::{create_dir, create_dir_all};
use std::io::Write;
use std::os::unix::fs::symlink;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Instant;

fn put(path: &Path, content: &[u8]) {
    File::create_new(path).unwrap().write_all(content).unwrap();
}

fn folder() -> VolumeId {
    VolumeId::new("folder")
}

/// All files here were made just now. For these checks that was ten minutes ago.
fn later() -> i64 {
    now() + 600
}

fn now() -> i64 {
    std::time::UNIX_EPOCH.elapsed().unwrap().as_secs().cast_signed()
}

/// Whoever runs the checks may write everywhere. What macOS says about a folder that Folium may
/// only read is tried in the app itself.
fn picked(path: &Path) -> PickedFolder {
    let asks = Asks { is_writable: |_| false, now: later };
    PickedFolder::hold(path, folder(), asks).unwrap_or_else(|e| panic!("{e:?}"))
}

/// Everything in pages of this length. With `forget` each page is asked of somebody who has not
/// seen the one before.
fn all(top: &Path, limit: usize, forget: bool) -> Vec<DriveEntry> {
    let (mut found, mut drive) = (Vec::<DriveEntry>::new(), picked(top));
    loop {
        let after = found.last().map(|entry| entry.path.clone());
        let page = drive.list(&folder(), after.as_deref(), limit).unwrap();
        if page.is_empty() {
            return found;
        }
        found.extend(page);
        if forget {
            drive = picked(top);
        }
    }
}

fn paths(entries: &[DriveEntry]) -> Vec<&str> {
    entries.iter().map(|entry| entry.path.as_str()).collect()
}

fn why<'a>(entries: &'a [DriveEntry], path: &str) -> &'a str {
    let entry = entries.iter().find(|entry| entry.path == path).unwrap_or_else(|| panic!("{path}"));
    entry.found.as_ref().unwrap_err()
}

#[test]
fn it_lists_by_the_whole_path_in_pages_of_any_length() {
    let top = tempfile::tempdir().unwrap();
    let names = [
        "2024-01/a.jpg",
        "2024/01/a.jpg",
        "2024/01/b/c/d.jpg",
        "2024/01/b.jpg",
        "2024/02/a.jpg",
        "2024.jpg",
        "2024/a.jpg",
        "20240.jpg",
        "Z.jpg",
        "a.jpg",
        // Spelled as an older Mac disk spells everything, so that no disk changes it.
        "A\u{308}/u\u{308}.jpg",
        "2024/01-x/y.jpg",
    ];
    for name in names {
        let path = top.path().join(name);
        create_dir_all(path.parent().unwrap()).unwrap();
        put(&path, name.as_bytes());
    }
    create_dir_all(top.path().join("empty/below")).unwrap();
    let mut expected = names.to_vec();
    expected.sort_unstable();
    for limit in 1..=names.len() + 1 {
        for forget in [false, true] {
            assert_eq!(paths(&all(top.path(), limit, forget)), expected, "{limit} {forget}");
        }
    }
    // Two may ask at the same time.
    let mut drive = picked(top.path());
    let first = drive.list(&folder(), None, 3).unwrap();
    drive.list(&folder(), None, 7).unwrap();
    let next = drive.list(&folder(), Some(&first[2].path), 2).unwrap();
    assert_eq!(paths(&next), expected[3..5]);
}

#[test]
fn a_file_is_found_under_the_name_that_was_listed_however_the_disk_spells_it() {
    let top = tempfile::tempdir().unwrap();
    create_dir(top.path().join("\u{c4}")).unwrap();
    put(&top.path().join("\u{c4}/\u{fc}.jpg"), b"u");
    let listed = all(top.path(), 1, true);
    assert_eq!(listed.len(), 1);
    assert_eq!(picked(top.path()).revision(&folder(), &listed[0].path).unwrap().size, 1);
}

#[test]
fn what_is_left_out_says_why_and_is_named_once() {
    let home = tempfile::tempdir().unwrap();
    let top = home.path().join("photos");
    create_dir_all(home.path().join("private")).unwrap();
    put(&home.path().join("private/mine.jpg"), b"mine");
    for name in [
        ".Trashes/x",
        "Mac.photoslibrary/originals",
        "a.APP/Icons",
        "Folium/Finished edits",
        "Folium 2/Finished edits",
        "deep/.hidden",
    ] {
        create_dir_all(top.join(name)).unwrap();
    }
    for name in [
        ".Trashes/x/gone.jpg",
        "Mac.photoslibrary/originals/1.jpg",
        "a.APP/Icons/i.png",
        "Folium/catalog.sqlite",
        "Folium/Finished edits/1.jpg",
        "Folium 2/Finished edits/1.jpg",
        "deep/.hidden/1.jpg",
        "deep/.DS_Store",
        "deep-1.jpg",
        "a.APP-1.jpg",
    ] {
        put(&top.join(name), b"x");
    }
    symlink(home.path().join("private"), top.join("link")).unwrap();
    symlink(home.path().join("private/mine.jpg"), top.join("link.jpg")).unwrap();
    for (limit, forget) in [(100, false), (1, false), (1, true), (3, true)] {
        let entries = all(&top, limit, forget);
        let read: Vec<_> = entries.iter().filter(|entry| entry.found.is_ok()).collect();
        let read: Vec<_> = read.into_iter().map(|entry| entry.path.as_str()).collect();
        assert_eq!(
            read,
            ["Folium 2/Finished edits/1.jpg", "a.APP-1.jpg", "deep-1.jpg", "deep/.DS_Store"]
        );
        assert_eq!(entries.len(), 11, "{:?}", paths(&entries));
        for path in [".Trashes", "deep/.hidden"] {
            assert_eq!(why(&entries, path), "it is hidden, left out");
        }
        for path in ["Mac.photoslibrary", "a.APP"] {
            assert_eq!(why(&entries, path), "it belongs to another program, left out");
        }
        assert_eq!(why(&entries, "Folium"), "Folium keeps its own files there, left out");
        for path in ["link", "link.jpg"] {
            assert_eq!(why(&entries, path), "it only points to something else, left out");
        }
    }
    let mut drive = picked(&top);
    let outside = home.path().join("private/mine.jpg");
    let outside = outside.to_str().unwrap();
    for path in ["link/mine.jpg", "link.jpg", "../private/mine.jpg", outside, "", "deep", "deep/"] {
        assert!(drive.read_at(&folder(), path, 0, &mut [0; 4]).is_err(), "{path} was read");
        assert!(drive.revision(&folder(), path).is_err(), "{path} was found");
    }
}

#[test]
fn a_file_that_somebody_may_still_write_waits() {
    static AT: std::sync::atomic::AtomicI64 = std::sync::atomic::AtomicI64::new(0);
    let top = tempfile::tempdir().unwrap();
    put(&top.path().join("new.jpg"), b"x");
    let made = top.path().join("new.jpg").metadata().unwrap().mtime();
    let asks = Asks { is_writable: |_| false, now: || AT.load(Ordering::SeqCst) };
    let mut drive = PickedFolder::hold(top.path(), folder(), asks).unwrap_or_else(|_| panic!());
    // The third is what a camera with a wrong clock does.
    for (at, waits) in [(made, true), (made + 119, true), (made - 9, false), (made + 120, false)] {
        AT.store(at, Ordering::SeqCst);
        let page = drive.list(&folder(), None, 9).unwrap();
        assert_eq!(page[0].found.is_err(), waits, "{}", at - made);
    }
    // It can be read all the same, because it may have been known before.
    AT.store(made, Ordering::SeqCst);
    assert_eq!(drive.read_at(&folder(), "new.jpg", 0, &mut [0; 4]), Ok(1));
}

#[test]
fn a_folder_that_moves_during_the_look_does_not_lose_its_photos() {
    let top = tempfile::tempdir().unwrap();
    put(&top.path().join("a"), b"x");
    put(&top.path().join("z.jpg"), b"x");
    let moves = tempfile::Builder::new().prefix("m").tempdir_in(top.path()).unwrap();
    put(&moves.path().join("1.jpg"), b"x");
    let name = moves.path().file_name().unwrap().to_str().unwrap().to_owned();
    let mut drive = picked(top.path());
    assert_eq!(drive.list(&folder(), None, 1).unwrap()[0].path, "a");
    // For the look it is the same whether it went somewhere else or for good.
    drop(moves);
    let rest = drive.list(&folder(), Some("a"), 9).unwrap();
    assert_eq!(paths(&rest), [&*name, "z.jpg"]);
    assert_eq!(why(&rest, &name), "it was moved while Folium looked");
}

#[test]
fn a_folder_that_left_or_can_be_written_to_is_not_an_empty_one() {
    static IS_WRITABLE: AtomicBool = AtomicBool::new(false);
    let home = tempfile::tempdir().unwrap();
    let top = home.path().join("photos");
    create_dir(&top).unwrap();
    put(&top.join("one.jpg"), b"one");
    // Whoever runs this may write here.
    let refused = PickedFolder::open(&top, folder()).err();
    assert_eq!(refused, Some(Refusal::Writable));
    assert_eq!(PickedFolder::open(&top.join("no"), folder()).err(), Some(Refusal::NotThere));
    assert_eq!(PickedFolder::open(&top.join("one.jpg"), folder()).err(), Some(Refusal::NotThere));
    let asks = Asks { is_writable: |_| IS_WRITABLE.load(Ordering::SeqCst), now: later };
    let mut drive = PickedFolder::hold(&top, folder(), asks).unwrap_or_else(|_| panic!());
    assert!(drive.is_there());
    assert_eq!(drive.revision(&VolumeId::new("other"), "one.jpg"), Err(ArchiveError::WrongVolume));
    assert_eq!(drive.revision(&folder(), "two.jpg"), Err(ArchiveError::NotFound));
    IS_WRITABLE.store(true, Ordering::SeqCst);
    assert_eq!(drive.list(&folder(), None, 9), Err(ArchiveError::Unavailable));
    assert_eq!(drive.revision(&folder(), "one.jpg"), Err(ArchiveError::Unavailable));
    assert_eq!(drive.read_at(&folder(), "one.jpg", 0, &mut [0]), Err(ArchiveError::Unavailable));
    IS_WRITABLE.store(false, Ordering::SeqCst);
    // An empty folder that is only open because Folium holds it says nothing about photos.
    let empty = tempfile::tempdir().unwrap();
    let mut drive = picked(empty.path());
    assert_eq!(drive.list(&folder(), None, 9), Ok(vec![]));
    drop(empty);
    assert_eq!(drive.list(&folder(), None, 9), Err(ArchiveError::Unavailable));
}

/// How long a look at a large folder takes. `cargo test -p folium-reader --release -- --ignored --nocapture`
#[test]
#[ignore = "it makes 200,000 files"]
fn a_look_at_a_large_folder() {
    let top = tempfile::tempdir().unwrap();
    for day in 0..400 {
        let path = top.path().join(format!("{}/{day:03}", 2010 + day / 25));
        create_dir_all(&path).unwrap();
        for n in 0..500 {
            put(&path.join(format!("DSCF{n:04}.JPG")), b"");
        }
    }
    let begun = Instant::now();
    let mut drive = picked(top.path());
    let (mut after, mut count, mut slowest) = (None::<String>, 0, 0);
    loop {
        let page_begun = Instant::now();
        let page = drive.list(&folder(), after.as_deref(), 1000).unwrap();
        slowest = slowest.max(page_begun.elapsed().as_micros());
        let Some(last) = page.last() else { break };
        assert!(after.is_none_or(|after| after < last.path));
        after = Some(last.path.clone());
        count += page.len();
    }
    assert_eq!(count, 200_000);
    println!("{count} files in {:?}, the slowest page {slowest} µs", begun.elapsed());
}
