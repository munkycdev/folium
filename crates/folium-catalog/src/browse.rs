//! Finding things without the drive. Every query here reads the catalog only.

use crate::departed::{DELETED_UNREAD, ONLY_REPLACED, WITH_DEPARTED};
use crate::edits::{edited, shows};
use crate::located::BY_TIME;
use crate::sought::{NearWords, near};
use crate::unsaved::NEVER_SAVED;
use crate::{Result, SqliteCatalog, failed, rules};
use folium_domain::{
    Criterion, MediaKind, Rule, VolumeId, YearDay, same_tag, sought_tag, sought_words, wanted_words,
};
use rusqlite::{Row, ToSql};

/// Narrows what is shown. The default shows everything.
#[derive(Clone, Debug, Default)]
pub struct Filter {
    /// Words that must all be found, in any case and any order: in a file or folder name,
    /// a keyword, the camera or the lens, or as a month, a date or a kind of file.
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
    /// Captures with a file that this batch read.
    pub batch: Option<i64>,
    /// Captures with a file that was deleted at its source and is nowhere else, in place of all
    /// others. No other view has those of which nothing is left.
    pub departed: bool,
    /// Captures at this place, and those without a position that were taken within an hour of
    /// one there. A rule asks for a place alone.
    pub place_or_time: Option<i64>,
    /// Captures in which this person is, as somebody confirmed.
    pub person: Option<i64>,
    /// A name in a search finds only whom somebody has confirmed.
    pub only_confirmed: bool,
    /// What counts as well as words of `name`, in keywords and suggested tags only.
    pub near: Vec<NearWords>,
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
    /// The least safe, and then the latest: without a copy, with only one, with more.
    Safety,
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
    /// Capture time, or only the day if nobody knows the time. `None` for the undated group.
    pub captured: Option<String>,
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
    /// Whether it was rejected.
    pub rejected: bool,
    /// Whether it is in the Lightbox.
    pub gathered: bool,
    /// The first source that has it now.
    pub source: Option<String>,
    /// A volume with verified copies, if every one of its files has one.
    pub archived_on: Option<String>,
    /// Whether one of its files has no lasting place besides the archive.
    pub single: bool,
    /// What it has lost at its source (ADR 022).
    pub loss: Option<Loss>,
    /// Whether one of its files is edited in Folium (ADR 023).
    pub edited: bool,
    /// The edit that the Catalog shows, or nothing for the original. Another one is another picture.
    pub shows: Option<i64>,
}

/// What became of a photo of which something was deleted at its source and is nowhere else.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Loss {
    /// Another file of it is left.
    InPart,
    /// Another file of it is left, and the source has a newer version of what is gone.
    ReplacedInPart,
    /// Nothing is left of it, and the source has a newer version.
    Replaced,
    /// Nothing is left of it.
    Gone,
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

/// What stands between the known files and a verified copy on the archive.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Outlook {
    /// Files that are copied or checked as soon as their card, source or drive is here.
    pub queued: u64,
    /// Files whose copy is gone from the drive, or cannot be read there any more.
    pub missing: u64,
    /// Files whose copy is on the drive and has to be read again before it counts.
    pub unchecked: u64,
    /// Files that stopped on their way.
    pub attention: u64,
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
    /// Whether it counts as a place to keep a file. A card never does.
    pub lasting: bool,
    /// What became of it there, if a source that is followed said so.
    pub left: Option<Left>,
}

/// Why a source no longer has a file.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Left {
    /// It was deleted there, with whatever took its place before that.
    Deleted,
    /// The source has another version of it.
    Replaced,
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
    /// Whether only cards ever held it, by the rule of `unsaved`.
    pub never_saved: bool,
    /// When Folium noticed that it is gone from everywhere, if it is (ADR 022).
    pub departed: Option<i64>,
    /// Every known occurrence.
    pub copies: Vec<Occurrence>,
}

pub(crate) fn kind_bit(kind: MediaKind) -> i64 {
    match kind {
        MediaKind::Raw => 1,
        MediaKind::Image => 2,
        MediaKind::Video => 4,
        MediaKind::Sidecar => 8,
        MediaKind::Unrecognised => 16,
    }
}

/// The capture `c` is more than a companion file.
pub(crate) const PHOTO: &str = "c.kinds <> 8";

/// The file `a` has no verified copy on `:volume`. One that is gone cannot get any.
const GAP: &str = "(a.departed IS NULL AND (a.archived_on IS NULL OR (a.archived_on <> :volume
     AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
         AND v.volume = :volume AND v.state IN ('verified', 'found-identical')))))";

/// Every file for which that holds, by three index searches that skip the files
/// already safe there.
const GAPS: &str = "SELECT id FROM assets WHERE archived_on IS NULL AND departed IS NULL
     UNION ALL SELECT id FROM assets a WHERE archived_on < :volume
         AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
             AND v.volume = :volume AND v.state IN ('verified', 'found-identical'))
     UNION ALL SELECT id FROM assets a WHERE archived_on > :volume
         AND NOT EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
             AND v.volume = :volume AND v.state IN ('verified', 'found-identical'))";

/// The file `a` is at a source that Folium follows. A card is no such place: it is emptied
/// and used again, and nobody tells Folium.
const ELSEWHERE: &str = "EXISTS (SELECT 1 FROM source_copies s
     JOIN feeds f ON f.source_id = s.source_id WHERE s.asset_id = a.id AND s.available)";

/// How SQLite sorts the photos `c`.
fn sorting(order: Order) -> String {
    match order {
        Order::Newest => "c.captured DESC, c.id DESC".into(),
        Order::Oldest => "c.captured = '', c.captured, c.id".into(),
        Order::Added => "coalesce(c.arrival, c.id) DESC, c.found_at DESC, c.id DESC".into(),
        Order::Rating => "c.rating DESC, c.captured DESC, c.id DESC".into(),
        Order::Name => {
            "folium_base((SELECT name FROM assets WHERE capture_id = c.id ORDER BY id LIMIT 1)),
             c.id"
                .into()
        }
        Order::Safety => format!("{}, c.captured DESC, c.id DESC", safety("c.id")),
    }
}

/// How safe a capture is: 0 without a verified copy of every file, 1 if one of them has no
/// other lasting place, 2 otherwise.
fn safety(capture: &str) -> String {
    format!(
        "(SELECT CASE WHEN count(*) > count(a.archived_on) THEN 0
              ELSE 1 + min({ELSEWHERE}) END FROM assets a
              WHERE a.photo_id = {capture} AND a.departed IS NULL)"
    )
}

pub(crate) const MONTHS: [&str; 12] = [
    "january",
    "february",
    "march",
    "april",
    "may",
    "june",
    "july",
    "august",
    "september",
    "october",
    "november",
    "december",
];

/// The year, month or day that follows, in the same form.
fn period_after(period: &str) -> String {
    let parts: Vec<u32> = period.split('-').filter_map(|part| part.parse().ok()).collect();
    let year = parts.first().copied().unwrap_or_default();
    let Some(&month) = parts.get(1) else { return format!("{:04}", year + 1) };
    let next = if month < 12 { (year, month + 1) } else { (year + 1, 1) };
    let Some(&day) = parts.get(2) else { return format!("{:04}-{:02}", next.0, next.1) };
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let days = match month {
        2 if leap => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    };
    if day < days {
        format!("{year:04}-{month:02}-{:02}", day + 1)
    } else {
        format!("{:04}-{:02}-01", next.0, next.1)
    }
}

/// What a searched word can mean besides a part of some name.
enum Meaning {
    /// A year, a month or a day as the catalog writes it.
    Period,
    /// 1 to 12, in any year.
    Month(u8),
    /// Photos with a file of one of these kinds.
    Kinds(&'static [MediaKind]),
}

/// `word` is in small letters. Three letters are enough, so that results come while typing.
fn meanings(word: &str) -> Vec<Meaning> {
    let mut found = Vec::new();
    // Any other number is part of a file name.
    let is_date = matches!(word.len(), 4 | 7 | 10)
        && ["18", "19", "20"].iter().any(|century| word.starts_with(century))
        && word.bytes().enumerate().all(|(i, b)| match i {
            4 | 7 => b == b'-',
            _ => b.is_ascii_digit(),
        });
    if is_date {
        found.push(Meaning::Period);
    }
    let begins = |name: &str| word.len() >= 3 && name.starts_with(word);
    found.extend((1..).zip(MONTHS).filter(|(_, name)| begins(name)).map(|m| Meaning::Month(m.0)));
    let still: &[_] = &[MediaKind::Raw, MediaKind::Image];
    for (name, kinds) in [
        ("raw", &[MediaKind::Raw] as &[_]),
        ("videos", &[MediaKind::Video]),
        ("photos", still),
        ("images", still),
    ] {
        if begins(name) {
            found.push(Meaning::Kinds(kinds));
        }
    }
    found
}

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
pub(crate) struct Conditions {
    pub(crate) sql: String,
    values: Vec<(String, Box<dyn ToSql>)>,
}

impl Conditions {
    pub(crate) fn new(catalog: &SqliteCatalog, filter: &Filter, everything: bool) -> Result<Self> {
        // This is the one place that leaves out what is gone from everywhere.
        let gone = if filter.departed { WITH_DEPARTED } else { "c.departed IS NULL" };
        let mut new = Self { sql: format!("c.lead_id IS NULL AND {gone}"), values: Vec::new() };
        // A companion is no photo. It can be asked for, and is never left out where copies
        // lack or where the drive has the only one.
        if filter.kind != Some(MediaKind::Sidecar)
            && filter.unarchived_on.is_none()
            && filter.only_on.is_none()
        {
            new.sql.push_str(" AND ");
            new.sql.push_str(PHOTO);
        }
        if let Some(from) = &filter.from {
            new.and("c.captured >= :from", ":from", from.clone());
        }
        if let Some(before) = &filter.before {
            new.and("c.captured < :before AND c.captured <> ''", ":before", before.clone());
        }
        for (n, word) in filter.name.iter().flat_map(|t| sought_words(t)).enumerate() {
            let people = catalog.found_as(word, filter.only_confirmed)?;
            new.word(catalog, n, word, near(&filter.near, word), people)?;
        }
        if let Some(volume) = &filter.unarchived_on {
            let kind = filter.kind.map_or(31, kind_bit);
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
        if let Some(batch) = filter.batch {
            new.and(
                "c.id IN (SELECT a.photo_id FROM batch_items i JOIN assets a ON a.id = coalesce(i.asset_id, i.known_id)
                     WHERE i.batch_id = :batch)",
                ":batch",
                batch,
            );
        }
        if let Some(volume) = &filter.only_on {
            new.files(
                &format!(
                    "EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
                         AND v.volume = :only AND v.state IN ('verified', 'found-identical'))
                     AND NOT {ELSEWHERE}"
                ),
                false,
            );
            new.bind(":only", volume.as_str().to_owned());
        }
        if let Some(place) = filter.place_or_time {
            new.and(&format!("(c.place_id = :place OR {BY_TIME})"), ":place", place);
        }
        if let Some(person) = filter.person {
            new.and(
                "c.id IN (SELECT photo_id FROM temp.people_found WHERE person = :person AND sure AND stands)",
                ":person",
                catalog.who_counts(person)?,
            );
        }
        if filter.within.iter().filter(|w| matches!(w.set, Set::Collection(_))).count() > 1 {
            return Err(failed("only one album can be looked at together"));
        }
        for within in &filter.within {
            new.within(catalog, within, everything)?;
        }
        Ok(new)
    }

    /// Requires a word to be found somewhere.
    fn word(
        &mut self,
        catalog: &SqliteCatalog,
        n: usize,
        word: &str,
        near: &[String],
        people: Option<String>,
    ) -> Result<()> {
        let mut found: Vec<String> = people.into_iter().collect();
        let start = self.sql.len();
        // Quoted, so the photographer's text is never read as search syntax.
        // The index needs three characters.
        let quoted = format!("\"{}\"", word.replace('"', "\"\""));
        let few = word.chars().count() >= 3
            && catalog.few("SELECT 1 FROM asset_names WHERE asset_names MATCH ?1", &quoted)?;
        if few {
            let named =
                format!("a.id IN (SELECT rowid FROM asset_names WHERE asset_names MATCH :name{n})");
            self.files(&named, true);
            self.bind(&format!(":name{n}"), quoted);
        } else {
            self.files(&format!("instr(upper(a.name), upper(:word{n})) > 0"), false);
        }
        found.push(self.sql.split_off(start).trim_start().trim_start_matches("AND ").to_owned());
        // "Dogs" finds the keyword "Dog" too.
        let mut also = Vec::new();
        for (i, name) in catalog.keywords_for(&word.to_lowercase(), near)?.into_iter().enumerate() {
            let value = format!(":also{n}_{i}");
            self.bind(&value, name);
            also.push(value);
        }
        let also = also.join(", ");
        found.push(format!(
            "c.id IN (SELECT coalesce(m.lead_id, m.id) FROM keywords k
                 JOIN capture_keywords h ON h.keyword_id = k.id AND h.present
                 JOIN captures m ON m.id = h.capture_id
                 WHERE instr(upper(k.name), upper(:word{n})) > 0
                     OR k.name IN ({also}))"
        ));
        self.bind(&format!(":word{n}"), word.to_owned());
        let word = word.to_lowercase();
        for beginning in wanted_words(&format!("{word}*")) {
            found.push(format!(
                "c.place_id IN (SELECT id FROM places WHERE instr(words, :small{n}) > 0)"
            ));
            self.bind(&format!(":small{n}"), beginning);
        }
        found.extend(catalog.suggested_for(&word, near)?);
        for column in ["camera", "lens"] {
            let mut names = Vec::new();
            for (i, name) in catalog.names_of(column)?.iter().enumerate() {
                if name.to_lowercase().contains(&word) {
                    let value = format!(":{column}{n}_{i}");
                    self.bind(&value, name.clone());
                    names.push(value);
                }
            }
            if !names.is_empty() {
                found.push(format!(
                    "EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id AND a.{column} IN ({}))",
                    names.join(", ")
                ));
            }
        }
        for meaning in meanings(&word) {
            found.push(match meaning {
                Meaning::Period => {
                    format!("(c.captured >= :word{n} AND c.captured < :word{n} || '~')")
                }
                Meaning::Month(month) => format!("substr(c.captured, 6, 2) = '{month:02}'"),
                Meaning::Kinds(kinds) => {
                    let bits = kinds.iter().map(|k| kind_bit(*k)).sum::<i64>();
                    format!("c.kinds & {bits} <> 0")
                }
            });
        }
        self.sql.push_str(&format!(" AND ({})", found.join(" OR ")));
        Ok(())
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

    pub(crate) fn and(&mut self, sql: &str, name: &str, value: impl ToSql + 'static) {
        self.sql.push_str(" AND ");
        self.sql.push_str(sql);
        self.bind(name, value);
    }

    fn bind(&mut self, name: &str, value: impl ToSql + 'static) {
        self.values.push((name.to_owned(), Box::new(value)));
    }

    pub(crate) fn fetch<T>(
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
        self.entries(Conditions::new(self, filter, true)?, &sorting(order), skip, limit)
    }

    /// Only which photos there are, from the `skip`-th on, so that many can be selected.
    pub fn captures(
        &self,
        filter: &Filter,
        order: Order,
        skip: u32,
        limit: u32,
    ) -> Result<Vec<i64>> {
        let mut conditions = Conditions::new(self, filter, true)?;
        conditions.bind(":limit", limit);
        conditions.bind(":skip", skip);
        let sql = format!(
            "SELECT c.id FROM captures c WHERE {} ORDER BY {} LIMIT :limit OFFSET :skip",
            conditions.sql,
            sorting(order)
        );
        conditions.fetch(self, &sql, |r| r.get(0))
    }

    /// Some photos in the order of the grid. Those that are not in this view are left out.
    pub fn arranged(&self, filter: &Filter, order: Order, photos: &[i64]) -> Result<Vec<i64>> {
        let mut conditions = Conditions::new(self, filter, true)?;
        let list = photos.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
        conditions.bind(":photos", format!("[{list}]"));
        let sql = format!(
            "SELECT c.id FROM captures c
             WHERE c.id IN (SELECT value FROM json_each(:photos)) AND {} ORDER BY {}",
            conditions.sql,
            sorting(order)
        );
        conditions.fetch(self, &sql, |r| r.get(0))
    }

    /// The keywords in use that a word of a search means: with these letters in them, or with the same word in
    /// another number.
    fn keywords_for(&self, word: &str, near: &[String]) -> Result<Vec<String>> {
        // "Kids" means "Child" too, because a search for suggestions does so.
        let mut same = vec![same_tag(word), sought_tag(word)];
        same.extend(near.iter().map(|near| same_tag(near)));
        let mut names = self.known_keywords()?;
        names.retain(|name| {
            let name = name.to_lowercase();
            name.contains(word) || name.split([' ', '-']).any(|part| same.contains(&same_tag(part)))
        });
        Ok(names)
    }

    /// The rule that finds what a search finds, as far as the names in the catalog go today.
    /// `None` for a search without words.
    pub fn search_rule(&self, text: &str, all_near: &[NearWords]) -> Result<Option<Rule>> {
        let mut words = Vec::new();
        for word in sought_words(text) {
            let near = near(all_near, word);
            let mut any = vec![Criterion::Name(word.to_owned())];
            let word = word.to_lowercase();
            let has = |name: &String| name.to_lowercase().contains(&word);
            let mut keywords = self.keywords_for(&word, near)?;
            // An album can wait for a tag that is only suggested so far.
            for tag in self.suggested_keywords(&word, near)? {
                if !keywords.iter().any(|known| same_tag(known) == same_tag(&tag)) {
                    keywords.push(tag);
                }
            }
            any.extend(keywords.into_iter().map(Criterion::Keyword));
            any.extend(self.names_of("camera")?.into_iter().filter(has).map(Criterion::Camera));
            any.extend(self.names_of("lens")?.into_iter().filter(has).map(Criterion::Lens));
            let beginning = format!("{word}*");
            if self.knows_place(&beginning)? {
                any.push(Criterion::PlaceNamed(beginning));
            }
            for meaning in meanings(&word) {
                match meaning {
                    Meaning::Period => any
                        .push(Criterion::Taken { from: word.clone(), before: period_after(&word) }),
                    Meaning::Month(month) => any.push(Criterion::TimeOfYear {
                        from: YearDay { month, day: 1 },
                        to: YearDay { month, day: 31 },
                    }),
                    Meaning::Kinds(kinds) => any.extend(kinds.iter().copied().map(Criterion::Kind)),
                }
            }
            let mut any: Vec<_> = any.into_iter().map(Rule::Is).collect();
            words.push(if any.len() == 1 { any.remove(0) } else { Rule::Any(any) });
        }
        Ok(if words.len() > 1 { Some(Rule::All(words)) } else { words.pop() })
    }

    /// How many photos that match come before this one. It need not match itself, so this
    /// also tells who takes the place of a photo that has just left. `None` if there is no
    /// such photo.
    pub fn place(&self, filter: &Filter, order: Order, capture: i64) -> Result<Option<u64>> {
        let found = self.all(
            "SELECT c.id, c.captured, c.rating,
                 (SELECT name FROM assets WHERE capture_id = c.id ORDER BY id LIMIT 1),
                 coalesce(c.arrival, c.id), c.found_at
             FROM captures m JOIN captures c ON c.id = coalesce(m.lead_id, m.id) WHERE m.id = ?1",
            [capture],
            |r| {
                let (id, captured): (i64, String) = (r.get(0)?, r.get(1)?);
                let added: (i64, String) = (r.get(4)?, r.get(5)?);
                Ok((id, captured, r.get::<_, u8>(2)?, r.get::<_, Option<String>>(3)?, added))
            },
        )?;
        let Some((id, captured, rating, name, added)) = found.into_iter().next() else {
            return Ok(None);
        };
        let mut conditions = Conditions::new(self, filter, true)?;
        let (this, wanted) = (safety("c.id"), safety(":id"));
        let safety = format!(
            " AND ({this} < {wanted}
                 OR ({this} = {wanted} AND (c.captured, c.id) > (:at, :id)))"
        );
        conditions.sql.push_str(match order {
            Order::Newest => " AND (c.captured, c.id) > (:at, :id)",
            Order::Oldest => " AND (c.captured = '', c.captured, c.id) < (:at = '', :at, :id)",
            Order::Added => {
                " AND (coalesce(c.arrival, c.id), c.found_at, c.id) > (:arrival, :found, :id)"
            }
            Order::Rating => " AND (c.rating, c.captured, c.id) > (:stars, :at, :id)",
            Order::Name => {
                " AND (folium_base((SELECT name FROM assets WHERE capture_id = c.id
                     ORDER BY id LIMIT 1)), c.id) < (folium_base(:called), :id)"
            }
            Order::Safety => &safety,
        });
        conditions.bind(":id", id);
        match order {
            Order::Newest | Order::Oldest | Order::Safety => conditions.bind(":at", captured),
            Order::Rating => {
                conditions.bind(":at", captured);
                conditions.bind(":stars", rating);
            }
            Order::Name => conditions.bind(":called", name),
            Order::Added => {
                conditions.bind(":arrival", added.0);
                conditions.bind(":found", added.1);
            }
        }
        let sql = format!("SELECT count(*) FROM captures c WHERE {}", conditions.sql);
        Ok(conditions.fetch(self, &sql, |r| r.get(0))?.into_iter().next())
    }

    /// Which of these photos match. A file that has joined another photo stands for it.
    pub fn shown(&self, filter: &Filter, captures: &[i64]) -> Result<Vec<i64>> {
        let list = captures.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
        let mut conditions = Conditions::new(self, filter, false)?;
        conditions.and(
            "c.id IN (SELECT coalesce(lead_id, id) FROM captures
                 WHERE id IN (SELECT value FROM json_each(:these)))",
            ":these",
            format!("[{list}]"),
        );
        let sql = format!("SELECT c.id FROM captures c WHERE {} ORDER BY c.id", conditions.sql);
        conditions.fetch(self, &sql, |r| r.get(0))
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
                 (SELECT name FROM assets WHERE photo_id = c.id AND kind = 2
                      AND (departed IS NULL OR c.departed IS NOT NULL) ORDER BY id LIMIT 1),
                 (SELECT max(duration) FROM assets WHERE photo_id = c.id AND kind = 4
                      AND (departed IS NULL OR c.departed IS NOT NULL)),
                 c.rating, c.flagged, c.rejected, c.gathered,
                 (SELECT o.label FROM assets a JOIN source_copies s ON s.asset_id = a.id
                  JOIN sources o ON o.id = s.source_id
                  WHERE a.photo_id = c.id AND s.available ORDER BY o.id LIMIT 1),
                 (SELECT CASE count(*) WHEN count(archived_on) THEN min(archived_on) END
                  FROM assets WHERE photo_id = c.id AND departed IS NULL),
                 EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id AND a.departed IS NULL
                     AND NOT {ELSEWHERE}),
                 CASE WHEN NOT EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id
                          AND a.departed IS NOT NULL) THEN NULL
                      WHEN {ONLY_REPLACED} THEN iif(c.departed IS NULL, 1, 2)
                      ELSE iif(c.departed IS NULL, 3, 4) END,
                 {}, {}
             FROM captures c WHERE {} ORDER BY {order} LIMIT :limit OFFSET :skip",
            edited(),
            shows(),
            conditions.sql
        );
        conditions.fetch(self, &sql, |row| {
            let (capture, captured, kinds): (i64, String, i64) =
                (row.get(0)?, row.get(1)?, row.get(2)?);
            Ok(GridEntry {
                capture,
                captured: Some(captured.clone()).filter(|time| !time.is_empty()),
                name: row.get::<_, Option<String>>(3)?.unwrap_or_default(),
                has_image: kinds & kind_bit(MediaKind::Image) != 0,
                has_raw: kinds & kind_bit(MediaKind::Raw) != 0,
                has_video: kinds & kind_bit(MediaKind::Video) != 0,
                image: row.get(4)?,
                duration: row.get(5)?,
                rating: row.get(6)?,
                flagged: row.get(7)?,
                rejected: row.get(8)?,
                gathered: row.get(9)?,
                source: row.get(10)?,
                archived_on: row.get(11)?,
                single: row.get(12)?,
                loss: row.get::<_, Option<i64>>(13)?.map(|loss| match loss {
                    1 => Loss::ReplacedInPart,
                    2 => Loss::Replaced,
                    3 => Loss::InPart,
                    _ => Loss::Gone,
                }),
                edited: row.get(14)?,
                shows: row.get(15)?,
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
        let sql = format!(
            "SELECT (SELECT count(*) FROM assets)
                 - (SELECT count(*) FROM assets WHERE departed IS NOT NULL),
                 (SELECT count(*) FROM ({GAPS}))"
        );
        let counted = self.db.prepare_cached(&sql).and_then(|mut s| {
            s.query_row(&[(":volume", volume.as_str())], |r| {
                let (files, gaps): (u64, u64) = (r.get(0)?, r.get(1)?);
                Ok(Coverage { files, verified: files - gaps })
            })
        });
        counted.map_err(failed)
    }

    /// What stands between the known files and a verified copy on `volume`. Files that wait
    /// at a card or a source count even before their content has been read.
    pub fn outlook(&self, volume: &VolumeId) -> Result<Outlook> {
        let sql = format!(
            "WITH gaps AS MATERIALIZED ({GAPS}),
             open AS MATERIALIZED (SELECT coalesce(asset_id, known_id) AS asset_id FROM batch_items
                 WHERE batch_id IN (SELECT id FROM batches)
                 AND state IN ('pending', 'copying', 'awaiting-verification')),
             moving AS MATERIALIZED (SELECT id FROM gaps WHERE id IN
                 (SELECT asset_id FROM open WHERE asset_id IS NOT NULL)),
             lost AS MATERIALIZED (SELECT id FROM gaps WHERE id NOT IN moving
                 AND EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = gaps.id
                     AND v.volume = :volume
                     AND v.loss = 'open')),
             doubtful AS MATERIALIZED (SELECT id FROM gaps WHERE id NOT IN moving
                 AND id NOT IN lost AND EXISTS (SELECT 1 FROM archive_copies v
                     WHERE v.asset_id = gaps.id AND v.volume = :volume AND v.state = 'changed'))
             SELECT (SELECT count(*) FROM open WHERE asset_id IS NULL)
                     + (SELECT count(*) FROM moving),
                 (SELECT count(*) FROM lost),
                 (SELECT count(*) FROM doubtful),
                 (SELECT count(*) FROM gaps WHERE id NOT IN moving AND id NOT IN lost
                     AND id NOT IN doubtful)
                     + (SELECT count(*) FROM batches b JOIN batch_items i ON i.batch_id = b.id
                        WHERE i.state >= 'attention:' AND i.state < 'attention;'
                        AND i.asset_id IS NULL AND NOT {DELETED_UNREAD}
                        AND NOT EXISTS (SELECT 1 FROM batches l JOIN batch_items n
                            ON n.batch_id = l.id AND n.path = i.path
                            WHERE l.source_id = b.source_id AND l.id > b.id))"
        );
        let counted = self.db.prepare_cached(&sql).and_then(|mut s| {
            s.query_row(&[(":volume", volume.as_str())], |r| {
                Ok(Outlook {
                    queued: r.get(0)?,
                    missing: r.get(1)?,
                    unchecked: r.get(2)?,
                    attention: r.get(3)?,
                })
            })
        });
        counted.map_err(failed)
    }

    /// How many files have no more than one lasting place. It examines every file, so
    /// run it in the background.
    pub fn single_locations(&self) -> Result<u64> {
        self.db
            .prepare_cached(
                "SELECT count(*) FROM assets a WHERE a.departed IS NULL AND 1 >=
                     (SELECT count(DISTINCT s.source_id || '/' || s.path) FROM source_copies s
                      JOIN feeds f ON f.source_id = s.source_id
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
            &format!(
                "SELECT a.id, a.name, a.size, a.sha256, a.camera, a.lens, a.width, a.height,
                     a.exposure, a.aperture, a.iso, a.focal_length,
                     {NEVER_SAVED} AND EXISTS (SELECT 1 FROM source_copies s
                         WHERE s.asset_id = a.id AND s.source_id NOT IN (SELECT source_id FROM feeds)),
                     a.departed
                 FROM assets a JOIN captures m ON m.id = a.capture_id
                 WHERE m.id = ?1 OR m.lead_id = ?1 ORDER BY a.id"
            ),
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
                    never_saved: r.get(12)?,
                    departed: r.get(13)?,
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
                         s.last_seen, s.source_id IN (SELECT source_id FROM feeds),
                         -- One that only has another name now is still there.
                         CASE WHEN s.available OR NOT EXISTS (SELECT 1 FROM feeds f
                                 WHERE f.source_id = s.source_id AND f.scope = 'whole')
                             OR EXISTS (SELECT 1 FROM feed_files x
                                 WHERE x.source_id = s.source_id AND x.asset_id = ?1 AND x.available)
                             THEN NULL
                         ELSE (SELECT max(x.available) FROM batch_items i
                             JOIN batches b ON b.id = i.batch_id AND b.source_id = s.source_id
                             JOIN feed_files x ON x.source_id = s.source_id AND x.remote = i.remote
                             WHERE i.asset_id = ?1 AND i.path = s.path) END
                     FROM source_copies s JOIN sources o ON o.id = s.source_id
                     WHERE s.asset_id = ?1
                     UNION ALL
                     SELECT volume, path, CASE WHEN loss IN ('found', 'copied') THEN 'moved'
                         ELSE state END, verified_at, 1, NULL FROM archive_copies
                     WHERE asset_id = ?1 AND state NOT IN ('name-taken', 'never-created', 'gone')",
                    [asset],
                    |r| {
                        Ok(Occurrence {
                            storage: r.get(0)?,
                            path: r.get(1)?,
                            state: r.get(2)?,
                            at: r.get(3)?,
                            lasting: r.get(4)?,
                            left: r
                                .get::<_, Option<bool>>(5)?
                                .map(|other| if other { Left::Replaced } else { Left::Deleted }),
                        })
                    },
                )?;
                Ok(file)
            })
            .collect()
    }

    /// The companions that lie beside the files of a photo, by their names, and whether that is
    /// on the drive. Without any there it asks the sources that are followed. What a card held
    /// may be long gone. Nothing of this is stored.
    pub fn companions(&self, capture: i64) -> Result<(Vec<String>, bool)> {
        let there = |table: &str, place: &str, holds: &str| -> Result<Vec<String>> {
            let pairs = self.all(
                &format!(
                    "SELECT k.path, p.path FROM assets a
                     CROSS JOIN {table} p ON p.asset_id = a.id AND {}
                     CROSS JOIN {table} k ON k.{place} = p.{place}
                         AND k.path > folium_stem(p.path) AND k.path < folium_stem(p.path) || '~'
                         AND {}
                     JOIN assets s ON s.id = k.asset_id AND s.kind = 8
                     WHERE a.photo_id = ?1 AND a.kind <> 8",
                    holds.replace('$', "p"),
                    holds.replace('$', "k"),
                ),
                [capture],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
            )?;
            let mut names: Vec<String> = pairs
                .into_iter()
                .filter(|(companion, photo)| folium_domain::is_beside(companion, photo))
                .map(|(path, _)| path.rsplit('/').next().unwrap_or(&path).to_owned())
                .collect();
            names.sort();
            names.dedup();
            Ok(names)
        };
        let drive =
            there("archive_copies", "volume", "$.state IN ('verified', 'found-identical')")?;
        if !drive.is_empty() {
            return Ok((drive, true));
        }
        let followed =
            "$.available AND $.source_id IN (SELECT source_id FROM feeds WHERE connected)";
        Ok((there("source_copies", "source_id", followed)?, false))
    }

    /// How many companions are known. They are files of the catalog and no photos.
    pub fn count_companions(&self) -> Result<u64> {
        self.db
            .prepare_cached("SELECT count(*) FROM assets WHERE kind = 8")
            .and_then(|mut s| s.query_row([], |r| r.get(0)))
            .map_err(failed)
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
