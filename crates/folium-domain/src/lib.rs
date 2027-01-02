//! Folium's rules, independent of any platform.
//!
//! The crate is `no_std`: it has no route to a file, a socket, a clock or a
//! process, so a rule here cannot perform an effect even by mistake. Effects
//! happen only in adapters.
#![no_std]
#![forbid(unsafe_code)]

extern crate alloc;

mod colour;
mod consent;
mod content;
mod entry;
mod export;
mod faces;
mod facts;
mod guest_picture;
mod invite;
mod media;
mod path;
mod position;
mod rules;
mod tags;
mod words;

pub use colour::Colour;
pub use consent::{
    CardDesk, CardId, Denied, ItemId, ListingPass, MountId, ReadPass, Standing, VolumeId,
};
pub use content::{ContentDigest, ContentHasher, ParseDigestError};
pub use entry::{
    Edition, Entry, LONGEST_INTRODUCTION, LONGEST_TITLE, MOST_PHOTOS, Said, SharedPhoto, Unfit,
    check_words, tidy_introduction, tidy_title, unsealed,
};
pub use export::{Described, ExportName, NotAJpeg, describe};
pub use faces::{
    FaceAnswer, FacePlace, FaceWord, KnownFace, KnownPeople, PictureShape, WHOLE, known_people,
};
pub use facts::{MediaFacts, Ratio, Rendering, read_facts, rendering_inside, say_orientation};
pub use guest_picture::{GuestPicture, LARGE_SIDE, MOST_BYTES, NotForGuests, SMALL_SIDE};
pub use invite::InviteCode;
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
pub use tags::{MOST_TAGS, same_tag, sought_tag, tidy_tags, without_persons};
pub use words::{is_denial, name_words, plain_words, sought_words, wanted_words};
