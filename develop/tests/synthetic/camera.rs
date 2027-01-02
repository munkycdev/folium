//! Files with what a camera notes about its lens, and nothing else. No camera made them.

/// A directory as bytes: tag, kind, count and value, with what is longer than four bytes behind it.
fn directory(start: usize, is_little: bool, entries: &[(u16, u16, u32, Vec<u8>)]) -> Vec<u8> {
    let short = |v: u16| if is_little { v.to_le_bytes() } else { v.to_be_bytes() };
    let long = |v: u32| if is_little { v.to_le_bytes() } else { v.to_be_bytes() };
    let (mut head, mut behind) = (short(entries.len() as u16).to_vec(), Vec::new());
    let end = start + 2 + entries.len() * 12 + 4;
    for (tag, kind, count, value) in entries {
        head.extend([short(*tag), short(*kind)].concat());
        head.extend(long(*count));
        if value.len() <= 4 {
            head.extend(value.iter().copied().chain([0; 4]).take(4));
        } else {
            head.extend(long((end + behind.len()) as u32));
            behind.extend(value);
        }
    }
    [head, vec![0; 4], behind].concat()
}

fn begin(is_little: bool) -> Vec<u8> {
    if is_little { b"II*\0\x08\0\0\0".to_vec() } else { b"MM\0*\0\0\0\x08".to_vec() }
}

/// A file that begins like one of Sony, which says that it corrected the bending of its JPEG and not the corners.
pub fn sony(bending: &[i16], corners: &[i16], is_little: bool) -> Vec<u8> {
    let short = |v: i16| if is_little { v.to_le_bytes() } else { v.to_be_bytes() };
    let long = |v: u32| if is_little { v.to_le_bytes() } else { v.to_be_bytes() };
    let all = |v: &[i16]| v.iter().flat_map(|v| short(*v)).collect::<Vec<_>>();
    // Each directory is as long as its entries say, so the second begins where the first one ends.
    let first = |below: u32| {
        let maker = (0x010f, 2, 5, b"SONY\0".to_vec());
        directory(8, is_little, &[maker, (0x014a, 4, 1, long(below).to_vec())])
    };
    let below = 8 + first(0).len();
    let own = [
        (0x7031, 3, 1, all(&[256])),
        (0x7032, 8, corners.len() as u32, all(corners)),
        (0x7036, 3, 1, all(&[1])),
        (0x7037, 8, bending.len() as u32, all(bending)),
    ];
    [begin(is_little), first(below as u32), directory(below, is_little, &own)].concat()
}

/// A file that begins like one of Fujifilm.
pub fn fujifilm(bending: &[[i32; 2]], corners: &[[i32; 2]], mode: u16) -> Vec<u8> {
    let picture = [b"\xff\xd8\xff\xe1\0\0Exif\0\0".to_vec(), exif(mode)].concat();
    fujifilm_file(&picture, &[lens(0xf00b, bending), lens(0xf010, corners)], &[])
}

/// A whole photo of a Fujifilm GFX 100S: what its sensor saw, in rows of `width`, and the JPEG that the camera made.
#[allow(dead_code)]
pub fn fujifilm_photo(
    width: usize,
    sensor: &[u16],
    jpeg: &[u8],
    bending: &[[i32; 2]],
    corners: &[[i32; 2]],
) -> Vec<u8> {
    let note = exif(0);
    let length = (note.len() + 8) as u16;
    let head = [&b"\xff\xd8\xff\xe1"[..], &length.to_be_bytes(), b"Exif\0\0"].concat();
    let picture = [&head, &note, &jpeg[2..]].concat();
    let long = |tag: u16, all: &[u32]| {
        (tag, 4, all.len() as u32, all.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<_>>())
    };
    let numbers = [
        long(0xf001, &[width as u32]),
        long(0xf002, &[(sensor.len() / width) as u32]),
        long(0xf003, &[16]),
        long(0xf008, &[sensor.len() as u32 * 2]),
        long(0xf00a, &[1024; 4]),
        lens(0xf00b, bending),
        long(0xf00e, &[300, 450, 500]),
        lens(0xf010, corners),
    ];
    let sensor = sensor.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<_>>();
    fujifilm_file(&picture, &numbers, &sensor)
}

type Entry = (u16, u16, u32, Vec<u8>);

fn lens(tag: u16, numbers: &[[i32; 2]]) -> Entry {
    let all = numbers.iter().flatten().flat_map(|v| v.to_le_bytes()).collect();
    (tag, 10, numbers.len() as u32, all)
}

/// What stands in front of the camera's JPEG, with its note about how much of the sensor was used.
fn exif(mode: u16) -> Vec<u8> {
    let note = [
        b"FUJIFILM\x0c\0\0\0".to_vec(),
        directory(12, true, &[(0x104d, 3, 1, mode.to_le_bytes().to_vec())]),
    ]
    .concat();
    let first = |exif: u32| {
        let text = |tag, words: &[u8]| (tag, 2, words.len() as u32, words.to_vec());
        let below = (0x8769, 4, 1, exif.to_le_bytes().to_vec());
        directory(8, true, &[text(0x010f, b"FUJIFILM\0"), text(0x0110, b"GFX100S\0"), below])
    };
    let exif = 8 + first(0).len();
    let notes = [(0x927c, 7, note.len() as u32, note)];
    [begin(true), first(exif as u32), directory(exif, true, &notes)].concat()
}

fn fujifilm_file(picture: &[u8], numbers: &[Entry], sensor: &[u8]) -> Vec<u8> {
    let first = |own: u32| directory(8, true, &[(0xf000, 4, 1, own.to_le_bytes().to_vec())]);
    let own = 8 + first(0).len();
    // Where the light begins is known only when everything before it has its length.
    let with = |start: u32| {
        let mut all = numbers.to_vec();
        all.insert(all.iter().take_while(|n| n.0 < 0xf007).count(), {
            (0xf007, 4, 1, start.to_le_bytes().to_vec())
        });
        directory(own, true, &all)
    };
    let start = own + with(0).len();
    let numbers = [&begin(true), &first(own as u32), &with(start as u32), sensor].concat();
    let mut file = b"FUJIFILMCCD-RAW ".to_vec();
    file.resize(160, 0);
    file[84..88].copy_from_slice(&160_u32.to_be_bytes());
    file[88..92].copy_from_slice(&(picture.len() as u32).to_be_bytes());
    file[100..104].copy_from_slice(&((160 + picture.len()) as u32).to_be_bytes());
    [&file, picture, &numbers].concat()
}
