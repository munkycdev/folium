use super::*;
use folium_engine::export::{ExportError, export};
use std::os::unix::fs::symlink;

const NAMES: (&str, &str) = ("DSCF6069.RAF", "Warm");

fn put(path: &Path, content: &[u8]) {
    File::create_new(path).unwrap().write_all(content).unwrap();
}

fn all_of(folder: &Path) -> Vec<String> {
    let mut names: Vec<_> = fs::read_dir(folder)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

#[test]
fn it_makes_new_files_and_touches_no_other() {
    let home = tempfile::tempdir().unwrap();
    let prints = home.path().join("Prints");
    fs::create_dir(&prints).unwrap();
    put(&prints.join("DSCF6069 Warm.jpg"), b"mine");
    let mut folder = PickedFolder::pick(&prints, home.path()).unwrap();
    assert_eq!(folder.name(), "Prints");
    let picture = vec![7; 2_500_000];
    let made = export(&mut folder, u64::MAX, NAMES, &picture, |_| Ok(())).unwrap();
    assert_eq!(made.as_str(), "DSCF6069 Warm 2.jpg");
    assert_eq!(fs::read(prints.join(made.as_str())).unwrap(), picture);
    assert_eq!(fs::read(prints.join("DSCF6069 Warm.jpg")).unwrap(), b"mine");
    assert_eq!(all_of(&prints), ["DSCF6069 Warm 2.jpg", "DSCF6069 Warm.jpg"]);
}

/// A link with the name of the export must not lead the picture somewhere else.
#[test]
fn it_does_not_write_through_a_link() {
    let home = tempfile::tempdir().unwrap();
    let (prints, original) = (home.path().join("Prints"), home.path().join("original.jpg"));
    fs::create_dir(&prints).unwrap();
    put(&original, b"original");
    symlink(&original, prints.join("DSCF6069 Warm.jpg")).unwrap();
    symlink(home.path().join("nowhere"), prints.join("DSCF6069 Warm 2.jpg")).unwrap();
    let mut folder = PickedFolder::pick(&prints, home.path()).unwrap();
    let made = export(&mut folder, u64::MAX, NAMES, b"new", |_| Ok(())).unwrap();
    assert_eq!(made.as_str(), "DSCF6069 Warm 3.jpg");
    assert_eq!(fs::read(&original).unwrap(), b"original");
    assert_eq!(all_of(home.path()), ["Prints", "original.jpg"]);
}

#[test]
fn it_knows_a_folder_with_photos_by_its_number() {
    let home = tempfile::tempdir().unwrap();
    let (photos, trip) = (home.path().join("Photos"), home.path().join("Photos/Trip"));
    fs::create_dir_all(&trip).unwrap();
    let other = home.path().join("Prints");
    fs::create_dir(&other).unwrap();
    // The same folder by another way.
    let link = home.path().join("same");
    symlink(&photos, &link).unwrap();
    let pick = |path: &Path| PickedFolder::pick(path, home.path()).unwrap();
    for known in [&photos, &link] {
        let known = [home.path().join("gone"), known.clone()];
        assert!(pick(&photos).is_in(&known) && pick(&trip).is_in(&known));
        assert!(!pick(&other).is_in(&known) && !pick(home.path()).is_in(&known));
    }
    assert!(!pick(&photos).is_in(&[home.path().join("gone")]), "one that is gone holds nothing");
    // What is no folder of photos any more, and what nobody can look at.
    put(&home.path().join("file"), b"");
    assert!(pick(&other).is_in(&[home.path().join("file/inside")]));
    assert_ne!((pick(&other).disk(), pick(&other).number()), (0, 0));
}

#[test]
fn it_refuses_folders_that_belong_to_somebody_else() {
    let home = tempfile::tempdir().unwrap();
    let pick = |path: &str| {
        let path = home.path().join(path);
        fs::create_dir_all(&path).unwrap();
        PickedFolder::pick(&path, home.path()).map(drop)
    };
    assert_eq!(pick("Library/CloudStorage/OneDrive-Personal/Pictures"), Err(Refusal::Library));
    assert_eq!(pick("Library"), Err(Refusal::Library));
    assert_eq!(pick("Pictures/Photos Library.photoslibrary/originals"), Err(Refusal::Package));
    assert_eq!(pick("Pictures/Old.PhotosLibrary"), Err(Refusal::Package));
    assert_eq!(pick("Pictures/Library"), Ok(()));
    assert_eq!(pick("Pictures/St. Moritz"), Ok(()));
    let link = home.path().join("OneDrive");
    symlink(home.path().join("Library/CloudStorage/OneDrive-Personal"), &link).unwrap();
    assert_eq!(PickedFolder::pick(&link, home.path()).map(drop), Err(Refusal::Library));
    // Another folder of the same name does not count, and neither does a missing one.
    let other = tempfile::tempdir().unwrap();
    assert_eq!(PickedFolder::pick(home.path(), other.path()).map(drop), Ok(()));
    let file = home.path().join("a file");
    put(&file, b"");
    for none in [&file, &home.path().join("nothing")] {
        assert_eq!(PickedFolder::pick(none, home.path()).map(drop), Err(Refusal::NotThere));
    }
}

#[test]
fn it_refuses_every_other_disk() {
    let home = tempfile::tempdir().unwrap();
    // Something that every system mounts apart from its disk.
    let other = Path::new(if cfg!(target_os = "macos") { "/dev" } else { "/proc" });
    assert_eq!(PickedFolder::pick(other, home.path()).map(drop), Err(Refusal::OtherDisk));
}

/// The folder that was picked is meant, and not whatever has its name later.
#[test]
fn it_does_not_follow_a_name_to_another_folder() {
    let home = tempfile::tempdir().unwrap();
    let (a, b) = (home.path().join("a"), home.path().join("b"));
    fs::create_dir(&a).unwrap();
    fs::create_dir(&b).unwrap();
    let link = home.path().join("link");
    symlink(&a, &link).unwrap();
    let folder = PickedFolder::pick(&a, home.path()).unwrap();
    for (path, identity) in [(&link, folder.identity), (&b, folder.identity)] {
        let mut moved = PickedFolder { path: path.clone(), identity };
        assert_eq!(
            export(&mut moved, u64::MAX, NAMES, b"x", |_| Ok(())),
            Err(ExportError::FolderGone)
        );
    }
    assert!(all_of(&a).is_empty() && all_of(&b).is_empty());
}
