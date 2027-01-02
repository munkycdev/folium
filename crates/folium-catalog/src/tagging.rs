//! Tags that a model suggests (ADR 034). What it said lies beside the catalog with the small pictures
//! and can be made again. What the photographer said about it is in the catalog.

use crate::browse::PHOTO;
use crate::sought::near;
use crate::{Filter, Order, Result, SqliteCatalog, failed};
use folium_domain::{MOST_TAGS, same_tag, sought_tag, sought_words, tidy_tags, without_persons};
use rusqlite::{Connection, OptionalExtension, params};
use std::collections::{HashMap, VecDeque};
use std::time::{Duration, Instant};

/// What is known in this session.
#[derive(Default)]
pub(crate) struct State {
    /// Whether the photographer wants them at all.
    on: bool,
    /// Whether the words of all looks were put in order.
    is_read: bool,
    /// The number of each tag, by what it has in common with its other spellings.
    numbers: HashMap<String, i64>,
    /// The next photos to look at.
    queue: VecDeque<i64>,
    /// Photos that the model failed at, and when they have another turn.
    put_off: HashMap<i64, Instant>,
}

/// A picture that the model has not seen.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PictureToSee {
    /// The file it shows.
    pub asset: i64,
    /// The picture of the original, as a JPEG. Never that of an edit.
    pub jpeg: Vec<u8>,
}

/// How a look ended.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Seen {
    /// These words came, perhaps none.
    Words(Vec<String>),
    /// The model does not talk about what is in the picture.
    Refused,
}

/// One look at a picture.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagLook {
    /// The file.
    pub asset: i64,
    /// Which model, system and instructions.
    pub model: String,
    /// The longer side of the picture that it saw.
    pub side: u32,
    /// What came of it.
    pub seen: Seen,
}

/// A suggested tag.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SuggestedTag {
    /// As it would be kept: in the photographer's own spelling, if there is one.
    pub tag: String,
    /// For how many of the photos that were asked about.
    pub photos: u64,
}

/// How far the looking is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct TagProgress {
    /// Photos that were looked at.
    pub seen: u64,
    /// Photos that wait for it.
    pub waiting: u64,
}

/// A look that still fits its file.
const LOOKED: &str = "EXISTS (SELECT 1 FROM assets a JOIN thumbnails.looks l
     ON l.asset_id = a.id AND l.sha256 = a.sha256 WHERE a.photo_id = c.id)";
/// It is in the library and has a picture.
const SHOWN: &str = "c.lead_id IS NULL AND c.departed IS NULL
     AND EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id AND a.thumbnail = 1)";
/// Nobody said no to the tag `w` for the photo `s.photo_id`.
const NOT_REFUSED: &str = "NOT EXISTS (SELECT 1 FROM captures m
     JOIN tag_answers n ON n.capture_id = m.id
     WHERE (m.id = a.photo_id OR m.lead_id = a.photo_id)
         AND n.answer <> 'none' AND folium_tag(n.word) = w.same)";
/// All that were refused. For a search this is faster than to ask about each photo.
/// With one value in place of two, SQLite can look it up.
const REFUSED: &str = "SELECT coalesce(m.lead_id, m.id) || ' ' || folium_tag(n.word)
     FROM tag_answers n JOIN captures m ON m.id = n.capture_id WHERE n.answer <> 'none'";
/// The most words that are kept of one look.
const MOST_WORDS: usize = 16;
/// The photo has it as a keyword already.
const KEPT: &str = "EXISTS (SELECT 1 FROM captures m
     JOIN capture_keywords h ON h.capture_id = m.id AND h.present
     JOIN keywords k ON k.id = h.keyword_id
     WHERE (m.id = a.photo_id OR m.lead_id = a.photo_id) AND folium_tag(k.name) = w.same)";
/// How many photos are picked at once as the next.
const AHEAD: i64 = 50;

fn list(photos: &[i64]) -> String {
    format!("[{}]", photos.iter().map(i64::to_string).collect::<Vec<_>>().join(","))
}

/// Gives an answer to all files of photos that have none yet, and returns these.
fn answer(db: &Connection, photos: &[i64], tag: &str, answer: &str) -> Result<Vec<i64>> {
    let word = tag.trim().to_lowercase();
    let mut changed = Vec::new();
    for photo in photos {
        let new: Vec<i64> = db
            .prepare_cached(
                "INSERT INTO tag_answers (capture_id, word, answer)
                 SELECT m.id, ?2, ?3 FROM captures q
                 JOIN captures m ON m.id = coalesce(q.lead_id, q.id)
                     OR m.lead_id = coalesce(q.lead_id, q.id)
                 LEFT JOIN tag_answers o ON o.capture_id = m.id AND o.word = ?2
                 WHERE q.id = ?1 AND coalesce(o.answer, 'none') = 'none'
                 ON CONFLICT (capture_id, word) DO UPDATE
                 SET answer = excluded.answer, changed_at = unixepoch() RETURNING capture_id",
            )
            .and_then(|mut s| s.query_map(params![photo, word, answer], |r| r.get(0))?.collect())
            .map_err(failed)?;
        changed.extend(new);
    }
    Ok(changed)
}

/// Gives a photo what was said about the suggestions of another one up to a time, if there is one, unless
/// something was said about the same one since. The other keeps its own. Doing it again changes nothing.
pub(crate) fn hand_on(db: &Connection, from: i64, to: i64, until: Option<i64>) -> Result<()> {
    db.prepare_cached(
        // With `max`, SQLite takes the other columns from the row that has it.
        "INSERT INTO tag_answers (capture_id, word, answer, changed_at)
         SELECT t.id, h.word, h.answer, max(h.changed_at)
         FROM captures f JOIN tag_answers h ON h.capture_id = f.id
         CROSS JOIN captures t
         WHERE (f.id = ?1 OR f.lead_id = ?1) AND (t.id = ?2 OR t.lead_id = ?2)
         GROUP BY t.id, h.word
         HAVING (?3 IS NULL OR max(h.changed_at) <= ?3) AND max(h.changed_at) > coalesce(
             (SELECT max(o.changed_at) FROM captures u
              JOIN tag_answers o ON o.capture_id = u.id AND o.word = h.word
              WHERE u.id = ?2 OR u.lead_id = ?2), 0)
         ON CONFLICT (capture_id, word) DO UPDATE
         SET answer = excluded.answer, changed_at = excluded.changed_at",
    )
    .and_then(|mut s| s.execute(params![from, to, until]))
    .map(drop)
    .map_err(failed)
}

/// Puts the tags of one file in order for searching.
fn note(db: &Connection, state: &mut State, asset: i64, words: &str) -> Result<()> {
    for (at, tag) in tidy_tags(words.lines()).into_iter().enumerate() {
        let same = same_tag(&tag);
        let number = if let Some(number) = state.numbers.get(&same) {
            // One of something is the better name for a tag.
            db.prepare_cached(
                "UPDATE temp.tags SET name = ?2 WHERE id = ?1 AND length(name) > length(?2)",
            )
            .and_then(|mut s| s.execute(params![number, tag]))
            .map_err(failed)?;
            *number
        } else {
            db.prepare_cached("INSERT INTO temp.tags (name, same) VALUES (?1, ?2)")
                .and_then(|mut s| s.insert([&tag, &same]))
                .map_err(failed)
                .inspect(|number| _ = state.numbers.insert(same, *number))?
        };
        db.prepare_cached(
            "INSERT INTO temp.tagged (tag, asset_id, at, stands) VALUES (?1, ?2, ?3, 1)
             ON CONFLICT (tag, asset_id) DO UPDATE SET at = excluded.at, stands = 1",
        )
        .and_then(|mut s| s.execute(params![number, asset, at as i64]))
        .map_err(failed)?;
    }
    Ok(())
}

/// What came of taking a keyword off.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TookOff {
    /// The photos that had it.
    pub photos: Vec<i64>,
    /// The captures for which it is not suggested any more, and was before. To take this back.
    pub answered: Vec<i64>,
}

/// The photos that only suggestions let a search find.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct OnlySuggested {
    /// The photos.
    pub photos: Vec<i64>,
    /// What they would have to get as keywords, as it would be kept.
    pub tags: Vec<String>,
}

impl SqliteCatalog {
    /// Shows suggestions and lets a search find them, or neither. Nothing is lost by turning it off.
    pub fn show_suggested_tags(&mut self, on: bool) -> Result<()> {
        self.order_suggestions(on).inspect_err(|_| self.forget_order())
    }

    /// What was noted may have been taken back with its transaction, and a number could mean another tag then.
    /// So all is read again.
    fn forget_order(&mut self) {
        self.tagging.is_read = false;
        self.tagging.numbers.clear();
    }

    fn order_suggestions(&mut self, on: bool) -> Result<()> {
        let before = self.db.total_changes();
        if on && !self.tagging.is_read {
            let tx = self.db.transaction().map_err(failed)?;
            tx.execute_batch(
                "CREATE TEMP TABLE IF NOT EXISTS tags (
                     id INTEGER PRIMARY KEY, name TEXT NOT NULL, same TEXT NOT NULL UNIQUE) STRICT;
                 CREATE TEMP TABLE IF NOT EXISTS tagged (
                     tag INTEGER NOT NULL, asset_id INTEGER NOT NULL, at INTEGER NOT NULL,
                     stands INTEGER NOT NULL, PRIMARY KEY (tag, asset_id)) STRICT, WITHOUT ROWID;
                 CREATE INDEX IF NOT EXISTS temp.tagged_by_asset ON tagged (asset_id);
                 UPDATE temp.tagged SET stands = 0;",
            )
            .map_err(failed)?;
            self.tagging.numbers = tx
                .prepare("SELECT same, id FROM temp.tags")
                .and_then(|mut s| s.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
                .map_err(failed)?;
            {
                // A look at another catalog's file, or at other bytes, does not count.
                let mut looks = tx
                    .prepare(
                        "SELECT l.asset_id, l.words FROM thumbnails.looks l JOIN assets a
                         ON a.id = l.asset_id AND a.sha256 = l.sha256 WHERE l.words <> ''",
                    )
                    .map_err(failed)?;
                let mut looks = looks.query([]).map_err(failed)?;
                while let Some(look) = looks.next().map_err(failed)? {
                    let asset = look.get(0).map_err(failed)?;
                    let words: String = look.get(1).map_err(failed)?;
                    note(&tx, &mut self.tagging, asset, &words)?;
                }
            }
            tx.commit().map_err(failed)?;
            self.tagging.is_read = true;
        }
        self.thumbnail_changes += self.db.total_changes() - before;
        self.tagging.on = on;
        Ok(())
    }

    /// The next picture for the model: of the `visible` photos first, then the latest. `None` if it has
    /// seen all there are.
    pub fn next_to_see(&mut self, visible: &[i64]) -> Result<Option<PictureToSee>> {
        for photo in visible {
            if let Some(picture) = self.unseen(*photo)? {
                return Ok(Some(picture));
            }
        }
        let now = Instant::now();
        self.tagging.put_off.retain(|_, until| *until > now);
        let put_off: Vec<i64> = self.tagging.put_off.keys().copied().collect();
        loop {
            while let Some(&photo) = self.tagging.queue.front() {
                // It stays at the front until a look is stored, because a look can fail.
                if let Some(picture) = self.unseen(photo)? {
                    return Ok(Some(picture));
                }
                self.tagging.queue.pop_front();
            }
            let next = self.all(
                &format!(
                    "SELECT c.id FROM captures c WHERE {SHOWN} AND {PHOTO} AND NOT {LOOKED}
                         AND c.id NOT IN (SELECT value FROM json_each(?1))
                     ORDER BY c.captured DESC, c.id DESC LIMIT {AHEAD}"
                ),
                [&list(&put_off)],
                |r| r.get(0),
            )?;
            if next.is_empty() {
                return Ok(None);
            }
            self.tagging.queue = next.into();
        }
    }

    /// The picture that the grid shows of a photo, as it came from its file, if the model has not seen it.
    fn unseen(&self, photo: i64) -> Result<Option<PictureToSee>> {
        if self.tagging.put_off.contains_key(&photo) {
            return Ok(None);
        }
        self.db
            .prepare_cached(&format!(
                "SELECT a.id, coalesce(v.jpeg, p.jpeg)
                 FROM captures c JOIN assets a ON a.photo_id = c.id
                 JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
                 LEFT JOIN thumbnails.previews v ON v.asset_id = a.id AND v.sha256 = a.sha256
                 WHERE c.id = ?1 AND c.departed IS NULL AND NOT {LOOKED}
                 ORDER BY a.kind = 4, a.kind DESC, a.departed IS NOT NULL LIMIT 1"
            ))
            .and_then(|mut s| {
                s.query_row([photo], |r| Ok(PictureToSee { asset: r.get(0)?, jpeg: r.get(1)? }))
                    .optional()
            })
            .map_err(failed)
    }

    /// Leaves a picture out for a while, or until the next start, because the model fails at it. Nothing is kept
    /// about it.
    pub fn put_off_look(&mut self, asset: i64, pause: Duration) -> Result<()> {
        let photos: Vec<i64> =
            self.all("SELECT photo_id FROM assets WHERE id = ?1", [asset], |r| r.get(0))?;
        let until = Instant::now() + pause;
        self.tagging.put_off.extend(photos.into_iter().map(|photo| (photo, until)));
        Ok(())
    }

    /// Keeps what a model said. `revision` tells of it after the next `release`, because this happens
    /// about once a second for hours.
    pub fn store_look(&mut self, look: &TagLook) -> Result<()> {
        self.keep_look(look).inspect_err(|_| {
            if self.tagging.is_read {
                self.forget_order();
                // It stays as it is until it can be read again.
                _ = self.order_suggestions(self.tagging.on);
            }
        })
    }

    fn keep_look(&mut self, look: &TagLook) -> Result<()> {
        let (refused, words) = match &look.seen {
            Seen::Refused => (true, String::new()),
            // As they came, so that better rules can judge them again, but for what is about a person.
            Seen::Words(words) => {
                let words = words.iter().filter_map(|word| without_persons(word));
                (false, words.take(MOST_WORDS).collect::<Vec<_>>().join("\n"))
            }
        };
        let before = self.db.total_changes();
        let tx = self.db.transaction().map_err(failed)?;
        tx.execute(
            "INSERT INTO thumbnails.looks (asset_id, sha256, model, side, refused, words)
             SELECT id, sha256, ?2, ?3, ?4, ?5 FROM assets WHERE id = ?1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, model = excluded.model,
                 side = excluded.side, refused = excluded.refused, words = excluded.words,
                 looked_at = unixepoch()",
            params![look.asset, look.model, look.side, refused, words],
        )
        .map_err(failed)?;
        if self.tagging.is_read {
            tx.execute("UPDATE temp.tagged SET stands = 0 WHERE asset_id = ?1", [look.asset])
                .map_err(failed)?;
            note(&tx, &mut self.tagging, look.asset, &words)?;
        }
        tx.commit().map_err(failed)?;
        self.held_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// How far the looking is.
    pub fn tag_progress(&self) -> Result<TagProgress> {
        self.db
            .prepare_cached(&format!(
                "SELECT count(*) FILTER (WHERE seen), count(*) FILTER (WHERE NOT seen)
                 FROM (SELECT {LOOKED} AS seen FROM captures c WHERE {SHOWN} AND {PHOTO})"
            ))
            .and_then(|mut s| {
                s.query_row([], |r| Ok(TagProgress { seen: r.get(0)?, waiting: r.get(1)? }))
            })
            .map_err(failed)
    }

    /// What is suggested for a photo, in the order of the model. For several, what more than half of them
    /// have, the most frequent first. Not what the photographer has or refused.
    pub fn suggested_tags(&self, photos: &[i64]) -> Result<Vec<SuggestedTag>> {
        if !self.tagging.on || photos.is_empty() {
            return Ok(Vec::new());
        }
        let found = self.all(
            &format!(
                "SELECT w.name, w.same, count(DISTINCT a.photo_id) AS photos, min(s.at)
                 FROM json_each(?1) j CROSS JOIN captures q ON q.id = j.value
                 CROSS JOIN assets a ON a.photo_id = coalesce(q.lead_id, q.id)
                 CROSS JOIN temp.tagged s ON s.asset_id = a.id AND s.stands
                 CROSS JOIN temp.tags w ON w.id = s.tag
                 WHERE {NOT_REFUSED} AND NOT {KEPT}
                 GROUP BY w.id HAVING photos * 2 > ?2
                 ORDER BY photos DESC, min(s.at), w.name LIMIT {MOST_TAGS}"
            ),
            params![list(photos), photos.len() as i64],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get(2)?)),
        )?;
        let known = self.spellings()?;
        Ok(found
            .into_iter()
            .map(|(name, same, photos)| SuggestedTag { tag: spelled(&known, &name, &same), photos })
            .collect())
    }

    /// The photographer's spelling of each keyword in use, by what it has in common with others. Then that of the
    /// Smart Albums, because one that waits for "Palm trees" would never have a photo with "Palm tree".
    fn spellings(&self) -> Result<HashMap<String, String>> {
        let mut known = HashMap::new();
        for name in self.known_keywords()? {
            known.entry(same_tag(&name)).or_insert(name);
        }
        let awaited: Vec<String> = self.all(
            "SELECT text FROM rule_parts WHERE part = 'keyword'
             AND rule_id IN (SELECT max(id) FROM rules GROUP BY collection_id) ORDER BY id",
            [],
            |r| r.get(0),
        )?;
        for name in awaited {
            known.entry(same_tag(&name)).or_insert(name);
        }
        Ok(known)
    }

    /// Makes a suggestion a keyword of those of the photos that it was made for. Returns these.
    pub fn keep_suggested_tag(&mut self, photos: &[i64], tag: &str) -> Result<Vec<i64>> {
        if !self.tagging.on {
            return Ok(Vec::new());
        }
        let these: Vec<i64> = self.all(
            &format!(
                "SELECT DISTINCT a.photo_id FROM json_each(?1) j
                 CROSS JOIN captures q ON q.id = j.value
                 CROSS JOIN assets a ON a.photo_id = coalesce(q.lead_id, q.id)
                 CROSS JOIN temp.tagged s ON s.asset_id = a.id AND s.stands
                 CROSS JOIN temp.tags w ON w.id = s.tag
                 WHERE w.same = folium_tag(?2) AND {NOT_REFUSED} AND NOT {KEPT}
                 ORDER BY a.photo_id"
            ),
            params![list(photos), tag],
            |r| r.get(0),
        )?;
        self.set_keyword(&these, tag, true)
    }

    /// Says that photos must not get this suggestion. All files of a photo get the answer. Returns the captures
    /// for which it is new, for `forget_tag_answer`.
    pub fn refuse_suggested_tag(&mut self, photos: &[i64], tag: &str) -> Result<Vec<i64>> {
        let tx = self.db.transaction().map_err(failed)?;
        let changed = answer(&tx, photos, tag, "no")?;
        tx.commit().map_err(failed)?;
        Ok(changed)
    }

    /// Takes a keyword off photos and never suggests it for them again. Both happen or neither.
    pub fn take_off_keyword(&mut self, photos: &[i64], name: &str) -> Result<TookOff> {
        let tx = self.db.transaction().map_err(failed)?;
        let photos = crate::marks::put_keyword(&tx, photos, name, false)?;
        let answered = answer(&tx, &photos, name, "off")?;
        tx.commit().map_err(failed)?;
        Ok(TookOff { photos, answered })
    }

    /// Takes back what was said about a tag of exactly these captures. What others of the same photo say stays.
    pub fn forget_tag_answer(&mut self, captures: &[i64], tag: &str) -> Result<()> {
        self.db
            .execute(
                "UPDATE tag_answers SET answer = 'none', changed_at = unixepoch()
                 WHERE word = ?2 AND capture_id IN (SELECT value FROM json_each(?1))",
                params![list(captures), tag.trim().to_lowercase()],
            )
            .map(drop)
            .map_err(failed)
    }

    /// The tags that a word of a search means: those that have it whole, or those that begin with it.
    /// And those that have one of the `near` words whole.
    fn meant(&self, word: &str, near: &[String]) -> Result<Vec<(i64, String, String)>> {
        if !self.tagging.on {
            return Ok(Vec::new());
        }
        let same = sought_tag(word);
        let tags: Vec<(i64, String, String)> = self.all(
            "SELECT id, name, same FROM temp.tags w WHERE EXISTS
                 (SELECT 1 FROM temp.tagged s WHERE s.tag = w.id AND s.stands)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        let having = |fits: &dyn Fn(&str) -> bool| -> Vec<_> {
            let has = |(_, name, _): &&(i64, String, String)| name.split([' ', '-']).any(fits);
            tags.iter().filter(has).cloned().collect()
        };
        let mut meant = having(&|part| same_tag(part) == same);
        if meant.is_empty() {
            meant = having(&|part| part.starts_with(word));
        }
        let near: Vec<String> = near.iter().map(|near| same_tag(near)).collect();
        for tag in having(&|part| near.contains(&same_tag(part))) {
            if !meant.contains(&tag) {
                meant.push(tag);
            }
        }
        Ok(meant)
    }

    /// The tags that are suggested for some photo, as the model said them. None if nobody wants suggestions.
    pub(crate) fn names_of_suggestions(&self) -> Result<Vec<String>> {
        if !self.tagging.on {
            return Ok(Vec::new());
        }
        self.all(
            "SELECT name FROM temp.tags w WHERE EXISTS
                 (SELECT 1 FROM temp.tagged s WHERE s.tag = w.id AND s.stands)",
            [],
            |r| r.get(0),
        )
    }

    /// The condition under which a word of a search finds a photo by a suggestion.
    pub(crate) fn suggested_for(&self, word: &str, near: &[String]) -> Result<Option<String>> {
        let tags = self.meant(word, near)?;
        if tags.is_empty() {
            return Ok(None);
        }
        let tags = tags.iter().map(|(id, ..)| id.to_string()).collect::<Vec<_>>().join(", ");
        Ok(Some(format!(
            "c.id IN (SELECT a.photo_id FROM temp.tagged s CROSS JOIN assets a ON a.id = s.asset_id
                 CROSS JOIN temp.tags w ON w.id = s.tag
                 WHERE s.tag IN ({tags}) AND s.stands AND a.photo_id || ' ' || w.same NOT IN ({REFUSED}))"
        )))
    }

    /// The tags that a word of a search means, as they would be kept. A rule can wait for them.
    pub(crate) fn suggested_keywords(&self, word: &str, near: &[String]) -> Result<Vec<String>> {
        let tags = self.meant(word, near)?;
        let known = self.spellings()?;
        Ok(tags.iter().map(|(_, name, same)| spelled(&known, name, same)).collect())
    }

    /// The photos that a search finds only because of suggestions, and these. A Smart Album would not have them.
    pub fn only_suggested(&mut self, filter: &Filter) -> Result<OnlySuggested> {
        let photos = self.found_by_suggestion(filter)?;
        if photos.is_empty() {
            return Ok(OnlySuggested::default());
        }
        let mut meant = Vec::new();
        for word in sought_words(filter.name.as_deref().unwrap_or_default()) {
            meant.extend(self.meant(&word.to_lowercase(), near(&filter.near, word))?);
        }
        let numbers: Vec<i64> = meant.iter().map(|(number, ..)| *number).collect();
        // Those that at least one of the photos would get as a keyword.
        let new: Vec<i64> = self.all(
            &format!(
                "SELECT DISTINCT s.tag FROM json_each(?1) j
                 CROSS JOIN assets a ON a.photo_id = j.value
                 CROSS JOIN temp.tagged s ON s.asset_id = a.id AND s.stands
                 CROSS JOIN temp.tags w ON w.id = s.tag
                 WHERE s.tag IN (SELECT value FROM json_each(?2)) AND {NOT_REFUSED} AND NOT {KEPT}"
            ),
            params![list(&photos), list(&numbers)],
            |r| r.get(0),
        )?;
        let known = self.spellings()?;
        let mut tags: Vec<String> = Vec::new();
        for (_, name, same) in meant.iter().filter(|(number, ..)| new.contains(number)) {
            let tag = spelled(&known, name, same);
            if !tags.contains(&tag) {
                tags.push(tag);
            }
        }
        Ok(OnlySuggested { photos, tags })
    }

    fn found_by_suggestion(&mut self, filter: &Filter) -> Result<Vec<i64>> {
        if !self.tagging.on {
            return Ok(Vec::new());
        }
        let all = self.captures(filter, Order::Newest, 0, u32::MAX)?;
        self.tagging.on = false;
        let sure = self.captures(filter, Order::Newest, 0, u32::MAX);
        self.tagging.on = true;
        let sure: std::collections::HashSet<i64> = sure?.into_iter().collect();
        Ok(all.into_iter().filter(|photo| !sure.contains(photo)).collect())
    }

    /// Keeps the suggestions by which a search finds photos that it would not find otherwise. Returns each
    /// keyword with the photos that are new to it.
    pub fn keep_found(&mut self, filter: &Filter) -> Result<Vec<(String, Vec<i64>)>> {
        let OnlySuggested { photos, tags } = self.only_suggested(filter)?;
        let mut kept = Vec::new();
        for tag in tags {
            let new = self.keep_suggested_tag(&photos, &tag)?;
            kept.push((tag, new));
        }
        Ok(kept)
    }
}

/// A tag as the photographer writes it, or with a capital.
fn spelled(known: &HashMap<String, String>, name: &str, same: &str) -> String {
    known.get(same).cloned().unwrap_or_else(|| {
        let mut letters = name.chars();
        letters
            .next()
            .map_or_else(String::new, |first| first.to_uppercase().chain(letters).collect())
    })
}
