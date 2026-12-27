//! Permission to read a camera card.
//!
//! The desk is the only place that can create a [`ListingPass`] or [`ReadPass`],
//! and source adapters require one for every access. Passes live in memory only,
//! so a restart always asks again (ADR 006, ADR 009). A pass says whether it is for the
//! picker, which shows files and copies none (ADR 018).

use alloc::{borrow::ToOwned, collections::BTreeMap, collections::BTreeSet, string::String};
use core::fmt;

macro_rules! text_id {
    ($(#[$doc:meta])* $name:ident) => {
        $(#[$doc])*
        #[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
        pub struct $name(String);

        impl $name {
            /// Wraps an identifier supplied by an adapter.
            pub fn new(id: impl Into<String>) -> Self {
                Self(id.into())
            }

            /// The identifier as text.
            pub fn as_str(&self) -> &str {
                &self.0
            }
        }

        impl fmt::Display for $name {
            fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str(&self.0)
            }
        }
    };
}

text_id!(
    /// A card's lasting identity, such as its volume UUID.
    CardId
);
text_id!(
    /// One mounting of one card, as the platform names it.
    MountId
);
text_id!(
    /// A file's path on its card.
    ItemId
);
text_id!(
    /// An archive volume's lasting identity. Never a mount path.
    VolumeId
);

/// Permission to enumerate one mounted card once.
#[derive(Debug)]
pub struct ListingPass(MountId);

impl ListingPass {
    /// The mount this pass covers.
    pub fn mount(&self) -> &MountId {
        &self.0
    }
}

/// Permission to read one item from one mounted card.
#[derive(Debug)]
pub struct ReadPass {
    mount: MountId,
    item: ItemId,
    for_picker: bool,
}

impl ReadPass {
    /// The mount this pass covers.
    pub fn mount(&self) -> &MountId {
        &self.mount
    }

    /// The item this pass covers.
    pub fn item(&self) -> &ItemId {
        &self.item
    }

    /// Whether it only lets the photographer see the item before choosing.
    pub fn is_for_picker(&self) -> bool {
        self.for_picker
    }
}

/// Why the desk refused.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Denied {
    /// No such card is mounted.
    NotMounted,
    /// The photographer has not approved this.
    NotApproved,
    /// A different batch from this card is already approved.
    Busy,
}

impl fmt::Display for Denied {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::NotMounted => "that card is not connected",
            Self::NotApproved => "that has not been approved",
            Self::Busy => "another import from this card is in progress",
        })
    }
}

impl core::error::Error for Denied {}

/// Where the photographer's decision stands for one insertion.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Standing {
    /// The prompt is open.
    Asking,
    /// Not now, dismissed, or cancelled.
    LeftAlone,
    /// A batch is approved. The number is the catalog's batch identifier.
    Approved(i64),
}

#[derive(Debug)]
enum Scope {
    /// Everything present, until the inventory fixes the list.
    Inventory,
    Items(BTreeSet<ItemId>),
}

#[derive(Debug)]
struct Insertion {
    card: CardId,
    label: String,
    grant: Option<(i64, Scope)>,
    declined: bool,
    picking: bool,
    /// Whether everything that was approved during this insertion has been read.
    imported: bool,
}

/// Tracks inserted cards and what the photographer allowed for each.
#[derive(Debug, Default)]
pub struct CardDesk(BTreeMap<MountId, Insertion>);

impl CardDesk {
    /// Notes a mounted card. Returns false for a repeated notification.
    ///
    /// The same mount name with a different card is a new insertion, so nothing
    /// carries over from the card that was there before.
    pub fn mounted(&mut self, mount: MountId, card: CardId, label: String) -> bool {
        if self.0.get(&mount).is_some_and(|i| i.card == card) {
            return false;
        }
        // One card has one mount. A second mount of it means the first is stale.
        self.0.retain(|_, i| i.card != card);
        let fresh = Insertion {
            card,
            label,
            grant: None,
            declined: false,
            picking: false,
            imported: false,
        };
        self.0.insert(mount, fresh);
        true
    }

    /// Forgets a card and every permission attached to its insertion.
    pub fn removed(&mut self, mount: &MountId) {
        self.0.remove(mount);
    }

    /// The mounted cards, with their identity, label and standing.
    pub fn cards(&self) -> impl Iterator<Item = (&MountId, &CardId, &str, Standing)> {
        self.0.iter().map(|(mount, i)| {
            let standing = match &i.grant {
                Some((batch, _)) => Standing::Approved(*batch),
                None if i.declined => Standing::LeftAlone,
                None => Standing::Asking,
            };
            (mount, &i.card, i.label.as_str(), standing)
        })
    }

    /// Whether an import that was approved during this insertion has read all its files.
    pub fn imported(&self, mount: &MountId) -> bool {
        self.0.get(mount).is_some_and(|i| i.imported)
    }

    fn get(&mut self, mount: &MountId) -> Result<&mut Insertion, Denied> {
        self.0.get_mut(mount).ok_or(Denied::NotMounted)
    }

    /// The card behind a mount.
    pub fn card(&self, mount: &MountId) -> Result<(&CardId, &str), Denied> {
        self.0.get(mount).map(|i| (&i.card, i.label.as_str())).ok_or(Denied::NotMounted)
    }

    /// Not now, dismissal or cancellation. Withdraws any approval.
    pub fn leave_alone(&mut self, mount: &MountId) -> Result<(), Denied> {
        let insertion = self.get(mount)?;
        insertion.grant = None;
        insertion.picking = false;
        insertion.declined = true;
        Ok(())
    }

    /// Approves everything on the card at this moment for `batch`.
    pub fn approve_all(&mut self, mount: &MountId, batch: i64) -> Result<(), Denied> {
        self.approve(mount, batch, Scope::Inventory)
    }

    /// Approves exactly these items for `batch`.
    pub fn approve_items(
        &mut self,
        mount: &MountId,
        batch: i64,
        items: impl IntoIterator<Item = ItemId>,
    ) -> Result<(), Denied> {
        self.approve(mount, batch, Scope::Items(items.into_iter().collect()))
    }

    fn approve(&mut self, mount: &MountId, batch: i64, scope: Scope) -> Result<(), Denied> {
        let insertion = self.get(mount)?;
        if insertion.grant.is_some() {
            return Err(Denied::Busy);
        }
        insertion.grant = Some((batch, scope));
        insertion.picking = false;
        insertion.imported = false;
        Ok(())
    }

    /// Ends an approval whose batch has nothing left to read.
    pub fn close(&mut self, mount: &MountId) {
        if let Some(insertion) = self.0.get_mut(mount) {
            insertion.grant = None;
            insertion.declined = true;
            insertion.imported = true;
        }
    }

    /// Opens the on-demand picker, which may list the card transiently.
    pub fn open_picker(&mut self, mount: &MountId) -> Result<ListingPass, Denied> {
        let insertion = self.get(mount)?;
        if insertion.grant.is_some() {
            return Err(Denied::Busy);
        }
        insertion.picking = true;
        Ok(ListingPass(mount.clone()))
    }

    /// Permission to look into one item for as long as the picker is open. It approves no
    /// import, and no import approves it.
    pub fn look(&self, mount: &MountId, item: &ItemId) -> Result<ReadPass, Denied> {
        match self.0.get(mount) {
            None => Err(Denied::NotMounted),
            Some(insertion) if insertion.picking => {
                Ok(ReadPass { mount: mount.to_owned(), item: item.to_owned(), for_picker: true })
            }
            Some(_) => Err(Denied::NotApproved),
        }
    }

    /// Closes the picker without importing.
    pub fn close_picker(&mut self, mount: &MountId) {
        if let Some(insertion) = self.0.get_mut(mount) {
            insertion.picking = false;
        }
    }

    /// Permission to take the batch inventory, available once per approval.
    pub fn listing(&mut self, mount: &MountId) -> Result<ListingPass, Denied> {
        match &self.get(mount)?.grant {
            Some((_, Scope::Inventory)) => Ok(ListingPass(mount.clone())),
            _ => Err(Denied::NotApproved),
        }
    }

    /// Fixes an "everything" approval to the items found, so that files added
    /// later need a new decision.
    pub fn inventoried(
        &mut self,
        mount: &MountId,
        items: impl IntoIterator<Item = ItemId>,
    ) -> Result<(), Denied> {
        match &mut self.get(mount)?.grant {
            Some((_, scope @ Scope::Inventory)) => {
                *scope = Scope::Items(items.into_iter().collect());
                Ok(())
            }
            _ => Err(Denied::NotApproved),
        }
    }

    /// Permission to read one approved item.
    pub fn read(&self, mount: &MountId, item: &ItemId) -> Result<ReadPass, Denied> {
        match self.0.get(mount).map(|i| &i.grant) {
            None => Err(Denied::NotMounted),
            Some(Some((_, Scope::Items(items)))) if items.contains(item) => {
                Ok(ReadPass { mount: mount.to_owned(), item: item.to_owned(), for_picker: false })
            }
            Some(_) => Err(Denied::NotApproved),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn desk() -> (CardDesk, MountId, ItemId) {
        let mut desk = CardDesk::default();
        let mount = MountId::new("m1");
        assert!(desk.mounted(mount.clone(), CardId::new("a"), "A".into()));
        (desk, mount, ItemId::new("1.RAF"))
    }

    #[test]
    fn a_new_card_grants_nothing() {
        let (mut desk, mount, item) = desk();
        assert_eq!(desk.listing(&mount).unwrap_err(), Denied::NotApproved);
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);
    }

    #[test]
    fn a_selection_covers_only_its_items() {
        let (mut desk, mount, item) = desk();
        desk.approve_items(&mount, 1, [item.clone()]).unwrap();
        assert!(desk.read(&mount, &item).is_ok());
        assert_eq!(desk.read(&mount, &ItemId::new("2.RAF")).unwrap_err(), Denied::NotApproved);
        assert_eq!(desk.listing(&mount).unwrap_err(), Denied::NotApproved);
    }

    #[test]
    fn everything_means_everything_present_once() {
        let (mut desk, mount, item) = desk();
        desk.approve_all(&mount, 1).unwrap();
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);
        assert!(desk.listing(&mount).is_ok());
        desk.inventoried(&mount, [item.clone()]).unwrap();
        assert!(desk.read(&mount, &item).is_ok());
        assert_eq!(desk.listing(&mount).unwrap_err(), Denied::NotApproved);
        assert_eq!(desk.read(&mount, &ItemId::new("late.RAF")).unwrap_err(), Denied::NotApproved);
    }

    #[test]
    fn permission_ends_with_the_insertion() {
        let (mut desk, mount, item) = desk();
        desk.approve_items(&mount, 1, [item.clone()]).unwrap();
        assert!(!desk.mounted(mount.clone(), CardId::new("a"), "A".into()));
        assert!(desk.read(&mount, &item).is_ok(), "a repeated notification changes nothing");
        desk.removed(&mount);
        assert!(desk.mounted(mount.clone(), CardId::new("a"), "A".into()));
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);
    }

    #[test]
    fn a_swapped_card_or_a_second_mount_starts_over() {
        let (mut desk, mount, item) = desk();
        desk.approve_items(&mount, 1, [item.clone()]).unwrap();
        assert!(desk.mounted(mount.clone(), CardId::new("b"), "B".into()));
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);

        desk.approve_items(&mount, 2, [item.clone()]).unwrap();
        assert!(desk.mounted(MountId::new("m2"), CardId::new("b"), "B".into()));
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotMounted);
    }

    #[test]
    fn looking_ends_with_the_picker() {
        let (mut desk, mount, item) = desk();
        assert_eq!(desk.look(&mount, &item).unwrap_err(), Denied::NotApproved);
        desk.open_picker(&mount).unwrap();
        assert!(desk.look(&mount, &item).unwrap().is_for_picker());
        desk.close_picker(&mount);
        assert_eq!(desk.look(&mount, &item).unwrap_err(), Denied::NotApproved);

        desk.open_picker(&mount).unwrap();
        desk.approve_items(&mount, 1, [item.clone()]).unwrap();
        assert_eq!(desk.look(&mount, &item).unwrap_err(), Denied::NotApproved);
        assert!(!desk.read(&mount, &item).unwrap().is_for_picker());

        desk.leave_alone(&mount).unwrap();
        desk.open_picker(&mount).unwrap();
        desk.removed(&mount);
        assert_eq!(desk.look(&mount, &item).unwrap_err(), Denied::NotMounted);
    }

    #[test]
    fn cancelling_withdraws_permission_and_the_picker_grants_no_reads() {
        let (mut desk, mount, item) = desk();
        assert!(desk.open_picker(&mount).is_ok());
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);
        desk.approve_items(&mount, 1, [item.clone()]).unwrap();
        assert_eq!(desk.open_picker(&mount).unwrap_err(), Denied::Busy);
        assert_eq!(desk.approve_all(&mount, 2).unwrap_err(), Denied::Busy);
        desk.leave_alone(&mount).unwrap();
        assert_eq!(desk.read(&mount, &item).unwrap_err(), Denied::NotApproved);
        assert_eq!(desk.cards().next().unwrap().3, Standing::LeftAlone);
    }
}
