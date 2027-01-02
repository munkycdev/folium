//! What was done to a photo in Folium (ADR 023). It never touches a file.
//!
//! Every state is kept, and rows are only added. An edit belongs to one file and not to the photo,
//! so that nothing is lost when a RAW and a JPEG are paired or parted.

use crate::strokes::{self, Stroke};
use crate::{Result, SqliteCatalog, departed, failed};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, OptionalExtension, Row, params};

/// What to store as the next state of a file.
#[derive(Clone, Copy, Debug)]
pub struct NewEdit<'a> {
    /// The version of Folium's own values.
    pub format: u32,
    /// Folium's own values.
    pub adjustments: &'a str,
    /// The words of the engine, as it wrote them.
    pub instructions: &'a str,
    /// The release of the engine.
    pub release: &'a str,
    /// Whether nothing is set.
    pub is_plain: bool,
    /// What was painted since the last state.
    pub strokes: &'a [Stroke],
}

/// A stored state.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Edit {
    /// Catalog identifier.
    pub id: i64,
    /// The file that it belongs to.
    pub asset: i64,
    /// The photo of that file.
    pub photo: i64,
    /// The version of Folium's own values.
    pub format: u32,
    /// Folium's own values.
    pub adjustments: String,
    /// The words of the engine.
    pub instructions: String,
    /// The release of the engine.
    pub release: String,
    /// Whether nothing is set.
    pub is_plain: bool,
    /// The version that was opened here. The number of the state itself if it is none.
    pub version: i64,
    /// When it was stored, in seconds since 1970.
    pub made: i64,
    /// Its name, if it is a version.
    pub name: Option<String>,
}

/// Where the work on a file stands.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Draft {
    /// The state, or nothing for the original.
    pub edit: Option<Edit>,
    /// Whether there is a step to go back.
    pub can_undo: bool,
    /// Whether there is a step to go forward.
    pub can_redo: bool,
}

const EDIT: &str = "SELECT e.id, e.asset_id, e.format, e.adjustments, e.instructions, e.release,
     e.made_at, (SELECT v.name FROM versions v WHERE v.edit_id = coalesce(e.same_as, e.id)
         ORDER BY v.id DESC LIMIT 1) AS name, e.plain, coalesce(e.same_as, e.id),
     (SELECT a.photo_id FROM assets a WHERE a.id = e.asset_id) FROM edits e";

fn edit(row: &Row<'_>) -> rusqlite::Result<Edit> {
    Ok(Edit {
        id: row.get(0)?,
        asset: row.get(1)?,
        format: row.get(2)?,
        adjustments: row.get(3)?,
        instructions: row.get(4)?,
        release: row.get(5)?,
        made: row.get(6)?,
        name: row.get(7)?,
        is_plain: row.get(8)?,
        version: row.get(9)?,
        photo: row.get(10)?,
    })
}

/// The state where the work on a file stands and the end of its branch. Nothing if it never began.
fn stands(db: &Connection, asset: i64) -> Result<Option<(Option<i64>, i64)>> {
    db.prepare_cached(
        "SELECT edit_id, tip_id FROM drafts WHERE asset_id = ?1 ORDER BY id DESC LIMIT 1",
    )
    .and_then(|mut s| s.query_row([asset], |r| Ok((r.get(0)?, r.get(1)?))).optional())
    .map_err(failed)
}

fn step(db: &Connection, asset: i64, to: Option<i64>, tip: i64) -> Result<()> {
    db.execute(
        "INSERT INTO drafts (asset_id, edit_id, tip_id) VALUES (?1, ?2, ?3)",
        params![asset, to, tip],
    )
    .map(drop)
    .map_err(failed)
}

/// Adds a state with the values of another one and what came before it. `is_same` says that
/// it is that version.
fn repeat(
    db: &Connection,
    asset: i64,
    edit: i64,
    parent: Option<i64>,
    is_same: bool,
) -> Result<i64> {
    let added = db
        .execute(
            "INSERT INTO edits (asset_id, parent_id, format, adjustments, instructions, release,
                 plain, same_as)
             SELECT ?1, ?2, format, adjustments, instructions, release, plain,
                 CASE WHEN ?4 THEN coalesce(same_as, id) END FROM edits
             WHERE id = ?3 AND asset_id = ?1",
            params![asset, parent, edit, is_same],
        )
        .map_err(failed)?;
    if added == 0 {
        return Err(CatalogError("there is no such edit of this file".into()));
    }
    Ok(db.last_insert_rowid())
}

fn named(name: &str) -> Result<&str> {
    let name = name.trim();
    if name.is_empty() { Err(CatalogError("a version needs a name".into())) } else { Ok(name) }
}

/// The photo `c` has a file whose work does not stand at the original, or shows an edit.
pub(crate) fn edited() -> String {
    format!(
        "({} IS NOT NULL OR EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id
             AND EXISTS (SELECT 1 FROM edits e WHERE NOT e.plain AND e.id =
                 (SELECT d.edit_id FROM drafts d WHERE d.asset_id = a.id ORDER BY d.id DESC LIMIT 1))))",
        shows()
    )
}

/// The one answer to which picture shows the photo `c`: the number of a state, or nothing for the
/// original. The latest choice among its files counts. One for a file that was deleted still does,
/// because the finished picture is there, but not one for a file that its source has replaced by
/// a newer version, unless nothing else is left of the photo.
pub(crate) fn shows() -> String {
    format!(
        "(SELECT p.edit_id FROM assets a JOIN preferences p ON p.asset_id = a.id
          WHERE a.photo_id = c.id AND (a.departed IS NULL OR c.departed IS NOT NULL OR NOT {})
          ORDER BY p.id DESC LIMIT 1)",
        departed::older("a.id")
    )
}

impl SqliteCatalog {
    /// Adds rows that no view shows, so that no slider makes the window ask again. Only the first
    /// and the last step of an edit are news, because the grid marks photos that are edited.
    fn work_on<T>(&mut self, asset: i64, work: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        let before = self.db.total_changes();
        let tx = self.db.transaction().map_err(failed)?;
        let is_edited = |tx: &Connection| {
            let Some((Some(at), _)) = stands(tx, asset)? else { return Ok(false) };
            tx.query_row("SELECT NOT plain FROM edits WHERE id = ?1", [at], |r| r.get(0))
                .map_err(failed)
        };
        let was_edited: bool = is_edited(&tx)?;
        let done = work(&tx)?;
        let is_news = is_edited(&tx)? != was_edited;
        tx.commit().map_err(failed)?;
        if !is_news {
            self.thumbnail_changes += self.db.total_changes() - before;
        }
        Ok(done)
    }

    /// Stores the next state of a file, together with the step to it.
    pub fn store_edit(&mut self, asset: i64, new: NewEdit<'_>) -> Result<i64> {
        self.work_on(asset, |tx| {
            strokes::keep(tx, asset, new.strokes)?;
            strokes::are_there(tx, asset, new.adjustments)?;
            let parent = stands(tx, asset)?.and_then(|(edit, _)| edit);
            tx.execute(
                "INSERT INTO edits
                     (asset_id, parent_id, format, adjustments, instructions, release, plain)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    asset,
                    parent,
                    new.format,
                    new.adjustments,
                    new.instructions,
                    new.release,
                    new.is_plain
                ],
            )
            .map_err(failed)?;
            let id = tx.last_insert_rowid();
            step(tx, asset, Some(id), id)?;
            Ok(id)
        })
    }

    /// Where the work on a file stands.
    pub fn draft(&self, asset: i64) -> Result<Draft> {
        let Some((at, tip)) = stands(&self.db, asset)? else { return Ok(Draft::default()) };
        let edit = at.map(|id| self.edit(id)).transpose()?.flatten();
        Ok(Draft { can_undo: at.is_some(), can_redo: at != Some(tip), edit })
    }

    /// A stored state.
    pub fn edit(&self, id: i64) -> Result<Option<Edit>> {
        self.db
            .prepare_cached(&format!("{EDIT} WHERE e.id = ?1"))
            .and_then(|mut s| s.query_row([id], edit).optional())
            .map_err(failed)
    }

    /// Goes to the state before. Before the first one is the original.
    pub fn undo_edit(&mut self, asset: i64) -> Result<Draft> {
        self.work_on(asset, |tx| {
            let Some((Some(at), tip)) = stands(tx, asset)? else { return Ok(()) };
            let before = tx
                .query_row("SELECT parent_id FROM edits WHERE id = ?1", [at], |r| r.get(0))
                .map_err(failed)?;
            step(tx, asset, before, tip)
        })?;
        self.draft(asset)
    }

    /// Goes one state forward, toward the end of the branch.
    pub fn redo_edit(&mut self, asset: i64) -> Result<Draft> {
        self.work_on(asset, |tx| {
            let Some((at, tip)) = stands(tx, asset)? else { return Ok(()) };
            let next: Option<i64> = tx
                .query_row(
                    "WITH RECURSIVE back (id, parent) AS (
                         SELECT id, parent_id FROM edits WHERE id = ?1 AND id IS NOT ?2
                         UNION ALL SELECT e.id, e.parent_id FROM back JOIN edits e ON e.id = back.parent
                         WHERE back.parent IS NOT ?2)
                     SELECT id FROM back WHERE parent IS ?2",
                    params![tip, at],
                    |r| r.get(0),
                )
                .optional()
                .map_err(failed)?;
            next.map_or(Ok(()), |next| step(tx, asset, Some(next), tip))
        })?;
        self.draft(asset)
    }

    /// Opens a stored state, such as a version. That is a step of its own, so *Undo* leads back to
    /// the work that was on the page before.
    pub fn open_edit(&mut self, asset: i64, edit: i64) -> Result<Draft> {
        self.work_on(asset, |tx| {
            let at = stands(tx, asset)?.and_then(|(at, _)| at);
            let id = repeat(tx, asset, edit, at, true)?;
            step(tx, asset, Some(id), id)
        })?;
        self.draft(asset)
    }

    /// Makes the state on the page a version. If it is one already, there are two of them then. The
    /// work stays where it is, with *Undo* and *Redo*.
    pub fn save_version(&mut self, asset: i64, name: &str) -> Result<i64> {
        let Some(now) = self.draft(asset)?.edit else {
            return Err(CatalogError("there is no edit to save".into()));
        };
        let name = named(name)?;
        let edit = if now.name.is_some() {
            self.work_on(asset, |tx| repeat(tx, asset, now.id, Some(now.id), false))?
        } else {
            now.version
        };
        self.name_version(edit, name)?;
        Ok(edit)
    }

    /// Gives a version another name, or a state its first one.
    pub fn name_version(&mut self, edit: i64, name: &str) -> Result<()> {
        self.run(
            "INSERT INTO versions (edit_id, name)
             VALUES (coalesce((SELECT same_as FROM edits WHERE id = ?1), ?1), ?2)",
            params![edit, named(name)?],
        )
        .map(drop)
    }

    /// Takes a version off the list. The state stays, and can get a name again.
    pub fn put_version_away(&mut self, edit: i64) -> Result<()> {
        if crate::orders::waits(&self.db, edit)?.is_some() {
            return Err(CatalogError("this version waits for its export".into()));
        }
        self.run(
            "INSERT INTO versions (edit_id)
             VALUES (coalesce((SELECT same_as FROM edits WHERE id = ?1), ?1))",
            [edit],
        )
        .map(drop)
    }

    /// The versions of a file, the oldest first.
    pub fn versions(&self, asset: i64) -> Result<Vec<Edit>> {
        self.db
            .prepare_cached(&format!(
                "SELECT * FROM ({EDIT} WHERE e.asset_id = ?1 AND e.same_as IS NULL)
                 WHERE name IS NOT NULL ORDER BY id"
            ))
            .and_then(|mut s| s.query_map([asset], edit)?.collect())
            .map_err(failed)
    }

    /// Chooses what the Catalog shows for a file: a state, or the original.
    pub fn prefer(&mut self, asset: i64, edit: Option<i64>) -> Result<()> {
        self.run(
            "INSERT INTO preferences (asset_id, edit_id)
             VALUES (?1, coalesce((SELECT same_as FROM edits WHERE id = ?2), ?2))",
            params![asset, edit],
        )
        .map(drop)
    }

    /// The state that the Catalog shows for a photo, or nothing for the original.
    pub fn preferred(&self, capture: i64) -> Result<Option<Edit>> {
        let chosen: Option<Option<i64>> = self
            .db
            .prepare_cached(&format!(
                "SELECT {} FROM captures c
                 WHERE c.id = (SELECT coalesce(lead_id, id) FROM captures WHERE id = ?1)",
                shows()
            ))
            .and_then(|mut s| s.query_row([capture], |r| r.get(0)).optional())
            .map_err(failed)?;
        chosen.flatten().map(|id| self.edit(id)).transpose().map(Option::flatten)
    }
}
