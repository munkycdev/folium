//! Exports that wait for the original (ADR 039).

use crate::{CatalogError, Result, SqliteCatalog, failed};
use folium_domain::{ContentDigest, ExportName};
use rusqlite::{Connection, OptionalExtension, params};

/// An export that is still to be made.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ExportOrder {
    /// Identifies it.
    pub id: i64,
    /// The version.
    pub edit: i64,
    /// The path of the folder that was picked.
    pub folder: String,
    /// The number of that folder on its disk. Another folder can get its name.
    pub number: u64,
    /// Whether it goes on only when somebody asks.
    pub is_paused: bool,
    /// The latest file that was begun for it, and what should be in it.
    pub begun: Option<(ExportName, ContentDigest)>,
    /// Whether nobody knows how the latest file ended, or it came out wrong.
    pub is_unsure: bool,
}

/// What can happen to an order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OrderStep<'a> {
    /// A file of this name, with this content, is made next.
    Writing(&'a ExportName, ContentDigest),
    /// A file came out wrong.
    Broken,
    /// Somebody asked for another try.
    Again,
    /// The file is there.
    Done,
    /// Somebody took it back.
    Withdrawn,
}

/// Those that are not over. The number of the folder is kept as the same 64 bits with a sign.
const OPEN: &str = "SELECT o.id, o.edit_id, o.folder, o.folder_number, coalesce(s.kind, 'again') AS kind,
         w.file, w.digest
     FROM export_orders o
     LEFT JOIN export_steps s
         ON s.id = (SELECT max(t.id) FROM export_steps t WHERE t.order_id = o.id)
     LEFT JOIN export_steps w
         ON w.id = (SELECT max(t.id) FROM export_steps t WHERE t.order_id = o.id AND t.kind = 'writing')
     WHERE coalesce(s.kind, 'again') NOT IN ('done', 'withdrawn')";

fn order(row: &rusqlite::Row<'_>) -> rusqlite::Result<ExportOrder> {
    let kind: String = row.get(4)?;
    let begun: (Option<String>, Option<String>) = (row.get(5)?, row.get(6)?);
    Ok(ExportOrder {
        id: row.get(0)?,
        edit: row.get(1)?,
        folder: row.get(2)?,
        number: row.get::<_, i64>(3)?.cast_unsigned(),
        is_paused: matches!(&*kind, "broken" | "paused"),
        is_unsure: kind != "again" && begun.0.is_some(),
        begun: begun
            .0
            .and_then(|name| ExportName::known(&name))
            .zip(begun.1.and_then(|d| d.parse().ok())),
    })
}

/// The order of a version, if one waits.
pub(crate) fn waits(db: &Connection, edit: i64) -> Result<Option<ExportOrder>> {
    db.prepare_cached(&format!("{OPEN} AND o.edit_id = ?1"))
        .and_then(|mut s| s.query_row([edit], order).optional())
        .map_err(failed)
}

/// How many recovery points this file has come out of, one after another. Only such a file has a seal.
fn copies(db: &Connection) -> Result<i64> {
    let has_seal: bool = db
        .query_row(
            "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'recovery_seal')",
            [],
            |r| r.get(0),
        )
        .map_err(failed)?;
    if !has_seal {
        return Ok(0);
    }
    db.query_row("SELECT count(*) FROM recovery_seal", [], |r| r.get(0)).map_err(failed)
}

/// After a recovery point nobody knows which of them were carried out since then. Every start asks for
/// this, because whoever restored may have been cut off before it.
pub(crate) fn pause_restored(db: &Connection) -> Result<()> {
    let copies = copies(db)?;
    if copies == 0 {
        return Ok(());
    }
    db.execute(
        &format!(
            "INSERT INTO export_steps (order_id, kind, copy)
             SELECT o.id, 'paused', ?1 FROM ({OPEN}) w JOIN export_orders o ON o.id = w.id
             WHERE o.copy < ?1 AND NOT EXISTS
                 (SELECT 1 FROM export_steps p WHERE p.order_id = o.id AND p.copy = ?1)"
        ),
        [copies],
    )
    .map(drop)
    .map_err(failed)
}

impl SqliteCatalog {
    /// All exports that wait, the oldest first.
    pub fn export_orders(&self) -> Result<Vec<ExportOrder>> {
        self.db
            .prepare_cached(&format!("{OPEN} ORDER BY o.id"))
            .and_then(|mut s| s.query_map([], order)?.collect())
            .map_err(failed)
    }

    /// The export of this version that waits, if there is one.
    pub fn export_order(&self, edit: i64) -> Result<Option<ExportOrder>> {
        waits(&self.db, edit)
    }

    /// Keeps the wish for an export. Only a version can have one, and only one at a time.
    pub fn order_export(&mut self, edit: i64, folder: &str, number: u64) -> Result<()> {
        let is_version =
            self.edit(edit)?.is_some_and(|state| state.version == edit && state.name.is_some());
        if !is_version {
            return Err(CatalogError("only a version can be exported later".into()));
        }
        let copies = copies(&self.db)?;
        let tx = self.db.transaction().map_err(failed)?;
        if waits(&tx, edit)?.is_some() {
            return Err(CatalogError("this version already waits for its export".into()));
        }
        tx.execute(
            "INSERT INTO export_orders (edit_id, folder, folder_number, copy) VALUES (?1, ?2, ?3, ?4)",
            params![edit, folder, number.cast_signed(), copies],
        )
        .map_err(failed)?;
        tx.commit().map_err(failed)
    }

    /// Notes what happened to an order that is not over.
    pub fn note_export(&mut self, order: i64, step: OrderStep<'_>) -> Result<()> {
        let (kind, file, digest) = match step {
            OrderStep::Writing(name, digest) => {
                ("writing", Some(name.as_str()), Some(digest.to_string()))
            }
            OrderStep::Broken => ("broken", None, None),
            OrderStep::Again => ("again", None, None),
            OrderStep::Done => ("done", None, None),
            OrderStep::Withdrawn => ("withdrawn", None, None),
        };
        let noted = self
            .db
            .execute(
                &format!(
                    "INSERT INTO export_steps (order_id, kind, file, digest)
                     SELECT id, ?2, ?3, ?4 FROM ({OPEN}) WHERE id = ?1"
                ),
                params![order, kind, file, digest],
            )
            .map_err(failed)?;
        if noted == 1 {
            Ok(())
        } else {
            Err(CatalogError("this export does not wait any more".into()))
        }
    }
}
