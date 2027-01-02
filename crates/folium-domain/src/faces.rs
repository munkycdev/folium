//! Who is in a photo, worked out from what somebody said about its faces (ADR 045).

use alloc::vec::Vec;

/// Where a face is, in ten-thousandths of the upright picture from its upper left corner.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct FacePlace {
    /// From the left.
    pub x: u32,
    /// From the top.
    pub y: u32,
    /// How wide.
    pub width: u32,
    /// How high.
    pub height: u32,
}

/// The whole of a picture, in the units of a place.
pub const WHOLE: u32 = 10_000;

impl FacePlace {
    /// A place inside the picture, or nothing if that leaves nothing of it.
    pub fn new(x: u32, y: u32, width: u32, height: u32) -> Option<Self> {
        let inside =
            |from: u32, size: u32| (size > 0 && from < WHOLE).then(|| size.min(WHOLE - from));
        Some(Self { x, y, width: inside(x, width)?, height: inside(y, height)? })
    }

    fn area(self) -> u64 {
        u64::from(self.width) * u64::from(self.height)
    }

    /// How much two places have in common, in ten-thousandths of what they cover together.
    pub fn common(self, other: Self) -> u64 {
        let along = |a: u32, b: u32, from: u32, to: u32| {
            u64::from((a + b).min(from + to).saturating_sub(a.max(from)))
        };
        let both = along(self.x, self.width, other.x, other.width)
            * along(self.y, self.height, other.y, other.height);
        both * u64::from(WHOLE) / (self.area() + other.area() - both).max(1)
    }

    /// Whether two places are one face: they have at least half in common.
    pub fn is_same(self, other: Self) -> bool {
        self.common(other) >= SAME
    }
}

/// The width and height of a picture that somebody or macOS has seen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PictureShape {
    /// Its width.
    pub width: u32,
    /// Its height.
    pub height: u32,
}

impl PictureShape {
    /// Whether one can be the other in another size. A picture has whole pixels, so its height may be
    /// one off.
    pub fn fits(self, other: Self) -> bool {
        let (small, large) = if self.width <= other.width { (self, other) } else { (other, self) };
        let (width, height) = (u64::from(small.width), u64::from(small.height));
        let (wide, high) = (u64::from(large.width), u64::from(large.height));
        // The narrow side has the larger error, whichever it is.
        (high * width).abs_diff(height * wide) <= wide.max(high)
    }
}

/// What somebody said about a face, or about a whole photo.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FaceWord {
    /// It is this person.
    Is(i64),
    /// It is not this person.
    IsNot(i64),
    /// Nobody to ask about.
    LeftOut,
}

/// An answer that somebody gave. Persons who are joined have one number here.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FaceAnswer {
    /// The file whose picture was seen.
    pub file: i64,
    /// The face, or nothing if it is about the whole photo.
    pub face: Option<(PictureShape, FacePlace)>,
    /// It was said about an earlier version of the file, so it confirms nothing here.
    pub is_earlier: bool,
    /// What was said.
    pub word: FaceWord,
}

/// What is known about one face.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct KnownFace {
    /// Who it is, as somebody said.
    pub person: Option<i64>,
    /// Who it was in an earlier version of the file. Only a question.
    pub maybe: Option<i64>,
    /// Who it is not.
    pub not: Vec<i64>,
    /// Nobody to ask about.
    pub is_left_out: bool,
}

/// What is known about a photo.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct KnownPeople {
    /// For each face that was found, in the same order.
    pub faces: Vec<KnownFace>,
    /// In the photo without a face that was found.
    pub also: Vec<i64>,
    /// In an earlier version of it, without a face that was found.
    pub maybe: Vec<i64>,
    /// Not in this photo at all.
    pub never: Vec<i64>,
}

struct Said {
    file: i64,
    shape: PictureShape,
    place: FacePlace,
    is_earlier: bool,
    known: KnownFace,
}

/// Two places that have half in common are one face.
const SAME: u64 = WHOLE as u64 / 2;

fn add(people: &mut Vec<i64>, person: i64) {
    if !people.contains(&person) {
        people.push(person);
    }
}

/// Works out who is in a photo from the answers in the order in which they were given. `faces` are those that were
/// found in the picture of `file`.
pub fn known_people(
    file: i64,
    shape: PictureShape,
    faces: &[FacePlace],
    answers: &[FaceAnswer],
) -> KnownPeople {
    let mut photo = KnownPeople::default();
    let mut said: Vec<Said> = Vec::new();
    for answer in answers {
        let Some((seen, place)) = answer.face else {
            match answer.word {
                FaceWord::Is(person) => {
                    photo.never.retain(|other| *other != person);
                    add(if answer.is_earlier { &mut photo.maybe } else { &mut photo.also }, person);
                }
                FaceWord::IsNot(person) => {
                    photo.also.retain(|other| *other != person);
                    photo.maybe.retain(|other| *other != person);
                    for face in said.iter_mut().filter(|face| face.known.person == Some(person)) {
                        face.known.person = None;
                    }
                    add(&mut photo.never, person);
                }
                FaceWord::LeftOut => {}
            }
            continue;
        };
        let same = said
            .iter()
            .enumerate()
            .filter(|(_, face)| face.file == answer.file && face.shape.fits(seen))
            .map(|(index, face)| (face.place.common(place), index))
            .filter(|(common, _)| *common >= SAME)
            .max_by_key(|(common, index)| (*common, core::cmp::Reverse(*index)));
        let index = same.map_or_else(
            || {
                let (file, is_earlier) = (answer.file, answer.is_earlier);
                said.push(Said {
                    file,
                    shape: seen,
                    place,
                    is_earlier,
                    known: KnownFace::default(),
                });
                said.len() - 1
            },
            |(_, index)| index,
        );
        let known = &mut said[index].known;
        match answer.word {
            FaceWord::Is(person) => {
                known.not.retain(|other| *other != person);
                known.person = Some(person);
                known.is_left_out = false;
                photo.never.retain(|other| *other != person);
            }
            FaceWord::IsNot(person) => {
                known.person = known.person.filter(|other| *other != person);
                add(&mut known.not, person);
            }
            FaceWord::LeftOut => (known.person, known.is_left_out) = (None, true),
        }
    }

    photo.faces.resize_with(faces.len(), KnownFace::default);
    for is_earlier in [false, true] {
        let mut pairs: Vec<(u64, usize, usize)> = Vec::new();
        for (one, known) in said.iter().enumerate() {
            let counts = known.is_earlier == is_earlier && (is_earlier || known.file == file);
            if counts && known.shape.fits(shape) {
                let common = faces.iter().map(|face| face.common(known.place)).enumerate();
                pairs.extend(common.filter(|(_, c)| *c >= SAME).map(|(other, c)| (c, one, other)));
            }
        }
        pairs.sort_by_key(|&(common, one, other)| (core::cmp::Reverse(common), one, other));
        let mut taken: Vec<usize> = Vec::new();
        let mut matched: Vec<usize> = Vec::new();
        for (_, one, other) in pairs {
            if matched.contains(&one) || taken.contains(&other) {
                continue;
            }
            matched.push(one);
            taken.push(other);
            let (from, to) = (&said[one].known, &mut photo.faces[other]);
            if is_earlier {
                // What was said about this version counts more.
                if to.person.is_none() && !to.is_left_out {
                    to.maybe = from.person.filter(|person| !to.not.contains(person));
                }
                to.is_left_out |= from.is_left_out && to.person.is_none();
                from.not
                    .iter()
                    .filter(|p| to.person != Some(**p))
                    .for_each(|p| add(&mut to.not, *p));
            } else {
                *to = from.clone();
            }
        }
        for (_, left) in said
            .iter()
            .enumerate()
            .filter(|(one, known)| known.is_earlier == is_earlier && !matched.contains(one))
        {
            if let Some(person) = left.known.person {
                add(if is_earlier { &mut photo.maybe } else { &mut photo.also }, person);
            }
        }
    }
    // Once is enough.
    let KnownPeople { faces, also, maybe, never } = &mut photo;
    also.retain(|person| !faces.iter().any(|face| face.person == Some(*person)));
    let is_sure =
        |person: &i64| also.contains(person) || faces.iter().any(|f| f.person == Some(*person));
    maybe.retain(|person| {
        !is_sure(person)
            && !never.contains(person)
            && !faces.iter().any(|f| f.maybe == Some(*person))
    });
    photo
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloc::vec;

    const SHAPE: PictureShape = PictureShape { width: 480, height: 320 };
    const LARGE: PictureShape = PictureShape { width: 2560, height: 1707 };
    const ANNA: i64 = 1;
    const TOM: i64 = 2;

    fn at(x: u32) -> FacePlace {
        FacePlace::new(x, 1000, 1000, 2000).unwrap()
    }

    fn said(file: i64, x: u32, word: FaceWord) -> FaceAnswer {
        FaceAnswer { file, face: Some((SHAPE, at(x))), is_earlier: false, word }
    }

    fn earlier(x: u32, word: FaceWord) -> FaceAnswer {
        FaceAnswer { is_earlier: true, ..said(3, x, word) }
    }

    fn whole(word: FaceWord) -> FaceAnswer {
        FaceAnswer { file: 7, face: None, is_earlier: false, word }
    }

    fn known(faces: &[u32], answers: &[FaceAnswer]) -> KnownPeople {
        let faces: Vec<FacePlace> = faces.iter().map(|x| at(*x)).collect();
        known_people(7, LARGE, &faces, answers)
    }

    fn people(known: &KnownPeople) -> Vec<Option<i64>> {
        known.faces.iter().map(|face| face.person).collect()
    }

    #[test]
    fn an_answer_stays_at_its_face_in_a_larger_picture() {
        // The faces came in another order, and each moved a little.
        let found = known(
            &[5100, 950],
            &[said(7, 1000, FaceWord::Is(ANNA)), said(7, 5000, FaceWord::Is(TOM))],
        );
        assert_eq!(people(&found), [Some(TOM), Some(ANNA)]);
        assert!(found.also.is_empty());
    }

    #[test]
    fn two_faces_side_by_side_are_matched_best_first() {
        let found = known(
            &[1200, 1600],
            &[said(7, 1500, FaceWord::Is(ANNA)), said(7, 1000, FaceWord::Is(TOM))],
        );
        assert_eq!(people(&found), [Some(TOM), Some(ANNA)]);
    }

    #[test]
    fn a_later_word_about_a_face_counts() {
        let yes = said(7, 1000, FaceWord::Is(ANNA));
        let found = known(&[1000], &[yes, said(7, 1010, FaceWord::Is(TOM))]);
        assert_eq!(people(&found), [Some(TOM)]);
        let found = known(
            &[1000],
            &[yes, said(7, 1000, FaceWord::IsNot(ANNA)), said(7, 1000, FaceWord::IsNot(TOM))],
        );
        assert_eq!((people(&found), &found.faces[0].not), (vec![None], &vec![ANNA, TOM]));
        let found = known(&[1000], &[said(7, 1000, FaceWord::IsNot(ANNA)), yes]);
        assert_eq!((people(&found), &found.faces[0].not), (vec![Some(ANNA)], &vec![]));
        let found = known(&[1000], &[yes, said(7, 1000, FaceWord::LeftOut)]);
        assert_eq!((people(&found), found.faces[0].is_left_out), (vec![None], true));
        let found = known(&[1000], &[said(7, 1000, FaceWord::LeftOut), yes]);
        assert_eq!((people(&found), found.faces[0].is_left_out), (vec![Some(ANNA)], false));
    }

    #[test]
    fn who_has_no_face_any_more_is_still_in_the_photo() {
        let found = known(
            &[8000],
            &[said(7, 1000, FaceWord::Is(ANNA)), said(7, 4000, FaceWord::IsNot(TOM))],
        );
        assert_eq!((found.also, found.never), (vec![ANNA], vec![]), "a lost no means nothing");
        assert_eq!(found.faces, [KnownFace::default()]);
        // The other file of the photo was seen.
        let found = known(&[1000], &[said(8, 1000, FaceWord::Is(ANNA))]);
        assert_eq!((people(&found), found.also), (vec![None], vec![ANNA]));
        // And there it was taken back again.
        let found = known(
            &[1000],
            &[said(8, 1000, FaceWord::Is(ANNA)), said(8, 1000, FaceWord::IsNot(ANNA))],
        );
        assert_eq!(found.also, []);
    }

    #[test]
    fn a_word_about_the_photo_takes_somebody_out_of_it() {
        let yes = said(7, 1000, FaceWord::Is(ANNA));
        let found = known(&[8000], &[yes, whole(FaceWord::IsNot(ANNA))]);
        assert_eq!((found.also, found.never), (vec![], vec![ANNA]));
        let found = known(&[1000], &[yes, whole(FaceWord::IsNot(ANNA)), yes]);
        assert_eq!((people(&found), found.never), (vec![Some(ANNA)], vec![]));
        let found = known(&[1000], &[whole(FaceWord::Is(ANNA))]);
        assert_eq!((people(&found), found.also), (vec![None], vec![ANNA]));
        // She has a face now.
        let found = known(&[1000], &[whole(FaceWord::Is(ANNA)), yes]);
        assert_eq!((people(&found), found.also), (vec![Some(ANNA)], vec![]));
    }

    #[test]
    fn an_earlier_version_confirms_nobody() {
        let found = known(&[1000], &[earlier(1000, FaceWord::Is(ANNA))]);
        assert_eq!(
            (people(&found), found.faces[0].maybe, found.maybe),
            (vec![None], Some(ANNA), vec![])
        );
        let found = known(&[8000], &[earlier(1000, FaceWord::Is(ANNA))]);
        assert_eq!((found.faces[0].maybe, found.also, found.maybe), (None, vec![], vec![ANNA]));
        let found = known(&[1000], &[earlier(1000, FaceWord::IsNot(ANNA))]);
        assert_eq!(found.faces[0].not, [ANNA]);
        let found = known(&[1000], &[earlier(1000, FaceWord::LeftOut)]);
        assert!(found.faces[0].is_left_out);
        // What was said since counts more.
        let found = known(
            &[1000],
            &[earlier(1000, FaceWord::Is(ANNA)), said(7, 1000, FaceWord::IsNot(ANNA))],
        );
        assert_eq!((found.faces[0].maybe, &found.faces[0].not), (None, &vec![ANNA]));
        let found = known(
            &[1000],
            &[earlier(1000, FaceWord::IsNot(ANNA)), said(7, 1000, FaceWord::Is(ANNA))],
        );
        assert_eq!((people(&found), &found.faces[0].not), (vec![Some(ANNA)], &vec![]));
        let found =
            known(&[8000], &[earlier(1000, FaceWord::Is(ANNA)), whole(FaceWord::IsNot(ANNA))]);
        assert_eq!((found.maybe, found.never), (vec![], vec![ANNA]));
    }

    #[test]
    fn a_picture_of_another_shape_has_no_places() {
        let turned = PictureShape { width: 320, height: 480 };
        let answers = [said(7, 1000, FaceWord::Is(ANNA))];
        let found = known_people(7, turned, &[at(1000)], &answers);
        assert_eq!((people(&found), found.also), (vec![None], vec![ANNA]));
    }

    #[test]
    fn a_shape_is_the_same_in_every_size() {
        let shape = |width, height| PictureShape { width, height };
        for (width, height) in [
            (6000, 4000),
            (4000, 6000),
            (5472, 3648),
            (4032, 3024),
            (9504, 6336),
            (12000, 2999),
            (1013, 7777),
        ] {
            let small = |side: u32| {
                let long = width.max(height);
                let part = |of: u32| (of * side + long / 2) / long;
                shape(part(width), part(height))
            };
            for (one, other) in [(480, 2560), (480, 1024), (1024, 2560)] {
                assert!(
                    small(one).fits(small(other)) && small(other).fits(small(one)),
                    "{width} {height} {one}"
                );
            }
        }
        assert!(!shape(480, 320).fits(shape(480, 360)));
        assert!(!shape(480, 320).fits(shape(2560, 1690)));
    }

    #[test]
    fn a_place_stays_inside_the_picture() {
        assert_eq!(FacePlace::new(9000, 0, 2000, 10).unwrap().width, 1000);
        assert_eq!(FacePlace::new(10_000, 0, 5, 5), None);
        assert_eq!(FacePlace::new(0, 0, 0, 5), None);
        assert_eq!(at(0).common(at(0)), 10_000);
        assert_eq!(at(0).common(at(1000)), 0);
    }
}
