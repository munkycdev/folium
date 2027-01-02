//! Where macOS saw faces, and which it holds for one person (ADR 045). This lies beside the catalog with the small pictures
//! and can be made again. What somebody said about a face is in the catalog.

use crate::browse::PHOTO;
use crate::people::{SEEN_FIRST, photos_of, read_line};
use crate::turns::SHOWN;
use crate::{CatalogError, Result, SqliteCatalog, failed};
use folium_domain::{FacePlace, PictureShape};
use rusqlite::{OptionalExtension, params};
use std::collections::HashMap;
use std::fmt::Write;
use std::time::Duration;

/// Faces are grouped after so many new pictures with faces, and after a tenth more of them.
const FEW: u64 = 200;

/// A picture in which nobody has looked for faces.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PictureForFaces {
    /// The file it shows.
    pub asset: i64,
    /// What macOS gets to know it by: the checksum of the file.
    pub name: String,
    /// Whether it is the large one of the two that Folium has.
    pub is_large: bool,
    /// The picture of the original, as a JPEG. Never that of an edit.
    pub jpeg: Vec<u8>,
}

/// A face that macOS found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FoundFace {
    /// Its number there.
    pub number: String,
    /// Where it is.
    pub place: FacePlace,
}

/// What came of looking at one picture.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FaceLook {
    /// The file.
    pub asset: i64,
    /// Whether the large picture was seen.
    pub is_large: bool,
    /// The size of the picture.
    pub shape: PictureShape,
    /// The faces, perhaps none.
    pub faces: Vec<FoundFace>,
}

/// How far the looking is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct FaceProgress {
    /// Photos that were looked at.
    pub seen: u64,
    /// Photos that wait for it.
    pub waiting: u64,
}

fn is_plain(text: &str) -> bool {
    (1..=200).contains(&text.len())
        && text.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        && text != "-"
}

fn line(number: &str, group: Option<&str>, place: FacePlace) -> String {
    let FacePlace { x, y, width, height } = place;
    format!("{number} {} {x} {y} {width} {height}", group.unwrap_or("-"))
}

/// A look at this content of the file, in the collection that macOS has now, and at the large picture if there is one.
fn looked(mark: &str) -> String {
    format!(
        "EXISTS (SELECT 1 FROM assets a JOIN thumbnails.face_looks l
             ON l.asset_id = a.id AND l.sha256 = a.sha256 WHERE a.photo_id = c.id AND l.mark = '{mark}'
             AND (l.is_large OR NOT EXISTS (SELECT 1 FROM thumbnails.previews v
                 WHERE v.asset_id = a.id AND v.sha256 = a.sha256 AND v.jpeg IS NOT NULL)))"
    )
}

impl SqliteCatalog {
    /// Says what the collection of macOS is called, in which the faces are. If it is another one than before, all photos are
    /// looked at again.
    pub fn set_face_mark(&mut self, mark: &str) -> Result<()> {
        if !is_plain(mark) {
            return Err(CatalogError("this cannot be a mark".into()));
        }
        let state = self.people.get_mut();
        if state.mark.as_deref() != Some(mark) {
            state.mark = Some(mark.to_owned());
            state.forget();
        }
        Ok(())
    }

    fn face_mark(&self) -> Result<String> {
        let mark = self.people.borrow().mark.clone();
        mark.ok_or_else(|| CatalogError("nobody has said where the faces are kept".into()))
    }

    /// The next picture to look for faces in: of the `visible` photos first, then the latest. `None` if all were seen.
    pub fn next_for_faces(&mut self, visible: &[i64]) -> Result<Option<PictureForFaces>> {
        let looked = looked(&self.face_mark()?);
        let mut turns = std::mem::take(&mut self.people.get_mut().turns);
        let next = turns.next(self, visible, &looked, |photo| {
            self.db
                .prepare_cached(&format!(
                    "SELECT a.id, a.sha256, v.jpeg IS NOT NULL, coalesce(v.jpeg, p.jpeg)
                     FROM captures c JOIN assets a ON a.photo_id = c.id
                     JOIN thumbnails.pictures p ON p.asset_id = a.id AND p.sha256 = a.sha256
                     LEFT JOIN thumbnails.previews v ON v.asset_id = a.id AND v.sha256 = a.sha256
                     WHERE c.id = ?1 AND c.departed IS NULL AND {PHOTO} AND NOT {looked}
                     ORDER BY {SEEN_FIRST} LIMIT 1"
                ))
                .and_then(|mut s| {
                    s.query_row([photo], |r| {
                        let (asset, name) = (r.get(0)?, r.get(1)?);
                        Ok(PictureForFaces { asset, name, is_large: r.get(2)?, jpeg: r.get(3)? })
                    })
                    .optional()
                })
                .map_err(failed)
        });
        self.people.get_mut().turns = turns;
        next
    }

    /// Leaves a picture out for a while, or until the next start, because macOS fails at it. Nothing is kept about it.
    pub fn put_off_faces(&mut self, asset: i64, pause: Duration) -> Result<()> {
        let photos = photos_of(&self.db, &[asset])?;
        self.people.get_mut().turns.put_off(photos, pause);
        Ok(())
    }

    /// Keeps where faces are. Each keeps the group that one in the same place had, until they are grouped again.
    pub fn store_faces(&mut self, look: &FaceLook) -> Result<()> {
        let mark = self.face_mark()?;
        if look.faces.iter().any(|face| !is_plain(&face.number))
            || look.shape.width.min(look.shape.height) == 0
        {
            return Err(CatalogError("this cannot be a face".into()));
        }
        let old: Option<String> = self
            .db
            .prepare_cached(
                "SELECT l.faces FROM thumbnails.face_looks l JOIN assets a ON a.id = l.asset_id
                     AND a.sha256 = l.sha256 WHERE l.asset_id = ?1 AND l.mark = ?2",
            )
            .and_then(|mut s| s.query_row(params![look.asset, mark], |r| r.get(0)).optional())
            .map_err(failed)?;
        let old = old.unwrap_or_default();
        let old: Vec<_> = old.lines().filter_map(read_line).collect();
        let mut lines = String::new();
        for face in &look.faces {
            let group = old
                .iter()
                .filter(|(_, group, place)| group.is_some() && place.is_same(face.place))
                .max_by_key(|(_, _, place)| place.common(face.place))
                .and_then(|(_, group, _)| *group);
            writeln!(lines, "{}", line(&face.number, group, face.place)).map_err(failed)?;
        }
        let before = self.db.total_changes();
        let tx = self.db.transaction().map_err(failed)?;
        tx.prepare_cached(
            "INSERT INTO thumbnails.face_looks (asset_id, sha256, mark, is_large, wide, high, grouped, faces)
             SELECT id, sha256, ?2, ?3, ?4, ?5, 0, ?6 FROM assets WHERE id = ?1
             ON CONFLICT DO UPDATE SET sha256 = excluded.sha256, mark = excluded.mark, is_large = excluded.is_large,
                 wide = excluded.wide, high = excluded.high, grouped = 0, faces = excluded.faces,
                 looked_at = unixepoch()",
        )
        .and_then(|mut s| {
            let PictureShape { width, height } = look.shape;
            s.execute(params![look.asset, mark, look.is_large, width, height, lines.trim_end()])
        })
        .map_err(failed)?;
        let state = self.people.get_mut();
        if state.is_read() {
            tx.execute(
                "INSERT INTO temp.people_changed (photo_id) SELECT photo_id FROM assets WHERE id = ?1",
                [look.asset],
            )
            .map_err(failed)?;
        }
        tx.commit().map_err(failed)?;
        if !look.faces.is_empty() {
            state.looks += 1;
            state.ungrouped += 1;
        }
        self.held_changes += self.db.total_changes() - before;
        Ok(())
    }

    /// Whether it is time to group the faces. `is_last` if there is nothing left to look at now.
    pub fn should_group_faces(&self, is_last: bool) -> Result<bool> {
        self.with_people(|state| {
            state.ungrouped > 0 && (is_last || state.ungrouped >= FEW.max(state.looks / 10))
        })
    }

    /// Keeps which faces macOS holds for one person: the number of each face with that of its group, if it has one.
    pub fn store_face_groups(&mut self, groups: &[(String, Option<String>)]) -> Result<()> {
        let mark = self.face_mark()?;
        if groups.iter().any(|(_, group)| group.as_deref().is_some_and(|group| !is_plain(group))) {
            return Err(CatalogError("this cannot be a group".into()));
        }
        let groups: HashMap<&str, Option<&str>> =
            groups.iter().map(|(face, group)| (face.as_str(), group.as_deref())).collect();
        let looks: Vec<(i64, String)> = self.all(
            "SELECT asset_id, faces FROM thumbnails.face_looks WHERE mark = ?1 AND faces <> ''",
            [&mark],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let before = self.db.total_changes();
        let tx = self.db.transaction().map_err(failed)?;
        for (asset, faces) in looks {
            let now: Vec<String> = faces
                .lines()
                .filter_map(read_line)
                .map(|(number, _, place)| {
                    line(number, groups.get(number).copied().flatten(), place)
                })
                .collect();
            let now = now.join("\n");
            if now != faces {
                tx.prepare_cached(
                    "UPDATE thumbnails.face_looks SET faces = ?2 WHERE asset_id = ?1",
                )
                .and_then(|mut s| s.execute(params![asset, now]))
                .map_err(failed)?;
            }
        }
        tx.execute(
            "UPDATE thumbnails.face_looks SET grouped = 1 WHERE NOT grouped AND mark = ?1",
            [&mark],
        )
        .map_err(failed)?;
        tx.commit().map_err(failed)?;
        self.held_changes += self.db.total_changes() - before;
        self.people.get_mut().forget();
        Ok(())
    }

    /// How far the looking is.
    pub fn face_progress(&self) -> Result<FaceProgress> {
        let looked = looked(&self.face_mark()?);
        self.db
            .prepare_cached(&format!(
                "SELECT count(*) FILTER (WHERE seen), count(*) FILTER (WHERE NOT seen)
                 FROM (SELECT {looked} AS seen FROM captures c WHERE {SHOWN} AND {PHOTO})"
            ))
            .and_then(|mut s| {
                s.query_row([], |r| Ok(FaceProgress { seen: r.get(0)?, waiting: r.get(1)? }))
            })
            .map_err(failed)
    }
}
