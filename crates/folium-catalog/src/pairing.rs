//! Which files belong to one shutter release (ADR 002).
//!
//! This is the only place that decides it. A RAW and an image that match exactly,
//! and match nothing else, are one photo at once (ADR 013 item 1, decided by Dave).
//! With more than two candidates the photographer is asked.

use crate::departed::{OUT_OF_VIEW, older};
use crate::{Result, SqliteCatalog, failed};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, OptionalExtension, Params, params};

/// The evidence for a RAW and an image, in the words the inspector shows.
const EXACT: &str = "same place, name and capture time";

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

/// A pairing with its answer.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pairing {
    /// The two captures.
    pub pair: Suggestion,
    /// Whether they are shown as one, or `None` while the question is open.
    pub together: Option<bool>,
    /// Whether Folium answered by itself. The photographer's answer replaces it.
    pub automatic: bool,
    /// The evidence, in words.
    pub basis: String,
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
    let found: Vec<i64> = db
        .prepare_cached(&format!(
            "INSERT INTO pairings (lead_id, other_id, basis, decision)
             SELECT DISTINCT CASE a.kind WHEN 1 THEN a.capture_id ELSE b.capture_id END,
                    CASE a.kind WHEN 1 THEN b.capture_id ELSE a.capture_id END,
                    '{EXACT}', 'suggested'
             FROM ({neighbours}) n
             JOIN assets a ON a.id = ?1
             JOIN assets b ON b.id = n.neighbour
             JOIN captures x ON x.id = a.capture_id
             JOIN captures y ON y.id = b.capture_id
             WHERE folium_stem(n.theirs) = folium_stem(n.ours) AND a.kind + b.kind = 3
             AND x.captured = y.captured AND x.captured <> ''
             AND NOT {}
             AND NOT EXISTS (SELECT 1 FROM given_dates g
                 WHERE g.capture_id IN (x.id, y.id) AND g.day IS NOT NULL)
             AND coalesce(a.camera, b.camera, '') = coalesce(b.camera, a.camera, '')
             ON CONFLICT DO NOTHING RETURNING id",
            older("b.id"),
        ))
        .and_then(|mut s| s.query_map(values, |r| r.get(0))?.collect())
        .map_err(failed)?;
    match found[..] {
        [pairing] if join && joins(db, pairing)? => answer(db, pairing, true, "rule"),
        _ => Ok(()),
    }
}

/// Whether an exact match joins without a question, as Dave decided: its image is of a type that
/// cameras write beside a RAW, and neither file has another match (ADR 013). An older version that
/// is gone is none. An edit of the RAW, such as a PSD with its name and date, is a question. What
/// was answered before counts too, because it shows that the name is not enough.
fn joins(db: &Connection, pairing: i64) -> Result<bool> {
    let image: Option<String> = db
        .prepare_cached(&format!(
            "SELECT a.name FROM pairings p JOIN assets a ON a.capture_id = p.other_id AND a.kind = 2
             WHERE p.id = ?1 AND NOT EXISTS (SELECT 1 FROM pairings q WHERE q.id <> p.id
                 AND q.basis = '{EXACT}'
                 AND (q.decision = 'separate' OR NOT EXISTS (SELECT 1 FROM assets o
                     WHERE o.capture_id IN (q.lead_id, q.other_id) AND {}))
                 AND (q.lead_id = p.lead_id OR q.other_id = p.other_id))",
            older("o.id"),
        ))
        .and_then(|mut s| s.query_row([pairing], |r| r.get(0)).optional())
        .map_err(failed)?;
    Ok(image.is_some_and(|name| {
        let ending = name.rsplit_once('.').map_or("", |(_, e)| e).to_ascii_lowercase();
        ["jpg", "jpeg", "jpe", "heic", "heif", "hif"].contains(&ending.as_str())
    }))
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
            s.query_row(params![pairing, decision, by], |r| Ok([r.get(0)?, r.get(1)?])).optional()
        })
        .map_err(failed)?;
    let Some([lead, other]) = captures else {
        return Err(CatalogError("no such pairing".into()));
    };
    // Both groups are settled before either is counted, because a member can
    // leave one for the other.
    let leads = [regroup(db, lead)?, regroup(db, other)?];
    leads.into_iter().try_for_each(|lead| {
        count_kinds(db, lead)?;
        crate::marks::show_marks(db, lead)
    })
}

/// Rebuilds the group around a capture from the pairings in effect. A RAW leads
/// before an image, and an image before a video. A group is always one level
/// deep, so every file can be reached from the capture in the grid. Returns the
/// lead.
fn regroup(db: &Connection, capture: i64) -> Result<i64> {
    let group: Vec<i64> = db
        .prepare_cached(
            "WITH RECURSIVE joined(id) AS (
                 SELECT ?1
                 UNION SELECT p.other_id FROM joined j JOIN pairings p ON p.lead_id = j.id
                     WHERE p.decision = 'together'
                 UNION SELECT p.lead_id FROM joined j JOIN pairings p ON p.other_id = j.id
                     WHERE p.decision = 'together')
             SELECT j.id FROM joined j
             ORDER BY (SELECT min(a.kind) FROM assets a WHERE a.capture_id = j.id), j.id",
        )
        .and_then(|mut s| s.query_map([capture], |r| r.get(0))?.collect())
        .map_err(failed)?;
    let lead = group[0];
    for &member in &group {
        db.prepare_cached("UPDATE captures SET lead_id = ?2 WHERE id = ?1")
            .and_then(|mut s| s.execute(params![member, (member != lead).then_some(lead)]))
            .map_err(failed)?;
    }
    Ok(lead)
}

/// A pairing that waits for an answer. Nothing is asked about a photo that is out of view (ADR 022).
fn waiting() -> String {
    format!(
        "decision = 'suggested' AND lead_id NOT IN {OUT_OF_VIEW} AND other_id NOT IN {OUT_OF_VIEW}"
    )
}

/// The grid shows the kinds of all the files a capture holds, without those that are gone.
fn count_kinds(db: &Connection, lead: i64) -> Result<()> {
    db.prepare_cached(
        "UPDATE captures AS c SET kinds =
             coalesce((SELECT max(a.kind & 1) + max(a.kind & 2) + max(a.kind & 4)
                  + max(a.kind & 8) + max(a.kind & 16) FROM captures m JOIN assets a ON a.capture_id = m.id
                  WHERE (m.id = c.id OR m.lead_id = c.id)
                  AND (a.departed IS NULL OR c.departed IS NOT NULL)), 0)
         WHERE c.id = ?1",
    )
    .and_then(|mut s| s.execute([lead]))
    .map(drop)
    .map_err(failed)
}

/// Joins a still and a motion on evidence that needs no question. A refusal by the
/// photographer stays in effect.
fn join(db: &Connection, one: i64, two: i64, basis: &str) -> Result<()> {
    let found: Option<i64> = db
        .prepare_cached(
            "INSERT INTO pairings (lead_id, other_id, basis, decision)
             SELECT a.capture_id, b.capture_id, ?3, 'suggested'
             FROM assets a JOIN assets b
             WHERE a.id IN (?1, ?2) AND b.id IN (?1, ?2) AND a.kind IN (1, 2) AND b.kind = 4
             ON CONFLICT DO NOTHING RETURNING id",
        )
        .and_then(|mut s| s.query_row(params![one, two, basis], |r| r.get(0)).optional())
        .map_err(failed)?;
    found.map_or(Ok(()), |pairing| answer(db, pairing, true, "rule"))
}

/// Joins two files because their source says that they belong together.
pub(crate) fn join_companions(db: &Connection, one: i64, two: i64) -> Result<()> {
    join(db, one, two, "linked by the source")
}

/// Joins a file to the others that carry the same Live Photo identifier.
pub(crate) fn join_live_photo(db: &Connection, asset: i64) -> Result<()> {
    let others: Vec<i64> = db
        .prepare_cached(
            "SELECT b.id FROM assets a JOIN assets b ON b.live_photo = a.live_photo
             WHERE a.id = ?1 AND b.id <> a.id",
        )
        .and_then(|mut s| s.query_map([asset], |r| r.get(0))?.collect())
        .map_err(failed)?;
    others.into_iter().try_for_each(|other| join(db, asset, other, "same Live Photo identifier"))
}

impl SqliteCatalog {
    /// Whether files found from now on join at once when they match exactly. They
    /// do, unless this says otherwise.
    pub fn join_exact_pairs(&mut self, join: bool) {
        self.join_exact_pairs = join;
    }

    /// Pairings waiting for the photographer.
    pub fn suggestions(&self, limit: u32) -> Result<Vec<Suggestion>> {
        self.all(
            &format!(
                "SELECT id, lead_id, other_id FROM pairings
                 WHERE {} ORDER BY id LIMIT ?1",
                waiting()
            ),
            [limit],
            |r| Ok(Suggestion { id: r.get(0)?, lead: r.get(1)?, other: r.get(2)? }),
        )
    }

    /// The pairings a capture takes part in.
    pub fn pairings_of(&self, capture: i64) -> Result<Vec<Pairing>> {
        let columns = "id, lead_id, other_id, decision, decided_by, basis";
        self.all(
            &format!(
                "SELECT {columns} FROM pairings WHERE lead_id = ?1
                 UNION SELECT {columns} FROM pairings WHERE other_id = ?1 ORDER BY id"
            ),
            [capture],
            |r| {
                let together = match r.get::<_, String>(3)?.as_str() {
                    "suggested" => None,
                    decision => Some(decision == "together"),
                };
                Ok(Pairing {
                    pair: Suggestion { id: r.get(0)?, lead: r.get(1)?, other: r.get(2)? },
                    together,
                    automatic: together.is_some() && r.get::<_, String>(4)? == "rule",
                    basis: r.get(5)?,
                })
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
            &format!("SELECT id FROM pairings WHERE {} AND id <= ?1", waiting()),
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
            .prepare_cached(&format!(
                "SELECT count(*), coalesce(max(id), 0) FROM pairings WHERE {}",
                waiting()
            ))
            .and_then(|mut s| s.query_row([], |r| Ok((r.get(0)?, r.get(1)?))))
            .map_err(failed)
    }
}
