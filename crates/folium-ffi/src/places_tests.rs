//! Where the photos of the synthetic drive were taken (ADR 025).

use crate::collections::{RuleCriterion, SmartRule};
use crate::library::LibraryFilter;
use crate::places::TakenAt;
use crate::{ARCHIVE, Folium, Waiting};
use std::sync::Arc;

fn library() -> Arc<Folium> {
    library_with(|_| {})
}

fn library_with(more: impl Fn(&Folium)) -> Arc<Folium> {
    let folium = Folium::synthetic(None).unwrap();
    folium.simulate_sample_library();
    more(&folium);
    folium.simulate_archive(Some(ARCHIVE.into()));
    assert_eq!(folium.work(0).unwrap(), Waiting::Nothing);
    assert!(folium.read_drive().unwrap());
    folium
}

fn all() -> LibraryFilter {
    LibraryFilter {
        name: String::new(),
        kind: None,
        not_archived: false,
        album: None,
        rule: None,
        undecided: false,
        also: None,
        lightbox: false,
        only_on_archive: false,
        import: None,
        departed: false,
        place_or_time: None,
        person: None,
        near: vec![],
    }
}

fn photos(folium: &Folium, filter: LibraryFilter) -> u32 {
    folium.library_days(filter).unwrap().iter().map(|day| day.captures).sum()
}

#[test]
fn every_photo_of_the_drive_is_at_a_place_or_says_none() {
    let folium = library();
    let found = folium.library_places(all()).unwrap();
    let said: Vec<_> =
        found.pins.iter().map(|p| (p.place.name.as_str(), p.place.country.as_str())).collect();
    assert_eq!(
        said,
        [
            ("Hurricane Ridge", "United States"),
            ("Lake Crescent", "United States"),
            ("Rialto Beach", "United States"),
            ("Sol Duc Falls", "United States"),
            ("Hoh Rain Forest", "United States"),
            ("Qacavula Settlement", "Fiji"),
            ("Uluru National Park", "Australia"),
            ("North Vancouver", "Canada"),
            ("Paris", "France"),
            // In the open sea nothing has a name.
            ("", ""),
            ("Ocean Shores", "United States"),
            ("Ocean Shores", "United States"),
        ]
    );
    // One was taken in the town, and the other just outside of it.
    let [town, near] = &found.pins[10..] else { panic!("two places have the same name") };
    assert_eq!((town.place.is_near, near.place.is_near), (false, true));
    assert_eq!(town.place.latitude, near.place.latitude);
    let there: u32 = found.pins.iter().map(|pin| pin.photos).sum();
    assert_eq!(found.unknown, 0);
    assert_eq!(there + found.without, photos(&folium, all()));
    let rule =
        |criterion| LibraryFilter { rule: Some(SmartRule::Condition { criterion }), ..all() };
    let without = rule(RuleCriterion::Position { wanted: false });
    assert_eq!(photos(&folium, without), found.without);
    for pin in &found.pins {
        let id = pin.place.id;
        assert_eq!(photos(&folium, rule(RuleCriterion::Place { id })), pin.photos);
        let more = folium.library_count_by_time(all(), id).unwrap();
        let with = LibraryFilter { place_or_time: Some(id), ..all() };
        assert_eq!(photos(&folium, with), pin.photos + more, "{}", pin.place.name);
        let TakenAt::Here { place, .. } = folium.taken_at(pin.capture).unwrap() else {
            panic!("{} has a position", pin.place.name);
        };
        assert_eq!(place, pin.place);
    }
    let names = folium.rule_choices().unwrap().places;
    assert_eq!(names.len(), found.pins.len());
}

#[test]
fn a_catalog_from_before_learns_the_places_once_the_drive_is_here() {
    let folium = library();
    let known = folium.library_places(all()).unwrap();
    folium.engine().catalog_mut().forget_positions().unwrap();
    let forgotten = folium.library_places(all()).unwrap();
    assert_eq!((forgotten.pins.len(), forgotten.without), (0, 0));
    assert_eq!(forgotten.unknown, photos(&folium, all()));
    assert!(folium.read_drive().unwrap(), "the window hears of it");
    assert_eq!(folium.library_places(all()).unwrap(), known);
    assert!(!folium.read_drive().unwrap(), "once is enough");
}

#[test]
fn trips_are_the_days_away_from_home() {
    let told = |folium: &Folium, filter| {
        let trips = folium.library_trips(filter).unwrap();
        let all = trips.into_iter().map(|trip| {
            let home = trip.home.unwrap_or_default();
            format!("{} {}..{} {} from {home}", trip.name, trip.first, trip.last, trip.photos)
        });
        all.collect::<Vec<_>>()
    };
    // Nobody knows where home is, so a day alone is no trip.
    let peninsula = "Rialto Beach & Sol Duc Falls 2025-10-08..2025-10-11 36 from ";
    assert_eq!(told(&library(), all()), [peninsula]);

    let folium = library_with(Folium::simulate_home_photos);
    let known = [
        "Hurricane Ridge 2026-07-19..2026-07-19 14 from Seattle".to_owned(),
        "Hurricane Ridge 2025-11-22..2025-11-22 11 from Seattle".to_owned(),
        format!("{peninsula}Seattle"),
    ];
    assert_eq!(told(&folium, all()), known);
    for trip in folium.library_trips(all()).unwrap() {
        let next = format!("{}{:02}", &trip.last[..8], trip.last[8..].parse::<u32>().unwrap() + 1);
        let days = RuleCriterion::Taken { from: trip.first.clone(), before: next };
        let rule = Some(SmartRule::Condition { criterion: days });
        assert_eq!(photos(&folium, LibraryFilter { rule, ..all() }), trip.photos, "{}", trip.name);
        let day = folium.library_details(trip.capture).unwrap().captured.unwrap();
        assert!(day[..10] >= *trip.first && day[..10] <= *trip.last, "{day}");
    }
    // A view has the same trips, and says how many of their photos it has. A picture is there.
    let raw = LibraryFilter { name: "DSCF60".into(), kind: None, ..all() };
    let found = folium.library_trips(raw.clone()).unwrap();
    assert_eq!(found.iter().map(|trip| trip.photos).collect::<Vec<_>>()[1], 0);
    assert_eq!(found[1].capture, folium.library_trips(all()).unwrap()[1].capture);
    let days: u32 = found.iter().map(|trip| trip.photos).sum();
    assert!(days > 0 && days <= photos(&folium, raw));
}
