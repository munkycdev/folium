//! Stars, flags, keywords, the Lightbox and pinned views. They belong to captures
//! and live in the catalog only, so no file is ever changed for them.

use crate::departed::OUT_OF_VIEW;
use crate::{Result, SqliteCatalog, failed};
use folium_domain::VolumeId;
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, params};
use std::collections::BTreeSet;

/// A change to what is said about photos.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mark {
    /// 0 to 5 stars. 0 means unrated.
    Rating(u8),
    /// Whether it is a pick, or the opposite.
    Judged(Verdict),
    /// Whether it is in the Lightbox.
    Gathered(bool),
}

/// What the photographer thinks of a photo while sorting. It is never both.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Verdict {
    /// Nothing yet.
    #[default]
    None,
    /// A flag.
    Pick,
    /// Not wanted among the good ones. The photo stays wherever it is.
    Reject,
}

/// How many photos each place in the sidebar holds.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Tally {
    /// All of them.
    pub photos: u64,
    /// Those with a flag.
    pub flagged: u64,
    /// Those that were rejected.
    pub rejected: u64,
    /// Those without a star.
    pub unrated: u64,
    /// Those with a video.
    pub videos: u64,
    /// Those with a RAW file.
    pub raw: u64,
    /// Those in the Lightbox.
    pub gathered: u64,
    /// Those with a verified copy on the archive.
    pub archived: u64,
    /// Those that each source has now: identity, label and count.
    pub sources: Vec<(String, String, u64)>,
}

/// What several photos have in common, and what they add up to.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Together {
    /// How many there are.
    pub photos: u64,
    /// Those with a video.
    pub videos: u64,
    /// Their files.
    pub files: u64,
    /// The files with a verified copy on the archive.
    pub verified: u64,
    /// Whether each has a flag.
    pub flagged: bool,
    /// Whether each was rejected.
    pub rejected: bool,
    /// How many have a flag.
    pub picks: u64,
    /// How many were rejected.
    pub rejects: u64,
    /// Whether each is in the Lightbox.
    pub gathered: bool,
    /// Their stars, if all have the same.
    pub rating: Option<u8>,
    /// The keywords that any of them has, in alphabetical order.
    pub keywords: Vec<String>,
}

/// A saved view.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pin {
    /// Identifies it.
    pub id: i64,
    /// What it is called.
    pub name: String,
    /// The view, in the words of the app.
    pub view: String,
}

/// Shows on a lead what its companions are marked with too. Joining two files must
/// not hide a star or a flag that one of them had, so a flag outweighs a rejection.
pub(crate) fn show_marks(db: &Connection, lead: i64) -> Result<()> {
    db.prepare_cached(
        "UPDATE captures AS c SET (rating, flagged, rejected, gathered) =
             (SELECT coalesce(max(k.rating), 0), coalesce(max(k.flagged), 0),
                  coalesce(max(k.rejected) AND NOT max(k.flagged), 0),
                  coalesce(max(k.gathered), 0)
              FROM captures m JOIN marks k ON k.capture_id = m.id
              WHERE m.id = c.id OR m.lead_id = c.id)
         WHERE c.id = ?1",
    )
    .and_then(|mut s| s.execute([lead]))
    .map(drop)
    .map_err(failed)
}

/// The capture that the grid shows for this one.
fn lead(db: &Connection, capture: i64) -> Result<i64> {
    db.prepare_cached("SELECT coalesce(lead_id, id) FROM captures WHERE id = ?1")
        .and_then(|mut s| s.query_row([capture], |r| r.get(0)))
        .map_err(failed)
}

/// Writes a mark next to a capture, as of a time or of now. Nothing is shown by that yet.
fn write(db: &Connection, capture: i64, mark: Mark, at: Option<i64>) -> Result<()> {
    let said_at = match mark {
        Mark::Rating(_) => "rated_at",
        Mark::Judged(_) => "judged_at",
        Mark::Gathered(_) => "gathered_at",
    };
    let columns: &[(&str, u8)] = match mark {
        Mark::Rating(stars) if stars > 5 => {
            return Err(CatalogError("a rating has at most five stars".into()));
        }
        Mark::Rating(stars) => &[("rating", stars)],
        Mark::Judged(verdict) => &[
            ("flagged", (verdict == Verdict::Pick) as u8),
            ("rejected", (verdict == Verdict::Reject) as u8),
        ],
        Mark::Gathered(yes) => &[("gathered", yes as u8)],
    };
    for (column, value) in columns {
        db.prepare_cached(&format!(
            "INSERT INTO marks (capture_id, {column}, {said_at})
             VALUES (?1, ?2, coalesce(?3, unixepoch()))
             ON CONFLICT (capture_id) DO UPDATE SET {column} = excluded.{column},
                 {said_at} = excluded.{said_at}, changed_at = unixepoch()"
        ))
        .and_then(|mut s| s.execute(params![capture, value, at]))
        .map_err(failed)?;
    }
    Ok(())
}

/// What a photo shows, and when each of it was said.
fn said(db: &Connection, photo: i64) -> Result<[(Mark, Option<i64>); 3]> {
    db.prepare_cached(
        "SELECT c.rating, c.flagged, c.rejected, c.gathered,
             max(k.rated_at), max(k.judged_at), max(k.gathered_at)
         FROM captures c JOIN captures m ON m.id = c.id OR m.lead_id = c.id
         LEFT JOIN marks k ON k.capture_id = m.id WHERE c.id = ?1",
    )
    .and_then(|mut s| {
        s.query_row([photo], |r| {
            let verdict = match (r.get(1)?, r.get(2)?) {
                (true, _) => Verdict::Pick,
                (_, true) => Verdict::Reject,
                _ => Verdict::None,
            };
            Ok([
                (Mark::Rating(r.get(0)?), r.get(4)?),
                (Mark::Judged(verdict), r.get(5)?),
                (Mark::Gathered(r.get(3)?), r.get(6)?),
            ])
        })
    })
    .map_err(failed)
}

/// Gives a photo what was said about another one up to a time, if there is one, unless something was said about it
/// since. The other keeps its own. Doing it again changes nothing.
pub(crate) fn hand_on(db: &Connection, from: i64, to: i64, until: Option<i64>) -> Result<()> {
    for ((mark, at), (_, since)) in said(db, from)?.into_iter().zip(said(db, to)?) {
        if at > since && (until.is_none() || at <= until) {
            for member in members(db, to)? {
                write(db, member, mark, at)?;
            }
        }
    }
    show_marks(db, to)?;
    // A keyword that was taken off is a word too.
    db.prepare_cached(
        "INSERT INTO capture_keywords (capture_id, keyword_id, present, changed_at)
         SELECT t.id, h.keyword_id, max(h.present), max(h.changed_at)
         FROM captures f JOIN capture_keywords h ON h.capture_id = f.id
         CROSS JOIN captures t
         WHERE (f.id = ?1 OR f.lead_id = ?1) AND (t.id = ?2 OR t.lead_id = ?2)
         GROUP BY t.id, h.keyword_id
         HAVING (?3 IS NULL OR max(h.changed_at) <= ?3) AND max(h.changed_at) > coalesce((SELECT max(o.changed_at) FROM captures u
             JOIN capture_keywords o ON o.capture_id = u.id AND o.keyword_id = h.keyword_id
             WHERE u.id = ?2 OR u.lead_id = ?2), 0)
         ON CONFLICT (capture_id, keyword_id) DO UPDATE
         SET present = excluded.present, changed_at = excluded.changed_at",
    )
    .and_then(|mut s| s.execute(params![from, to, until]))
    .map(drop)
    .map_err(failed)
}

/// A photo's captures: itself and its companions.
fn members(db: &Connection, photo: i64) -> Result<Vec<i64>> {
    db.prepare_cached("SELECT id FROM captures WHERE id = ?1 OR lead_id = ?1")
        .and_then(|mut s| s.query_map([photo], |r| r.get(0))?.collect())
        .map_err(failed)
}

/// Does what `set_keyword` does, as part of something larger.
pub(crate) fn put_keyword(
    db: &Connection,
    captures: &[i64],
    name: &str,
    on: bool,
) -> Result<Vec<i64>> {
    let name = name.trim();
    if name.is_empty() {
        return Err(CatalogError("a keyword needs a name".into()));
    }
    db.execute("INSERT INTO keywords (name) VALUES (?1) ON CONFLICT DO NOTHING", [name])
        .map_err(failed)?;
    let mut changed = Vec::new();
    for &capture in captures {
        let capture = lead(db, capture)?;
        let rows = db
            .prepare_cached(
                "INSERT INTO capture_keywords (capture_id, keyword_id, present)
                 SELECT c.id, k.id, ?3 FROM captures c JOIN keywords k ON k.name = ?2
                 LEFT JOIN capture_keywords h ON h.capture_id = c.id AND h.keyword_id = k.id
                 WHERE (c.id = ?1 OR c.lead_id = ?1) AND coalesce(h.present, 0) <> ?3
                 ON CONFLICT (capture_id, keyword_id) DO UPDATE
                 SET present = excluded.present, changed_at = unixepoch()",
            )
            .and_then(|mut s| s.execute(params![capture, name, on]))
            .map_err(failed)?;
        if rows > 0 {
            changed.push(capture);
        }
    }
    Ok(changed)
}

impl SqliteCatalog {
    /// Marks photos, all or none of them. All files of a photo get the mark. Returns what
    /// each file had by itself before, for `unmark`.
    pub fn mark(&mut self, captures: &[i64], mark: Mark) -> Result<Vec<(i64, Mark)>> {
        let tx = self.db.transaction().map_err(failed)?;
        let mut before = Vec::new();
        let mut marked = BTreeSet::new();
        for &capture in captures {
            // It may have joined another photo since the grid was drawn, even one of these.
            let capture = lead(&tx, capture)?;
            if !marked.insert(capture) {
                continue;
            }
            let members = tx
                .prepare_cached(
                    "SELECT m.id, coalesce(k.rating, 0), coalesce(k.flagged, 0),
                         coalesce(k.rejected, 0), coalesce(k.gathered, 0)
                     FROM captures m LEFT JOIN marks k ON k.capture_id = m.id
                     WHERE m.id = ?1 OR m.lead_id = ?1",
                )
                .and_then(|mut s| {
                    let had = s.query_map([capture], |r| {
                        let had = match mark {
                            Mark::Rating(_) => Mark::Rating(r.get(1)?),
                            Mark::Judged(_) => Mark::Judged(match (r.get(2)?, r.get(3)?) {
                                (true, _) => Verdict::Pick,
                                (_, true) => Verdict::Reject,
                                _ => Verdict::None,
                            }),
                            Mark::Gathered(_) => Mark::Gathered(r.get(4)?),
                        };
                        Ok((r.get(0)?, had))
                    })?;
                    had.collect::<rusqlite::Result<Vec<(i64, Mark)>>>()
                })
                .map_err(failed)?;
            for &(member, _) in &members {
                write(&tx, member, mark, None)?;
            }
            show_marks(&tx, capture)?;
            before.extend(members);
        }
        tx.commit().map_err(failed)?;
        Ok(before)
    }

    /// Gives each file its own mark back, all or none of them.
    pub fn unmark(&mut self, before: &[(i64, Mark)]) -> Result<()> {
        let tx = self.db.transaction().map_err(failed)?;
        for &(member, mark) in before {
            write(&tx, member, mark, None)?;
        }
        for &(member, _) in before {
            show_marks(&tx, lead(&tx, member)?)?;
        }
        tx.commit().map_err(failed)
    }

    /// Adds a keyword to photos, or takes it off. Returns the photos that changed.
    pub fn set_keyword(&mut self, captures: &[i64], name: &str, on: bool) -> Result<Vec<i64>> {
        let tx = self.db.transaction().map_err(failed)?;
        let changed = put_keyword(&tx, captures, name, on)?;
        tx.commit().map_err(failed)?;
        Ok(changed)
    }

    /// The keywords of a photo and its companions, in alphabetical order.
    pub fn keywords(&self, capture: i64) -> Result<Vec<String>> {
        self.all(
            "SELECT DISTINCT k.name FROM captures m
             JOIN capture_keywords h ON h.capture_id = m.id AND h.present
             JOIN keywords k ON k.id = h.keyword_id
             WHERE m.id = ?1 OR m.lead_id = ?1 ORDER BY k.name",
            [capture],
            |r| r.get(0),
        )
    }

    /// What these photos add up to. The grid can have all of them selected, so this
    /// asks once for them together.
    pub fn together(&self, captures: &[i64], archive: &VolumeId) -> Result<Together> {
        let list = captures.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
        let these = format!("[{list}]");
        let mut sum = self
            .db
            .prepare_cached(
                "SELECT count(*), coalesce(sum(kinds & 4 <> 0), 0), coalesce(min(flagged), 0),
                     coalesce(min(rejected), 0), coalesce(min(gathered), 0),
                     CASE WHEN min(rating) = max(rating) THEN min(rating) END,
                     coalesce(sum(flagged), 0), coalesce(sum(rejected), 0)
                 FROM captures WHERE id IN (SELECT value FROM json_each(?1))",
            )
            .and_then(|mut s| {
                s.query_row([&these], |r| {
                    Ok(Together {
                        photos: r.get(0)?,
                        videos: r.get(1)?,
                        flagged: r.get(2)?,
                        rejected: r.get(3)?,
                        gathered: r.get(4)?,
                        rating: r.get(5)?,
                        picks: r.get(6)?,
                        rejects: r.get(7)?,
                        ..Together::default()
                    })
                })
            })
            .map_err(failed)?;
        (sum.files, sum.verified) = self
            .db
            .prepare_cached(
                "SELECT count(*), coalesce(sum(EXISTS (SELECT 1 FROM archive_copies v
                     WHERE v.asset_id = a.id AND v.volume = ?2
                         AND v.state IN ('verified', 'found-identical'))), 0)
                 -- A file that is gone is no gap. Where nothing is left there is nothing to say.
                 FROM assets a WHERE a.photo_id IN (SELECT value FROM json_each(?1))
                 AND a.departed IS NULL",
            )
            .and_then(|mut s| {
                s.query_row([these.as_str(), archive.as_str()], |r| Ok((r.get(0)?, r.get(1)?)))
            })
            .map_err(failed)?;
        sum.keywords = self.all(
            "SELECT DISTINCT k.name FROM captures m
             JOIN capture_keywords h ON h.capture_id = m.id AND h.present
             JOIN keywords k ON k.id = h.keyword_id
             WHERE coalesce(m.lead_id, m.id) IN (SELECT value FROM json_each(?1))
             ORDER BY k.name",
            [&these],
            |r| r.get(0),
        )?;
        Ok(sum)
    }

    /// Every keyword in use, the most used first.
    pub fn known_keywords(&self) -> Result<Vec<String>> {
        self.all(
            &format!(
                "SELECT k.name FROM keywords k JOIN capture_keywords h
                 ON h.keyword_id = k.id AND h.present AND h.capture_id NOT IN {OUT_OF_VIEW}
                 GROUP BY k.id ORDER BY count(*) DESC, k.name"
            ),
            [],
            |r| r.get(0),
        )
    }

    /// How many photos each place in the sidebar holds.
    pub fn tally(&self, archive: &VolumeId) -> Result<Tally> {
        let mut tally = self
            .db
            .prepare_cached(
                "SELECT count(*), coalesce(sum(flagged), 0), coalesce(sum(rating = 0), 0),
                     coalesce(sum(kinds & 4 <> 0), 0), coalesce(sum(kinds & 1 <> 0), 0),
                     coalesce(sum(gathered), 0), coalesce(sum(rejected), 0),
                     (SELECT count(DISTINCT a.photo_id) FROM archive_copies v
                      JOIN assets a ON a.id = v.asset_id
                      WHERE v.volume = ?1 AND v.state IN ('verified', 'found-identical')
                      AND a.kind <> 8)
                 FROM captures c WHERE lead_id IS NULL AND c.departed IS NULL AND c.kinds <> 8",
            )
            .and_then(|mut s| {
                s.query_row([archive.as_str()], |r| {
                    Ok(Tally {
                        photos: r.get(0)?,
                        flagged: r.get(1)?,
                        unrated: r.get(2)?,
                        videos: r.get(3)?,
                        raw: r.get(4)?,
                        gathered: r.get(5)?,
                        rejected: r.get(6)?,
                        archived: r.get(7)?,
                        sources: Vec::new(),
                    })
                })
            })
            .map_err(failed)?;
        tally.sources = self.all(
            "SELECT o.identity, o.label, count(DISTINCT a.photo_id) FROM sources o
             LEFT JOIN source_copies s ON s.source_id = o.id AND s.available
             LEFT JOIN assets a ON a.id = s.asset_id AND a.kind <> 8
             GROUP BY o.id ORDER BY o.label, o.id",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        Ok(tally)
    }

    /// Keeps a view to come back to.
    pub fn pin(&mut self, name: &str, view: &str) -> Result<i64> {
        self.run("INSERT INTO pins (name, view) VALUES (?1, ?2)", params![name, view])?;
        Ok(self.db.last_insert_rowid())
    }

    /// Takes a pinned view out of the sidebar, or puts it back.
    pub fn put_pin_away(&mut self, id: i64, away: bool) -> Result<()> {
        match self.run("UPDATE pins SET put_away = ?2 WHERE id = ?1", params![id, away])? {
            1 => Ok(()),
            _ => Err(CatalogError("no such pinned view".into())),
        }
    }

    /// The pinned views in the sidebar, the oldest first.
    pub fn pins(&self) -> Result<Vec<Pin>> {
        self.all("SELECT id, name, view FROM pins WHERE NOT put_away ORDER BY id", [], |r| {
            Ok(Pin { id: r.get(0)?, name: r.get(1)?, view: r.get(2)? })
        })
    }
}
