//! Which photo comes next for a model that looks at all of them (ADR 034 and 045).

use crate::browse::PHOTO;
use crate::{Result, SqliteCatalog};
use std::collections::{HashMap, VecDeque};
use std::time::{Duration, Instant};

/// It is in the library and has a picture.
pub(crate) const SHOWN: &str = "c.lead_id IS NULL AND c.departed IS NULL
     AND EXISTS (SELECT 1 FROM assets a WHERE a.photo_id = c.id AND a.thumbnail = 1)";
/// How many photos are picked at once as the next.
const AHEAD: i64 = 50;

#[derive(Default)]
pub(crate) struct Turns {
    /// The next photos to look at.
    queue: VecDeque<i64>,
    /// Photos that the model failed at, and when they have another turn.
    put_off: HashMap<i64, Instant>,
}

pub(crate) fn list(photos: &[i64]) -> String {
    format!("[{}]", photos.iter().map(i64::to_string).collect::<Vec<_>>().join(","))
}

impl Turns {
    /// The next picture: of the `visible` photos first, then the latest. `looked` is the condition under which a photo `c`
    /// was looked at, and `unseen` finds its picture if it was not.
    pub(crate) fn next<T>(
        &mut self,
        catalog: &SqliteCatalog,
        visible: &[i64],
        looked: &str,
        unseen: impl Fn(i64) -> Result<Option<T>>,
    ) -> Result<Option<T>> {
        let now = Instant::now();
        self.put_off.retain(|_, until| *until > now);
        for photo in visible.iter().filter(|photo| !self.put_off.contains_key(photo)) {
            if let Some(picture) = unseen(*photo)? {
                return Ok(Some(picture));
            }
        }
        let put_off: Vec<i64> = self.put_off.keys().copied().collect();
        loop {
            while let Some(photo) = self.queue.front() {
                // It stays at the front until a look is stored, because a look can fail.
                if !self.put_off.contains_key(photo)
                    && let Some(picture) = unseen(*photo)?
                {
                    return Ok(Some(picture));
                }
                self.queue.pop_front();
            }
            let next = catalog.all(
                &format!(
                    "SELECT c.id FROM captures c WHERE {SHOWN} AND {PHOTO} AND NOT {looked}
                         AND c.id NOT IN (SELECT value FROM json_each(?1))
                     ORDER BY c.captured DESC, c.id DESC LIMIT {AHEAD}"
                ),
                [&list(&put_off)],
                |r| r.get(0),
            )?;
            if next.is_empty() {
                return Ok(None);
            }
            self.queue = next.into();
        }
    }

    /// Leaves photos out for a while, or until the next start. Nothing is kept about it.
    pub(crate) fn put_off(&mut self, photos: Vec<i64>, pause: Duration) {
        let until = Instant::now() + pause;
        self.put_off.extend(photos.into_iter().map(|photo| (photo, until)));
    }
}
