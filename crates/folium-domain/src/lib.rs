//! Folium's rules, independent of any platform.
//!
//! The crate is `no_std`: it has no route to a file, a socket, a clock or a
//! process, so a rule here cannot perform an effect even by mistake. Effects
//! happen only in adapters.
#![no_std]
#![forbid(unsafe_code)]

extern crate alloc;

mod content;
mod path;

pub use content::{ContentDigest, ContentHasher, ParseDigestError};
pub use path::{ArchivePath, ArchivePathError};
