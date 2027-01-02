//! Albums, Smart Albums and Explore. None of this needs a drive, and none of it
//! changes a file or says anything about a copy.

use crate::colours::PhotoColour;
use crate::places::PlaceInfo;
use crate::{ARCHIVE, Folium, FoliumError, count, refused};
use folium_catalog::{Choice, Collection, Set, Theme};
use folium_domain::{Answer, Bounds, Criterion, MediaKind, Rule, VolumeId, YearDay};

/// An inclusive range. A missing end is open.
#[derive(Clone, Copy, Debug, Default, PartialEq, uniffi::Record)]
pub struct ValueRange {
    /// The smallest value that matches.
    pub low: Option<f64>,
    /// The largest value that matches.
    pub high: Option<f64>,
}

/// A day of any year.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DayOfYear {
    /// 1 to 12.
    pub month: u8,
    /// 1 to 31.
    pub day: u8,
}

/// A kind of file that a rule can ask for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum WantedKind {
    /// A camera original.
    Raw,
    /// A rendered still.
    Image,
    /// A video.
    Video,
}

/// One condition of a Smart Album.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum RuleCriterion {
    /// The kind of file.
    Kind {
        /// Which.
        kind: WantedKind,
    },
    /// Text in the file name or its folders.
    Name {
        /// The text.
        text: String,
    },
    /// The camera that the file names.
    Camera {
        /// Its name.
        name: String,
    },
    /// The lens that the file names.
    Lens {
        /// Its name.
        name: String,
    },
    /// Sensitivity.
    Iso {
        /// The values that match.
        range: ValueRange,
    },
    /// F-number.
    Aperture {
        /// The values that match.
        range: ValueRange,
    },
    /// Millimetres.
    FocalLength {
        /// The values that match.
        range: ValueRange,
    },
    /// Seconds.
    Exposure {
        /// The values that match.
        range: ValueRange,
    },
    /// A lot of its picture has this colour.
    Colour {
        /// Which one.
        colour: PhotoColour,
    },
    /// Whether the archive holds a verified copy of the file.
    Archived {
        /// Whether it should.
        wanted: bool,
    },
    /// Where the file was seen.
    Source {
        /// The identity of the card or source.
        id: String,
    },
    /// Taken from one moment up to another.
    Taken {
        /// `YYYY-MM-DD` or a shorter or longer form, or empty for any time before.
        from: String,
        /// The first moment that is too late, or empty.
        before: String,
    },
    /// Taken between two days of any year, both included.
    TimeOfYear {
        /// The first day.
        from: DayOfYear,
        /// The last day.
        to: DayOfYear,
    },
    /// Taken from one full hour up to another, by the camera's clock.
    TimeOfDay {
        /// 0 to 23.
        from: u8,
        /// 0 to 23. This hour is not included.
        to: u8,
    },
    /// Stars. 0 means unrated.
    Rating {
        /// The numbers that match.
        range: ValueRange,
    },
    /// Whether it is a pick.
    Flagged {
        /// Whether it should be.
        wanted: bool,
    },
    /// Whether it was rejected.
    Rejected {
        /// Whether it should be.
        wanted: bool,
    },
    /// A keyword that the photo has.
    Keyword {
        /// The keyword.
        name: String,
    },
    /// Taken at a place.
    Place {
        /// Which place.
        id: i64,
    },
    /// Taken at a place with these words in its name, region or country.
    PlaceNamed {
        /// The words.
        text: String,
    },
    /// Whether it says where it was taken.
    Position {
        /// Whether it should.
        wanted: bool,
    },
}

/// What a Smart Album looks for, in nested groups.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum SmartRule {
    /// Everything in the group. Conditions on files must hold for the same file.
    AllOf {
        /// The group.
        rules: Vec<SmartRule>,
    },
    /// At least one thing in the group.
    AnyOf {
        /// The group.
        rules: Vec<SmartRule>,
    },
    /// Nothing in the group.
    NoneOf {
        /// The group.
        rules: Vec<SmartRule>,
    },
    /// One condition.
    Condition {
        /// Which.
        criterion: RuleCriterion,
    },
}

impl From<SmartRule> for Rule {
    fn from(rule: SmartRule) -> Self {
        let each = |rules: Vec<SmartRule>| rules.into_iter().map(Self::from).collect();
        match rule {
            SmartRule::AllOf { rules } => Self::All(each(rules)),
            SmartRule::AnyOf { rules } => Self::Any(each(rules)),
            SmartRule::NoneOf { rules } => Self::None(each(rules)),
            SmartRule::Condition { criterion } => Self::Is(criterion.into()),
        }
    }
}

impl From<&Rule> for SmartRule {
    fn from(rule: &Rule) -> Self {
        let each = |rules: &[Rule]| rules.iter().map(Self::from).collect();
        match rule {
            Rule::All(rules) => Self::AllOf { rules: each(rules) },
            Rule::Any(rules) => Self::AnyOf { rules: each(rules) },
            Rule::None(rules) => Self::NoneOf { rules: each(rules) },
            Rule::Is(criterion) => Self::Condition { criterion: criterion.into() },
        }
    }
}

impl From<ValueRange> for Bounds {
    fn from(range: ValueRange) -> Self {
        Self { low: range.low, high: range.high }
    }
}

impl From<&Bounds> for ValueRange {
    fn from(bounds: &Bounds) -> Self {
        Self { low: bounds.low, high: bounds.high }
    }
}

impl From<DayOfYear> for YearDay {
    fn from(day: DayOfYear) -> Self {
        Self { month: day.month, day: day.day }
    }
}

impl From<YearDay> for DayOfYear {
    fn from(day: YearDay) -> Self {
        Self { month: day.month, day: day.day }
    }
}

impl From<RuleCriterion> for Criterion {
    fn from(criterion: RuleCriterion) -> Self {
        match criterion {
            RuleCriterion::Kind { kind } => Self::Kind(match kind {
                WantedKind::Raw => MediaKind::Raw,
                WantedKind::Image => MediaKind::Image,
                WantedKind::Video => MediaKind::Video,
            }),
            RuleCriterion::Name { text } => Self::Name(text),
            RuleCriterion::Camera { name } => Self::Camera(name),
            RuleCriterion::Lens { name } => Self::Lens(name),
            RuleCriterion::Iso { range } => Self::Iso(range.into()),
            RuleCriterion::Aperture { range } => Self::Aperture(range.into()),
            RuleCriterion::FocalLength { range } => Self::FocalLength(range.into()),
            RuleCriterion::Exposure { range } => Self::Exposure(range.into()),
            RuleCriterion::Colour { colour } => Self::Colour(colour.into()),
            RuleCriterion::Archived { wanted } => Self::Archived(wanted),
            RuleCriterion::Source { id } => Self::Source(id),
            RuleCriterion::Taken { from, before } => Self::Taken { from, before },
            RuleCriterion::TimeOfYear { from, to } => {
                Self::TimeOfYear { from: from.into(), to: to.into() }
            }
            RuleCriterion::TimeOfDay { from, to } => Self::TimeOfDay { from, to },
            RuleCriterion::Rating { range } => Self::Rating(range.into()),
            RuleCriterion::Flagged { wanted } => Self::Flagged(wanted),
            RuleCriterion::Rejected { wanted } => Self::Rejected(wanted),
            RuleCriterion::Keyword { name } => Self::Keyword(name),
            RuleCriterion::Place { id } => Self::Place(id),
            RuleCriterion::PlaceNamed { text } => Self::PlaceNamed(text),
            RuleCriterion::Position { wanted } => Self::Position(wanted),
        }
    }
}

impl From<&Criterion> for RuleCriterion {
    fn from(criterion: &Criterion) -> Self {
        match criterion {
            Criterion::Kind(kind) => Self::Kind {
                kind: match kind {
                    MediaKind::Raw => WantedKind::Raw,
                    MediaKind::Video => WantedKind::Video,
                    // No rule with another kind passes its check.
                    _ => WantedKind::Image,
                },
            },
            Criterion::Name(text) => Self::Name { text: text.clone() },
            Criterion::Camera(name) => Self::Camera { name: name.clone() },
            Criterion::Lens(name) => Self::Lens { name: name.clone() },
            Criterion::Iso(bounds) => Self::Iso { range: bounds.into() },
            Criterion::Aperture(bounds) => Self::Aperture { range: bounds.into() },
            Criterion::FocalLength(bounds) => Self::FocalLength { range: bounds.into() },
            Criterion::Exposure(bounds) => Self::Exposure { range: bounds.into() },
            Criterion::Colour(colour) => Self::Colour { colour: (*colour).into() },
            Criterion::Archived(wanted) => Self::Archived { wanted: *wanted },
            Criterion::Source(id) => Self::Source { id: id.clone() },
            Criterion::Taken { from, before } => {
                Self::Taken { from: from.clone(), before: before.clone() }
            }
            Criterion::TimeOfYear { from, to } => {
                Self::TimeOfYear { from: (*from).into(), to: (*to).into() }
            }
            Criterion::TimeOfDay { from, to } => Self::TimeOfDay { from: *from, to: *to },
            Criterion::Rating(bounds) => Self::Rating { range: bounds.into() },
            Criterion::Flagged(wanted) => Self::Flagged { wanted: *wanted },
            Criterion::Rejected(wanted) => Self::Rejected { wanted: *wanted },
            Criterion::Keyword(name) => Self::Keyword { name: name.clone() },
            Criterion::Place(id) => Self::Place { id: *id },
            Criterion::PlaceNamed(text) => Self::PlaceNamed { text: text.clone() },
            Criterion::Position(wanted) => Self::Position { wanted: *wanted },
        }
    }
}

/// An album or a Smart Album.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct AlbumInfo {
    /// Identifies it.
    pub id: i64,
    /// The photographer's name for it.
    pub name: String,
    /// Whether a rule decides what belongs.
    pub smart: bool,
    /// Whether the photographer took it out of the way.
    pub put_away: bool,
}

/// How many photos a rule finds.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoCount {
    /// These belong.
    pub photos: u32,
    /// Too little is known about these.
    pub undecided: u32,
}

/// The photographer's word on a photo in an album.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum AlbumChoice {
    /// It always belongs.
    Include,
    /// It never belongs.
    Exclude,
    /// Nothing was said.
    Unsaid,
}

impl From<AlbumChoice> for Choice {
    fn from(choice: AlbumChoice) -> Self {
        match choice {
            AlbumChoice::Include => Self::Include,
            AlbumChoice::Exclude => Self::Exclude,
            AlbumChoice::Unsaid => Self::None,
        }
    }
}

impl From<Choice> for AlbumChoice {
    fn from(choice: Choice) -> Self {
        match choice {
            Choice::Include => Self::Include,
            Choice::Exclude => Self::Exclude,
            Choice::None => Self::Unsaid,
        }
    }
}

/// A choice for one photo.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PhotoChoice {
    /// The photo.
    pub capture: i64,
    /// What is said about it.
    pub choice: AlbumChoice,
}

/// Whether something is so.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum RuleAnswer {
    /// Known to be so.
    Yes,
    /// Known not to be so.
    No,
    /// Not known.
    Unknown,
}

impl From<Answer> for RuleAnswer {
    fn from(answer: Answer) -> Self {
        match answer {
            Answer::Yes => Self::Yes,
            Answer::No => Self::No,
            Answer::Unknown => Self::Unknown,
        }
    }
}

/// What one condition says about a photo.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct RuleReason {
    /// The condition.
    pub criterion: RuleCriterion,
    /// Whether the rule asks for it. Otherwise the rule asks for its absence.
    pub wanted: bool,
    /// Whether it holds.
    pub answer: RuleAnswer,
    /// The file it was judged by, if it is about a file.
    pub file: Option<String>,
}

/// Why a photo is in a Smart Album or not.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Belonging {
    /// What the rule says by itself.
    pub by_rule: RuleAnswer,
    /// What the photographer said. It outranks the rule.
    pub choice: AlbumChoice,
    /// Every condition of the rule.
    pub reasons: Vec<RuleReason>,
}

/// What the photos of a suggestion have in common.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DiscoveryTheme {
    /// Around this day, in several years.
    TimeOfYear {
        /// The middle of it.
        day: DayOfYear,
        /// In how many years.
        years: u32,
    },
    /// A day with far more photos than most.
    FullDay {
        /// `YYYY-MM-DD`.
        day: String,
    },
    /// A lens used over several years.
    Lens {
        /// Its name.
        name: String,
        /// In how many years.
        years: u32,
    },
    /// Exposures of a second or more.
    LongExposures,
}

/// A suggestion in Explore.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DiscoveryInfo {
    /// Identifies it from one time to the next.
    pub key: String,
    /// What it is about.
    pub theme: DiscoveryTheme,
    /// What it looks for.
    pub rule: SmartRule,
    /// Photos it finds now.
    pub photos: u32,
}

/// Names to choose from when writing a rule.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct RuleChoices {
    /// Cameras that files name.
    pub cameras: Vec<String>,
    /// Lenses that files name.
    pub lenses: Vec<String>,
    /// Keywords in use.
    pub keywords: Vec<String>,
    /// Cards and sources.
    pub sources: Vec<SourceName>,
    /// Places that have photos.
    pub places: Vec<PlaceInfo>,
}

/// A card or source.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SourceName {
    /// Identifies it.
    pub id: String,
    /// Name to show.
    pub label: String,
}

fn info(collection: Collection) -> AlbumInfo {
    let Collection { id, name, smart, put_away } = collection;
    AlbumInfo { id, name, smart, put_away }
}

pub(crate) fn archive() -> VolumeId {
    VolumeId::new(ARCHIVE)
}

#[uniffi::export]
impl Folium {
    /// Every album and Smart Album, those put away included.
    pub fn albums(&self) -> Result<Vec<AlbumInfo>, FoliumError> {
        let albums = self.engine().catalog().collections().map_err(refused)?;
        Ok(albums.into_iter().map(info).collect())
    }

    /// Makes an album of these photos.
    pub fn create_album(&self, name: String, captures: Vec<i64>) -> Result<i64, FoliumError> {
        self.engine().catalog_mut().create_album(&name, &captures).map_err(refused)
    }

    /// Makes a Smart Album. `discovery` is the key of the suggestion it came from.
    pub fn create_smart_album(
        &self,
        name: String,
        rule: SmartRule,
        discovery: Option<String>,
    ) -> Result<i64, FoliumError> {
        let mut engine = self.engine();
        let catalog = engine.catalog_mut();
        catalog.create_smart_album(&name, &rule.into(), discovery.as_deref()).map_err(refused)
    }

    /// Gives an album another name.
    pub fn rename_album(&self, id: i64, name: String) -> Result<(), FoliumError> {
        self.engine().catalog_mut().rename_collection(id, &name).map_err(refused)
    }

    /// Takes an album out of the way, or brings it back as it was.
    pub fn put_album_away(&self, id: i64, away: bool) -> Result<(), FoliumError> {
        self.engine().catalog_mut().put_collection_away(id, away).map_err(refused)
    }

    /// What a Smart Album looks for, or `None` for an album.
    pub fn album_rule(&self, id: i64) -> Result<Option<SmartRule>, FoliumError> {
        let rule = self.engine().catalog().rule(id).map_err(refused)?;
        Ok(rule.as_ref().map(SmartRule::from))
    }

    /// Changes the name of a Smart Album and what it looks for, or neither. The
    /// photographer's choices stay.
    pub fn change_smart_album(
        &self,
        id: i64,
        name: String,
        rule: SmartRule,
    ) -> Result<(), FoliumError> {
        self.engine().catalog_mut().change_rule(id, Some(&name), &rule.into()).map_err(refused)
    }

    /// Records choices and returns the ones they replace. Giving those back
    /// undoes it.
    pub fn choose_for_album(
        &self,
        id: i64,
        choices: Vec<PhotoChoice>,
    ) -> Result<Vec<PhotoChoice>, FoliumError> {
        let changes: Vec<_> = choices.iter().map(|c| (c.capture, c.choice.into())).collect();
        let before = self.engine().catalog_mut().choose_each(id, &changes).map_err(refused)?;
        let earlier =
            |(capture, choice): (i64, Choice)| PhotoChoice { capture, choice: choice.into() };
        Ok(before.into_iter().map(earlier).collect())
    }

    /// How many photos an album holds.
    pub fn album_count(&self, id: i64) -> Result<PhotoCount, FoliumError> {
        self.found(&Set::Collection(id))
    }

    /// How many photos a rule would find.
    pub fn rule_count(&self, rule: SmartRule) -> Result<PhotoCount, FoliumError> {
        self.found(&Set::Rule(rule.into()))
    }

    /// Why a photo is in a Smart Album or not.
    pub fn belonging(&self, id: i64, capture: i64) -> Result<Belonging, FoliumError> {
        let engine = self.engine();
        let catalog = engine.catalog();
        let facts = catalog.facts(capture, &archive()).map_err(refused)?;
        let rule = catalog.rule(id).map_err(refused)?;
        let reasons = rule.iter().flat_map(|rule| rule.reasons(&facts));
        Ok(Belonging {
            by_rule: rule.as_ref().map_or(Answer::No, |rule| rule.judge(&facts)).into(),
            choice: catalog.choice(id, capture).map_err(refused)?.into(),
            reasons: reasons
                .map(|reason| RuleReason {
                    criterion: reason.criterion.into(),
                    wanted: reason.wanted,
                    answer: reason.answer.into(),
                    file: reason.file.map(|at| crate::library::file_name(&facts.files[at].name)),
                })
                .collect(),
        })
    }

    /// Cameras, lenses and sources that the catalog knows.
    pub fn rule_choices(&self) -> Result<RuleChoices, FoliumError> {
        let engine = self.engine();
        let catalog = engine.catalog();
        let sources = catalog.known_sources().map_err(refused)?;
        let places = catalog.known_places().map_err(refused)?;
        Ok(RuleChoices {
            cameras: catalog.cameras().map_err(refused)?,
            lenses: catalog.lenses().map_err(refused)?,
            keywords: catalog.known_keywords().map_err(refused)?,
            sources: sources.into_iter().map(|(id, label)| SourceName { id, label }).collect(),
            places: places.into_iter().map(Into::into).collect(),
        })
    }

    /// Suggestions for this day of the year. Asking changes nothing.
    pub fn discoveries(&self, today: DayOfYear) -> Result<Vec<DiscoveryInfo>, FoliumError> {
        let found = self.engine().catalog().discoveries(today.into(), &archive());
        let discovery = |found: folium_catalog::Discovery| DiscoveryInfo {
            key: found.key,
            theme: match found.theme {
                Theme::TimeOfYear { day, years } => {
                    DiscoveryTheme::TimeOfYear { day: day.into(), years }
                }
                Theme::FullDay(day) => DiscoveryTheme::FullDay { day },
                Theme::Lens { name, years } => DiscoveryTheme::Lens { name, years },
                Theme::LongExposures => DiscoveryTheme::LongExposures,
            },
            rule: (&found.rule).into(),
            photos: count(found.captures as usize),
        };
        Ok(found.map_err(refused)?.into_iter().map(discovery).collect())
    }

    /// Remembers that a suggestion was not wanted, or takes that back.
    pub fn dismiss_discovery(
        &self,
        key: String,
        photos: u32,
        dismissed: bool,
    ) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        engine.catalog_mut().dismiss_discovery(&key, photos.into(), dismissed).map_err(refused)
    }
}

impl Folium {
    fn found(&self, set: &Set) -> Result<PhotoCount, FoliumError> {
        let found = self.engine().catalog().count(set, &archive()).map_err(refused)?;
        let [photos, undecided] = [found.captures, found.undecided].map(|n| count(n as usize));
        Ok(PhotoCount { photos, undecided })
    }
}
