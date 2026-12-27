//! The engine's ports, served by the guard's trusted host.

use crate::wire::{Refused, Wire, from_hex, to_hex};
use folium_domain::{ArchivePath, ContentDigest, ItemId, ListingPass, MountId, ReadPass, VolumeId};
use folium_engine::inventory::{DriveEntry, DriveReader};
use folium_engine::moves::{DriveMover, MoveKind, Relocation};
use folium_engine::ports::*;
use serde_json::{Value, json};

/// Cards held by the host.
pub struct RemoteCards(pub Wire);

/// One open read on the host.
pub struct RemoteStream {
    wire: Wire,
    handle: Value,
}

/// The archive volume held by the host.
pub struct RemoteArchive(pub Wire);

/// One file being created on the host.
pub struct RemoteFile {
    wire: Wire,
    handle: Value,
}

fn source_error(Refused(code): Refused) -> SourceError {
    match code.as_str() {
        "gone" => SourceError::Gone,
        "not-found" => SourceError::NotFound,
        _ => SourceError::Unreadable(code),
    }
}

fn archive_error(Refused(code): Refused) -> ArchiveError {
    match code.as_str() {
        "unavailable" => ArchiveError::Unavailable,
        "wrong-volume" => ArchiveError::WrongVolume,
        "exists" => ArchiveError::Exists,
        "full" => ArchiveError::Full,
        "not-found" => ArchiveError::NotFound,
        _ => ArchiveError::Failed(code),
    }
}

fn entry(value: &Value) -> Option<SourceEntry> {
    Some(SourceEntry {
        item: ItemId::new(value["item"].as_str()?),
        revision: revision(value)?,
        captured: value["captured"].as_str().and_then(|t| t.parse().ok()),
    })
}

fn revision(value: &Value) -> Option<Revision> {
    Some(Revision { size: value["size"].as_u64()?, modified: value["modified"].as_i64()? })
}

fn unexpected() -> ArchiveError {
    ArchiveError::Failed("unexpected answer".into())
}

fn garbled() -> SourceError {
    SourceError::Unreadable("unexpected answer".into())
}

fn mount(mount: &MountId) -> Value {
    json!({ "mount": mount.as_str() })
}

impl CardSource for RemoteCards {
    type Stream = RemoteStream;

    fn list(&mut self, pass: ListingPass) -> Result<Vec<SourceEntry>, SourceError> {
        let listed = self.0.request("source-list", mount(pass.mount())).map_err(source_error)?;
        listed.as_array().and_then(|l| l.iter().map(entry).collect()).ok_or_else(garbled)
    }

    fn open(&mut self, pass: ReadPass) -> Result<(SourceEntry, RemoteStream), SourceError> {
        let mut request = mount(pass.mount());
        request["item"] = pass.item().as_str().into();
        let op = if pass.is_for_picker() { "source-peek" } else { "source-open" };
        let opened = self.0.request(op, request).map_err(source_error)?;
        let stream = RemoteStream { wire: self.0.clone(), handle: opened["handle"].clone() };
        Ok((entry(&opened).ok_or_else(garbled)?, stream))
    }
}

impl SourceStream for RemoteStream {
    fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize, SourceError> {
        let request = json!({ "handle": self.handle, "offset": offset, "len": buffer.len() });
        let data = self.wire.request("source-read", request).map_err(source_error)?;
        let bytes = data.as_str().and_then(from_hex).ok_or_else(garbled)?;
        buffer.get_mut(..bytes.len()).ok_or_else(garbled)?.copy_from_slice(&bytes);
        Ok(bytes.len())
    }
}

impl Drop for RemoteStream {
    fn drop(&mut self) {
        let _ = self.wire.request("source-close", json!({ "handle": self.handle }));
    }
}

impl ArchiveVolume for RemoteArchive {
    type File = RemoteFile;

    fn mounted(&mut self) -> Option<VolumeId> {
        let volume = self.0.request("archive-volume", json!({})).ok()?;
        volume.as_str().map(VolumeId::new)
    }

    fn free_space(&mut self) -> Result<u64, ArchiveError> {
        let free = self.0.request("archive-free", json!({})).map_err(archive_error)?;
        free.as_u64().ok_or_else(unexpected)
    }

    fn create_new(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<RemoteFile, ArchiveError> {
        let request = json!({ "volume": volume.as_str(), "path": path.as_str() });
        let handle = self.0.request("archive-create", request).map_err(archive_error)?;
        Ok(RemoteFile { wire: self.0.clone(), handle })
    }

    fn read_back(
        &mut self,
        volume: &VolumeId,
        path: &ArchivePath,
    ) -> Result<ContentDigest, ArchiveError> {
        let request = json!({ "volume": volume.as_str(), "path": path.as_str() });
        let digest = self.0.request("archive-readback", request).map_err(archive_error)?;
        digest.as_str().and_then(|d| d.parse().ok()).ok_or_else(unexpected)
    }
}

impl NewFile for RemoteFile {
    fn append(&mut self, bytes: &[u8]) -> Result<(), ArchiveError> {
        let request = json!({ "handle": self.handle, "data": to_hex(bytes) });
        self.wire.request("archive-append", request).map(drop).map_err(archive_error)
    }

    fn finish(self) -> Result<Revision, ArchiveError> {
        let request = json!({ "handle": self.handle });
        let file = self.wire.request("archive-finish", request).map_err(archive_error)?;
        revision(&file).ok_or_else(unexpected)
    }
}

impl DriveMover for RemoteArchive {
    /// The host's drives can.
    fn can_move(&mut self, _: &VolumeId) -> Result<bool, ArchiveError> {
        Ok(true)
    }

    fn relocate(
        &mut self,
        volume: &VolumeId,
        Relocation { kind, from, to, stays }: Relocation<'_>,
    ) -> Result<Revision, ArchiveError> {
        let kind = match kind {
            MoveKind::Aside => "aside",
            MoveKind::Dated => "dated",
            MoveKind::Back => "back",
        };
        let request = json!({
            "volume": volume.as_str(), "kind": kind, "from": from.as_str(), "to": to.as_str(),
            "stays": stays.map(ArchivePath::as_str)
        });
        let moved = self.0.request("archive-move", request).map_err(archive_error)?;
        revision(&moved).ok_or_else(unexpected)
    }
}

impl DriveReader for RemoteArchive {
    fn list(
        &mut self,
        volume: &VolumeId,
        after: Option<&str>,
        limit: usize,
    ) -> Result<Vec<DriveEntry>, ArchiveError> {
        let request = json!({ "volume": volume.as_str(), "after": after, "limit": limit });
        let listed = self.0.request("archive-list", request).map_err(archive_error)?;
        let entry = |file: &Value| {
            let found = match file["problem"].as_str() {
                Some(why) => Err(why.to_owned()),
                None => Ok(revision(file)?),
            };
            Some(DriveEntry { path: file["path"].as_str()?.to_owned(), found })
        };
        listed.as_array().and_then(|l| l.iter().map(entry).collect()).ok_or_else(unexpected)
    }

    /// The guard has no request for a single file, so this looks it up in the list.
    fn revision(&mut self, volume: &VolumeId, path: &str) -> Result<Revision, ArchiveError> {
        let mut after: Option<String> = path.rsplit_once('/').map(|(folder, _)| folder.into());
        loop {
            let page = self.list(volume, after.as_deref(), 1000)?;
            let last = page.last().ok_or(ArchiveError::NotFound)?.path.clone();
            if let Some(file) = page.into_iter().find(|entry| entry.path == path) {
                return file.found.map_err(ArchiveError::Failed);
            }
            if last.as_str() > path {
                return Err(ArchiveError::NotFound);
            }
            after = Some(last);
        }
    }

    fn read_at(
        &mut self,
        volume: &VolumeId,
        path: &str,
        offset: u64,
        buffer: &mut [u8],
    ) -> Result<usize, ArchiveError> {
        let request = json!({
            "volume": volume.as_str(), "path": path, "offset": offset, "len": buffer.len()
        });
        let data = self.0.request("archive-read", request).map_err(archive_error)?;
        let bytes = data.as_str().and_then(from_hex).ok_or_else(unexpected)?;
        buffer.get_mut(..bytes.len()).ok_or_else(unexpected)?.copy_from_slice(&bytes);
        Ok(bytes.len())
    }
}
