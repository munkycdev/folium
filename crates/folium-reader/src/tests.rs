use super::*;
use std::fs::{self, create_dir, create_dir_all};
use std::io::Write;
use std::os::unix::fs::symlink;
use std::sync::atomic::{AtomicBool, Ordering};

fn put(path: &Path, content: &[u8]) {
    File::create_new(path).unwrap().write_all(content).unwrap();
}

fn image() -> VolumeId {
    VolumeId::new("image")
}

/// A folder that stands in for an image. What macOS says about a real one is tried on a Mac by
/// `tools/first_look.py`.
fn taken(path: &Path) -> ReadOnlyImage {
    take(path, |_| true).unwrap_or_else(|e| panic!("{e:?}"))
}

fn take(path: &Path, is_locked: fn(&OwnedFd) -> bool) -> Result<ReadOnlyImage, Refusal> {
    ReadOnlyImage::hold(path, image(), is_locked)?.counted()
}

fn paths(image: &mut ReadOnlyImage, after: Option<&str>, limit: usize) -> Vec<String> {
    let entries = image.list(&self::image(), after, limit).unwrap();
    entries.into_iter().map(|entry| entry.path).collect()
}

#[test]
fn it_lists_by_path_and_reads_every_part() {
    let top = tempfile::tempdir().unwrap();
    create_dir_all(top.path().join("a/b")).unwrap();
    let raw: Vec<u8> = (0..3_000_000u32).map(|n| n as u8).collect();
    put(&top.path().join("a/b/DSCF1.RAF"), &raw);
    put(&top.path().join("a-1.jpg"), b"one");
    put(&top.path().join("b.jpg"), b"two");
    let mut drive = taken(top.path());
    // By the bytes of the whole path: `-` comes before `/`.
    assert_eq!(paths(&mut drive, None, 9), ["a-1.jpg", "a/b/DSCF1.RAF", "b.jpg"]);
    assert_eq!(paths(&mut drive, Some("a-1.jpg"), 1), ["a/b/DSCF1.RAF"]);
    assert_eq!(paths(&mut drive, Some("b.jpg"), 9), [""; 0]);
    let mut part = vec![0; 2_000_000];
    assert_eq!(drive.read_at(&image(), "a/b/DSCF1.RAF", 1_500_000, &mut part), Ok(1_500_000));
    assert_eq!(part[..1_500_000], raw[1_500_000..]);
    assert_eq!(drive.read_at(&image(), "b.jpg", 3, &mut part), Ok(0));
    let about = top.path().join("b.jpg").metadata().unwrap();
    let expected = Revision { size: 3, modified: about.mtime() };
    assert_eq!(drive.revision(&image(), "b.jpg"), Ok(expected));
}

#[test]
fn it_stays_inside_the_image() {
    let home = tempfile::tempdir().unwrap();
    let top = home.path().join("image");
    create_dir_all(home.path().join("Pictures")).unwrap();
    create_dir(&top).unwrap();
    put(&home.path().join("Pictures/mine.jpg"), b"mine");
    put(&top.join("here.jpg"), b"here");
    symlink(home.path().join("Pictures"), top.join("folder")).unwrap();
    symlink(home.path().join("Pictures/mine.jpg"), top.join("link.jpg")).unwrap();
    let mut drive = taken(&top);
    assert_eq!(paths(&mut drive, None, 9), ["folder", "here.jpg", "link.jpg"]);
    let entries = drive.list(&image(), None, 9).unwrap();
    assert_eq!(entries.iter().filter(|entry| entry.found.is_ok()).count(), 1);
    let outside = home.path().join("Pictures/mine.jpg");
    let outside = outside.to_str().unwrap();
    for path in ["folder/mine.jpg", "link.jpg", "../Pictures/mine.jpg", outside, "", "here.jpg/"] {
        assert!(drive.read_at(&image(), path, 0, &mut [0; 4]).is_err(), "{path} was read");
        assert!(drive.revision(&image(), path).is_err(), "{path} was found");
    }
}

/// A pipe would keep whoever opens it waiting until somebody writes to it.
#[test]
fn it_opens_no_pipe_and_no_folder_as_a_file() {
    let top = tempfile::tempdir().unwrap();
    let folder = File::open(top.path()).unwrap();
    #[cfg(target_os = "linux")]
    rustix::fs::mknodat(&folder, "pipe.jpg", rustix::fs::FileType::Fifo, Mode::RUSR, 0).unwrap();
    create_dir(top.path().join("folder.jpg")).unwrap();
    drop(folder);
    let mut drive = taken(top.path());
    assert!(drive.list(&image(), None, 9).unwrap().iter().all(|entry| entry.found.is_err()));
    for path in ["pipe.jpg", "folder.jpg"] {
        assert!(drive.read_at(&image(), path, 0, &mut [0; 4]).is_err());
    }
}

#[test]
fn an_image_that_left_is_not_an_image_that_lost_its_files() {
    static IS_THERE: AtomicBool = AtomicBool::new(true);
    let top = tempfile::tempdir().unwrap();
    put(&top.path().join("one.jpg"), b"one");
    let is_there = |_: &OwnedFd| IS_THERE.load(Ordering::SeqCst);
    let mut drive = take(top.path(), is_there).unwrap_or_else(|_| panic!());
    let other = VolumeId::new("other");
    assert_eq!(drive.revision(&other, "one.jpg"), Err(ArchiveError::WrongVolume));
    assert_eq!(drive.revision(&image(), "two.jpg"), Err(ArchiveError::NotFound));
    IS_THERE.store(false, Ordering::SeqCst);
    assert!(!drive.is_there());
    assert_eq!(drive.failed(ErrorKind::NotFound), ArchiveError::Unavailable);
    assert_eq!(drive.list(&image(), None, 9), Err(ArchiveError::Unavailable));
    assert_eq!(drive.revision(&image(), "one.jpg"), Err(ArchiveError::Unavailable));
    assert_eq!(drive.read_at(&image(), "one.jpg", 0, &mut [0]), Err(ArchiveError::Unavailable));
}

#[test]
fn it_refuses_everything_but_a_small_read_only_image() {
    let top = tempfile::tempdir().unwrap();
    let open = |path: &Path| ReadOnlyImage::open(path, image()).err();
    assert_eq!(open(&top.path().join("none")), Some(Refusal::NotThere));
    // An ordinary folder is on a disk that can be written to.
    assert_eq!(open(top.path()), Some(Refusal::Writable));
    // A folder of a locked disk is not the disk.
    #[cfg(target_os = "macos")]
    assert_eq!(open(Path::new("/System/Library")), Some(Refusal::NotAVolume));
    let file = top.path().join("file");
    put(&file, b"");
    assert_eq!(open(&file), Some(Refusal::NotThere));
    let many = top.path().join("many");
    create_dir(&many).unwrap();
    for n in 0..MOST - 1 {
        put(&many.join(n.to_string()), b"");
    }
    // What macOS adds does not count.
    put(&many.join(".DS_Store"), b"");
    put(&many.join("last"), b"");
    assert!(take(&many, |_| true).is_ok());
    put(&many.join("too many"), b"");
    let refused = take(&many, |_| true).err();
    assert_eq!(refused, Some(Refusal::TooMany));
    assert_eq!(fs::read_dir(&many).unwrap().count(), MOST + 2);
}
