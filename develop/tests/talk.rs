//! The helper as a program of its own.

use folium_develop::talk::*;
use folium_develop::{Adjustments, Failure};
use std::io::{BufReader, Cursor};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

struct Helper {
    child: Child,
    to: Option<ChildStdin>,
    from: BufReader<ChildStdout>,
    number: u64,
}

impl Helper {
    fn start() -> Self {
        let mut child = Command::new(env!("CARGO_BIN_EXE_folium-develop"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let from = BufReader::new(child.stdout.take().unwrap());
        Self { to: child.stdin.take(), child, from, number: 0 }
    }

    fn ask(&mut self, want: Want, body: &[u8]) {
        self.number += 1;
        send(self.to.as_mut().unwrap(), &Request { number: self.number, want }, body).unwrap();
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
    Look { adjustments, before: None, long_side: None }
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
    let Got::Picture { width, height, instructions, release } = got else { panic!("{got:?}") };
    assert_eq!((number, width, height, pixels.len()), (4, 8, 8, 8 * 8 * 3));
    assert!(pixels[0] > 105, "brighter than 90: {}", pixels[0]);
    assert!(instructions.contains("exposure") && release == folium_develop::RELEASE);
    helper.to = None;
    assert!(helper.child.wait().unwrap().success());
}

#[test]
fn values_that_nobody_waits_for_are_passed_over_and_the_last_ones_are_shown() {
    let mut helper = Helper::start();
    helper.ask(Want::Open { is_raw: false }, &photo(1500));
    for exposure in 1..=20 {
        helper.ask(Want::Show(look(exposure)), &[]);
    }
    helper.ask(Want::Finish(look(50)), &[]);
    let answers: Vec<_> = (0..22).map(|_| helper.answer()).collect();
    assert!(answers.iter().map(|a| a.0).eq(1..=22), "in their order");
    let shown = |at: usize| matches!(answers[at].1, Got::Picture { .. });
    assert!(shown(20) && shown(21), "the last look and the finished picture");
    let passed = answers.iter().filter(|a| a.1 == Got::PassedOver).count();
    assert!(passed >= 15, "{passed} of 20 were passed over");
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
