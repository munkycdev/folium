use super::*;
use alloc::{vec, vec::Vec};

/// A drawn picture as a camera would write it: with a model, a name, a time, a place, a profile and
/// a remark, and with something behind its end.
const CAMERA: &[u8] = include_bytes!("../fixtures/guests/camera.jpg");
/// The same for guests. The tests of the site read this file as well (`DoorTests.cs`).
const GUEST: &[u8] = include_bytes!("../fixtures/guests/guest.jpg");

fn part(kind: u8, content: &[u8]) -> Vec<u8> {
    let length = (content.len() as u16 + 2).to_be_bytes();
    [&[0xFF, kind], &length[..], content].concat()
}

/// A JPEG of these parts between its size and its data.
fn file(width: u16, height: u16, more: &[Vec<u8>]) -> Vec<u8> {
    let [w, h] = [width, height].map(u16::to_be_bytes);
    let frame = [&[8], &h[..], &w[..], &[3, 1, 0x22, 0, 2, 0x11, 0, 3, 0x11, 0]].concat();
    let mut file = vec![0xFF, 0xD8];
    more.iter().for_each(|part| file.extend(part));
    file.extend(part(0xDB, &[0; 65]));
    file.extend(part(0xC0, &frame));
    file.extend(part(0xC4, &[0; 17]));
    file.extend(part(0xDA, &[3, 1, 0, 2, 0, 3, 0, 0, 63, 0]));
    file.extend([1, 2, 0xFF, 0, 0xFF, 0xD0, 3, 0xFF, 0xD9]);
    file
}

/// A profile of colours that has a name and nothing else.
fn profile(name: &[u8]) -> Vec<u8> {
    let entry =
        [&[0, 0, 0, 1], &b"desc"[..], &144_u32.to_be_bytes(), &(name.len() as u32).to_be_bytes()];
    [b"ICC_PROFILE\0\x01\x01", &[0; 128][..], &entry.concat(), name].concat()
}

fn has(file: &[u8], text: &str) -> bool {
    file.windows(text.len()).any(|part| part == text.as_bytes())
}

#[test]
fn only_the_picture_is_left_of_a_file_from_a_camera() {
    let guest = GuestPicture::from_jpeg(CAMERA, SMALL_SIDE).unwrap();
    assert_eq!(guest.size(), (120, 80));
    for said in ["Made-up X1", "Nobody", "2026:01:01", "Exif", "ICC_PROFILE", "remark", "behind"] {
        assert!(has(CAMERA, said), "the example does not say {said}");
        assert!(!has(guest.bytes(), said), "guests would get {said}");
    }
    assert_eq!(guest.bytes(), GUEST);
    // The data of the picture is the same, bit by bit.
    let end = &GUEST[GUEST.len() - 1000..];
    assert!(CAMERA.windows(end.len()).any(|part| part == end));
    assert_eq!(GuestPicture::whole(GUEST.into()), Ok(guest));
    assert_eq!(GuestPicture::whole(CAMERA.into()), Err(NotAJpeg));
}

#[test]
fn every_part_that_can_say_something_is_left_out() {
    let plain = GuestPicture::from_jpeg(&file(30, 20, &[]), 30).unwrap();
    for kind in (0xE0..=0xEF).chain([0xFE]) {
        let said = file(30, 20, &[part(kind, b"a secret in here")]);
        assert_eq!(GuestPicture::from_jpeg(&said, 30).as_ref(), Ok(&plain), "{kind:X}");
        assert_eq!(GuestPicture::whole(said), Err(NotAJpeg), "{kind:X}");
    }
    // A table with something behind it is no table.
    let hidden = [&[0; 65][..], b"a secret"].concat();
    let hidden = file(30, 20, &[part(0xDB, &hidden)]);
    assert_eq!(GuestPicture::from_jpeg(&hidden, 30), Err(NotAJpeg));
    // So is a part that nobody knows.
    assert_eq!(GuestPicture::from_jpeg(&file(30, 20, &[part(0xF7, b"?")]), 30), Err(NotAJpeg));
}

#[test]
fn colours_that_would_change_are_refused() {
    let with = |kind, said: &[u8]| {
        GuestPicture::from_jpeg(&file(30, 20, &[part(kind, said)]), 30).map(|p| p.size())
    };
    let one = |name: &str| {
        profile(&[b"desc\0\0\0\0\0\0\0\x20", name.as_bytes(), b"\0 and sRGB"].concat())
    };
    let two = |name: &str| {
        let wide: Vec<u8> = name.bytes().flat_map(|letter| [0, letter]).collect();
        let head = b"mluc\0\0\0\0\0\0\0\x01\0\0\0\x0CenUS\0\0\0";
        profile(&[&head[..], &[wide.len() as u8, 0, 0, 0, 28], &wide].concat())
    };
    for name in ["sRGB IEC61966-2.1", "sRGB IEC61966-2-1", "sRGB", "sRGB built-in"] {
        assert_eq!(with(0xE2, &one(name)), Ok((30, 20)), "{name}");
        assert_eq!(with(0xE2, &two(name)), Ok((30, 20)), "{name}");
    }
    for name in ["Display P3", "Display P3 (sRGB curve)", "Linear sRGB", "sRGB Linear", "scRGB", ""]
    {
        assert_eq!(with(0xE2, &one(name)), Err(OtherColours), "{name}");
        assert_eq!(with(0xE2, &two(name)), Err(OtherColours), "{name}");
    }
    // One that says nothing, or whose parts are not where it says.
    let whole = two("sRGB");
    for length in 12..whole.len() {
        assert_eq!(with(0xE2, &whole[..length]), Err(OtherColours), "{length}");
    }
    assert_eq!(with(0xEE, b"Adobe\0\x64\0\0\0\0\x01"), Ok((30, 20)));
    assert_eq!(with(0xEE, b"Adobe\0\x64\0\0\0\0\0"), Err(OtherColours));
    // Four colours for printing, and three that are named red, green and blue.
    let mut plain = file(30, 20, &[]);
    let frame = plain.windows(2).position(|two| two == [0xFF, 0xC0]).unwrap();
    for (at, name) in [(10, b'R'), (13, b'G'), (16, b'B')] {
        plain[frame + at] = name;
    }
    assert_eq!(GuestPicture::from_jpeg(&plain, 30), Err(OtherColours));
}

#[test]
fn a_picture_that_lies_on_its_side_or_is_too_large_is_refused() {
    let mut turned = file(30, 20, &[]);
    crate::say_orientation(&mut turned, 6);
    assert_eq!(GuestPicture::from_jpeg(&turned, 30), Err(NotUpright));
    // Also if something stands before the part that says so.
    let lies = b"Exif\0\0MM\0\x2A\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0\x06\0\0\0\0\0\0";
    let before = part(0xE1, b"Exif\0\0MM\0\x2A\0\0\0\x08\0\0\0\0\0\0");
    for more in
        [vec![part(0xE1, lies)], vec![vec![0xFF], part(0xE1, lies)], vec![before, part(0xE1, lies)]]
    {
        assert_eq!(GuestPicture::from_jpeg(&file(30, 20, &more), 30), Err(NotUpright));
    }
    assert_eq!(GuestPicture::from_jpeg(&file(30, 20, &[]), 29), Err(TooLarge));
    assert_eq!(GuestPicture::whole(file(2049, 20, &[])), Err(TooLarge));
}

#[test]
fn what_breaks_off_is_no_picture() {
    let whole = file(30, 20, &[]);
    for length in 0..whole.len() {
        assert_eq!(GuestPicture::from_jpeg(&whole[..length], 30), Err(NotAJpeg), "{length}");
    }
    assert_eq!(GuestPicture::from_jpeg(b"\x89PNG and more", 30), Err(NotAJpeg));
    // Nothing but a beginning and an end.
    assert_eq!(GuestPicture::from_jpeg(&[0xFF, 0xD8, 0xFF, 0xD9], 30), Err(NotAJpeg));
}

#[test]
fn a_small_picture_has_the_shape_of_the_large_one() {
    let picture = |w, h| GuestPicture::whole(file(w, h, &[])).unwrap();
    let large = picture(2048, 1365);
    assert_eq!(picture(1024, 683).is_small_one_of(&large), Ok(()));
    assert_eq!(picture(1024, 682).is_small_one_of(&large), Ok(()));
    assert_eq!(picture(1024, 684).is_small_one_of(&large), Err(OtherShape));
    assert_eq!(picture(683, 1024).is_small_one_of(&large), Err(OtherShape));
    assert_eq!(picture(1026, 684).is_small_one_of(&large), Err(TooLarge));
    // A photo that is small already is not made larger.
    assert_eq!(picture(300, 200).is_small_one_of(&picture(300, 200)), Ok(()));
    assert_eq!(picture(600, 400).is_small_one_of(&picture(300, 200)), Err(OtherShape));
}
