//! Asks the catalog what a rule asks, in SQL, and keeps rules in its tables.
//!
//! SQL has the same three answers as the rules: true, false and NULL. The one
//! place where it would lose the third is a question about any of several files,
//! so that is spelled out.

use crate::browse::kind_bit;
use crate::colours::ENOUGH;
use crate::{Result, failed};
use folium_domain::{Bounds, Colour, Criterion, MediaKind, Rule, VolumeId, YearDay, wanted_words};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, ToSql, params};

/// A condition with its values, built from fixed text only.
struct Sql<'a> {
    text: String,
    values: &'a mut Vec<(String, Box<dyn ToSql>)>,
    volume: &'a VolumeId,
    /// Judges every file of the catalog in one pass, in place of looking up the
    /// files of each capture.
    in_one_pass: bool,
}

/// A condition on `c`, a capture, that is true, false or NULL. `everything` says
/// that the answer is wanted for all captures and not only for the first few.
pub(crate) fn condition(
    rule: &Rule,
    volume: &VolumeId,
    everything: bool,
    values: &mut Vec<(String, Box<dyn ToSql>)>,
) -> String {
    // A date narrows the captures first, and then looking up their files is less work.
    // A colour has an index of its own, which finds also the few photos of a rare one at once.
    let coloured = |criterion: &Criterion| matches!(criterion, Criterion::Colour(_));
    let in_one_pass = (everything || asks(rule, coloured)) && !asks(rule, dated);
    let mut sql = Sql { text: String::new(), values, volume, in_one_pass };
    sql.capture(rule);
    sql.text
}

fn dated(criterion: &Criterion) -> bool {
    matches!(
        criterion,
        Criterion::Taken { .. } | Criterion::TimeOfYear { .. } | Criterion::TimeOfDay { .. }
    )
}

/// Whether a condition like that is anywhere in a rule.
fn asks(rule: &Rule, that: fn(&Criterion) -> bool) -> bool {
    match rule {
        Rule::Is(criterion) => that(criterion),
        Rule::All(rules) | Rule::Any(rules) | Rule::None(rules) => {
            rules.iter().any(|rule| asks(rule, that))
        }
    }
}

impl Sql<'_> {
    fn bind(&mut self, value: impl ToSql + 'static) -> String {
        let name = format!(":r{}", self.values.len());
        self.values.push((name.clone(), Box::new(value)));
        name
    }

    fn list(&mut self, rules: &[&Rule], word: &str, each: impl Fn(&mut Self, &Rule)) {
        self.text.push('(');
        for (index, rule) in rules.iter().enumerate() {
            if index > 0 {
                self.text.push_str(word);
            }
            each(self, rule);
        }
        self.text.push(')');
    }

    /// Whether any file of the capture satisfies all of these together.
    fn any_file(&mut self, rules: &[&Rule]) {
        if self.in_one_pass {
            let start = self.text.len();
            self.list(rules, " AND ", Self::file);
            let file = self.text.split_off(start);
            let found = "c.id IN (SELECT a.photo_id FROM assets a WHERE";
            self.text.push_str(&format!(
                "CASE WHEN {found} {file}) THEN 1 WHEN {found} {file} IS NULL) THEN NULL ELSE 0 END"
            ));
            return;
        }
        self.text.push_str("(SELECT CASE max(coalesce(");
        self.list(rules, " AND ", Self::file);
        self.text.push_str(
            ", 0.5)) WHEN 1 THEN 1 WHEN 0.5 THEN NULL ELSE 0 END
             FROM assets a WHERE a.photo_id = c.id)",
        );
    }

    fn capture(&mut self, rule: &Rule) {
        match rule {
            // This narrows the captures by an index before any file is looked at.
            Rule::Is(Criterion::Kind(kind)) => {
                let text = format!("(c.kinds & {} <> 0)", kind_bit(*kind));
                self.text.push_str(&text);
            }
            _ if rule.about_file() => self.any_file(&[rule]),
            Rule::Is(criterion) => self.fact(criterion),
            Rule::All(rules) => {
                let (files, others): (Vec<_>, Vec<_>) = rules.iter().partition(|r| r.about_file());
                // The capture's own facts are quicker to check.
                self.text.push('(');
                self.list(&others, " AND ", Self::capture);
                if !files.is_empty() {
                    self.text.push_str(" AND ");
                    self.any_file(&files);
                }
                self.text.push(')');
            }
            Rule::Any(rules) => {
                self.list(&rules.iter().collect::<Vec<_>>(), " OR ", Self::capture);
            }
            Rule::None(rules) => {
                self.text.push_str("NOT ");
                self.list(&rules.iter().collect::<Vec<_>>(), " OR ", Self::capture);
            }
        }
    }

    fn fact(&mut self, criterion: &Criterion) {
        // An unknown time is NULL here, so that every comparison with it is too.
        let text = match criterion {
            Criterion::Taken { from, before } => {
                let from = self.bind(from.clone());
                let mut text = format!("nullif(c.captured, '') >= {from}");
                if !before.is_empty() {
                    let before = self.bind(before.clone());
                    text = format!("{text} AND nullif(c.captured, '') < {before}");
                }
                format!("({text})")
            }
            Criterion::TimeOfYear { from, to } => {
                let day = |d: &YearDay| format!("{:02}-{:02}", d.month, d.day);
                let word = if from > to { "OR" } else { "AND" };
                let (from, to) = (self.bind(day(from)), self.bind(day(to)));
                let day = "substr(nullif(c.captured, ''), 6, 5)";
                format!("({day} >= {from} {word} {day} <= {to})")
            }
            Criterion::TimeOfDay { from, to } => {
                let word = if from > to { "OR" } else { "AND" };
                let hour = |h: &u8| format!("{h:02}");
                let (from, to) = (self.bind(hour(from)), self.bind(hour(to)));
                // A photo of which only the day is known is neither in nor out.
                let hour = "nullif(substr(c.captured, 12, 2), '')";
                format!("({hour} >= {from} {word} {hour} < {to})")
            }
            Criterion::Rating(bounds) => {
                let low = self.bind(bounds.low.unwrap_or(0.0));
                let high = self.bind(bounds.high.unwrap_or(5.0));
                format!("(c.rating BETWEEN {low} AND {high})")
            }
            Criterion::Flagged(true) => "c.flagged".into(),
            Criterion::Flagged(false) => "(NOT c.flagged)".into(),
            Criterion::Rejected(true) => "c.rejected".into(),
            Criterion::Rejected(false) => "(NOT c.rejected)".into(),
            Criterion::Keyword(name) => {
                let name = self.bind(name.clone());
                format!(
                    "(c.id IN (SELECT coalesce(m.lead_id, m.id) FROM keywords k
                     JOIN capture_keywords h ON h.keyword_id = k.id AND h.present
                     JOIN captures m ON m.id = h.capture_id WHERE k.name = {name}))"
                )
            }
            // An unknown place is NULL, so every answer about it is too.
            Criterion::Place(id) => format!("(c.place_id = {})", self.bind(*id)),
            Criterion::PlaceNamed(text) => {
                let mut words = String::new();
                for word in wanted_words(text) {
                    let word = self.bind(word);
                    words.push_str(&format!(" AND instr(words, {word}) > 0"));
                }
                format!(
                    "(CASE WHEN c.place_id IS NOT NULL THEN
                     c.place_id IN (SELECT id FROM places WHERE 1{words}) END)"
                )
            }
            Criterion::Position(true) => "(c.located = 2)".into(),
            Criterion::Position(false) => "(c.located = 1)".into(),
            _ => unreachable!("asked of a file"),
        };
        self.text.push_str(&text);
    }

    fn file(&mut self, rule: &Rule) {
        let criterion = match rule {
            Rule::Is(criterion) => criterion,
            Rule::All(rules) => {
                return self.list(&rules.iter().collect::<Vec<_>>(), " AND ", Self::file);
            }
            Rule::Any(rules) => {
                return self.list(&rules.iter().collect::<Vec<_>>(), " OR ", Self::file);
            }
            Rule::None(_) => unreachable!("asked of the capture"),
        };
        let text = match criterion {
            Criterion::Kind(kind) => format!("(a.kind = {})", kind_bit(*kind)),
            Criterion::Name(text) => {
                let text = self.bind(text.clone());
                format!("(instr(upper(a.name), upper({text})) > 0)")
            }
            Criterion::Camera(name) => self.stated("camera", name),
            Criterion::Lens(name) => self.stated("lens", name),
            Criterion::Iso(bounds) => self.within("iso", *bounds),
            Criterion::Aperture(bounds) => self.within("aperture", *bounds),
            Criterion::FocalLength(bounds) => self.within("focal_length", *bounds),
            Criterion::Exposure(bounds) => self.within("exposure", *bounds),
            Criterion::Colour(colour) => {
                let column = colour.as_str();
                format!("({} a.{column} >= {ENOUGH} END)", Self::known(column))
            }
            Criterion::Archived(wanted) => {
                let volume = self.bind(self.volume.as_str().to_owned());
                let held = format!(
                    "EXISTS (SELECT 1 FROM archive_copies v WHERE v.asset_id = a.id
                     AND v.volume = {volume} AND v.state IN ('verified', 'found-identical'))"
                );
                if *wanted {
                    format!("({held})")
                } else {
                    // One that is gone cannot get a copy (ADR 022).
                    format!("(a.departed IS NULL AND NOT {held})")
                }
            }
            Criterion::Source(identity) => {
                let identity = self.bind(identity.clone());
                format!(
                    "(EXISTS (SELECT 1 FROM source_copies s JOIN sources o ON o.id = s.source_id
                     WHERE s.asset_id = a.id AND s.available AND o.identity = {identity}))"
                )
            }
            Criterion::Taken { .. }
            | Criterion::TimeOfYear { .. }
            | Criterion::TimeOfDay { .. }
            | Criterion::Rating(_)
            | Criterion::Flagged(_)
            | Criterion::Rejected(_)
            | Criterion::Keyword(_)
            | Criterion::Place(_)
            | Criterion::PlaceNamed(_)
            | Criterion::Position(_) => unreachable!("asked of the capture"),
        };
        self.text.push_str(&text);
    }

    /// What a file does not state is NULL, and what it cannot have is false.
    fn known(column: &str) -> String {
        format!("CASE WHEN a.kind >= 8 AND a.{column} IS NULL THEN 0 ELSE")
    }

    fn stated(&mut self, column: &str, wanted: &str) -> String {
        let wanted = self.bind(wanted.to_owned());
        format!("({} a.{column} = {wanted} END)", Self::known(column))
    }

    fn within(&mut self, column: &str, bounds: Bounds) -> String {
        let Bounds { low, high } = bounds.widened();
        let mut text = String::new();
        if let Some(low) = low {
            text = format!("a.{column} >= {}", self.bind(low));
        }
        if let Some(high) = high {
            let word = if text.is_empty() { "" } else { " AND " };
            text = format!("{text}{word}a.{column} <= {}", self.bind(high));
        }
        format!("({} {text} END)", Self::known(column))
    }
}

/// One row of a stored rule.
#[derive(Default)]
struct Part {
    name: &'static str,
    text: Option<String>,
    until: Option<String>,
    bounds: Bounds,
}

fn part(rule: &Rule) -> Part {
    let named = |name| Part { name, ..Part::default() };
    let said = |name, text: &str| Part { name, text: Some(text.into()), ..Part::default() };
    let range = |name, bounds: &Bounds| Part { name, bounds: *bounds, ..Part::default() };
    let criterion = match rule {
        Rule::All(_) => return named("all"),
        Rule::Any(_) => return named("any"),
        Rule::None(_) => return named("none"),
        Rule::Is(criterion) => criterion,
    };
    match criterion {
        Criterion::Kind(kind) => said("kind", kind.as_str()),
        Criterion::Name(text) => said("name", text),
        Criterion::Camera(name) => said("camera", name),
        Criterion::Lens(name) => said("lens", name),
        Criterion::Iso(bounds) => range("iso", bounds),
        Criterion::Aperture(bounds) => range("aperture", bounds),
        Criterion::FocalLength(bounds) => range("focal-length", bounds),
        Criterion::Exposure(bounds) => range("exposure", bounds),
        Criterion::Colour(colour) => said("colour", colour.as_str()),
        Criterion::Archived(true) => named("archived"),
        Criterion::Archived(false) => named("not-archived"),
        Criterion::Source(identity) => said("source", identity),
        Criterion::Taken { from, before } => {
            Part { until: Some(before.clone()), ..said("taken", from) }
        }
        Criterion::TimeOfYear { from, to } => {
            let day = |d: &YearDay| Some(f64::from(d.month) * 100.0 + f64::from(d.day));
            range("time-of-year", &Bounds { low: day(from), high: day(to) })
        }
        Criterion::TimeOfDay { from, to } => {
            let hour = |h: &u8| Some(f64::from(*h));
            range("time-of-day", &Bounds { low: hour(from), high: hour(to) })
        }
        Criterion::Rating(bounds) => range("rating", bounds),
        Criterion::Flagged(true) => named("flagged"),
        Criterion::Flagged(false) => named("not-flagged"),
        Criterion::Rejected(true) => named("rejected"),
        Criterion::Rejected(false) => named("not-rejected"),
        Criterion::Keyword(name) => said("keyword", name),
        Criterion::Place(id) => said("place", &id.to_string()),
        Criterion::PlaceNamed(text) => said("place-named", text),
        Criterion::Position(true) => named("position"),
        Criterion::Position(false) => named("no-position"),
    }
}

/// Reads a condition back. `None` means that the row is damaged or newer than
/// this version of Folium, and then the whole rule is refused.
fn criterion(name: &str, part: Part) -> Option<Criterion> {
    let Part { text, until, bounds, .. } = part;
    let day = |value: Option<f64>| {
        let value = value? as u16;
        Some(YearDay { month: (value / 100) as u8, day: (value % 100) as u8 })
    };
    Some(match name {
        "kind" => {
            let known = [MediaKind::Raw, MediaKind::Image, MediaKind::Video];
            Criterion::Kind(known.into_iter().find(|kind| Some(kind.as_str()) == text.as_deref())?)
        }
        "name" => Criterion::Name(text?),
        "camera" => Criterion::Camera(text?),
        "lens" => Criterion::Lens(text?),
        "iso" => Criterion::Iso(bounds),
        "aperture" => Criterion::Aperture(bounds),
        "focal-length" => Criterion::FocalLength(bounds),
        "exposure" => Criterion::Exposure(bounds),
        "colour" => Criterion::Colour(
            Colour::ALL.into_iter().find(|colour| Some(colour.as_str()) == text.as_deref())?,
        ),
        "archived" => Criterion::Archived(true),
        "not-archived" => Criterion::Archived(false),
        "source" => Criterion::Source(text?),
        "taken" => Criterion::Taken { from: text?, before: until? },
        "time-of-year" => Criterion::TimeOfYear { from: day(bounds.low)?, to: day(bounds.high)? },
        "time-of-day" => Criterion::TimeOfDay { from: bounds.low? as u8, to: bounds.high? as u8 },
        "rating" => Criterion::Rating(bounds),
        "flagged" => Criterion::Flagged(true),
        "not-flagged" => Criterion::Flagged(false),
        "rejected" => Criterion::Rejected(true),
        "not-rejected" => Criterion::Rejected(false),
        "keyword" => Criterion::Keyword(text?),
        "place" => Criterion::Place(text?.parse().ok()?),
        "place-named" => Criterion::PlaceNamed(text?),
        "position" => Criterion::Position(true),
        "no-position" => Criterion::Position(false),
        _ => return None,
    })
}

/// Adds a rule to a Smart Album. The one before it stays.
pub(crate) fn store(db: &Connection, collection: i64, rule: &Rule) -> Result<()> {
    rule.check().map_err(failed)?;
    db.execute("INSERT INTO rules (collection_id) VALUES (?1)", [collection]).map_err(failed)?;
    store_part(db, db.last_insert_rowid(), None, rule)
}

fn store_part(db: &Connection, id: i64, parent: Option<i64>, rule: &Rule) -> Result<()> {
    let Part { name, text, until, bounds } = part(rule);
    db.prepare_cached(
        "INSERT INTO rule_parts (rule_id, parent_id, part, text, until, low, high)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
    )
    .and_then(|mut s| s.execute(params![id, parent, name, text, until, bounds.low, bounds.high]))
    .map_err(failed)?;
    let own = Some(db.last_insert_rowid());
    match rule {
        Rule::All(rules) | Rule::Any(rules) | Rule::None(rules) => {
            rules.iter().try_for_each(|rule| store_part(db, id, own, rule))
        }
        Rule::Is(_) => Ok(()),
    }
}

/// The rule that a Smart Album follows now.
pub(crate) fn load(db: &Connection, collection: i64) -> Result<Rule> {
    type Row = (i64, Option<i64>, String, Part);
    let parts: Vec<Row> = db
        .prepare_cached(
            "SELECT id, parent_id, part, text, until, low, high FROM rule_parts
             WHERE rule_id = (SELECT max(id) FROM rules WHERE collection_id = ?1) ORDER BY id",
        )
        .and_then(|mut s| {
            s.query_map([collection], |r| {
                let bounds = Bounds { low: r.get(5)?, high: r.get(6)? };
                let part = Part { name: "", text: r.get(3)?, until: r.get(4)?, bounds };
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, part))
            })?
            .collect()
        })
        .map_err(failed)?;
    // Children follow their parents, so building from the end meets them first.
    let mut waiting: Vec<(Option<i64>, Rule)> = Vec::new();
    for (id, parent, name, part) in parts.into_iter().rev() {
        let mut children = Vec::new();
        while let Some(at) = waiting.iter().rposition(|(of, _)| *of == Some(id)) {
            children.push(waiting.remove(at).1);
        }
        let rule = match name.as_str() {
            "all" => Rule::All(children),
            "any" => Rule::Any(children),
            "none" => Rule::None(children),
            _ => match criterion(&name, part) {
                Some(criterion) => Rule::Is(criterion),
                None => break,
            },
        };
        waiting.push((parent, rule));
    }
    match waiting.pop() {
        Some((None, rule)) if waiting.is_empty() && rule.check().is_ok() => Ok(rule),
        _ => Err(CatalogError("the rule of this Smart Album cannot be read".into())),
    }
}
