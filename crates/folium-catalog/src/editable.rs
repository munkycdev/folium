//! The files of a photo that can be developed (ADR 023), and where their bytes are now.

use crate::{Result, SqliteCatalog, ThumbnailJob};
use folium_domain::VolumeId;
use rusqlite::params;

/// A file of a photo that can be edited.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EditableFile {
    /// The file.
    pub asset: i64,
    /// Its name.
    pub name: String,
    /// Whether it is a RAW file.
    pub is_raw: bool,
    /// Whether it is edited now.
    pub has_edits: bool,
    /// The SHA-256 of its content. Nothing else may be edited in its name.
    pub sha256: String,
    /// Its verified copy on the volume, if there is one.
    pub archived: Option<ThumbnailJob>,
    /// The card that has it, while its import is approved.
    pub on_card: Option<ThumbnailJob>,
}

impl SqliteCatalog {
    /// The files of a photo that can be edited. The one that was edited last comes first, and
    /// among those that are not edited the RAW file.
    pub fn editable_files(
        &self,
        volume: &VolumeId,
        batches: &[i64],
        photo: i64,
    ) -> Result<Vec<EditableFile>> {
        let files = self.all(
            "SELECT a.id, coalesce(a.name, ''), a.kind = 1,
                 (SELECT max(d.id) FROM drafts d WHERE d.asset_id = a.id
                      AND EXISTS (SELECT 1 FROM edits e WHERE NOT e.plain AND e.id =
                          (SELECT l.edit_id FROM drafts l WHERE l.asset_id = a.id
                           ORDER BY l.id DESC LIMIT 1))) AS step, a.size,
                 (SELECT k.path FROM archive_copies k WHERE k.asset_id = a.id AND k.volume = ?2
                      AND k.state IN ('verified', 'found-identical', 'aside') LIMIT 1), a.sha256
             FROM assets a WHERE a.photo_id = ?1 AND a.kind IN (1, 2)
             ORDER BY step DESC NULLS LAST, a.kind, a.id",
            params![photo, volume.as_str()],
            |r| {
                let (asset, size) = (r.get(0)?, r.get(4)?);
                Ok(EditableFile {
                    asset,
                    name: r.get(1)?,
                    is_raw: r.get(2)?,
                    has_edits: r.get::<_, Option<i64>>(3)?.is_some(),
                    sha256: r.get(6)?,
                    archived: r.get::<_, Option<String>>(5)?.map(|path| ThumbnailJob {
                        asset,
                        path,
                        is_video: false,
                        part: 0..size,
                        card: None,
                    }),
                    on_card: None,
                })
            },
        )?;
        files
            .into_iter()
            .map(|file| {
                Ok(EditableFile { on_card: self.whole_on_card(batches, file.asset)?, ..file })
            })
            .collect()
    }
}
