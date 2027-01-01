//! Generated logical AVG control/clock comparison with unchanged source helpers.
#![allow(dead_code)]
#[path = "../calendar.rs"]
mod calendar;
#[path = "../image.rs"]
mod image;
#[path = "../text.rs"]
mod text;
#[path = "../vm.rs"]
mod vm;
use calendar::{Calendar, Date};
use image::ScriptImage;
use text::{TextBarrier, TextSession};
use vm::{
    Vm,
    avg::{AvgControl, CtrlSide, Delivery, DeliveryInput},
    session::{Advance, Services, Session, State, Wait},
};
fn bytes(hex: &str) -> Vec<u8> {
    hex.as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn receipt(avg: &AvgControl, s: &Session<'_>, id: usize, index: usize, result: bool) {
    let a = avg.snapshot();
    println!(
        "AVG\t{id}\t{index}\t{}\t{}\t{},{},{},{},{},{},{}\t{:.9},{:.9}\t{},{},{}",
        u8::from(result),
        s.vm().snapshot().pc,
        u8::from(a.auto),
        u8::from(a.skip_button),
        u8::from(a.ctrl),
        u8::from(a.menu),
        u8::from(a.message_visible),
        a.message_phase as u8,
        a.concealed,
        a.auto_seconds,
        a.skip_seconds,
        a.anim_tick,
        a.auto_tick,
        a.skip_tick
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut id = 0;
    for line in corpus.lines() {
        let fields: Vec<_> = line.split('\t').collect();
        let raw = bytes(fields[0]);
        let delay = fields[1].parse().unwrap();
        let services = Services::default();
        let mut s = Session::new(Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            Calendar::new(Date::new(11, 28, 9, 0).unwrap(), 0, None).unwrap(),
            TextSession::new(None, false, true),
        ));
        s.dispatch(&services, 64);
        let mut avg = AvgControl::default();
        avg.observe(&s);
        for (index, action) in fields[2..].iter().enumerate() {
            let a: Vec<_> = action.split(':').collect();
            let mut result = false;
            match a[0] {
                "A" => avg.set_auto(a[1] == "1"),
                "S" => avg.set_skip(a[1] == "1"),
                "M" => avg.set_menu(a[1] == "1"),
                "F" => avg.focus(a[1] == "1"),
                "K" => avg.ctrl(
                    [CtrlSide::Unspecified, CtrlSide::Left, CtrlSide::Right]
                        [a[1].parse::<usize>().unwrap()],
                    a[2] == "1",
                    a[3] == "1",
                ),
                "H" => result = avg.request_message(&s, a[1] == "1"),
                "X" => {
                    let State::Waiting(Wait::Text(wait @ TextBarrier::Click { .. })) = s.state()
                    else {
                        panic!("click")
                    };
                    result = matches!(
                        avg.confirm(&mut s, &services, 64, wait, true),
                        Advance::Dispatched(_)
                    );
                }
                "T" => {
                    result = matches!(
                        avg.deliver(
                            &mut s,
                            &services,
                            64,
                            DeliveryInput {
                                delta: a[1].parse().unwrap(),
                                delay_ms: delay,
                                fully_painted: a[3] == "1",
                                voice_playing: a[2] == "1"
                            }
                        ),
                        Delivery::MessageCrop | Delivery::Advanced(Advance::Dispatched(_))
                    )
                }
                _ => panic!("unexpected action"),
            }
            receipt(&avg, &s, id, index, result);
        }
        id += 1;
    }
    println!("HY_AVG_ORACLE={id}");
}
