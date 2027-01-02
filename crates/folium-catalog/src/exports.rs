//! What the catalog knows about a finished edit that is to leave Folium (ADR 026). Nothing is stored
//! about it, but for one that waits (`orders.rs`).

use crate::{Finished, Result, SqliteCatalog, failed};
use folium_domain::Described;
use rusqlite::OptionalExtension;

/// A state of a photo, ready to become a file of its own.
pub struct Exportable {
    /// The name of the file that was edited.
    pub photo: String,
    /// The name of the version. Empty if it has none.
    pub version: String,
    /// What the new file may say about the photo.
    pub described: Described,
    /// Pixels and bytes of the latest finished picture, if there is one.
    pub size: Option<((u32, u32), u64)>,
    /// Where the finished pictures are.
    pub finished: Finished,
}

impl SqliteCatalog {
    /// A state with everything that an export of it needs. Nothing if there is no such state.
    pub fn exportable(&self, edit: i64) -> Result<Option<Exportable>> {
        let Some(state) = self.edit(edit)? else { return Ok(None) };
        let size = self
            .db
            .prepare_cached(
                "SELECT width, height, size FROM renditions WHERE edit_id = ?1
                 ORDER BY id DESC LIMIT 1",
            )
            .and_then(|mut s| {
                s.query_row([state.version], |r| Ok(((r.get(0)?, r.get(1)?), r.get(2)?))).optional()
            })
            .map_err(failed)?;
        let finished = self.finished(state.version)?;
        self.db
            .prepare_cached(
                "SELECT coalesce(a.name, ''), a.camera, a.lens, a.exposure, a.aperture, a.iso,
                     a.focal_length, c.captured
                 FROM assets a JOIN captures c ON c.id = a.photo_id WHERE a.id = ?1",
            )
            .and_then(|mut s| {
                s.query_row([state.asset], |r| {
                    Ok(Exportable {
                        photo: r.get(0)?,
                        version: state.name.clone().unwrap_or_default(),
                        described: Described {
                            camera: r.get(1)?,
                            lens: r.get(2)?,
                            exposure: r.get(3)?,
                            aperture: r.get(4)?,
                            iso: r.get(5)?,
                            focal_length: r.get(6)?,
                            // A day alone, which somebody typed, is no moment.
                            captured: r.get::<_, String>(7)?.parse().ok(),
                        },
                        size,
                        finished,
                    })
                })
            })
            .map(Some)
            .map_err(failed)
    }
}
