//! What a Smart Album looks for (ADR 005).
//!
//! A rule is judged for a whole capture, and it can be undecided. A camera that a
//! file does not name is not a different camera, so "not taken with an X-T5"
//! leaves that photo undecided instead of claiming it.

use crate::words::wanted_words;
use crate::{Colour, MediaKind};
use alloc::{string::String, vec::Vec};

/// The result of asking something about a photo.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Answer {
    /// Known not to be so.
    No,
    /// The catalog does not know. Never treated as either of the others.
    Unknown,
    /// Known to be so.
    Yes,
}

impl Answer {
    /// An answer for something that is always known.
    pub fn known(yes: bool) -> Self {
        if yes { Self::Yes } else { Self::No }
    }

    /// The opposite. The opposite of unknown is unknown.
    pub fn negated(self) -> Self {
        match self {
            Self::Yes => Self::No,
            Self::Unknown => Self::Unknown,
            Self::No => Self::Yes,
        }
    }
}

/// An inclusive range. A missing end is open.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Bounds {
    /// The smallest value that matches.
    pub low: Option<f64>,
    /// The largest value that matches.
    pub high: Option<f64>,
}

/// Cameras store fractions, and people type decimals. This much apart is equal.
const TOLERANCE: f64 = 1e-4;

impl Bounds {
    /// The range with room for the rounding of stored fractions.
    pub fn widened(self) -> Self {
        let low = self.low.map(|v| v * (1.0 - TOLERANCE));
        Self { low, high: self.high.map(|v| v * (1.0 + TOLERANCE)) }
    }

    fn holds(self, value: f64) -> bool {
        let Self { low, high } = self.widened();
        low.is_none_or(|low| value >= low) && high.is_none_or(|high| value <= high)
    }

    fn makes_sense(self) -> bool {
        let sound = |v: Option<f64>| v.is_none_or(|v| v.is_finite() && v >= 0.0);
        let ordered = self.low.zip(self.high).is_none_or(|(low, high)| low <= high);
        (self.low.is_some() || self.high.is_some())
            && sound(self.low)
            && sound(self.high)
            && ordered
    }
}

/// A day of any year.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct YearDay {
    /// 1 to 12.
    pub month: u8,
    /// 1 to 31.
    pub day: u8,
}

/// One thing to look for. The catalog can answer all of these from what files say
/// about themselves and from its own records, without any model.
#[derive(Clone, Debug, PartialEq)]
pub enum Criterion {
    /// The file is of this kind.
    Kind(MediaKind),
    /// The file's path contains this text. Capitals of A to Z do not matter.
    Name(String),
    /// The file names exactly this camera.
    Camera(String),
    /// The file names exactly this lens.
    Lens(String),
    /// Sensitivity.
    Iso(Bounds),
    /// F-number.
    Aperture(Bounds),
    /// Millimetres.
    FocalLength(Bounds),
    /// Seconds.
    Exposure(Bounds),
    /// A lot of its picture has this colour. Not known until it was measured.
    Colour(Colour),
    /// Whether the archive holds a verified copy of the file.
    Archived(bool),
    /// The file is at the source with this identity.
    Source(String),
    /// Taken from one moment up to another, as `YYYY`, `YYYY-MM`, `YYYY-MM-DD` or
    /// longer. The second moment is not included. An empty one is open.
    Taken {
        /// The first moment.
        from: String,
        /// The first moment that is too late.
        before: String,
    },
    /// Taken between two days of any year, both included. December to January works.
    TimeOfYear {
        /// The first day.
        from: YearDay,
        /// The last day.
        to: YearDay,
    },
    /// Taken from one full hour up to another, by the camera's clock. 22 to 4 works.
    TimeOfDay {
        /// 0 to 23.
        from: u8,
        /// 0 to 23. This hour is not included.
        to: u8,
    },
    /// Stars, from 0 for unrated to 5.
    Rating(Bounds),
    /// Whether it is a pick.
    Flagged(bool),
    /// Whether it was rejected.
    Rejected(bool),
    /// It has this keyword. Capitals of A to Z do not matter.
    Keyword(String),
    /// Taken at this place of the catalog. Without a position nobody knows.
    Place(i64),
    /// Taken at a place with all of these words in its name, region or country. Capitals and
    /// accents do not matter, and `indi*` is a word that begins so. Without a position nobody
    /// knows.
    PlaceNamed(String),
    /// Whether it says where it was taken. Not known until its files were read for this.
    Position(bool),
}

impl Criterion {
    /// Whether it speaks about one file. The others speak about the capture.
    pub fn about_file(&self) -> bool {
        !matches!(
            self,
            Self::Taken { .. }
                | Self::TimeOfYear { .. }
                | Self::TimeOfDay { .. }
                | Self::Rating(_)
                | Self::Flagged(_)
                | Self::Rejected(_)
                | Self::Keyword(_)
                | Self::Place(_)
                | Self::PlaceNamed(_)
                | Self::Position(_)
        )
    }

    fn makes_sense(&self) -> bool {
        let day = |d: &YearDay| (1..=12).contains(&d.month) && (1..=31).contains(&d.day);
        // A prefix of a time, so that comparing text compares time.
        let moment = |text: &str| {
            [4, 7, 10, 13, 16, 19].contains(&text.len())
                && text.bytes().enumerate().all(|(at, byte)| match at {
                    4 | 7 => byte == b'-',
                    10 => byte == b'T',
                    13 | 16 => byte == b':',
                    _ => byte.is_ascii_digit(),
                })
        };
        match self {
            Self::Kind(kind) => {
                matches!(kind, MediaKind::Raw | MediaKind::Image | MediaKind::Video)
            }
            Self::Name(text)
            | Self::Camera(text)
            | Self::Lens(text)
            | Self::Source(text)
            | Self::Keyword(text) => !text.trim().is_empty(),
            Self::PlaceNamed(text) => !wanted_words(text).is_empty(),
            Self::Iso(bounds)
            | Self::Aperture(bounds)
            | Self::FocalLength(bounds)
            | Self::Exposure(bounds) => bounds.makes_sense(),
            Self::Rating(bounds) => {
                let most = bounds.high.or(bounds.low);
                bounds.makes_sense() && most.is_some_and(|stars| stars <= 5.0)
            }
            Self::Colour(_)
            | Self::Archived(_)
            | Self::Flagged(_)
            | Self::Rejected(_)
            | Self::Position(_) => true,
            Self::Place(id) => *id > 0,
            Self::Taken { from, before } => {
                !(from.is_empty() && before.is_empty())
                    && (from.is_empty() || moment(from))
                    && (before.is_empty() || moment(before))
                    && (from.is_empty() || before.is_empty() || from < before)
            }
            Self::TimeOfYear { from, to } => day(from) && day(to),
            Self::TimeOfDay { from, to } => *from < 24 && *to < 24 && from != to,
        }
    }

    fn of_file(&self, file: &FileFacts) -> Answer {
        let stated = |value: Option<bool>| match value {
            Some(yes) => Answer::known(yes),
            // A sidecar was not taken with anything.
            None if !file.is_media() => Answer::No,
            None => Answer::Unknown,
        };
        let within = |value: Option<f64>, bounds: &Bounds| stated(value.map(|v| bounds.holds(v)));
        match self {
            Self::Kind(kind) => Answer::known(file.kind == *kind),
            Self::Name(text) => {
                Answer::known(file.name.to_ascii_uppercase().contains(&text.to_ascii_uppercase()))
            }
            Self::Camera(name) => stated(file.camera.as_ref().map(|c| c == name)),
            Self::Lens(name) => stated(file.lens.as_ref().map(|l| l == name)),
            Self::Iso(bounds) => within(file.iso, bounds),
            Self::Aperture(bounds) => within(file.aperture, bounds),
            Self::FocalLength(bounds) => within(file.focal_length, bounds),
            Self::Exposure(bounds) => within(file.exposure, bounds),
            Self::Colour(colour) => stated(file.colours.as_ref().map(|all| all.contains(colour))),
            Self::Archived(wanted) => Answer::known(file.archived == *wanted),
            Self::Source(identity) => Answer::known(file.sources.contains(identity)),
            Self::Taken { .. }
            | Self::TimeOfYear { .. }
            | Self::TimeOfDay { .. }
            | Self::Rating(_)
            | Self::Flagged(_)
            | Self::Rejected(_)
            | Self::Keyword(_)
            | Self::Place(_)
            | Self::PlaceNamed(_)
            | Self::Position(_) => unreachable!("asked of the capture"),
        }
    }

    fn of_capture(&self, capture: &CaptureFacts) -> Answer {
        let marked = match self {
            Self::Rating(bounds) => {
                let stars = f64::from(capture.rating);
                Some(
                    bounds.low.is_none_or(|low| stars >= low)
                        && bounds.high.is_none_or(|high| stars <= high),
                )
            }
            Self::Flagged(wanted) => Some(capture.flagged == *wanted),
            Self::Rejected(wanted) => Some(capture.rejected == *wanted),
            Self::Keyword(name) => {
                Some(capture.keywords.iter().any(|known| known.eq_ignore_ascii_case(name)))
            }
            _ => None,
        };
        if let Some(marked) = marked {
            return Answer::known(marked);
        }
        let place = capture.place.as_ref();
        match self {
            Self::Position(wanted) => {
                return capture
                    .position
                    .map_or(Answer::Unknown, |has| Answer::known(has == *wanted));
            }
            Self::Place(id) => {
                return place.map_or(Answer::Unknown, |place| Answer::known(place.id == *id));
            }
            Self::PlaceNamed(text) => {
                return place.map_or(Answer::Unknown, |place| {
                    let has = |word: &String| place.words.contains(word.as_str());
                    Answer::known(wanted_words(text).iter().all(has))
                });
            }
            _ => {}
        }
        let captured = capture.captured.as_str();
        if captured.is_empty() {
            return Answer::Unknown;
        }
        let number = |at: usize| captured.get(at..at + 2).and_then(|text| text.parse::<u8>().ok());
        let holds = match self {
            Self::Taken { from, before } => {
                Some(captured >= from.as_str() && (before.is_empty() || captured < before.as_str()))
            }
            Self::TimeOfYear { from, to } => number(5).zip(number(8)).map(|(month, day)| {
                let now = YearDay { month, day };
                if from > to { now >= *from || now <= *to } else { now >= *from && now <= *to }
            }),
            Self::TimeOfDay { from, to } => number(11).map(|hour| {
                if from > to { hour >= *from || hour < *to } else { hour >= *from && hour < *to }
            }),
            _ => unreachable!("asked of a file"),
        };
        holds.map_or(Answer::Unknown, Answer::known)
    }
}

/// What to look for, in nested groups.
#[derive(Clone, Debug, PartialEq)]
pub enum Rule {
    /// Everything in the group. Conditions about files that stand side by side
    /// here must hold for one and the same file.
    All(Vec<Rule>),
    /// At least one thing in the group.
    Any(Vec<Rule>),
    /// Nothing in the group, for any file of the capture.
    None(Vec<Rule>),
    /// One condition.
    Is(Criterion),
}

/// Why a rule cannot be used.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleError {
    /// A group has nothing in it.
    EmptyGroup,
    /// A condition is incomplete or contradicts itself.
    Condition,
    /// There are more parts or levels than Folium handles.
    TooLarge,
}

impl core::fmt::Display for RuleError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.write_str(match self {
            Self::EmptyGroup => "a group has no conditions",
            Self::Condition => "a condition is incomplete",
            Self::TooLarge => "there are too many conditions",
        })
    }
}

impl core::error::Error for RuleError {}

impl Rule {
    /// How deep groups may be nested.
    pub const LEVELS: usize = 6;
    /// How many groups and conditions a rule may have.
    pub const PARTS: usize = 100;

    /// Refuses a rule that says nothing or cannot be meant.
    pub fn check(&self) -> Result<(), RuleError> {
        fn walk(rule: &Rule, level: usize, parts: &mut usize) -> Result<(), RuleError> {
            *parts += 1;
            if level > Rule::LEVELS || *parts > Rule::PARTS {
                return Err(RuleError::TooLarge);
            }
            match rule {
                Rule::Is(criterion) if criterion.makes_sense() => Ok(()),
                Rule::Is(_) => Err(RuleError::Condition),
                Rule::All(rules) | Rule::Any(rules) | Rule::None(rules) => {
                    if rules.is_empty() {
                        return Err(RuleError::EmptyGroup);
                    }
                    rules.iter().try_for_each(|rule| walk(rule, level + 1, parts))
                }
            }
        }
        walk(self, 1, &mut 0)
    }

    /// Whether one file decides it. "None of these" never does, because it speaks
    /// about every file of the capture.
    pub fn about_file(&self) -> bool {
        match self {
            Self::Is(criterion) => criterion.about_file(),
            Self::All(rules) | Self::Any(rules) => rules.iter().all(Self::about_file),
            Self::None(_) => false,
        }
    }

    fn of_file(&self, file: &FileFacts) -> Answer {
        match self {
            Self::Is(criterion) => criterion.of_file(file),
            Self::All(rules) => all(rules.iter().map(|rule| rule.of_file(file))),
            Self::Any(rules) => any(rules.iter().map(|rule| rule.of_file(file))),
            Self::None(_) => unreachable!("asked of the capture"),
        }
    }

    /// Whether a capture belongs. The catalog answers the same question in SQL,
    /// and a test holds the two against each other.
    pub fn judge(&self, capture: &CaptureFacts) -> Answer {
        if self.about_file() {
            return any(capture.files.iter().map(|file| self.of_file(file)));
        }
        match self {
            Self::Is(criterion) => criterion.of_capture(capture),
            Self::All(rules) => {
                let (files, others): (Vec<_>, Vec<_>) =
                    rules.iter().partition(|rule| rule.about_file());
                let same = any(capture
                    .files
                    .iter()
                    .map(|file| all(files.iter().map(|rule| rule.of_file(file)))));
                let same = if files.is_empty() { Answer::Yes } else { same };
                same.min(all(others.into_iter().map(|rule| rule.judge(capture))))
            }
            Self::Any(rules) => any(rules.iter().map(|rule| rule.judge(capture))),
            Self::None(rules) => any(rules.iter().map(|rule| rule.judge(capture))).negated(),
        }
    }

    /// What each condition says about a capture, in the order of the rule.
    pub fn reasons<'a>(&'a self, capture: &CaptureFacts) -> Vec<Reason<'a>> {
        let mut reasons = Vec::new();
        self.collect(capture, None, true, &mut reasons);
        reasons
    }

    fn collect<'a>(
        &'a self,
        capture: &CaptureFacts,
        chosen: Option<usize>,
        wanted: bool,
        reasons: &mut Vec<Reason<'a>>,
    ) {
        // The file that speaks best for a set of conditions.
        let best = |rules: &[&Rule]| {
            let answers = capture.files.iter().map(|f| all(rules.iter().map(|r| r.of_file(f))));
            // The first of equals.
            answers.enumerate().fold(None, |best: Option<(usize, Answer)>, now| match best {
                Some(best) if best.1 >= now.1 => Some(best),
                _ => Some(now),
            })
        };
        match self {
            Self::Is(criterion) if criterion.about_file() => {
                let file = chosen.or_else(|| best(&[self]).map(|(at, _)| at));
                let answer = file.map_or(Answer::No, |at| criterion.of_file(&capture.files[at]));
                reasons.push(Reason { criterion, wanted, answer, file });
            }
            Self::Is(criterion) => {
                let answer = criterion.of_capture(capture);
                reasons.push(Reason { criterion, wanted, answer, file: None });
            }
            Self::All(rules) => {
                let together: Vec<_> = rules.iter().filter(|rule| rule.about_file()).collect();
                let file = chosen.or_else(|| best(&together).map(|(at, _)| at));
                for rule in rules {
                    let file = if rule.about_file() { file } else { None };
                    rule.collect(capture, file, wanted, reasons);
                }
            }
            Self::Any(rules) => {
                rules.iter().for_each(|rule| rule.collect(capture, chosen, wanted, reasons));
            }
            Self::None(rules) => {
                rules.iter().for_each(|rule| rule.collect(capture, None, !wanted, reasons));
            }
        }
    }
}

fn all(answers: impl Iterator<Item = Answer>) -> Answer {
    answers.min().unwrap_or(Answer::Yes)
}

fn any(answers: impl Iterator<Item = Answer>) -> Answer {
    answers.max().unwrap_or(Answer::No)
}

/// What one condition says about a capture.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reason<'a> {
    /// The condition.
    pub criterion: &'a Criterion,
    /// Whether the rule asks for it. Otherwise the rule asks for its absence.
    pub wanted: bool,
    /// Whether it holds.
    pub answer: Answer,
    /// The file it was judged by, if it is about a file.
    pub file: Option<usize>,
}

/// What is known about a file, for judging a rule.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FileFacts {
    /// Path on its first source.
    pub name: String,
    /// What it is.
    pub kind: MediaKind,
    /// Maker and model.
    pub camera: Option<String>,
    /// Lens model.
    pub lens: Option<String>,
    /// Sensitivity.
    pub iso: Option<f64>,
    /// F-number.
    pub aperture: Option<f64>,
    /// Millimetres.
    pub focal_length: Option<f64>,
    /// Seconds.
    pub exposure: Option<f64>,
    /// The colours that its picture has a lot of, once that was measured.
    pub colours: Option<Vec<Colour>>,
    /// Whether the archive holds a verified copy.
    pub archived: bool,
    /// The identities of the sources that have it.
    pub sources: Vec<String>,
}

impl FileFacts {
    fn is_media(&self) -> bool {
        matches!(self.kind, MediaKind::Raw | MediaKind::Image | MediaKind::Video)
    }
}

/// What is known about a capture, for judging a rule.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CaptureFacts {
    /// `YYYY-MM-DDTHH:MM:SS` by the camera's clock, or empty if unknown.
    pub captured: String,
    /// Its files, those of confirmed companions included.
    pub files: Vec<FileFacts>,
    /// 0 to 5 stars.
    pub rating: u8,
    /// Whether it is a pick.
    pub flagged: bool,
    /// Whether it was rejected. A photo is never both.
    pub rejected: bool,
    /// Its keywords.
    pub keywords: Vec<String>,
    /// Whether it says where it was taken, if that is known.
    pub position: Option<bool>,
    /// The place of that position.
    pub place: Option<PlaceFacts>,
}

/// What is known about a place, for judging a rule.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PlaceFacts {
    /// Which place of the catalog.
    pub id: i64,
    /// Name, region and country as `name_words`.
    pub words: String,
}

#[cfg(test)]
mod tests {
    use super::Criterion::*;
    use super::*;
    use alloc::vec;

    fn file(kind: MediaKind, camera: Option<&str>, archived: bool) -> FileFacts {
        let camera = camera.map(Into::into);
        FileFacts { kind, camera, archived, ..FileFacts::default() }
    }

    fn is(criterion: Criterion) -> Rule {
        Rule::Is(criterion)
    }

    fn at(captured: &str) -> CaptureFacts {
        CaptureFacts { captured: captured.into(), ..CaptureFacts::default() }
    }

    #[test]
    fn conditions_side_by_side_speak_about_one_file() {
        // ADR 005: only the JPEG is on the archive, so the RAW is a gap.
        let pair = CaptureFacts {
            captured: String::new(),
            files: vec![file(MediaKind::Raw, None, false), file(MediaKind::Image, None, true)],
            ..CaptureFacts::default()
        };
        let raw = || is(Kind(MediaKind::Raw));
        assert_eq!(Rule::All(vec![raw(), is(Archived(false))]).judge(&pair), Answer::Yes);
        assert_eq!(Rule::All(vec![raw(), is(Archived(true))]).judge(&pair), Answer::No);
        // Each alone holds for some file.
        assert_eq!(is(Archived(true)).judge(&pair), Answer::Yes);
        // "None" is about every file.
        assert_eq!(Rule::None(vec![raw()]).judge(&pair), Answer::No);
        let reasons = Rule::All(vec![raw(), is(Archived(true))]);
        let answers: Vec<_> = reasons.reasons(&pair).iter().map(|r| (r.answer, r.file)).collect();
        assert_eq!(answers, [(Answer::Yes, Some(0)), (Answer::No, Some(0))]);
        // The file that speaks best is named, wherever it stands.
        let safe = is(Archived(true));
        assert_eq!(safe.reasons(&pair)[0].file, Some(1));
        assert_eq!(is(Archived(false)).reasons(&pair)[0].file, Some(0));
    }

    #[test]
    fn not_knowing_is_neither_yes_nor_no() {
        let silent = CaptureFacts {
            captured: String::new(),
            files: vec![file(MediaKind::Video, None, true)],
            ..CaptureFacts::default()
        };
        let camera = || is(Camera("X-T5".into()));
        let dated = || is(Taken { from: "2026".into(), before: String::new() });
        assert_eq!(camera().judge(&silent), Answer::Unknown);
        assert_eq!(Rule::None(vec![camera()]).judge(&silent), Answer::Unknown);
        assert_eq!(Rule::None(vec![dated()]).judge(&silent), Answer::Unknown);
        // What is known can still settle it.
        let video = || is(Kind(MediaKind::Video));
        assert_eq!(Rule::Any(vec![camera(), video()]).judge(&silent), Answer::Yes);
        assert_eq!(Rule::None(vec![camera(), video()]).judge(&silent), Answer::No);
        let raw = is(Kind(MediaKind::Raw));
        assert_eq!(Rule::All(vec![dated(), raw]).judge(&silent), Answer::No);
        // A sidecar has no camera at all.
        let sidecar = CaptureFacts {
            captured: String::new(),
            files: vec![file(MediaKind::Sidecar, None, true)],
            ..CaptureFacts::default()
        };
        assert_eq!(camera().judge(&sidecar), Answer::No);
    }

    #[test]
    fn seasons_and_nights_pass_the_end() {
        let day = |month, day| YearDay { month, day };
        let holidays = is(TimeOfYear { from: day(12, 20), to: day(1, 6) });
        for (moment, expected) in [
            ("2025-12-20T10:00:00", Answer::Yes),
            ("2026-01-06T23:59:59", Answer::Yes),
            ("2026-01-07T00:00:00", Answer::No),
            ("2026-12-19T00:00:00", Answer::No),
            ("", Answer::Unknown),
        ] {
            assert_eq!(holidays.judge(&at(moment)), expected, "{moment}");
        }
        let night = is(TimeOfDay { from: 22, to: 4 });
        for (moment, expected) in [
            ("2026-06-01T22:00:00", Answer::Yes),
            ("2026-06-01T03:59:59", Answer::Yes),
            ("2026-06-01T04:00:00", Answer::No),
            ("2026-06-01T21:59:59", Answer::No),
        ] {
            assert_eq!(night.judge(&at(moment)), expected, "{moment}");
        }
        let december = is(Taken { from: "2026-12".into(), before: "2027".into() });
        assert_eq!(december.judge(&at("2026-12-01T00:00:00")), Answer::Yes);
        assert_eq!(december.judge(&at("2027-01-01T00:00:00")), Answer::No);
    }

    #[test]
    fn rounding_does_not_lose_a_photo() {
        let bounds = Bounds { low: Some(0.004), high: Some(0.004) };
        assert!(bounds.holds(1.0 / 250.0));
        assert!(Bounds { low: Some(0.3333), high: None }.holds(1.0 / 3.0));
        assert!(Bounds { low: None, high: Some(2.8) }.holds(28.000_1 / 10.0));
        assert!(!Bounds { low: Some(2.8), high: None }.holds(2.7));
    }

    #[test]
    fn a_rule_that_says_nothing_is_refused() {
        let open = Bounds::default();
        let wrong = Bounds { low: Some(8.0), high: Some(2.0) };
        let day = YearDay { month: 13, day: 1 };
        for criterion in [
            Name("  ".into()),
            Iso(open),
            Aperture(wrong),
            Exposure(Bounds { low: Some(f64::NAN), high: None }),
            Kind(MediaKind::Sidecar),
            Taken { from: String::new(), before: String::new() },
            Taken { from: "2026".into(), before: "2025".into() },
            Taken { from: "last week".into(), before: String::new() },
            TimeOfYear { from: day, to: day },
            TimeOfDay { from: 3, to: 3 },
            TimeOfDay { from: 3, to: 24 },
        ] {
            assert_eq!(is(criterion.clone()).check(), Err(RuleError::Condition), "{criterion:?}");
        }
        assert_eq!(Rule::All(vec![]).check(), Err(RuleError::EmptyGroup));
        let mut deep = is(Archived(true));
        for _ in 0..Rule::LEVELS - 1 {
            deep = Rule::None(vec![deep]);
        }
        assert_eq!(deep.check(), Ok(()));
        assert_eq!(Rule::Any(vec![deep]).check(), Err(RuleError::TooLarge));
        let many = vec![is(Archived(true)); Rule::PARTS];
        assert_eq!(Rule::Any(many).check(), Err(RuleError::TooLarge));
    }
}
