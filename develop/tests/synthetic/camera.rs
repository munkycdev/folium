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
    let all = |v: &[[i32; 2]]| v.iter().flatten().flat_map(|v| v.to_le_bytes()).collect::<Vec<_>>();
    let note = [
        b"FUJIFILM\x0c\0\0\0".to_vec(),
        directory(12, true, &[(0x104d, 3, 1, mode.to_le_bytes().to_vec())]),
    ]
    .concat();
    let first = |exif: u32| directory(8, true, &[(0x8769, 4, 1, exif.to_le_bytes().to_vec())]);
    let exif = 8 + first(0).len();
    let notes = [(0x927c, 7, note.len() as u32, note)];
    let picture = [begin(true), first(exif as u32), directory(exif, true, &notes)].concat();
    let first = |own: u32| directory(8, true, &[(0xf000, 4, 1, own.to_le_bytes().to_vec())]);
    let own = 8 + first(0).len();
    let numbers = [
        (0xf00b, 10, bending.len() as u32, all(bending)),
        (0xf010, 10, corners.len() as u32, all(corners)),
    ];
    let sensor = [begin(true), first(own as u32), directory(own, true, &numbers)].concat();
    let mut file = b"FUJIFILMCCD-RAW ".to_vec();
    file.resize(160, 0);
    file[84..88].copy_from_slice(&160_u32.to_be_bytes());
    file[100..104].copy_from_slice(&((160 + 12 + picture.len()) as u32).to_be_bytes());
    [file, vec![0; 12], picture, sensor].concat()
}
