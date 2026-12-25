//! Stable names for states stored in the catalog.

use folium_engine::ports::{Attention, CopyState, ItemState};

const ITEMS: [(ItemState, &str); 14] = [
    (ItemState::Pending, "pending"),
    (ItemState::Copying, "copying"),
    (ItemState::AwaitingVerification, "awaiting-verification"),
    (ItemState::Verified, "verified"),
    (ItemState::AlreadyArchived, "already-archived"),
    (ItemState::Unrecognised, "unrecognised"),
    (ItemState::Superseded, "superseded"),
    (ItemState::NeedsAttention(Attention::ChecksumMismatch), "attention:checksum-mismatch"),
    (ItemState::NeedsAttention(Attention::SourceChanged), "attention:source-changed"),
    (ItemState::NeedsAttention(Attention::SourceMissing), "attention:source-missing"),
    (ItemState::NeedsAttention(Attention::SourceUnreadable), "attention:source-unreadable"),
    (ItemState::NeedsAttention(Attention::ArchiveFailed), "attention:archive-failed"),
    (ItemState::NeedsAttention(Attention::UnusableName), "attention:unusable-name"),
    // Last, so that an unknown name from a damaged catalog is never read as safe.
    (ItemState::NeedsAttention(Attention::SourceUnreadable), "attention:unknown"),
];

pub(crate) fn item_state(state: ItemState) -> &'static str {
    ITEMS.iter().find(|(s, _)| *s == state).map_or("attention:unknown", |(_, name)| name)
}

pub(crate) fn parse_item_state(name: &str) -> ItemState {
    ITEMS.iter().find(|(_, n)| *n == name).unwrap_or(&ITEMS[ITEMS.len() - 1]).0
}

pub(crate) fn copy_state(state: CopyState) -> &'static str {
    match state {
        CopyState::Planned => "planned",
        CopyState::Copying => "copying",
        CopyState::Written => "written",
        CopyState::Verified => "verified",
        CopyState::Interrupted => "interrupted",
        CopyState::Damaged => "damaged",
        CopyState::NameTaken => "name-taken",
        CopyState::FoundIdentical => "found-identical",
        CopyState::NeverCreated => "never-created",
    }
}

#[cfg(test)]
pub(crate) fn tests_table() -> impl Iterator<Item = (ItemState, &'static str)> {
    ITEMS.into_iter().take(ITEMS.len() - 1)
}
