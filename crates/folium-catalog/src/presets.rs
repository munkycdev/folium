//! Presets of one's own (ADR 037). Each change adds a row, and the latest one counts.

use crate::{Result, SqliteCatalog, failed};
use folium_engine::ports::CatalogError;
use rusqlite::{Connection, Row, params};

/// What a preset does to a photo.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PresetValues {
    /// The version of Folium's own values.
    pub format: u32,
    /// Folium's own values.
    pub adjustments: String,
    /// Whether it sets the exposure. Otherwise a photo keeps its own.
    pub with_exposure: bool,
    /// Whether it sets the temperature and the tint.
    pub with_balance: bool,
}

/// A preset as it is now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Preset {
    /// Identifies it for good.
    pub id: i64,
    /// Identifies this state of it.
    pub state: i64,
    /// Its name.
    pub name: String,
    /// What it does.
    pub values: PresetValues,
    /// Whether it was put away.
    pub is_away: bool,
    /// Whether it did something else before.
    pub has_earlier: bool,
}

/// The latest row of each preset, the row that its values come from, and the last one before that which
/// did something else.
const PRESETS: &str = "SELECT s.preset_id, s.id, s.name, s.format, s.adjustments, s.with_exposure,
        s.with_balance, s.away, coalesce(s.same_as, s.id), (SELECT max(o.id) FROM preset_states o
            WHERE o.preset_id = s.preset_id AND o.id < coalesce(s.same_as, s.id)
            AND (o.format, o.adjustments, o.with_exposure, o.with_balance)
                IS NOT (s.format, s.adjustments, s.with_exposure, s.with_balance))
    FROM preset_states s
    WHERE s.id = (SELECT max(id) FROM preset_states WHERE preset_id = s.preset_id)";

/// A preset, and the rows that its values come from now and came from before.
struct Found {
    preset: Preset,
    source: i64,
    earlier: Option<i64>,
}

fn found(row: &Row<'_>) -> rusqlite::Result<Found> {
    let values = PresetValues {
        format: row.get(3)?,
        adjustments: row.get(4)?,
        with_exposure: row.get(5)?,
        with_balance: row.get(6)?,
    };
    let [id, state] = [row.get(0)?, row.get(1)?];
    let (name, is_away) = (row.get(2)?, row.get(7)?);
    let (source, earlier): (i64, Option<i64>) = (row.get(8)?, row.get(9)?);
    let preset = Preset { id, state, name, values, is_away, has_earlier: earlier.is_some() };
    Ok(Found { preset, source, earlier })
}

fn all(db: &Connection) -> Result<Vec<Preset>> {
    db.prepare_cached(&format!("{PRESETS} ORDER BY s.preset_id"))
        .and_then(|mut s| s.query_map([], |row| found(row).map(|f| f.preset))?.collect())
        .map_err(failed)
}

fn one(db: &Connection, id: i64) -> Result<Found> {
    db.prepare_cached(&format!("{PRESETS} AND s.preset_id = ?1"))
        .and_then(|mut s| s.query_row([id], found))
        .map_err(failed)
}

/// The name without what surrounds it, if no other preset in sight has it.
fn free<'a>(db: &Connection, id: Option<i64>, name: &'a str) -> Result<&'a str> {
    let name = name.trim();
    if name.is_empty() || name.chars().count() > 80 {
        return Err(CatalogError("the name of a preset has 1 to 80 characters".into()));
    }
    let is_taken =
        |p: &Preset| !p.is_away && Some(p.id) != id && p.name.to_lowercase() == name.to_lowercase();
    if all(db)?.iter().any(is_taken) {
        return Err(CatalogError("another preset has this name".into()));
    }
    Ok(name)
}

/// Adds a row with new values.
fn add(db: &Connection, id: i64, name: &str, values: &PresetValues, is_away: bool) -> Result<()> {
    let PresetValues { format, adjustments, with_exposure, with_balance } = values;
    db.execute(
        "INSERT INTO preset_states
             (preset_id, name, format, adjustments, with_exposure, with_balance, away)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
        params![id, name, format, adjustments, with_exposure, with_balance, is_away],
    )
    .map(drop)
    .map_err(failed)
}

/// Adds a row with the values of another one. It names the row that had them first.
fn repeat(db: &Connection, source: i64, name: &str, is_away: bool) -> Result<()> {
    db.execute(
        "INSERT INTO preset_states
             (preset_id, name, format, adjustments, with_exposure, with_balance, away, same_as)
         SELECT preset_id, ?2, format, adjustments, with_exposure, with_balance, ?3, coalesce(same_as, id)
         FROM preset_states WHERE id = ?1",
        params![source, name, is_away],
    )
    .map(drop)
    .map_err(failed)
}

impl SqliteCatalog {
    /// All presets, the oldest first, with those that were put away.
    pub fn presets(&self) -> Result<Vec<Preset>> {
        all(&self.db)
    }

    /// Keeps values under a name that no other preset in sight has.
    pub fn save_preset(&mut self, name: &str, values: &PresetValues) -> Result<i64> {
        self.on_presets(|tx| {
            let name = free(tx, None, name)?;
            tx.execute("INSERT INTO presets DEFAULT VALUES", []).map_err(failed)?;
            let id = tx.last_insert_rowid();
            add(tx, id, name, values, false).map(|()| id)
        })
    }

    /// Gives a preset other values. No photo changes. Returns what leads back with `return_preset`.
    pub fn change_preset(&mut self, id: i64, values: &PresetValues) -> Result<i64> {
        self.on_presets(|tx| {
            let Found { preset, source, .. } = one(tx, id)?;
            add(tx, id, &preset.name, values, preset.is_away).map(|()| source)
        })
    }

    /// Gives a preset the values back that it had before its present ones. Each time it goes one step
    /// further. Returns what leads back with `return_preset`.
    pub fn restore_preset(&mut self, id: i64) -> Result<i64> {
        self.on_presets(|tx| {
            let Found { preset, source, earlier: Some(earlier) } = one(tx, id)? else {
                return Err(CatalogError("the preset did nothing else before".into()));
            };
            repeat(tx, earlier, &preset.name, preset.is_away).map(|()| source)
        })
    }

    /// Gives a preset exactly the values of one of its states, whatever happened since.
    pub fn return_preset(&mut self, id: i64, state: i64) -> Result<()> {
        self.on_presets(|tx| {
            let now = one(tx, id)?.preset;
            let is_own: bool = tx
                .query_row(
                    "SELECT EXISTS (SELECT 1 FROM preset_states WHERE id = ?1 AND preset_id = ?2)",
                    [state, id],
                    |row| row.get(0),
                )
                .map_err(failed)?;
            if !is_own {
                return Err(CatalogError("this is no state of the preset".into()));
            }
            repeat(tx, state, &now.name, now.is_away)
        })
    }

    /// Gives a preset another name.
    pub fn name_preset(&mut self, id: i64, name: &str) -> Result<()> {
        self.on_presets(|tx| {
            let now = one(tx, id)?;
            repeat(tx, now.source, free(tx, Some(id), name)?, now.preset.is_away)
        })
    }

    /// Takes a preset off the list.
    pub fn put_preset_away(&mut self, id: i64) -> Result<()> {
        self.on_presets(|tx| {
            let now = one(tx, id)?;
            repeat(tx, now.source, &now.preset.name, true)
        })
    }

    /// Puts a preset back on the list. If its name is taken by now, it gets a number. Returns its name.
    pub fn bring_preset_back(&mut self, id: i64) -> Result<String> {
        self.on_presets(|tx| {
            let Found { preset, source, .. } = one(tx, id)?;
            let short: String = preset.name.chars().take(75).collect();
            let names = std::iter::once(preset.name)
                .chain((2..10_000).map(|number| format!("{short} {number}")));
            let name = names.into_iter().find(|name| free(tx, Some(id), name).is_ok());
            let name = name.ok_or_else(|| CatalogError("no name is left".into()))?;
            repeat(tx, source, &name, false).map(|()| name)
        })
    }

    fn on_presets<T>(&mut self, work: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        let tx = self.db.transaction().map_err(failed)?;
        let done = work(&tx)?;
        tx.commit().map_err(failed)?;
        Ok(done)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn values(adjustments: &str) -> PresetValues {
        PresetValues {
            format: 1,
            adjustments: adjustments.into(),
            with_exposure: true,
            with_balance: false,
        }
    }

    fn names(catalog: &SqliteCatalog) -> Vec<(String, String, bool)> {
        let all = catalog.presets().unwrap();
        all.into_iter().map(|p| (p.name, p.values.adjustments, p.is_away)).collect()
    }

    #[test]
    fn a_preset_changes_and_its_earlier_values_come_back() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let id = catalog.save_preset("  Mist ", &values("a")).unwrap();
        assert!(!catalog.presets().unwrap()[0].has_earlier);
        catalog.change_preset(id, &values("b")).unwrap();
        catalog.name_preset(id, "Fog").unwrap();
        assert_eq!(names(&catalog), [("Fog".into(), "b".into(), false)]);
        // Only the values go back.
        catalog.restore_preset(id).unwrap();
        assert_eq!(names(&catalog), [("Fog".into(), "a".into(), false)]);
        let now = &catalog.presets().unwrap()[0];
        assert!(now.id == id && !now.has_earlier && !now.values.with_balance);
        assert!(catalog.restore_preset(id).is_err());
    }

    #[test]
    fn each_step_back_goes_further_and_each_change_can_be_taken_back() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let id = catalog.save_preset("Mist", &values("a")).unwrap();
        let to_a = catalog.change_preset(id, &values("b")).unwrap();
        catalog.name_preset(id, "Fog").unwrap();
        let to_b = catalog.change_preset(id, &values("c")).unwrap();
        let now = |catalog: &SqliteCatalog| names(catalog)[0].1.clone();
        // The last change first, as with Command-Z.
        catalog.return_preset(id, to_b).unwrap();
        assert_eq!(now(&catalog), "b");
        catalog.return_preset(id, to_a).unwrap();
        assert_eq!(now(&catalog), "a");
        catalog.change_preset(id, &values("b")).unwrap();
        catalog.change_preset(id, &values("c")).unwrap();
        let to_c = catalog.restore_preset(id).unwrap();
        assert_eq!(now(&catalog), "b");
        catalog.put_preset_away(id).unwrap();
        catalog.bring_preset_back(id).unwrap();
        catalog.restore_preset(id).unwrap();
        assert_eq!((now(&catalog), catalog.presets().unwrap()[0].has_earlier), ("a".into(), false));
        catalog.return_preset(id, to_c).unwrap();
        assert_eq!(names(&catalog), [("Fog".into(), "c".into(), false)]);
        let other = catalog.save_preset("Other", &values("x")).unwrap();
        assert!(catalog.return_preset(other, to_c).is_err(), "only a state of its own");
    }

    #[test]
    fn two_presets_in_sight_have_two_names() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        let first = catalog.save_preset("Mist", &values("a")).unwrap();
        assert!(catalog.save_preset("mIST", &values("b")).is_err());
        assert!(catalog.save_preset(" ", &values("b")).is_err());
        assert!(catalog.save_preset(&"x".repeat(81), &values("b")).is_err());
        catalog.name_preset(first, "MIST").unwrap();
        catalog.put_preset_away(first).unwrap();
        let second = catalog.save_preset("Mist", &values("b")).unwrap();
        assert_eq!(catalog.bring_preset_back(first).unwrap(), "MIST 2");
        assert_eq!(
            names(&catalog),
            [("MIST 2".into(), "a".into(), false), ("Mist".into(), "b".into(), false)]
        );
        assert!(catalog.name_preset(second, "mist 2").is_err());
        assert!(catalog.restore_preset(second).is_err() && catalog.put_preset_away(99).is_err());
    }

    #[test]
    fn a_state_of_a_preset_stays_as_it_is() {
        let mut catalog = SqliteCatalog::in_memory().unwrap();
        catalog.save_preset("Mist", &values("a")).unwrap();
        for sql in ["UPDATE presets SET made_at = 1", "UPDATE preset_states SET name = 'x'"] {
            assert!(catalog.db.execute(sql, []).is_err(), "{sql}");
        }
    }
}
