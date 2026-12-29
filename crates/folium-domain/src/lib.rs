//! Folium's rules, independent of any platform.
//!
//! The crate is `no_std`: it has no route to a file, a socket, a clock or a
//! process, so a rule here cannot perform an effect even by mistake. Effects
//! happen only in adapters.
#![no_std]
#![forbid(unsafe_code)]

extern crate alloc;

mod consent;
mod content;
mod export;
mod facts;
mod media;
mod path;
mod position;
mod rules;
mod words;

pub use consent::{
    CardDesk, CardId, Denied, ItemId, ListingPass, MountId, ReadPass, Standing, VolumeId,
};
pub use content::{ContentDigest, ContentHasher, ParseDigestError};
pub use export::{Described, ExportName, NotAJpeg, describe};
pub use facts::{MediaFacts, Ratio, Rendering, read_facts, rendering_inside, say_orientation};
pub use media::{
    ASIDE, CaptureTime, Day, MediaKind, ParseCaptureTimeError, ShootCount, UNDATED,
    archive_candidate, aside_place, beside, beside_none, count_shoot, date_in_name, dated_place,
    is_aside, is_beside, is_undated, stem,
};
pub use path::{ArchivePath, ArchivePathError};
pub use position::{Located, POSITION_READER, Position};
pub use rules::{
    Answer, Bounds, CaptureFacts, Criterion, FileFacts, PlaceFacts, Reason, Rule, RuleError,
    YearDay,
};
pub use words::{name_words, plain_words, wanted_words};
