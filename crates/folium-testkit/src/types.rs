//! One small file of each type that other programs write, for showing them (ADR 019). FFmpeg and
//! Pillow made them from computed patterns, and the two Photoshop files are written by hand.

/// The name and the content of each.
pub const TYPES: [(&str, &[u8]); 24] = [
    ("3gp.3gp", include_bytes!("types/3gp.3gp")),
    ("avi.avi", include_bytes!("types/avi.avi")),
    ("avif.avif", include_bytes!("types/avif.avif")),
    ("bmp.bmp", include_bytes!("types/bmp.bmp")),
    ("dds.dds", include_bytes!("types/dds.dds")),
    ("exr.exr", include_bytes!("types/exr.exr")),
    ("gif.gif", include_bytes!("types/gif.gif")),
    ("hdr.hdr", include_bytes!("types/hdr.hdr")),
    ("icns.icns", include_bytes!("types/icns.icns")),
    ("ico.ico", include_bytes!("types/ico.ico")),
    ("jfif.jfif", include_bytes!("types/jfif.jfif")),
    ("jp2.jp2", include_bytes!("types/jp2.jp2")),
    ("jxl.jxl", include_bytes!("types/jxl.jxl")),
    ("m2ts.m2ts", include_bytes!("types/m2ts.m2ts")),
    ("mpg.mpg", include_bytes!("types/mpg.mpg")),
    ("png.png", include_bytes!("types/png.png")),
    ("ppm.ppm", include_bytes!("types/ppm.ppm")),
    ("psb.psb", include_bytes!("types/psb.psb")),
    ("psd.psd", include_bytes!("types/psd.psd")),
    ("sgi.sgi", include_bytes!("types/sgi.sgi")),
    ("tga.tga", include_bytes!("types/tga.tga")),
    ("tif.tif", include_bytes!("types/tif.tif")),
    ("webm.webm", include_bytes!("types/webm.webm")),
    ("webp.webp", include_bytes!("types/webp.webp")),
];
