//! Made up lives, against ADR 041. Nothing in them is about a real person.

use super::*;

const SEATTLE: i64 = 1;
const BALLARD: i64 = 2;
const FORKS: i64 = 3;
const CRESCENT: i64 = 4;
const PARIS: i64 = 5;
const LISBON: i64 = 6;
const COTTAGE: i64 = 7;
const VICTORIA: i64 = 8;
const VANCOUVER: i64 = 9;
const KYOTO: i64 = 10;
const OSAKA: i64 = 11;
const TOKYO: i64 = 12;
const SPOKANE: i64 = 13;
const GAMBLE: i64 = 14;
const RIDGE: i64 = 15;
/// Spots around Seattle start here.
const OUTINGS: i64 = 100;

fn places() -> HashMap<i64, TripPlace> {
    let all = [
        (SEATTLE, 47.61, -122.33, "Seattle", "Washington", "United States"),
        (BALLARD, 47.67, -122.38, "Ballard", "Washington", "United States"),
        (FORKS, 47.95, -124.39, "Forks", "Washington", "United States"),
        (CRESCENT, 48.06, -123.8, "Lake Crescent", "Washington", "United States"),
        (PARIS, 48.86, 2.35, "Paris", "Île-de-France", "France"),
        (LISBON, 38.72, -9.14, "Lisbon", "Lisbon", "Portugal"),
        (COTTAGE, 48.53, -120.4, "Winthrop", "Washington", "United States"),
        (VICTORIA, 48.43, -123.37, "Victoria", "British Columbia", "Canada"),
        (VANCOUVER, 49.28, -123.12, "Vancouver", "British Columbia", "Canada"),
        (KYOTO, 35.01, 135.77, "Kyoto", "Kyoto", "Japan"),
        (OSAKA, 34.69, 135.5, "Osaka", "Osaka", "Japan"),
        (TOKYO, 35.68, 139.69, "Tokyo", "Tokyo", "Japan"),
        (SPOKANE, 47.66, -117.43, "Spokane", "Washington", "United States"),
        (GAMBLE, 47.85, -122.58, "Port Gamble", "Washington", "United States"),
        (RIDGE, 47.933, -123.41, "Hurricane Ridge", "Washington", "United States"),
    ];
    // 20 to 170 km from Seattle, in all directions.
    let outings = (0..60).map(|n| {
        let (way, far) = (f64::from(n) * 2.4, f64::from(20 + n * 53 % 150) / 111.0);
        let (north, east) = (far * way.sin(), far * way.cos() / 0.674);
        (OUTINGS + i64::from(n), 47.61 + north, -122.33 + east, "Outing", "", "")
    });
    all.into_iter()
        .chain(outings)
        .map(|(id, latitude, longitude, name, region, country)| {
            let point = point(Position::new(latitude, longitude).unwrap());
            let [name, region, country] = [name, region, country].map(str::to_owned);
            (id, TripPlace { point, name, region, country })
        })
        .collect()
}

#[derive(Default)]
struct Life(Vec<DayAtPlace>);

impl Life {
    fn on(&mut self, day: &str, place: impl Into<Option<i64>>, photos: u64) -> &mut Self {
        self.0.push(DayAtPlace { day: day.to_owned(), place: place.into(), photos });
        self
    }

    /// On every `step`th day from one to another.
    fn every(
        &mut self,
        step: usize,
        first: &str,
        last: &str,
        place: i64,
        photos: u64,
    ) -> &mut Self {
        for day in (number(first).unwrap()..=number(last).unwrap()).step_by(step) {
            self.on(&text(day), place, photos);
        }
        self
    }

    fn trips(&self) -> Vec<String> {
        let told = |trip: Trip| format!("{} {}..{}", trip.name, trip.first, trip.last);
        trips(&self.0, &places()).into_iter().map(told).collect()
    }
}

#[test]
fn a_journey_is_a_trip_and_home_is_not() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5)
        .every(1, "2025-10-08", "2025-10-09", FORKS, 20)
        .every(1, "2025-10-10", "2025-10-11", CRESCENT, 25);
    // The ninth day falls on 9 October, when somebody else took five photos at home.
    assert_eq!(life.trips(), ["Lake Crescent 2025-10-08..2025-10-11"]);
    let trip = &trips(&life.0, &places())[0];
    assert_eq!(trip.home.as_deref(), Some("Seattle"));
}

#[test]
fn few_days_at_home_and_long_holidays_are_told_apart() {
    let mut life = Life::default();
    for year in 2023..=2025 {
        for month in [1, 2, 3, 4, 5, 6, 8, 9, 11, 12] {
            life.on(&format!("{year}-{month:02}-10"), SEATTLE, 12);
        }
        life.every(1, &format!("{year}-07-01"), &format!("{year}-07-14"), PARIS, 40).every(
            1,
            &format!("{year}-10-01"),
            &format!("{year}-10-10"),
            LISBON,
            40,
        );
    }
    let found = life.trips();
    assert_eq!(found.len(), 6, "{found:?}");
    assert!(found.iter().all(|trip| !trip.contains("Seattle")), "{found:?}");
    assert_eq!(found[0], "Lisbon 2025-10-01..2025-10-10");
}

#[test]
fn a_home_may_have_several_names() {
    let mut life = Life::default();
    life.every(14, "2025-01-03", "2025-12-30", SEATTLE, 12)
        .every(14, "2025-01-10", "2025-12-30", BALLARD, 12)
        .every(1, "2025-08-01", "2025-08-12", PARIS, 50);
    assert_eq!(life.trips(), ["Paris 2025-08-01..2025-08-12"]);
}

#[test]
fn a_cottage_is_a_home_too() {
    let mut life = Life::default();
    life.every(7, "2025-01-01", "2025-12-30", SEATTLE, 12)
        .every(14, "2025-01-04", "2025-12-30", COTTAGE, 30)
        .every(14, "2025-01-05", "2025-12-30", COTTAGE, 30);
    assert_eq!(life.trips(), [""; 0]);
}

#[test]
fn outings_from_home_are_no_second_home() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5)
        .on("2025-03-01", PARIS, 12)
        .on("2025-05-02", LISBON, 12)
        .on("2025-09-01", SPOKANE, 12)
        .on("2025-07-04", RIDGE, 40);
    assert_eq!(life.trips().len(), 4);
    // A place nearby has the days of home around it. It must not stand closer to the mountains.
    life.on("2025-06-02", GAMBLE, 1);
    assert_eq!(life.trips().len(), 4);

    let mut life = Life::default();
    life.every(9, "2024-01-03", "2025-12-30", SEATTLE, 5);
    let days = (number("2024-01-05").unwrap()..number("2025-12-30").unwrap()).step_by(14);
    let places = places();
    let mut far = 0;
    for (day, place) in days.zip(OUTINGS..) {
        life.on(&text(day), place, 12);
        far += usize::from(apart(&places, SEATTLE, place) > AWAY);
    }
    assert!(far > 20);
    assert_eq!(life.trips().len(), far);

    // The same mountain again and again, and once for longer.
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5);
    for day in ["2025-02-02", "2025-05-02", "2025-08-02", "2025-11-02"] {
        life.on(day, RIDGE, 12);
    }
    life.every(1, "2025-10-01", "2025-10-05", RIDGE, 12);
    assert_eq!(life.trips().len(), 5);

    // Hardly any photos at home, and the mountain in most months.
    let mut life = Life::default();
    for month in 1..=12 {
        life.on(&format!("2025-{month:02}-10"), SEATTLE, 5);
        if month <= 8 {
            life.on(&format!("2025-{month:02}-20"), RIDGE, 12);
        }
    }
    assert_eq!(life.trips().len(), 8);
}

#[test]
fn months_in_a_foreign_city_are_one_trip() {
    for (step, city, excursion) in [(9, PARIS, LISBON), (2, KYOTO, OSAKA)] {
        for last in ["2025-04-02", "2025-04-25"] {
            let mut life = Life::default();
            life.every(step, "2025-01-03", "2025-01-29", SEATTLE, 5)
                .every(step, "2025-05-03", "2025-12-30", SEATTLE, 5)
                .every(1, "2025-01-30", last, city, 20)
                .every(10, "2025-02-05", "2025-03-30", excursion, 8);
            // Somebody else takes photos at home meanwhile.
            life.every(step, "2025-01-31", "2025-04-02", SEATTLE, 5);
            let name = &places()[&city].name;
            assert_eq!(life.trips(), [format!("{name} 2025-01-30..{last}")]);
        }
    }
}

#[test]
fn home_stays_home_beside_a_more_regular_mountain() {
    let mut life = Life::default();
    for month in 1..=12 {
        life.on(&format!("2025-{month:02}-20"), RIDGE, 12);
        for day in [3, 9, 15].into_iter().filter(|_| month != 2 && month != 7) {
            life.on(&format!("2025-{month:02}-{day:02}"), SEATTLE, 12);
        }
    }
    assert!(life.trips().iter().all(|trip| !trip.contains("Seattle")), "{:?}", life.trips());
}

#[test]
fn photos_at_home_do_not_make_a_long_stay_many() {
    let mut life = Life::default();
    life.every(3, "2025-01-01", "2025-12-30", SEATTLE, 5);
    for day in (number("2025-01-30").unwrap()..=number("2025-04-25").unwrap()).filter(|d| d % 5 > 0)
    {
        life.on(&text(day), PARIS, 20);
    }
    let found = life.trips();
    assert!(!found.is_empty() && found.iter().all(|trip| trip.contains("Paris")), "{found:?}");
}

#[test]
fn home_is_where_most_of_it_happens() {
    // Five quarters of a city, and a park outside that has more days than each of them.
    let position = |latitude, longitude| {
        let point = point(Position::new(latitude, longitude).unwrap());
        TripPlace { point, name: String::new(), region: String::new(), country: String::new() }
    };
    let mut places: HashMap<_, _> =
        (0..5).map(|n| (n, position(47.6 + 0.01 * n as f64, -122.33))).collect();
    places.insert(5, position(47.6, -123.0));
    places.insert(6, position(47.6, -121.96));
    let mut life = Life::default();
    for quarter in 0..5 {
        life.every(35, &format!("2025-01-{:02}", 1 + 7 * quarter), "2025-12-30", quarter, 5);
    }
    life.every(30, "2025-01-04", "2025-12-30", 5, 5).on("2025-06-05", 6, 40);
    assert_eq!(trips(&life.0, &places), []);
}

#[test]
fn a_picture_that_somebody_sent_is_no_trip() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5).on("2025-06-08", None, 50).on(
        "2025-06-08",
        PARIS,
        1,
    );
    assert_eq!(life.trips(), [""; 0]);
    life.on("2025-06-09", PARIS, 2);
    assert_eq!(life.trips(), ["Paris 2025-06-08..2025-06-09"]);
}

#[test]
fn who_moves_has_another_home() {
    let mut life = Life::default();
    life.every(5, "2024-01-02", "2024-12-28", SEATTLE, 12)
        .every(5, "2025-01-02", "2025-12-28", LISBON, 40)
        .on("2025-09-03", SEATTLE, 30)
        .on("2025-09-04", SEATTLE, 30);
    assert_eq!(life.trips(), ["Seattle 2025-09-03..2025-09-04"]);
}

#[test]
fn a_partner_at_home_does_not_cut_a_trip_up() {
    let mut life = Life::default();
    life.every(3, "2025-01-02", "2025-12-28", SEATTLE, 8)
        .every(1, "2025-05-01", "2025-05-14", PARIS, 10)
        .every(1, "2025-05-01", "2025-05-14", SEATTLE, 12);
    assert_eq!(life.trips(), ["Paris 2025-05-01..2025-05-14"]);
}

#[test]
fn a_camera_without_gps_belongs_to_the_days_and_joins_no_two_trips() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5).on("2025-06-07", FORKS, 3).on(
        "2025-06-13",
        FORKS,
        3,
    );
    for day in 1..=30 {
        life.on(&format!("2025-06-{day:02}"), None, 20);
    }
    assert_eq!(life.trips(), ["Forks 2025-06-13..2025-06-13", "Forks 2025-06-07..2025-06-07"]);
}

#[test]
fn a_pause_is_part_of_it_and_a_day_at_home_is_not() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-02-26", SEATTLE, 5)
        .every(9, "2025-03-20", "2025-12-30", SEATTLE, 5)
        // Two days without a photo. Then four, but it goes on nearby.
        .on("2025-03-02", FORKS, 10)
        .on("2025-03-05", PARIS, 10)
        .on("2025-03-10", PARIS, 11)
        // Four days, and then it is elsewhere.
        .on("2025-03-15", LISBON, 10)
        .on("2025-07-17", FORKS, 10)
        .on("2025-07-18", SEATTLE, 10)
        .on("2025-07-19", FORKS, 10);
    assert_eq!(
        life.trips(),
        [
            "Forks 2025-07-19..2025-07-19",
            "Forks 2025-07-17..2025-07-17",
            "Lisbon 2025-03-15..2025-03-15",
            "Paris 2025-03-02..2025-03-10",
        ]
    );
}

#[test]
fn a_trip_can_cross_new_year() {
    let mut life = Life::default();
    life.every(9, "2023-01-03", "2024-12-20", SEATTLE, 5).every(
        1,
        "2023-12-30",
        "2024-01-02",
        LISBON,
        4,
    );
    assert_eq!(life.trips(), ["Lisbon 2023-12-30..2024-01-02"]);
}

#[test]
fn nobody_at_home_has_only_longer_trips() {
    let mut life = Life::default();
    life.every(1, "2025-05-01", "2025-05-05", PARIS, 10).on("2025-08-01", LISBON, 50);
    assert_eq!(life.trips(), ["Paris 2025-05-01..2025-05-05"]);
    assert_eq!(trips(&life.0, &places())[0].home, None);
}

#[test]
fn many_places_get_the_name_of_what_they_share() {
    let of = |all: &[(i64, u64)]| name(&all.iter().copied().collect(), &places());
    assert_eq!(of(&[(FORKS, 5), (CRESCENT, 5)]), "Forks");
    assert_eq!(of(&[(FORKS, 4), (CRESCENT, 5), (PARIS, 2)]), "Lake Crescent & Forks");
    assert_eq!(of(&[(KYOTO, 24), (OSAKA, 24), (TOKYO, 24), (PARIS, 28)]), "Paris & Kyoto");
    assert_eq!(of(&[(KYOTO, 20), (OSAKA, 20), (TOKYO, 20), (PARIS, 20), (LISBON, 20)]), "Japan");
    assert_eq!(
        of(&[(FORKS, 2), (CRESCENT, 2), (SPOKANE, 2), (VICTORIA, 2), (PARIS, 1)]),
        "Washington"
    );
    assert_eq!(
        of(&[(KYOTO, 2), (FORKS, 2), (VANCOUVER, 2), (PARIS, 2), (LISBON, 2)]),
        "Forks & Kyoto"
    );
}

#[test]
fn a_few_photos_are_no_trip() {
    let mut life = Life::default();
    life.every(9, "2025-01-03", "2025-12-30", SEATTLE, 5).on("2025-06-07", PARIS, 9);
    assert_eq!(life.trips(), [""; 0]);
    life.on("2025-06-07", None, 1);
    assert_eq!(life.trips(), ["Paris 2025-06-07..2025-06-07"]);
    assert_eq!(trips(&[], &HashMap::new()), []);
}

#[test]
fn days_are_counted_as_a_calendar_does() {
    for (day, count) in [("1970-01-01", 0), ("2000-02-29", 11_016), ("2000-03-01", 11_017)] {
        assert_eq!(number(day), Some(count));
    }
    for count in (-200_000..60_000).step_by(37).chain(11_010..11_400) {
        assert_eq!(number(&text(count)), Some(count), "{}", text(count));
    }
    for none in ["", "2025", "2025-10", "2025-13-01", "2025-00-10", "x-y-z"] {
        assert_eq!(number(none), None, "{none}");
    }
    let point = |latitude, longitude| point(Position::new(latitude, longitude).unwrap());
    let far = kilometres(&point(48.8566, 2.3522), &point(51.5074, -0.1278));
    assert!((far - 343.5).abs() < 1.0, "{far}");
    assert!(kilometres(&point(0.0, 179.9), &point(0.0, -179.9)) < 23.0);
}
