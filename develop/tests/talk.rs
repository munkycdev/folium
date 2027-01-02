//! The conversation with the helper. `guard/helper.py` has it with the program in its sandbox.

use folium_develop::talk::*;
use folium_develop::{Adjustments, Before, Failure, Mask, Set, Stroke};
use std::io::{self, Cursor, PipeReader, PipeWriter};
use std::thread::{JoinHandle, spawn};

struct Helper {
    serving: JoinHandle<io::Result<()>>,
    to: PipeWriter,
    from: PipeReader,
    number: u64,
}

impl Helper {
    fn start() -> Self {
        let ((requests, to), (from, answers)) = (io::pipe().unwrap(), io::pipe().unwrap());
        Self { serving: spawn(|| serve(requests, answers)), to, from, number: 0 }
    }

    fn ask(&mut self, want: Want, body: &[u8]) {
        self.number += 1;
        send(&mut self.to, &Request { number: self.number, want }, body).unwrap();
    }

    fn answer(&mut self) -> (u64, Got, Vec<u8>) {
        let (answer, body) = receive::<Answer>(&mut self.from).unwrap().unwrap();
        (answer.number, answer.got, body)
    }
}

fn photo(side: u32) -> Vec<u8> {
    let picture = image::RgbImage::from_pixel(side, side, image::Rgb([90, 90, 90]));
    let mut file = Cursor::new(Vec::new());
    picture.write_to(&mut file, image::ImageFormat::Png).unwrap();
    file.into_inner()
}

fn look(exposure: i32) -> Look {
    let adjustments = Adjustments { exposure, ..Default::default() };
    Look {
        adjustments,
        before: None,
        long_side: None,
        whole: false,
        fine: false,
        part: None,
        veil: None,
    }
}

#[test]
fn it_answers_each_request_with_its_number_and_ends_with_folium() {
    let mut helper = Helper::start();
    helper.ask(Want::Finish(look(0)), &[]);
    let (number, got, _) = helper.answer();
    assert_eq!(number, 1);
    assert!(matches!(got, Got::Failed(Failure::NotDeveloped(_))), "nothing is open: {got:?}");
    helper.ask(Want::Open { is_raw: false }, b"no photo");
    assert!(matches!(helper.answer().1, Got::Failed(Failure::Unreadable(_))));
    helper.ask(Want::Open { is_raw: false }, &photo(8));
    assert_eq!(helper.answer(), (3, Got::Opened, vec![]));
    helper.ask(Want::Finish(look(100)), &[]);
    let (number, got, pixels) = helper.answer();
    let Got::Picture { width, height, instructions, release, .. } = got else { panic!("{got:?}") };
    assert_eq!((number, width, height, pixels.len()), (4, 8, 8, 8 * 8 * 3));
    assert!(pixels[0] > 105, "brighter than 90: {}", pixels[0]);
    assert!(instructions.contains("exposure") && release == folium_develop::RELEASE);
    let adjustments = look(100).adjustments;
    let before = Before { instructions: instructions.clone(), adjustments: adjustments.clone() };
    helper.ask(Want::Describe { adjustments, before: Some(before) }, &[]);
    assert_eq!(helper.answer(), (5, Got::Described { instructions, release }, vec![]));
    drop(helper.to);
    assert!(helper.serving.join().unwrap().is_ok());
}

#[test]
fn a_small_original_is_made_and_opened_again() {
    let mut helper = Helper::start();
    helper.ask(Want::Shrink, &[]);
    assert!(matches!(helper.answer().1, Got::Failed(Failure::NotDeveloped(_))), "nothing is open");
    helper.ask(Want::Open { is_raw: false }, &photo(80));
    assert_eq!(helper.answer().1, Got::Opened);
    helper.ask(Want::Shrink, &[]);
    let (number, got, small) = helper.answer();
    assert_eq!((number, got), (3, Got::Shrunk { release: folium_develop::RELEASE.into() }));
    helper.ask(Want::Restore, &small);
    assert_eq!(helper.answer().1, Got::Opened);
    let page = Look { long_side: Some(60), ..look(100) };
    helper.ask(Want::Settle(page), &[]);
    assert!(matches!(helper.answer().1, Got::Picture { width: 60, .. }));
    helper.ask(Want::Finish(look(100)), &[]);
    assert!(matches!(helper.answer().1, Got::Failed(Failure::NeedsOriginal(_))));
    helper.ask(Want::Restore, &photo(80));
    assert!(matches!(helper.answer().1, Got::Failed(Failure::Unreadable(_))));
    drop(helper.to);
    assert!(helper.serving.join().unwrap().is_ok());
}

#[test]
fn a_stroke_is_sent_once_and_named_after_that() {
    let mut helper = Helper::start();
    let stroke = |points: &[i32]| {
        let points = points.to_vec();
        Stroke { id: 9, radius: 20_000, softness: 0, strength: 100, takes_away: false, points }
    };
    helper.ask(Want::Paint(stroke(&[0, 0])), &[]);
    assert!(matches!(helper.answer().1, Got::Failed(Failure::NotDeveloped(_))), "nothing is open");
    helper.ask(Want::Open { is_raw: false }, &photo(60));
    assert_eq!(helper.answer().1, Got::Opened);
    let set = Set { exposure: 100, ..Default::default() };
    let masks = vec![Mask { id: 4, strokes: vec![9], set, ..Default::default() }];
    let adjustments = Adjustments { masks, ..Default::default() };
    let painted = Look { adjustments, veil: Some(4), long_side: Some(60), ..look(0) };
    helper.ask(Want::Show(painted.clone()), &[]);
    assert!(matches!(helper.answer().1, Got::Failed(Failure::NotDeveloped(_))), "no such stroke");
    helper.ask(Want::Paint(stroke(&[0, 0])), &[]);
    helper.ask(Want::Show(painted.clone()), &[]);
    helper.ask(Want::Paint(stroke(&[90_000, 90_000])), &[]);
    helper.ask(Want::Settle(painted), &[]);
    let mut pictures = vec![];
    while pictures.len() < 2 {
        let (number, got, body) = helper.answer();
        match got {
            Got::Painted => assert!([4, 6].contains(&number)),
            Got::Picture { width, height, instructions, has_veil, frame, .. } => {
                assert!(has_veil && !instructions.contains("brush"), "{instructions}");
                assert_eq!(frame.place, Some([1.0, 0.0, 0.0, 0.0, 1.0, 0.0]));
                let count = (width * height) as usize;
                assert_eq!(body.len(), count * 4);
                // At the start of the stroke and at its end, in the picture and on its veil.
                let end = count - 1;
                pictures.push([
                    body[0] > 105,
                    body[end * 3] > 105,
                    body[count * 3] > 250,
                    body[count * 4 - 1] > 120,
                ]);
            }
            other => panic!("{other:?}"),
        }
    }
    assert_eq!(pictures, [[true, false, true, false], [true, true, true, true]]);
    drop(helper.to);
    helper.serving.join().unwrap().unwrap();
}

#[test]
fn values_that_nobody_waits_for_are_passed_over_and_the_last_ones_are_shown() {
    for (want, least) in
        [(Want::Show as fn(Look) -> Want, 15), (Want::Settle, 15), (Want::Finish, 0)]
    {
        let mut helper = Helper::start();
        helper.ask(Want::Open { is_raw: false }, &photo(1500));
        for exposure in 1..=20 {
            helper.ask(want(look(exposure)), &[]);
        }
        let answers: Vec<_> = (0..21).map(|_| helper.answer()).collect();
        assert!(answers.iter().map(|a| a.0).eq(1..=21), "in their order");
        assert!(matches!(answers[20].1, Got::Picture { .. }), "the last look");
        let passed = answers.iter().filter(|a| a.1 == Got::PassedOver).count();
        assert!((least..=least * 20 / 15).contains(&passed), "{passed} of 20 were passed over");
    }
}

/// The same while somebody paints, where points of a stroke come between.
#[test]
fn painting_does_not_queue_behind_old_pictures() {
    let mut helper = Helper::start();
    helper.ask(Want::Open { is_raw: false }, &photo(1500));
    let (radius, softness, strength, takes_away) = (5000, 50, 100, false);
    for x in 1..=20 {
        let points = vec![x * 1000, 0];
        helper.ask(
            Want::Paint(Stroke { id: 1, radius, softness, strength, takes_away, points }),
            &[],
        );
        helper.ask(Want::Show(look(x)), &[]);
    }
    let answers: Vec<_> = (0..41).map(|_| helper.answer()).collect();
    assert_eq!(answers.iter().filter(|a| a.1 == Got::Painted).count(), 20, "no point is lost");
    assert!(answers.iter().filter(|a| a.1 == Got::PassedOver).count() >= 15);
    assert!(matches!(answers[40].1, Got::Picture { .. }), "the last look");
}

/// An exact picture can take seconds, and somebody may move the slider again meanwhile.
#[test]
fn a_slider_does_not_wait_for_an_exact_picture() {
    let mut helper = Helper::start();
    helper.ask(Want::Open { is_raw: false }, &photo(3000));
    helper.ask(Want::Finish(look(10)), &[]);
    let mut quick = look(20);
    quick.long_side = Some(100);
    helper.ask(Want::Show(quick), &[]);
    let numbers: Vec<_> = (0..3).map(|_| helper.answer().0).collect();
    assert_eq!(numbers, [1, 3, 2]);
}

#[test]
fn half_a_message_ends_it_and_a_false_length_takes_no_memory() {
    let mut whole = Vec::new();
    send(&mut whole, &Request { number: 1, want: Want::Open { is_raw: true } }, b"photo").unwrap();
    let mut short = Cursor::new(&whole[..whole.len() - 1]);
    assert!(receive::<Request>(&mut short).is_err());
    let mut huge = whole.clone();
    huge[4..12].copy_from_slice(&u64::MAX.to_le_bytes());
    assert!(receive::<Request>(&mut Cursor::new(huge)).is_err());
    assert_eq!(receive::<Request>(&mut Cursor::new(&whole)).unwrap().unwrap().1, b"photo");
    assert!(receive::<Request>(&mut Cursor::new([])).unwrap().is_none());
}
