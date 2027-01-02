//! What was painted on a photo in Edit (ADR 036). A state names its strokes, and each is stored once.

use crate::{Result, SqliteCatalog, failed};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, params};

/// A stroke of the brush.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Stroke {
    /// A random number, by which the states name it.
    pub id: i64,
    /// Half its width, in hundred-thousandths of the width of the photo.
    pub radius: i32,
    /// How much of it is soft, 0 to 100.
    pub softness: i32,
    /// How much it paints, 1 to 100.
    pub strength: i32,
    /// Whether it takes away instead of adding.
    pub takes_away: bool,
    /// Right, down, right, down and so on, up to 500 points.
    pub points: Vec<i32>,
}

fn text(points: &[i32]) -> String {
    let numbers: Vec<String> = points.iter().map(i32::to_string).collect();
    format!("[{}]", numbers.join(","))
}

/// Adds these strokes of a file. One that is there already has to be exactly the same.
pub(crate) fn keep(db: &Connection, asset: i64, strokes: &[Stroke]) -> Result<()> {
    for s in strokes {
        let points = text(&s.points);
        let row = params![s.id, asset, s.radius, s.softness, s.strength, s.takes_away, points];
        db.execute(
            "INSERT INTO strokes (id, asset_id, radius, softness, strength, takes_away, points)
             SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7
             WHERE NOT EXISTS (SELECT 1 FROM strokes WHERE id = ?1)",
            row,
        )
        .map_err(failed)?;
        let is_kept: bool = db
            .query_row(
                "SELECT EXISTS (SELECT 1 FROM strokes WHERE (id, asset_id, radius, softness,
                     strength, takes_away, points) = (?1, ?2, ?3, ?4, ?5, ?6, ?7))",
                row,
                |r| r.get(0),
            )
            .map_err(failed)?;
        if !is_kept {
            return Err(CatalogError("another stroke has this number".into()));
        }
    }
    Ok(())
}

/// A state names only strokes of its own file that are stored, or it could not be drawn again.
pub(crate) fn are_there(db: &Connection, asset: i64, adjustments: &str) -> Result<()> {
    let missing: bool = db
        .query_row(
            "SELECT json_valid(?1) AND EXISTS (
                 SELECT 1 FROM json_each(iif(json_valid(?1), ?1, '{}'), '$.masks') m,
                     json_each(m.value, '$.strokes') s
                 WHERE NOT EXISTS (SELECT 1 FROM strokes WHERE id = s.value AND asset_id = ?2))",
            params![adjustments, asset],
            |r| r.get(0),
        )
        .map_err(failed)?;
    if missing { Err(CatalogError("a stroke of this edit is not stored".into())) } else { Ok(()) }
}

impl SqliteCatalog {
    /// Everything that was ever painted on a file, because *Undo* and versions can lead to all of it.
    pub fn strokes(&self, asset: i64) -> Result<Vec<Stroke>> {
        self.db
            .prepare_cached(
                "SELECT s.id, s.radius, s.softness, s.strength, s.takes_away, p.value
                 FROM strokes s, json_each(s.points) p WHERE s.asset_id = ?1
                 ORDER BY s.rowid, p.key",
            )
            .and_then(|mut query| {
                let mut strokes: Vec<Stroke> = Vec::new();
                let mut rows = query.query([asset])?;
                while let Some(row) = rows.next()? {
                    let id = row.get(0)?;
                    if strokes.last().is_none_or(|s| s.id != id) {
                        strokes.push(Stroke {
                            id,
                            radius: row.get(1)?,
                            softness: row.get(2)?,
                            strength: row.get(3)?,
                            takes_away: row.get(4)?,
                            points: Vec::new(),
                        });
                    }
                    if let Some(stroke) = strokes.last_mut() {
                        stroke.points.push(row.get(5)?);
                    }
                }
                Ok(strokes)
            })
            .map_err(failed)
    }
}
