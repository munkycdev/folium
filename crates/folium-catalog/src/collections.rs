//! Albums, Smart Albums and discoveries (ADR 005).
//!
//! Everything here decides what is shown together. It never touches a file, and
//! no choice made here says anything about a copy or its verification.

use crate::browse::CHOICE;
use crate::{Filter, Result, Set, SqliteCatalog, Unit, Within, failed, rules};
use folium_domain::{
    Answer, Bounds, CaptureFacts, CaptureTime, CardId, Criterion, FileFacts, MediaKind, Rule,
    VolumeId, YearDay,
};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, OptionalExtension, params};

/// An album or a Smart Album.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Collection {
    /// Stable identifier.
    pub id: i64,
    /// The photographer's name for it.
    pub name: String,
    /// Whether a rule decides what belongs.
    pub smart: bool,
    /// Whether the photographer took it out of the way.
    pub put_away: bool,
}

/// The photographer's word on a capture in a collection.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Choice {
    /// It belongs, whatever the rule says.
    Include,
    /// It does not belong, whatever the rule says.
    Exclude,
    /// Nothing was said. In a Smart Album the rule decides.
    None,
}

impl Choice {
    fn as_str(self) -> &'static str {
        match self {
            Self::Include => "include",
            Self::Exclude => "exclude",
            Self::None => "none",
        }
    }
}

/// How many captures a rule finds.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Found {
    /// These belong.
    pub captures: u64,
    /// The catalog knows too little about these to say.
    pub undecided: u64,
}

/// What the photos of a discovery have in common.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Theme {
    /// Around this day, in several years.
    TimeOfYear {
        /// The middle of it.
        day: YearDay,
        /// In how many years.
        years: u32,
    },
    /// A day with far more photos than most, as `YYYY-MM-DD`.
    FullDay(String),
    /// A lens that was with the photographer over several years.
    Lens {
        /// Its name.
        name: String,
        /// In how many years.
        years: u32,
    },
    /// Exposures of a second or more.
    LongExposures,
}

/// A suggestion for Explore. It is worked out when asked for, and it stays a
/// suggestion until the photographer saves it.
#[derive(Clone, Debug, PartialEq)]
pub struct Discovery {
    /// The same suggestion has the same key next time.
    pub key: String,
    /// What it is about.
    pub theme: Theme,
    /// What it looks for. Saving keeps exactly this.
    pub rule: Rule,
    /// How many captures it finds now.
    pub captures: u64,
}

/// Fewer photos than this are not worth a suggestion.
const ENOUGH: u64 = 5;

/// Gives a photo what was said about another one in each collection up to a time, if there is one, unless something
/// was said about it there since. The other keeps its own. Doing it again changes nothing.
pub(crate) fn hand_on(db: &Connection, from: i64, to: i64, until: Option<i64>) -> Result<()> {
    let since = choices(db, to)?;
    for (collection, choice, at) in choices(db, from)? {
        let is_later = since.iter().all(|&(other, _, since)| other != collection || at > since);
        if is_later && until.is_none_or(|until| at <= until) {
            write_choice(db, collection, to, &choice, Some(at))?;
        }
    }
    Ok(())
}

/// For each collection in which something was said about a photo: what counts, and when the last
/// word was.
fn choices(db: &Connection, photo: i64) -> Result<Vec<(i64, String, i64)>> {
    let mut said: Vec<(i64, String, i64)> = db
        .prepare_cached(
            // What counts comes first, as in every view.
            "SELECT x.collection_id, x.choice, max(x.changed_at) OVER (PARTITION BY x.collection_id)
             FROM captures m CROSS JOIN collection_choices x ON x.capture_id = m.id
             WHERE m.id = ?1 OR m.lead_id = ?1
             ORDER BY x.collection_id, x.choice = 'none', x.changed_at DESC, x.choice DESC",
        )
        .and_then(|mut s| {
            s.query_map([photo], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect()
        })
        .map_err(failed)?;
    said.dedup_by_key(|(collection, ..)| *collection);
    Ok(said)
}

/// Writes a word on a photo in a collection, as of a time or of now.
fn write_choice(
    db: &Connection,
    collection: i64,
    photo: i64,
    choice: &str,
    at: Option<i64>,
) -> Result<()> {
    // A companion that was chosen before the two were joined has no say
    // of its own any more.
    db.prepare_cached(
        "UPDATE collection_choices SET choice = 'none', changed_at = coalesce(?3, unixepoch())
         WHERE collection_id = ?1
         AND capture_id IN (SELECT id FROM captures WHERE lead_id = ?2)",
    )
    .and_then(|mut s| s.execute(params![collection, photo, at]))
    .and_then(|_| {
        db.prepare_cached(
            "INSERT INTO collection_choices (collection_id, capture_id, choice, changed_at)
             VALUES (?1, ?2, ?3, coalesce(?4, unixepoch()))
             ON CONFLICT DO UPDATE SET choice = excluded.choice, changed_at = excluded.changed_at",
        )?
        .execute(params![collection, photo, choice, at])
    })
    .map(drop)
    .map_err(failed)
}

impl SqliteCatalog {
    /// Every collection, in the order it was made.
    pub fn collections(&self) -> Result<Vec<Collection>> {
        self.all(
            "SELECT id, name, kind = 'smart', put_away FROM collections ORDER BY id",
            [],
            |r| {
                Ok(Collection {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    smart: r.get(2)?,
                    put_away: r.get(3)?,
                })
            },
        )
    }

    /// Makes an album with these captures.
    pub fn create_album(&mut self, name: &str, captures: &[i64]) -> Result<i64> {
        let id = self.create(name, "album", None, None)?;
        self.choose(id, captures, Choice::Include)?;
        Ok(id)
    }

    /// Makes a Smart Album. `discovery` is the key of the suggestion it came from.
    pub fn create_smart_album(
        &mut self,
        name: &str,
        rule: &Rule,
        discovery: Option<&str>,
    ) -> Result<i64> {
        self.create(name, "smart", Some(rule), discovery)
    }

    fn create(
        &mut self,
        name: &str,
        kind: &str,
        rule: Option<&Rule>,
        discovery: Option<&str>,
    ) -> Result<i64> {
        let name = usable(name)?;
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute(
            "INSERT INTO collections (kind, name, discovery) VALUES (?1, ?2, ?3)",
            params![kind, name, discovery],
        )
        .map_err(failed)?;
        let id = tx.last_insert_rowid();
        if let Some(rule) = rule {
            rules::store(&tx, id, rule)?;
        }
        tx.commit().map_err(failed)?;
        Ok(id)
    }

    /// Gives a collection another name.
    pub fn rename_collection(&mut self, id: i64, name: &str) -> Result<()> {
        let name = usable(name)?;
        self.one(self.run("UPDATE collections SET name = ?2 WHERE id = ?1", params![id, name])?)
    }

    /// Takes a collection out of the way, or brings it back as it was. No
    /// collection is ever removed from the catalog.
    pub fn put_collection_away(&mut self, id: i64, away: bool) -> Result<()> {
        self.one(self.run("UPDATE collections SET put_away = ?2 WHERE id = ?1", params![id, away])?)
    }

    fn one(&self, changed: usize) -> Result<()> {
        if changed == 1 { Ok(()) } else { Err(CatalogError("there is no such album".into())) }
    }

    /// The rule of a Smart Album, or `None` for an album.
    pub fn rule(&self, collection: i64) -> Result<Option<Rule>> {
        if self.kind(collection)? == "album" {
            return Ok(None);
        }
        rules::load(&self.db, collection).map(Some)
    }

    /// Changes what a Smart Album looks for, and its name if one is given. Either
    /// all of it changes or nothing. The photographer's choices stay.
    pub fn change_rule(&mut self, collection: i64, name: Option<&str>, rule: &Rule) -> Result<()> {
        let name = name.map(usable).transpose()?;
        if self.kind(collection)? != "smart" {
            return Err(CatalogError("an album has no rule".into()));
        }
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute(
            "UPDATE collections SET name = coalesce(?2, name) WHERE id = ?1",
            params![collection, name],
        )
        .map_err(failed)?;
        rules::store(&tx, collection, rule)?;
        tx.commit().map_err(failed)
    }

    fn kind(&self, collection: i64) -> Result<String> {
        self.db
            .prepare_cached("SELECT kind FROM collections WHERE id = ?1")
            .and_then(|mut s| s.query_row([collection], |r| r.get(0)).optional())
            .map_err(failed)?
            .ok_or_else(|| CatalogError("there is no such album".into()))
    }

    /// Records the photographer's word on some captures, and returns what it was
    /// before for each of them. Giving that back undoes the change.
    pub fn choose(
        &mut self,
        collection: i64,
        captures: &[i64],
        choice: Choice,
    ) -> Result<Vec<(i64, Choice)>> {
        let changes: Vec<_> = captures.iter().map(|&capture| (capture, choice)).collect();
        self.choose_each(collection, &changes)
    }

    /// The same with a choice for each capture.
    pub fn choose_each(
        &mut self,
        collection: i64,
        changes: &[(i64, Choice)],
    ) -> Result<Vec<(i64, Choice)>> {
        if self.kind(collection)? == "album"
            && changes.iter().any(|(_, choice)| *choice == Choice::Exclude)
        {
            return Err(CatalogError("an album has no rule to make an exception from".into()));
        }
        let before = changes
            .iter()
            .map(|&(capture, _)| Ok((capture, self.choice(collection, capture)?)))
            .collect::<Result<Vec<_>>>()?;
        let tx = self.db.transaction().map_err(failed)?;
        for (capture, choice) in changes {
            write_choice(&tx, collection, *capture, choice.as_str(), None)?;
        }
        tx.commit().map_err(failed)?;
        Ok(before)
    }

    /// What the photographer said about a capture in a collection.
    pub fn choice(&self, collection: i64, capture: i64) -> Result<Choice> {
        let said: Option<bool> = self
            .db
            .prepare_cached(&format!("SELECT {CHOICE} FROM captures c WHERE c.id = :capture"))
            .and_then(|mut s| {
                let values = rusqlite::named_params! {
                    ":collection": collection, ":capture": capture
                };
                s.query_row(values, |r| r.get(0))
            })
            .map_err(failed)?;
        Ok(match said {
            Some(true) => Choice::Include,
            Some(false) => Choice::Exclude,
            None => Choice::None,
        })
    }

    /// How many captures belong to a set, and how many cannot be decided.
    pub fn count(&self, set: &Set, archive: &VolumeId) -> Result<Found> {
        let mut found = Found::default();
        for undecided in [false, true] {
            let within = Within { set: set.clone(), undecided, archive: archive.clone() };
            let filter = Filter { within: vec![within], ..Filter::default() };
            let years = self.timeline(&filter, Unit::Year)?;
            let captures = years.iter().map(|year| year.captures).sum();
            if undecided { found.undecided = captures } else { found.captures = captures }
        }
        Ok(found)
    }

    /// Everything a rule can ask about one capture, for explaining an answer.
    pub fn facts(&self, capture: i64, archive: &VolumeId) -> Result<CaptureFacts> {
        let (captured, rating, flagged, rejected) = self
            .db
            .prepare_cached(
                "SELECT captured, rating, flagged, rejected FROM captures WHERE id = ?1",
            )
            .and_then(|mut s| {
                s.query_row([capture], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
            })
            .map_err(failed)?;
        let (position, place) = self.place_facts(capture)?;
        let files = self.all(
            "SELECT a.id, a.name, a.kind, a.camera, a.lens, a.iso, a.aperture, a.focal_length,
                 a.exposure, EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
                     AND v.volume = ?2 AND v.state IN ('verified', 'found-identical')),
                 a.amber, a.terracotta, a.moss, a.teal, a.blue, a.violet, a.slate
             FROM captures m JOIN assets a ON a.capture_id = m.id
             WHERE m.id = ?1 OR m.lead_id = ?1 ORDER BY a.id",
            params![capture, archive.as_str()],
            |r| {
                let facts = FileFacts {
                    name: r.get(1)?,
                    kind: match r.get::<_, i64>(2)? {
                        1 => MediaKind::Raw,
                        2 => MediaKind::Image,
                        4 => MediaKind::Video,
                        8 => MediaKind::Sidecar,
                        _ => MediaKind::Unrecognised,
                    },
                    camera: r.get(3)?,
                    lens: r.get(4)?,
                    iso: r.get(5)?,
                    aperture: r.get(6)?,
                    focal_length: r.get(7)?,
                    exposure: r.get(8)?,
                    archived: r.get(9)?,
                    colours: crate::colours::found(r, 10)?,
                    sources: Vec::new(),
                };
                Ok((r.get::<_, i64>(0)?, facts))
            },
        )?;
        let files = files.into_iter().map(|(asset, mut file)| {
            file.sources = self.all(
                "SELECT DISTINCT o.identity FROM source_copies s JOIN sources o ON o.id = s.source_id
                 WHERE s.asset_id = ?1 AND s.available",
                [asset],
                |r| r.get(0),
            )?;
            Ok(file)
        });
        Ok(CaptureFacts {
            captured,
            files: files.collect::<Result<_>>()?,
            rating,
            flagged,
            rejected,
            keywords: self.keywords(capture)?,
            position,
            place,
        })
    }

    /// Whether a capture belongs to a Smart Album by its rule alone.
    pub fn judge(&self, collection: i64, capture: i64, archive: &VolumeId) -> Result<Answer> {
        let facts = self.facts(capture, archive)?;
        Ok(self.rule(collection)?.map_or(Answer::No, |rule| rule.judge(&facts)))
    }

    /// The cameras that files name, the most used first.
    pub fn cameras(&self) -> Result<Vec<String>> {
        self.gear("camera")
    }

    /// The lenses that files name, the most used first.
    pub fn lenses(&self) -> Result<Vec<String>> {
        self.gear("lens")
    }

    /// The cameras or the lenses, in no useful order, without looking at every file. What only
    /// files name that are gone from everywhere is left out, as in every view (ADR 022).
    pub(crate) fn names_of(&self, column: &str) -> Result<Vec<String>> {
        let sql = format!(
            "WITH RECURSIVE known(name) AS (SELECT min({column}) FROM assets
                 UNION ALL SELECT (SELECT min({column}) FROM assets WHERE {column} > known.name)
                     FROM known WHERE known.name IS NOT NULL)
             SELECT name FROM known WHERE name IS NOT NULL AND EXISTS
                 (SELECT 1 FROM assets a WHERE a.{column} = known.name AND a.departed IS NULL)"
        );
        self.all(&sql, [], |r| r.get(0))
    }

    fn gear(&self, column: &str) -> Result<Vec<String>> {
        let sql = format!(
            "SELECT {column} FROM assets WHERE {column} IS NOT NULL
             GROUP BY {column} HAVING EXISTS (SELECT 1 FROM assets o
                 WHERE o.{column} = assets.{column} AND o.departed IS NULL)
             ORDER BY count(*) DESC, {column}"
        );
        self.all(&sql, [], |r| r.get(0))
    }

    /// Every card and source that was ever seen, as identity and label.
    pub fn known_sources(&self) -> Result<Vec<(String, String)>> {
        self.all("SELECT identity, label FROM sources ORDER BY label, id", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
    }

    /// The card of the most recent import.
    pub fn last_card(&self) -> Result<Option<CardId>> {
        let found = self.all(
            "SELECT s.identity FROM batches b JOIN sources s ON s.id = b.source_id
             WHERE s.id NOT IN (SELECT source_id FROM feeds) ORDER BY b.id DESC LIMIT 1",
            [],
            |r| r.get::<_, String>(0),
        )?;
        Ok(found.into_iter().next().map(CardId::new))
    }

    /// The friendly name of a card.
    pub fn card_name(&self, card: &CardId) -> Result<String> {
        self.db
            .prepare_cached("SELECT label FROM sources WHERE identity = ?1")
            .and_then(|mut s| s.query_row([card.as_str()], |r| r.get(0)))
            .map_err(failed)
    }

    /// What is worth suggesting on this day of the year. Suggestions that were
    /// saved are left out, and so are dismissed ones, unless half as many photos
    /// again have turned up since.
    pub fn discoveries(&self, today: YearDay, archive: &VolumeId) -> Result<Vec<Discovery>> {
        let mut found = Vec::new();
        for (key, theme, rule) in self.themes(today)? {
            let captures = self.count(&Set::Rule(rule.clone()), archive)?.captures;
            let answered = self.exists(
                "SELECT 1 FROM collections WHERE discovery = ?1
                 UNION ALL SELECT 1 FROM dismissals WHERE discovery = ?1 AND dismissed
                     AND 2 * ?2 < 3 * photos",
                params![key, captures],
            )?;
            if captures >= ENOUGH && !answered {
                found.push(Discovery { key, theme, rule, captures });
            }
        }
        Ok(found)
    }

    fn themes(&self, today: YearDay) -> Result<Vec<(String, Theme, Rule)>> {
        let mut themes = Vec::new();
        let days = self.timeline(&Filter::default(), Unit::Day)?;
        let days: Vec<_> = days.into_iter().filter(|day| !day.period.is_empty()).collect();

        let (from, to) = (shifted(today, -3), shifted(today, 3));
        let season = Rule::Is(Criterion::TimeOfYear { from, to });
        let mut years: Vec<_> = days
            .iter()
            .filter(|day| {
                let facts = CaptureFacts { captured: day.period.clone(), ..Default::default() };
                season.judge(&facts) == Answer::Yes
            })
            .map(|day| &day.period[..4])
            .collect();
        years.dedup();
        if years.len() > 1 {
            let theme = Theme::TimeOfYear { day: today, years: years.len() as u32 };
            themes.push((format!("days:{:02}-{:02}", today.month, today.day), theme, season));
        }

        let mut sizes: Vec<_> = days.iter().map(|day| day.captures).collect();
        sizes.sort_unstable();
        let usual = sizes.get(sizes.len() / 2).copied().unwrap_or(0);
        let mut full: Vec<_> =
            days.iter().filter(|day| day.captures >= 10.max(2 * usual)).collect();
        full.sort_by(|a, b| b.captures.cmp(&a.captures).then(b.period.cmp(&a.period)));
        for day in full.into_iter().take(3) {
            let rule = Criterion::Taken { from: day.period.clone(), before: next_day(&day.period) };
            let theme = Theme::FullDay(day.period.clone());
            themes.push((format!("day:{}", day.period), theme, Rule::Is(rule)));
        }

        // A lens that took nearly everything says nothing.
        let lenses: Vec<(String, u32)> = self.all(
            "SELECT a.lens, count(DISTINCT substr(m.captured, 1, 4)) AS years
             FROM assets a JOIN captures m ON m.id = a.capture_id
             WHERE a.lens IS NOT NULL AND m.captured <> '' AND a.departed IS NULL
             GROUP BY a.lens
             HAVING years > 1 AND count(*) * 10 < 7 * (SELECT count(*) FROM assets
                 WHERE lens IS NOT NULL AND departed IS NULL)
             ORDER BY years DESC, count(*) DESC, a.lens LIMIT 2",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        for (name, years) in lenses {
            let rule = Rule::Is(Criterion::Lens(name.clone()));
            themes.push((format!("lens:{name}"), Theme::Lens { name, years }, rule));
        }

        let long = Bounds { low: Some(1.0), high: None };
        let rule = Rule::Is(Criterion::Exposure(long));
        themes.push(("long-exposures".into(), Theme::LongExposures, rule));
        Ok(themes)
    }

    /// Remembers that a suggestion was not wanted, or takes that back.
    pub fn dismiss_discovery(&mut self, key: &str, photos: u64, dismissed: bool) -> Result<()> {
        self.run(
            "INSERT INTO dismissals (discovery, photos, dismissed) VALUES (?1, ?2, ?3)
             ON CONFLICT DO UPDATE SET photos = excluded.photos, dismissed = excluded.dismissed,
                 changed_at = unixepoch()",
            params![key, photos, dismissed],
        )
        .map(drop)
    }
}

fn usable(name: &str) -> Result<&str> {
    let name = name.trim();
    if name.is_empty() { Err(CatalogError("an album needs a name".into())) } else { Ok(name) }
}

fn length(month: u8) -> i16 {
    match month {
        // Every year may be a leap year here.
        2 => 29,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

/// The day of the year a few days away.
pub(crate) fn shifted(from: YearDay, days: i16) -> YearDay {
    let (mut month, mut day) = (from.month, i16::from(from.day) + days);
    while day < 1 {
        month = if month == 1 { 12 } else { month - 1 };
        day += length(month);
    }
    while day > length(month) {
        day -= length(month);
        month = if month == 12 { 1 } else { month + 1 };
    }
    YearDay { month, day: day as u8 }
}

/// The date after a date.
pub(crate) fn next_day(date: &str) -> String {
    let part = |range| date.get(range).and_then(|text: &str| text.parse().ok()).unwrap_or(0);
    let (year, month, day): (u32, u32, u32) = (part(0..4), part(5..7), part(8..10));
    [(year, month, day + 1), (year, month + 1, 1)]
        .map(|(year, month, day)| format!("{year:04}-{month:02}-{day:02}"))
        .into_iter()
        .find(|date| format!("{date}T00:00:00").parse::<CaptureTime>().is_ok())
        .unwrap_or_else(|| format!("{:04}-01-01", year + 1))
}
