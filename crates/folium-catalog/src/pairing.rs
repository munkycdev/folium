//! Which files belong to one shutter release (ADR 002).
//!
//! This is the only place that decides it. ADR 013 item 1 asks Dave whether an
//! exact match may count at once. Until then it is a suggestion, and
//! `join_exact_pairs` is the whole difference.

use crate::{Result, SqliteCatalog, failed};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, OptionalExtension, Params, params};

/// Two captures that look like one shutter release.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Suggestion {
    /// Identifies the suggestion.
    pub id: i64,
    /// The capture that would stay in the grid.
    pub lead: i64,
    /// The capture that would join it.
    pub other: i64,
}

/// Relates a file from a card to the others on that card.
pub(crate) fn relate_on_source(db: &Connection, item: i64, asset: i64, join: bool) -> Result<()> {
    let neighbours = "SELECT s.asset_id AS neighbour, s.path AS theirs, i.path AS ours
         FROM batch_items i JOIN batches t ON t.id = i.batch_id
         JOIN source_copies s ON s.source_id = t.source_id
              AND s.path > folium_stem(i.path) AND s.path < folium_stem(i.path) || '~'
         WHERE i.id = ?2";
    relate(db, neighbours, params![asset, item], join)
}

/// Relates a file found on a drive to the others in its folder.
pub(crate) fn relate_on_volume(
    db: &Connection,
    volume: &str,
    path: &str,
    asset: i64,
    join: bool,
) -> Result<()> {
    let neighbours = "SELECT asset_id AS neighbour, path AS theirs, ?3 AS ours
         FROM archive_copies WHERE volume = ?2
              AND path > folium_stem(?3) AND path < folium_stem(?3) || '~'
              AND state IN ('verified', 'found-identical')";
    relate(db, neighbours, params![asset, volume, path], join)
}

/// An exact match has one RAW and one image with the same place, folder, name
/// and known capture time, and cameras that do not contradict each other. The
/// answer to an earlier suggestion stays.
fn relate(db: &Connection, neighbours: &str, values: impl Params, join: bool) -> Result<()> {
    let found: Option<i64> = db
        .prepare_cached(&format!(
            "INSERT INTO pairings (lead_id, other_id, basis, decision)
             SELECT CASE a.kind WHEN 1 THEN a.capture_id ELSE b.capture_id END,
                    CASE a.kind WHEN 1 THEN b.capture_id ELSE a.capture_id END,
                    'same place, name and capture time', 'suggested'
             FROM ({neighbours}) n
             JOIN assets a ON a.id = ?1
             JOIN assets b ON b.id = n.neighbour
             JOIN captures x ON x.id = a.capture_id
             JOIN captures y ON y.id = b.capture_id
             WHERE folium_stem(n.theirs) = folium_stem(n.ours) AND a.kind + b.kind = 3
             AND x.captured = y.captured AND x.captured <> ''
             AND coalesce(a.camera, b.camera, '') = coalesce(b.camera, a.camera, '')
             LIMIT 1
             ON CONFLICT DO NOTHING RETURNING id"
        ))
        .and_then(|mut s| s.query_row(values, |r| r.get(0)).optional())
        .map_err(failed)?;
    match found {
        Some(pairing) if join => answer(db, pairing, true, "rule"),
        _ => Ok(()),
    }
}

/// One capture, or two. This changes what the grid shows and nothing about any
/// file, copy or verification.
fn answer(db: &Connection, pairing: i64, together: bool, by: &str) -> Result<()> {
    let decision = if together { "together" } else { "separate" };
    let captures = db
        .prepare_cached(
            "UPDATE pairings SET decision = ?2, decided_by = ?3, changed_at = unixepoch()
             WHERE id = ?1 RETURNING lead_id, other_id",
        )
        .and_then(|mut s| {
            s.query_row(params![pairing, decision, by], |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?))
            })
            .optional()
        })
        .map_err(failed)?;
    let Some((lead, other)) = captures else {
        return Err(CatalogError("no such pairing".into()));
    };
    let before: Option<i64> = db
        .prepare_cached("SELECT lead_id FROM captures WHERE id = ?1")
        .and_then(|mut s| s.query_row([other], |r| r.get(0)))
        .map_err(failed)?;
    // Refusing one pairing leaves another that is in effect alone.
    let after = if together { Some(lead) } else { before.filter(|&b| b != lead) };
    db.prepare_cached("UPDATE captures SET lead_id = ?2 WHERE id = ?1")
        .and_then(|mut s| s.execute(params![other, after]))
        .map_err(failed)?;
    // Each capture shows the kinds of the files it now holds.
    db.prepare_cached(
        "UPDATE captures AS c SET kinds =
             coalesce((SELECT max(a.kind & 1) + max(a.kind & 2) + max(a.kind & 4)
                  + max(a.kind & 8) FROM captures m JOIN assets a ON a.capture_id = m.id
                  WHERE m.id = c.id OR m.lead_id = c.id), 0)
         WHERE c.id IN (?1, ?2, ?3)",
    )
    .and_then(|mut s| s.execute(params![lead, other, before]))
    .map(drop)
    .map_err(failed)
}

impl SqliteCatalog {
    /// Lets files found from now on join at once when they match exactly.
    pub fn join_exact_pairs(&mut self, join: bool) {
        self.join_exact_pairs = join;
    }

    /// Pairings waiting for the photographer.
    pub fn suggestions(&self, limit: u32) -> Result<Vec<Suggestion>> {
        self.all(
            "SELECT id, lead_id, other_id FROM pairings
             WHERE decision = 'suggested' ORDER BY id LIMIT ?1",
            [limit],
            |r| Ok(Suggestion { id: r.get(0)?, lead: r.get(1)?, other: r.get(2)? }),
        )
    }

    /// The pairings a capture takes part in, and whether each is in effect.
    pub fn pairings_of(&self, capture: i64) -> Result<Vec<(Suggestion, Option<bool>)>> {
        self.all(
            "SELECT id, lead_id, other_id, decision FROM pairings WHERE lead_id = ?1
             UNION SELECT id, lead_id, other_id, decision FROM pairings WHERE other_id = ?1
             ORDER BY id",
            [capture],
            |r| {
                let answer = match r.get::<_, String>(3)?.as_str() {
                    "suggested" => None,
                    decision => Some(decision == "together"),
                };
                Ok((Suggestion { id: r.get(0)?, lead: r.get(1)?, other: r.get(2)? }, answer))
            },
        )
    }

    /// Records the photographer's answer. It can be changed at any time.
    pub fn answer_pairing(&mut self, pairing: i64, together: bool) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        answer(&tx, pairing, together, "photographer")?;
        tx.commit().map_err(failed)
    }

    /// Confirms every waiting suggestion up to and including `last`, so that one
    /// that arrives while the photographer decides is not swept along.
    pub fn confirm_suggestions(&mut self, last: i64) -> Result<u32> {
        let waiting: Vec<i64> = self.all(
            "SELECT id FROM pairings WHERE decision = 'suggested' AND id <= ?1",
            [last],
            |r| r.get(0),
        )?;
        let tx = self.db.transaction().map_err(failed)?;
        for &pairing in &waiting {
            answer(&tx, pairing, true, "photographer")?;
        }
        tx.commit().map_err(failed)?;
        Ok(u32::try_from(waiting.len()).unwrap_or(u32::MAX))
    }

    /// How many suggestions wait, and the last of them.
    pub fn waiting_suggestions(&self) -> Result<(u32, i64)> {
        self.db
            .prepare_cached(
                "SELECT count(*), coalesce(max(id), 0) FROM pairings WHERE decision = 'suggested'",
            )
            .and_then(|mut s| s.query_row([], |r| Ok((r.get(0)?, r.get(1)?))))
            .map_err(failed)
    }
}
