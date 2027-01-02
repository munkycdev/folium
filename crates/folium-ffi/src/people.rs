//! People by name (ADR 045). The app shows pictures to macOS, tells this where the faces are, and asks who is who.

use crate::library::LibraryFilter;
use crate::{Folium, FoliumError, count, refused};
use folium_catalog::{FaceLook, FoundFace, NewName, SeenFace};
use folium_domain::{FacePlace, FaceWord, PictureShape};
use std::time::Duration;

/// A picture in which nobody has looked for faces. Nothing else is known about it here.
#[derive(Clone, Debug, uniffi::Record)]
pub struct PictureForFaces {
    /// The file it shows, for the answer.
    pub asset: i64,
    /// What macOS gets to know it by. It says nothing about the photo.
    pub name: String,
    /// Whether it is the large one of the two that Folium has.
    pub is_large: bool,
    /// The picture of the original, as a JPEG.
    pub jpeg: Vec<u8>,
}

/// A place in a picture, in ten-thousandths from its upper left corner.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Record)]
pub struct FaceSpot {
    /// From the left.
    pub x: u32,
    /// From the top.
    pub y: u32,
    /// How wide.
    pub width: u32,
    /// How high.
    pub height: u32,
}

/// A face that macOS found.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FaceFound {
    /// Its number there.
    pub number: String,
    /// Where it is.
    pub spot: FaceSpot,
}

/// A face, and the group that macOS has put it into, if there is one.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FaceOfGroup {
    /// The number of the face.
    pub number: String,
    /// That of the group.
    pub group: Option<String>,
}

/// How far the looking is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FacesProgress {
    /// Photos that were looked at.
    pub seen: u32,
    /// Photos that wait for it.
    pub waiting: u32,
}

/// A face as it was shown, or a whole photo. An answer is given about exactly this.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Record)]
pub struct FaceShown {
    /// The photo.
    pub photo: i64,
    /// The file whose picture was seen.
    pub file: i64,
    /// The width of that picture.
    pub wide: u32,
    /// Its height.
    pub high: u32,
    /// The face in it. Nothing for the whole photo.
    pub spot: Option<FaceSpot>,
}

/// What somebody says about a face.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FaceAnswer {
    /// It is this person.
    Is {
        /// The person.
        person: i64,
    },
    /// It is not this person.
    IsNot {
        /// The person.
        person: i64,
    },
    /// Nobody to ask about.
    LeaveOut,
}

/// A face and what is said about it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FaceSaid {
    /// The face.
    pub face: FaceShown,
    /// The answer.
    pub answer: FaceAnswer,
}

/// Somebody with a name.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct NamedPerson {
    /// The number.
    pub id: i64,
    /// The name.
    pub name: String,
    /// A word that tells this person from others of the name, or nothing.
    pub apart: String,
    /// Photos that somebody confirmed.
    pub photos: u32,
    /// Photos that are only suggested.
    pub maybe: u32,
    /// A confirmed face.
    pub cover: Option<FaceShown>,
    /// Who was said to be the same person. Each can be parted again.
    pub joined: Vec<PersonWithName>,
}

/// A name and whose it is.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PersonWithName {
    /// The number.
    pub id: i64,
    /// The name.
    pub name: PersonName,
}

/// Faces that macOS holds for one person, about which somebody has to be asked.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WhoIsThis {
    /// People who are among them.
    pub about: Vec<i64>,
    /// How many faces wait for an answer.
    pub faces: u32,
    /// In how many photos.
    pub photos: u32,
    /// Some of them, from different times.
    pub shown: Vec<FaceShown>,
}

/// A face in a photo, or somebody who is in it without one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FaceOfPhoto {
    /// Where.
    pub face: FaceShown,
    /// Who it is, as somebody said.
    pub person: Option<i64>,
    /// Who it may be.
    pub maybe: Option<i64>,
    /// Nobody to ask about.
    pub is_left_out: bool,
}

/// Who is in a photo.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PeopleOfPhoto {
    /// Whether anybody has looked for faces.
    pub is_looked_at: bool,
    /// The faces from left to right, and then people without one.
    pub faces: Vec<FaceOfPhoto>,
}

/// Whom a search is about.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PeopleSought {
    /// The people.
    pub people: Vec<i64>,
    /// Photos that are there only because of a face that nobody has confirmed.
    pub maybe: u32,
}

/// A name, and a word that tells this person from others of the name.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PersonName {
    /// The name.
    pub name: String,
    /// The word, or nothing.
    pub apart: String,
}

fn place(spot: FaceSpot) -> Result<FacePlace, FoliumError> {
    FacePlace::new(spot.x, spot.y, spot.width, spot.height)
        .ok_or_else(|| refused("this face is not in the picture"))
}

impl From<SeenFace> for FaceShown {
    fn from(seen: SeenFace) -> Self {
        let (wide, high) = seen.face.map_or((0, 0), |(shape, _)| (shape.width, shape.height));
        let spot = seen.face.map(|(_, FacePlace { x, y, width, height })| FaceSpot {
            x,
            y,
            width,
            height,
        });
        Self { photo: seen.photo, file: seen.file, wide, high, spot }
    }
}

impl FaceShown {
    fn seen(self) -> Result<SeenFace, FoliumError> {
        let shape = PictureShape { width: self.wide, height: self.high };
        let face = self.spot.map(|spot| place(spot).map(|place| (shape, place))).transpose()?;
        Ok(SeenFace { photo: self.photo, file: self.file, face })
    }
}

fn with_name((id, NewName { name, apart }): (i64, NewName)) -> PersonWithName {
    PersonWithName { id, name: PersonName { name, apart } }
}

impl From<PersonName> for NewName {
    fn from(name: PersonName) -> Self {
        Self { name: name.name, apart: name.apart }
    }
}

#[uniffi::export]
impl Folium {
    /// What the collection of macOS is called, in which the faces are. Before this nothing is looked at.
    pub fn use_face_collection(&self, mark: String) -> Result<(), FoliumError> {
        self.engine().catalog_mut().set_face_mark(&mark).map_err(refused)
    }

    /// The next picture to look for faces in: of the `visible` photos first, then of the latest.
    pub fn next_for_faces(
        &self,
        visible: Vec<i64>,
    ) -> Result<Option<PictureForFaces>, FoliumError> {
        let next = self.engine().catalog_mut().next_for_faces(&visible).map_err(refused)?;
        Ok(next.map(|p| PictureForFaces {
            asset: p.asset,
            name: p.name,
            is_large: p.is_large,
            jpeg: p.jpeg,
        }))
    }

    /// Keeps where the faces are in a picture of this size. `library_revision` tells of it after `tell_of_tags`.
    pub fn store_faces(
        &self,
        asset: i64,
        is_large: bool,
        wide: u32,
        high: u32,
        faces: Vec<FaceFound>,
    ) -> Result<(), FoliumError> {
        let found = faces
            .into_iter()
            .map(|face| Ok(FoundFace { number: face.number, place: place(face.spot)? }))
            .collect::<Result<_, FoliumError>>()?;
        let shape = PictureShape { width: wide, height: high };
        let look = FaceLook { asset, is_large, shape, faces: found };
        self.engine().catalog_mut().store_faces(&look).map_err(refused)
    }

    /// Leaves a picture out for a while, because macOS fails at it.
    pub fn put_off_faces(&self, asset: i64, minutes: u32) -> Result<(), FoliumError> {
        let pause = Duration::from_secs(u64::from(minutes) * 60);
        self.engine().catalog_mut().put_off_faces(asset, pause).map_err(refused)
    }

    /// Whether it is time to have the faces grouped. `is_last` if there is nothing left to look at now.
    pub fn should_group_faces(&self, is_last: bool) -> Result<bool, FoliumError> {
        self.engine().catalog().should_group_faces(is_last).map_err(refused)
    }

    /// Keeps which faces macOS holds for one person.
    pub fn store_face_groups(&self, groups: Vec<FaceOfGroup>) -> Result<(), FoliumError> {
        let groups: Vec<_> = groups.into_iter().map(|face| (face.number, face.group)).collect();
        self.engine().catalog_mut().store_face_groups(&groups).map_err(refused)
    }

    /// How far the looking is.
    pub fn faces_progress(&self) -> Result<FacesProgress, FoliumError> {
        let now = self.engine().catalog().face_progress().map_err(refused)?;
        let number = |number: u64| count(number as usize);
        Ok(FacesProgress { seen: number(now.seen), waiting: number(now.waiting) })
    }

    /// Shows who people may be, or only what was confirmed. Nothing is lost by turning it off.
    pub fn suggest_people(&self, on: bool) {
        self.engine().catalog_mut().suggest_people(on);
    }

    /// Everybody with a name, by name.
    pub fn people(&self) -> Result<Vec<NamedPerson>, FoliumError> {
        let people = self.engine().catalog().people().map_err(refused)?;
        Ok(people
            .into_iter()
            .map(|p| NamedPerson {
                id: p.id,
                name: p.name.name,
                apart: p.name.apart,
                photos: count(p.photos as usize),
                maybe: count(p.maybe as usize),
                cover: p.cover.map(Into::into),
                joined: p.joined.into_iter().map(with_name).collect(),
            })
            .collect())
    }

    /// The names that were taken off and can be brought back or erased.
    pub fn people_off(&self) -> Result<Vec<PersonWithName>, FoliumError> {
        let off = self.engine().catalog().people_off().map_err(refused)?;
        Ok(off.into_iter().map(with_name).collect())
    }

    /// Whom a search is about. No rule can ask for them, so a Smart Album would not have these photos.
    pub fn people_sought(&self, filter: LibraryFilter) -> Result<PeopleSought, FoliumError> {
        let (people, maybe) =
            self.engine().catalog().people_sought(&filter.into()).map_err(refused)?;
        Ok(PeopleSought { people, maybe: count(maybe as usize) })
    }

    /// Whether a text has somebody's name in it. A shared album starts without such a title.
    pub fn names_somebody(&self, text: String) -> Result<bool, FoliumError> {
        self.engine().catalog().names_somebody(&text).map_err(refused)
    }

    /// The picture in which faces of a file were looked for, as a JPEG. A face is cut out of it.
    pub fn picture_with_faces(&self, file: i64) -> Result<Option<Vec<u8>>, FoliumError> {
        self.engine().catalog().picture_with_faces(file).map_err(refused)
    }

    /// How many answers count: who somebody is, who somebody is not, and who does not matter. For checks.
    pub fn simulated_face_answers(&self) -> Result<Vec<u32>, FoliumError> {
        let all = self.engine().catalog().count_face_answers().map_err(refused)?;
        Ok(all.into_iter().map(|number| count(number as usize)).collect())
    }

    /// The groups about which somebody has to be asked, each with so many faces to see.
    pub fn who_is_this(&self, most: u32, shown: u32) -> Result<Vec<WhoIsThis>, FoliumError> {
        let asked = self.engine().catalog().face_questions(most as usize, shown as usize);
        Ok(asked
            .map_err(refused)?
            .into_iter()
            .map(|q| WhoIsThis {
                about: q.about,
                faces: count(q.faces as usize),
                photos: count(q.photos as usize),
                shown: q.shown.into_iter().map(Into::into).collect(),
            })
            .collect())
    }

    /// Faces that may be this person, the latest first.
    pub fn maybe_this_person(&self, person: i64, most: u32) -> Result<Vec<FaceShown>, FoliumError> {
        let faces = self.engine().catalog().maybe_faces(person, most as usize).map_err(refused)?;
        Ok(faces.into_iter().map(Into::into).collect())
    }

    /// Who is in a photo.
    pub fn people_in(&self, photo: i64) -> Result<PeopleOfPhoto, FoliumError> {
        let found = self.engine().catalog().people_in(photo).map_err(refused)?;
        let faces = found.faces.into_iter().map(|face| FaceOfPhoto {
            face: face.seen.into(),
            person: face.person,
            maybe: face.maybe,
            is_left_out: face.is_left_out,
        });
        Ok(PeopleOfPhoto { is_looked_at: found.is_looked_at, faces: faces.collect() })
    }

    /// Keeps what somebody said about faces that were shown, all of it or nothing. Returns the number of this click.
    pub fn answer_faces(&self, said: Vec<FaceSaid>) -> Result<i64, FoliumError> {
        let said = said
            .into_iter()
            .map(|said| {
                let word = match said.answer {
                    FaceAnswer::Is { person } => FaceWord::Is(person),
                    FaceAnswer::IsNot { person } => FaceWord::IsNot(person),
                    FaceAnswer::LeaveOut => FaceWord::LeftOut,
                };
                Ok((said.face.seen()?, word))
            })
            .collect::<Result<Vec<_>, FoliumError>>()?;
        self.engine().catalog_mut().answer_faces(&said).map_err(refused)
    }

    /// Takes everything back that one click said, or lets it count again.
    pub fn take_back_faces(&self, click: i64, back: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().take_back_faces(click, back).map_err(refused)
    }

    /// Adds somebody. Two people can have one name.
    pub fn add_person(&self, name: PersonName) -> Result<i64, FoliumError> {
        self.engine().catalog_mut().add_person(&name.into()).map_err(refused)
    }

    /// Gives somebody another name. Returns the one before.
    pub fn rename_person(&self, person: i64, name: PersonName) -> Result<PersonName, FoliumError> {
        let before = self.engine().catalog_mut().rename_person(person, &name.into());
        before.map(|old| PersonName { name: old.name, apart: old.apart }).map_err(refused)
    }

    /// Says that one person is the same as another one, whose name stays. Returns the one to part again.
    pub fn join_people(&self, one: i64, other: i64) -> Result<i64, FoliumError> {
        self.engine().catalog_mut().join_people(one, other).map_err(refused)
    }

    /// Takes back that somebody is the same as another one.
    pub fn part_people(&self, person: i64) -> Result<(), FoliumError> {
        self.engine().catalog_mut().part_people(person).map_err(refused)
    }

    /// Takes a name off, or brings it back.
    pub fn take_person_off(&self, person: i64, off: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().take_person_off(person, off).map_err(refused)
    }

    /// Erases a name for good. Nothing brings it back, and older recovery points keep it.
    pub fn erase_person(&self, person: i64) -> Result<(), FoliumError> {
        self.engine().catalog_mut().erase_person(person).map_err(refused)
    }
}
