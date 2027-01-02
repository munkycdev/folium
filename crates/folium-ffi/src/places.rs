//! Where photos were taken (ADR 025).

use crate::library::LibraryFilter;
use crate::{Folium, FoliumError, count, refused};
use folium_catalog::{Place, Trip, Whereabouts};

/// A place that has photos.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct PlaceInfo {
    /// Identifies it.
    pub id: i64,
    /// What it is called, or empty where nothing on the list is near.
    pub name: String,
    /// State or province.
    pub region: String,
    /// Its country.
    pub country: String,
    /// Degrees north.
    pub latitude: f64,
    /// Degrees east.
    pub longitude: f64,
    /// Its photos were taken outside, and nothing is closer.
    pub is_near: bool,
}

impl From<Place> for PlaceInfo {
    fn from(place: Place) -> Self {
        let (latitude, longitude) = place.position.degrees();
        let Place { id, name, region, country, near, .. } = place;
        Self { id, name, region, country, latitude, longitude, is_near: near }
    }
}

/// A place on the map.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct PlacePin {
    /// Where.
    pub place: PlaceInfo,
    /// How many photos were taken there.
    pub photos: u32,
    /// The photo that stands for them.
    pub capture: i64,
}

/// Where the photos of a view were taken.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LibraryPlaces {
    /// Every place, that with the most photos first.
    pub pins: Vec<PlacePin>,
    /// Photos that do not say where they were taken.
    pub without: u32,
    /// Photos of which nobody knows whether they do.
    pub unknown: u32,
}

/// Where a photo was taken.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum TakenAt {
    /// It was not read for this, or could not be.
    Unknown,
    /// It was read and does not say.
    Nowhere,
    /// Here.
    Here {
        /// Degrees north.
        latitude: f64,
        /// Degrees east.
        longitude: f64,
        /// What that is called.
        place: PlaceInfo,
    },
}

/// A stretch of days away from home.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct TripInfo {
    /// What it is called.
    pub name: String,
    /// The first day, as `2025-10-08`.
    pub first: String,
    /// The last one.
    pub last: String,
    /// What the home is called that it was away from, if there is one.
    pub home: Option<String>,
    /// How many photos that match are from these days.
    pub photos: u32,
    /// The photo that stands for them.
    pub capture: i64,
}

#[uniffi::export]
impl Folium {
    /// Every trip that the library shows, the latest first.
    pub fn library_trips(&self, filter: LibraryFilter) -> Result<Vec<TripInfo>, FoliumError> {
        let trips = self.engine().catalog().trips(&filter.into()).map_err(refused)?;
        let told = trips.into_iter().map(|trip| {
            let Trip { name, first, last, home, photos, capture } = trip;
            TripInfo { name, first, last, home, photos: count(photos as usize), capture }
        });
        Ok(told.collect())
    }

    /// Where the photos that match were taken.
    pub fn library_places(&self, filter: LibraryFilter) -> Result<LibraryPlaces, FoliumError> {
        let found = self.engine().catalog().places(&filter.into()).map_err(refused)?;
        let pins = found.places.into_iter().map(|pin| PlacePin {
            place: pin.place.into(),
            photos: count(pin.photos as usize),
            capture: pin.capture,
        });
        Ok(LibraryPlaces {
            pins: pins.collect(),
            without: count(found.without as usize),
            unknown: count(found.unknown as usize),
        })
    }

    /// How many photos that match, in a view without a place, do not say where they were taken, and were taken within an
    /// hour of one at `place`.
    pub fn library_count_by_time(
        &self,
        filter: LibraryFilter,
        place: i64,
    ) -> Result<u32, FoliumError> {
        let found = self.engine().catalog().count_by_time(&filter.into(), place);
        Ok(count(found.map_err(refused)? as usize))
    }

    /// Where a photo was taken.
    pub fn taken_at(&self, capture: i64) -> Result<TakenAt, FoliumError> {
        Ok(match self.engine().catalog().whereabouts(capture).map_err(refused)? {
            Whereabouts::Unknown => TakenAt::Unknown,
            Whereabouts::Nowhere => TakenAt::Nowhere,
            Whereabouts::At(position, place) => {
                let (latitude, longitude) = position.degrees();
                TakenAt::Here { latitude, longitude, place: place.into() }
            }
        })
    }

    /// A place by its identifier, also if no photo is left there.
    pub fn place(&self, id: i64) -> Result<Option<PlaceInfo>, FoliumError> {
        let place = self.engine().catalog().place_named(id).map_err(refused)?;
        Ok(place.map(PlaceInfo::from))
    }
}
