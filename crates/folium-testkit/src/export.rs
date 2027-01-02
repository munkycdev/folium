//! A folder for exports that exists only in memory.

use folium_domain::{ContentDigest, ExportName};
use folium_engine::ports::{ArchiveError, ExportFolder, NewFile, Revision};
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

/// What goes wrong in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportFault {
    /// The folder is gone.
    Gone,
    /// It cannot be written to.
    Refused,
    /// The disk is full after so many parts.
    FullAfter(usize),
    /// What is read back is something else.
    Changed,
}

#[derive(Default)]
struct State {
    files: BTreeMap<String, Vec<u8>>,
    fault: Option<ExportFault>,
    asked: Vec<String>,
}

/// A shared handle to it.
#[derive(Clone, Default)]
pub struct SyntheticFolder(Arc<Mutex<State>>);

impl SyntheticFolder {
    fn state(&self) -> MutexGuard<'_, State> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Something that was there before.
    pub fn place(&self, name: &str, content: &[u8]) {
        self.state().files.insert(name.into(), content.into());
    }

    /// Lets it fail from now on, or work again.
    pub fn fail(&self, fault: Option<ExportFault>) {
        self.state().fault = fault;
    }

    /// Everything in it, by name.
    #[must_use]
    pub fn files(&self) -> BTreeMap<String, Vec<u8>> {
        self.state().files.clone()
    }

    /// Every request that it got.
    #[must_use]
    pub fn asked(&self) -> Vec<String> {
        self.state().asked.clone()
    }
}

/// A file being created in it.
pub struct SyntheticExport(SyntheticFolder, String, usize);

impl ExportFolder for SyntheticFolder {
    type File = SyntheticExport;

    fn create_new(&mut self, name: &ExportName) -> Result<SyntheticExport, ArchiveError> {
        let mut state = self.state();
        state.asked.push(format!("create-exclusive {name}"));
        match state.fault {
            Some(ExportFault::Gone) => return Err(ArchiveError::Unavailable),
            Some(ExportFault::Refused) => {
                return Err(ArchiveError::Failed("it cannot be written to".into()));
            }
            _ => {}
        }
        // Like the disk of a Mac, which takes `A.jpg` and `a.jpg` for the same name.
        if state.files.keys().any(|there| there.to_lowercase() == name.as_str().to_lowercase()) {
            return Err(ArchiveError::Exists);
        }
        state.files.insert(name.to_string(), Vec::new());
        Ok(SyntheticExport(self.clone(), name.to_string(), 0))
    }

    fn read_back(&mut self, name: &ExportName) -> Result<ContentDigest, ArchiveError> {
        let mut state = self.state();
        state.asked.push(format!("readback {name}"));
        if state.fault == Some(ExportFault::Changed) {
            return Ok(ContentDigest::of(b"something else"));
        }
        state.files.get(name.as_str()).map(|f| ContentDigest::of(f)).ok_or(ArchiveError::NotFound)
    }
}

impl NewFile for SyntheticExport {
    fn append(&mut self, bytes: &[u8]) -> Result<(), ArchiveError> {
        let Self(folder, name, parts) = self;
        let mut state = folder.state();
        if matches!(state.fault, Some(ExportFault::FullAfter(limit)) if *parts >= limit) {
            return Err(ArchiveError::Full);
        }
        *parts += 1;
        state.files.get_mut(name).ok_or(ArchiveError::NotFound)?.extend_from_slice(bytes);
        Ok(())
    }

    fn finish(self) -> Result<Revision, ArchiveError> {
        let state = self.0.state();
        let size = state.files.get(&self.1).ok_or(ArchiveError::NotFound)?.len() as u64;
        Ok(Revision { size, modified: crate::synthetic::MODIFIED })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use folium_engine::export::{ExportError, RESERVE, export};

    const NAMES: (&str, &str) = ("DSCF6069.RAF", "Warm");

    fn picture() -> Vec<u8> {
        (0..3_500_000_u32).map(|at| (at % 251) as u8).collect()
    }

    fn out(folder: &SyntheticFolder) -> Result<String, ExportError> {
        export(&mut folder.clone(), u64::MAX, NAMES, &picture(), |_| Ok(()))
            .map(|name| name.to_string())
    }

    #[test]
    fn a_new_file_holds_the_picture() {
        let folder = SyntheticFolder::default();
        assert_eq!(out(&folder).as_deref(), Ok("DSCF6069 Warm.jpg"));
        assert_eq!(folder.files()["DSCF6069 Warm.jpg"], picture());
        assert_eq!(
            folder.asked(),
            ["create-exclusive DSCF6069 Warm.jpg", "readback DSCF6069 Warm.jpg"]
        );
    }

    #[test]
    fn a_file_that_is_there_stays_as_it_is() {
        let folder = SyntheticFolder::default();
        folder.place("dscf6069 warm.JPG", b"mine");
        folder.place("DSCF6069 Warm 2.jpg", b"also mine");
        assert_eq!(out(&folder).as_deref(), Ok("DSCF6069 Warm 3.jpg"));
        assert_eq!(out(&folder).as_deref(), Ok("DSCF6069 Warm 4.jpg"));
        assert_eq!(folder.files()["dscf6069 warm.JPG"], b"mine");
        assert_eq!(folder.files()["DSCF6069 Warm 2.jpg"], b"also mine");
    }

    #[test]
    fn nothing_is_begun_that_has_no_room() {
        let folder = SyntheticFolder::default();
        let least = RESERVE + picture().len() as u64;
        let asked = |room| export(&mut folder.clone(), room, NAMES, &picture(), |_| Ok(()));
        assert_eq!(asked(least - 1), Err(ExportError::Full));
        assert!(folder.asked().is_empty());
        assert!(asked(least).is_ok());
    }

    #[test]
    fn a_file_that_is_not_good_is_named_and_stays() {
        for (fault, size) in
            [(ExportFault::FullAfter(2), 2 << 20), (ExportFault::Changed, 3_500_000)]
        {
            let folder = SyntheticFolder::default();
            folder.fail(Some(fault));
            let Err(ExportError::Broken(name)) = out(&folder).map(drop) else {
                panic!("{fault:?}")
            };
            assert_eq!(folder.files()[name.as_str()].len(), size, "{fault:?}");
            // The next one gets another name.
            folder.fail(None);
            assert_eq!(out(&folder).as_deref(), Ok("DSCF6069 Warm 2.jpg"));
        }
    }

    #[test]
    fn a_folder_that_is_gone_or_closed_gets_nothing() {
        let folder = SyntheticFolder::default();
        folder.fail(Some(ExportFault::Gone));
        assert_eq!(out(&folder), Err(ExportError::FolderGone));
        folder.fail(Some(ExportFault::Refused));
        assert_eq!(out(&folder), Err(ExportError::Failed("it cannot be written to".into())));
        assert!(folder.files().is_empty());
    }
}
