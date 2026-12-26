//! Finding things without the drive. Every query here reads the catalog only.

use crate::{Result, SqliteCatalog, failed, rules};
use folium_domain::{CaptureTime, MediaKind, Rule, VolumeId};
use rusqlite::{Row, ToSql};

/// Narrows what is shown. The default shows everything.
#[derive(Clone, Debug, Default)]
pub struct Filter {
    /// Part of a file name, in any case.
    pub name: Option<String>,
    /// Captures with a file of this kind.
    pub kind: Option<MediaKind>,
    /// Captured at or after this moment, as `YYYY`, `YYYY-MM`, `YYYY-MM-DD` or longer.
    pub from: Option<String>,
    /// Captured before this moment.
    pub before: Option<String>,
    /// Captures with a file that has no verified copy on this volume. Together
    /// with `kind`, one file must match both.
    pub unarchived_on: Option<VolumeId>,
    /// Captures in all of these. At most one may be a collection.
    pub within: Vec<Within>,
    /// Captures in the Lightbox.
    pub gathered: bool,
    /// Captures with a file that this volume holds and no known source does.
    pub only_on: Option<VolumeId>,
}

/// What comes first. Undated captures come last when ordered by time.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Order {
    /// The latest capture.
    #[default]
    Newest,
    /// The earliest capture.
    Oldest,
    /// The latest to become known.
    Added,
    /// The most stars, and then the latest.
    Rating,
    /// The file name, from A to Z.
    Name,
}

/// A set of captures to stay within.
#[derive(Clone, Debug)]
pub struct Within {
    /// Where to look.
    pub set: Set,
    /// Shows the captures that cannot be decided in place of those that belong.
    pub undecided: bool,
    /// The volume that counts as the archive.
    pub archive: VolumeId,
}

/// What decides whether a capture belongs.
#[derive(Clone, Debug)]
pub enum Set {
    /// An album or a Smart Album.
    Collection(i64),
    /// A rule by itself, for example while it is being edited.
    Rule(Rule),
}

/// A position in the newest-first order, stable while the catalog grows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cursor {
    captured: String,
    id: i64,
}

impl Cursor {
    /// The position just before everything captured earlier than `moment`.
    /// The date strip uses this to jump without reading what lies between.
    pub fn before(moment: impl Into<String>) -> Self {
        Self { captured: moment.into(), id: i64::MIN }
    }
}

/// One capture in the grid.
#[derive(Clone, Debug, PartialEq)]
pub struct GridEntry {
    /// Stable capture identifier.
    pub capture: i64,
    /// Where to continue after this entry.
    pub cursor: Cursor,
    /// Capture time, or `None` for the undated group.
    pub captured: Option<CaptureTime>,
    /// A file name to show.
    pub name: String,
    /// Whether it contains a RAW file.
    pub has_raw: bool,
    /// Whether it contains a rendered still.
    pub has_image: bool,
    /// Whether it needs a video badge.
    pub has_video: bool,
    /// The name of its rendered still, whose ending says JPEG or HEIC.
    pub image: Option<String>,
    /// Seconds of its video, if known.
    pub duration: Option<f64>,
    /// 0 to 5 stars.
    pub rating: u8,
    /// Whether it is a pick.
    pub flagged: bool,
    /// Whether it is in the Lightbox.
    pub gathered: bool,
    /// The first source that has it now.
    pub source: Option<String>,
    /// A volume with verified copies, if every one of its files has one.
    pub archived_on: Option<String>,
}

/// How finely the date strip divides time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unit {
    /// `2026`
    Year,
    /// `2026-12`
    Month,
    /// `2026-12-20`
    Day,
    /// `2026-12-20T09`
    Hour,
}

/// One mark on the date strip. A period without captures has no bucket. That
/// says nothing about whether every source for the period has been scanned.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bucket {
    /// The start of the period. Empty for undated captures.
    pub period: String,
    /// Captures in it. A confirmed pair counts once.
    pub captures: u64,
    /// How many of them contain a video.
    pub videos: u64,
    /// How many of them have a flag.
    pub flagged: u64,
}

/// What is known about the safety of the files in the catalog.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Coverage {
    /// Distinct files known.
    pub files: u64,
    /// Files with a verified copy on the volume.
    pub verified: u64,
}

/// One occurrence of a file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Occurrence {
    /// The source's label, or the archive volume's identity.
    pub storage: String,
    /// Path within it.
    pub path: String,
    /// `seen` or `gone` for a source, otherwise the state of the archive copy.
    pub state: String,
    /// When it was last seen or verified, in seconds since 1970.
    pub at: Option<i64>,
}

/// How a picture was taken.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Shot {
    /// Maker and model.
    pub camera: Option<String>,
    /// Lens model.
    pub lens: Option<String>,
    /// Width and height as stored.
    pub dimensions: Option<(u32, u32)>,
    /// Seconds.
    pub exposure: Option<f64>,
    /// F-number.
    pub aperture: Option<f64>,
    /// Sensitivity.
    pub iso: Option<u32>,
    /// Millimetres.
    pub focal_length: Option<f64>,
}

/// One file of a capture, for the inspector.
#[derive(Clone, Debug, PartialEq)]
pub struct FileEvidence {
    /// Name on its first source.
    pub name: String,
    /// Length in bytes.
    pub size: u64,
    /// SHA-256 of its bytes.
    pub sha256: String,
    /// What the camera recorded, as far as the file states it.
    pub shot: Shot,
    /// Every known occurrence.
    pub copies: Vec<Occurrence>,
}

pub(crate) fn kind_bit(kind: MediaKind) -> i64 {
    match kind {
        MediaKind::Raw => 1,
        MediaKind::Image => 2,
        MediaKind::Video => 4,
        MediaKind::Sidecar | MediaKind::Unrecognised => 8,
    }
}

/// The file `a` has no verified copy on `:volume`.
const GAP: &str = "(a.archived_on IS NULL OR (a.archived_on <> :volume
     AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
         AND v.volume = :volume AND v.state IN ('verified', 'found-identical'))))";

/// Every file for which that holds, by three index searches that skip the files
/// already safe there.
const GAPS: &str = "SELECT id FROM assets WHERE archived_on IS NULL
     UNION ALL SELECT id FROM assets a WHERE archived_on < :volume
         AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
             AND v.volume = :volume AND v.state IN ('verified', 'found-identical'))
     UNION ALL SELECT id FROM assets a WHERE archived_on > :volume
         AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
             AND v.volume = :volume AND v.state IN ('verified', 'found-identical'))";

/// The photographer's latest word on a capture or on one of its companions: 1 for
/// always, 0 for never, NULL for none.
pub(crate) const CHOICE: &str = "(SELECT x.choice = 'include' FROM collection_choices x
     JOIN captures m ON m.id = x.capture_id
     WHERE x.collection_id = :collection AND (m.id = c.id OR m.lead_id = c.id)
         AND x.choice <> 'none' ORDER BY x.changed_at DESC, x.choice DESC LIMIT 1)";

/// Up to this many matching files are found first and then put in order. Beyond
/// it, walking the captures in order finds a page sooner.
const FEW: i64 = 10_000;

/// SQL conditions with their values, built from fixed text only.
struct Conditions {
    sql: String,
    values: Vec<(String, Box<dyn ToSql>)>,
}

impl Conditions {
    fn new(catalog: &SqliteCatalog, filter: &Filter, everything: bool) -> Result<Self> {
        let mut new = Self { sql: "c.lead_id IS NULL".into(), values: Vec::new() };
        if let Some(from) = &filter.from {
            new.and("c.captured >= :from", ":from", from.clone());
        }
        if let Some(before) = &filter.before {
            new.and("c.captured < :before AND c.captured <> ''", ":before", before.clone());
        }
        if let Some(name) = &filter.name {
            // Quoted, so the photographer's text is never read as search syntax.
            // The index needs three characters.
            let quoted = format!("\"{}\"", name.replace('"', "\"\""));
            let indexed = "a.id IN (SELECT rowid FROM asset_names WHERE asset_names MATCH :name)";
            let few = name.chars().count() >= 3
                && catalog.few("SELECT 1 FROM asset_names WHERE asset_names MATCH ?1", &quoted)?;
            let before = new.sql.len();
            if few {
                new.files(indexed, true);
                new.bind(":name", quoted);
            } else {
                new.files("instr(upper(a.name), upper(:name)) > 0", false);
                new.bind(":name", name.clone());
            }
            // A keyword is as good as a name.
            let named = new.sql.split_off(before);
            let named = named.trim_start().trim_start_matches("AND ");
            new.sql.push_str(&format!(
                " AND ({named} OR c.id IN (SELECT coalesce(m.lead_id, m.id) FROM keywords k
                     JOIN capture_keywords h ON h.keyword_id = k.id AND h.present
                     JOIN captures m ON m.id = h.capture_id
                     WHERE instr(upper(k.name), upper(:keyword)) > 0))"
            ));
            new.bind(":keyword", name.clone());
        }
        if let Some(volume) = &filter.unarchived_on {
            let kind = filter.kind.map_or(15, kind_bit);
            let few = catalog.few(&GAPS.replace(":volume", "?1"), volume.as_str())?;
            let gap = if few { format!("a.id IN ({GAPS})") } else { GAP.into() };
            new.files(&format!("{gap} AND a.kind & {kind}"), few);
            new.bind(":volume", volume.as_str().to_owned());
        }
        if let Some(kind) = filter.kind {
            new.and("c.kinds & :kind", ":kind", kind_bit(kind));
        }
        if filter.gathered {
            new.sql.push_str(" AND c.gathered");
        }
        if let Some(volume) = &filter.only_on {
            new.files(
                "EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
                     AND v.volume = :only AND v.state IN ('verified', 'found-identical'))
                 AND NOT EXISTS (SELECT 1 FROM source_copies s
                     WHERE s.asset_id = a.id AND s.available)",
                false,
            );
            new.bind(":only", volume.as_str().to_owned());
        }
        if filter.within.iter().filter(|w| matches!(w.set, Set::Collection(_))).count() > 1 {
            return Err(failed("only one album can be looked at together"));
        }
        for within in &filter.within {
            new.within(catalog, within, everything)?;
        }
        Ok(new)
    }

    fn within(&mut self, catalog: &SqliteCatalog, within: &Within, everything: bool) -> Result<()> {
        let mut belongs =
            |rule: &Rule| rules::condition(rule, &within.archive, everything, &mut self.values);
        let sql = match &within.set {
            Set::Rule(rule) => {
                rule.check().map_err(failed)?;
                belongs(rule)
            }
            Set::Collection(id) => match catalog.rule(*id)? {
                Some(rule) => {
                    format!("CASE {CHOICE} WHEN 1 THEN 1 WHEN 0 THEN 0 ELSE {} END", belongs(&rule))
                }
                None if within.undecided => "0".into(),
                None => "c.id IN (SELECT coalesce(m.lead_id, m.id) FROM collection_choices x
                     JOIN captures m ON m.id = x.capture_id
                     WHERE x.collection_id = :collection AND x.choice = 'include')"
                    .into(),
            },
        };
        self.sql.push_str(&if within.undecided {
            format!(" AND ({sql}) IS NULL")
        } else {
            format!(" AND ({sql})")
        });
        if let Set::Collection(id) = within.set
            && self.sql.contains(":collection")
        {
            self.bind(":collection", id);
        }
        Ok(())
    }

    /// Requires a file of the capture to satisfy `file`, a condition on `a`.
    fn files(&mut self, file: &str, few: bool) {
        let sql = if few {
            format!(
                " AND c.id IN (SELECT coalesce(m.lead_id, m.id) FROM assets a
                 JOIN captures m ON m.id = a.capture_id WHERE {file})"
            )
        } else {
            format!(
                " AND EXISTS (SELECT 1 FROM captures m JOIN assets a ON a.capture_id = m.id
                 WHERE (m.id = c.id OR m.lead_id = c.id) AND {file})"
            )
        };
        self.sql.push_str(&sql);
    }

    fn and(&mut self, sql: &str, name: &str, value: impl ToSql + 'static) {
        self.sql.push_str(" AND ");
        self.sql.push_str(sql);
        self.bind(name, value);
    }

    fn bind(&mut self, name: &str, value: impl ToSql + 'static) {
        self.values.push((name.to_owned(), Box::new(value)));
    }

    fn fetch<T>(
        &self,
        catalog: &SqliteCatalog,
        sql: &str,
        read: impl Fn(&Row<'_>) -> rusqlite::Result<T>,
    ) -> Result<Vec<T>> {
        let values: Vec<(&str, &dyn ToSql)> =
            self.values.iter().map(|(n, v)| (n.as_str(), v.as_ref())).collect();
        catalog.all(sql, values.as_slice(), read)
    }
}

impl SqliteCatalog {
    fn few(&self, matches: &str, value: &str) -> Result<bool> {
        self.db
            .prepare_cached(&format!("SELECT count(*) <= {FEW} FROM ({matches} LIMIT {FEW} + 1)"))
            .and_then(|mut s| s.query_row([value], |r| r.get(0)))
            .map_err(failed)
    }

    /// How many files the matching captures have together.
    pub fn count_files(&self, filter: &Filter) -> Result<u64> {
        let conditions = Conditions::new(self, filter, true)?;
        let sql = format!(
            "SELECT count(*) FROM captures c JOIN assets f ON f.photo_id = c.id WHERE {}",
            conditions.sql
        );
        Ok(conditions.fetch(self, &sql, |r| r.get(0))?.into_iter().next().unwrap_or_default())
    }

    /// The next captures after a position, newest first, undated last.
    pub fn page(
        &self,
        filter: &Filter,
        after: Option<&Cursor>,
        limit: u32,
    ) -> Result<Vec<GridEntry>> {
        self.page_after(filter, after, 0, limit)
    }

    /// Entries from the `skip`-th one of a day on, continuing into earlier days.
    /// With the counts of `timeline`, any position in a list of any length can be
    /// reached directly. The empty day holds the undated captures.
    pub fn page_from_day(
        &self,
        filter: &Filter,
        day: &str,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridEntry>> {
        // Sorts after every time on that day, and before the next day.
        let end = if day.is_empty() { "\u{1}".into() } else { format!("{day}~") };
        self.page_after(filter, Some(&Cursor::before(end)), skip, limit)
    }

    fn page_after(
        &self,
        filter: &Filter,
        after: Option<&Cursor>,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridEntry>> {
        let mut conditions = Conditions::new(self, filter, false)?;
        if let Some(after) = after {
            conditions.and(
                "(c.captured, c.id) < (:captured, :id)",
                ":captured",
                after.captured.clone(),
            );
            conditions.bind(":id", after.id);
        }
        self.entries(conditions, "c.captured DESC, c.id DESC", skip, limit)
    }

    /// Entries from the `skip`-th one on, in any order. The further it is, the
    /// longer it takes, so time has `page_from_day` as well.
    pub fn page_in_order(
        &self,
        filter: &Filter,
        order: Order,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridEntry>> {
        let order = match order {
            Order::Newest => "c.captured DESC, c.id DESC",
            Order::Oldest => "c.captured = '', c.captured, c.id",
            Order::Added => "c.id DESC",
            Order::Rating => "c.rating DESC, c.captured DESC, c.id DESC",
            Order::Name => {
                "folium_base((SELECT name FROM assets WHERE capture_id = c.id ORDER BY id LIMIT 1)),
                 c.id"
            }
        };
        self.entries(Conditions::new(self, filter, true)?, order, skip, limit)
    }

    fn entries(
        &self,
        mut conditions: Conditions,
        order: &str,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<GridEntry>> {
        conditions.bind(":limit", limit);
        conditions.bind(":skip", skip);
        let sql = format!(
            "SELECT c.id, c.captured, c.kinds,
                 (SELECT name FROM assets WHERE capture_id = c.id ORDER BY id LIMIT 1),
                 (SELECT name FROM assets WHERE photo_id = c.id AND kind = 2 ORDER BY id LIMIT 1),
                 (SELECT max(duration) FROM assets WHERE photo_id = c.id AND kind = 4),
                 c.rating, c.flagged, c.gathered,
                 (SELECT o.label FROM assets a JOIN source_copies s ON s.asset_id = a.id
                  JOIN sources o ON o.id = s.source_id
                  WHERE a.photo_id = c.id AND s.available ORDER BY o.id LIMIT 1),
                 (SELECT CASE count(*) WHEN count(archived_on) THEN min(archived_on) END
                  FROM assets WHERE photo_id = c.id)
             FROM captures c WHERE {} ORDER BY {order} LIMIT :limit OFFSET :skip",
            conditions.sql
        );
        conditions.fetch(self, &sql, |row| {
            let (capture, captured, kinds): (i64, String, i64) =
                (row.get(0)?, row.get(1)?, row.get(2)?);
            Ok(GridEntry {
                capture,
                captured: captured.parse().ok(),
                name: row.get::<_, Option<String>>(3)?.unwrap_or_default(),
                has_image: kinds & kind_bit(MediaKind::Image) != 0,
                has_raw: kinds & kind_bit(MediaKind::Raw) != 0,
                has_video: kinds & kind_bit(MediaKind::Video) != 0,
                image: row.get(4)?,
                duration: row.get(5)?,
                rating: row.get(6)?,
                flagged: row.get(7)?,
                gathered: row.get(8)?,
                source: row.get(9)?,
                archived_on: row.get(10)?,
                cursor: Cursor { captured, id: capture },
            })
        })
    }

    /// Counts for the date strip, newest first, undated last.
    pub fn timeline(&self, filter: &Filter, unit: Unit) -> Result<Vec<Bucket>> {
        let length = match unit {
            Unit::Year => 4,
            Unit::Month => 7,
            Unit::Day => 10,
            Unit::Hour => 13,
        };
        let conditions = Conditions::new(self, filter, true)?;
        let sql = format!(
            "SELECT substr(c.captured, 1, {length}) AS period, count(*), sum(c.kinds & 4 <> 0),
                 sum(c.flagged)
             FROM captures c WHERE {} GROUP BY period ORDER BY period DESC",
            conditions.sql
        );
        conditions.fetch(self, &sql, |row| {
            Ok(Bucket {
                period: row.get(0)?,
                captures: row.get(1)?,
                videos: row.get(2)?,
                flagged: row.get(3)?,
            })
        })
    }

    /// How much of what is known has a verified copy on `volume`. This speaks for
    /// the files in the catalog, never for a source that was not fully scanned.
    pub fn coverage(&self, volume: &VolumeId) -> Result<Coverage> {
        let sql = format!("SELECT (SELECT count(*) FROM assets), (SELECT count(*) FROM ({GAPS}))");
        let counted = self.db.prepare_cached(&sql).and_then(|mut s| {
            s.query_row(&[(":volume", volume.as_str())], |r| {
                let (files, gaps): (u64, u64) = (r.get(0)?, r.get(1)?);
                Ok(Coverage { files, verified: files - gaps })
            })
        });
        counted.map_err(failed)
    }

    /// How many files have only one known location. It examines every file, so
    /// run it in the background.
    pub fn single_locations(&self) -> Result<u64> {
        self.db
            .prepare_cached(
                "SELECT count(*) FROM assets a WHERE 1 =
                     (SELECT count(DISTINCT source_id || '/' || path) FROM source_copies s
                      WHERE s.asset_id = a.id AND s.available = 1)
                     + (SELECT count(*) FROM archive_copies k WHERE k.asset_id = a.id
                        AND k.state IN ('verified', 'found-identical'))",
            )
            .and_then(|mut s| s.query_row([], |r| r.get(0)))
            .map_err(failed)
    }

    /// The name a capture is shown under.
    pub fn name(&self, capture: i64) -> Result<String> {
        self.db
            .prepare_cached("SELECT name FROM assets WHERE capture_id = ?1 ORDER BY id LIMIT 1")
            .and_then(|mut s| s.query_row([capture], |r| r.get(0)))
            .map_err(failed)
    }

    /// Every file of a capture with every place it is known to be.
    pub fn evidence(&self, capture: i64) -> Result<Vec<FileEvidence>> {
        let files = self.all(
            "SELECT a.id, a.name, a.size, a.sha256, a.camera, a.lens, a.width, a.height,
                 a.exposure, a.aperture, a.iso, a.focal_length FROM assets a
             JOIN captures m ON m.id = a.capture_id
             WHERE m.id = ?1 OR m.lead_id = ?1 ORDER BY a.id",
            [capture],
            |r| {
                let file = FileEvidence {
                    name: r.get(1)?,
                    size: r.get(2)?,
                    sha256: r.get(3)?,
                    shot: Shot {
                        camera: r.get(4)?,
                        lens: r.get(5)?,
                        dimensions: r.get::<_, Option<u32>>(6)?.zip(r.get(7)?),
                        exposure: r.get(8)?,
                        aperture: r.get(9)?,
                        iso: r.get(10)?,
                        focal_length: r.get(11)?,
                    },
                    copies: Vec::new(),
                };
                Ok((r.get::<_, i64>(0)?, file))
            },
        )?;
        files
            .into_iter()
            .map(|(asset, mut file)| {
                file.copies = self.all(
                    "SELECT o.label, s.path, CASE s.available WHEN 1 THEN 'seen' ELSE 'gone' END,
                         s.last_seen
                     FROM source_copies s JOIN sources o ON o.id = s.source_id
                     WHERE s.asset_id = ?1
                     UNION ALL
                     SELECT volume, path, state, verified_at FROM archive_copies
                     WHERE asset_id = ?1 AND state NOT IN ('name-taken', 'never-created')",
                    [asset],
                    |r| {
                        Ok(Occurrence {
                            storage: r.get(0)?,
                            path: r.get(1)?,
                            state: r.get(2)?,
                            at: r.get(3)?,
                        })
                    },
                )?;
                Ok(file)
            })
            .collect()
    }

    /// Whether a photo is a Live Photo whose motion no known place has.
    pub fn lacks_motion(&self, capture: i64) -> Result<bool> {
        self.exists(
            "SELECT 1 FROM captures m JOIN assets a ON a.capture_id = m.id
             WHERE (m.id = ?1 OR m.lead_id = ?1) AND a.live_photo IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM assets o
                 WHERE o.live_photo = a.live_photo AND o.kind = 4)",
            [capture],
        )
    }
}
