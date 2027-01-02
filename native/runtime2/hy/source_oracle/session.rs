//! Generated neutral host batch oracle; no renderer or media output.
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
use std::cell::RefCell;
use text::{PresentationPhase, ReadKey, TextBarrier, TextHost, TextSession};
use vm::{
    Vm,
    session::{Advance, Services, Session, State, Wait},
    timer::TimerPhase,
};

#[derive(Default)]
struct Ledger(RefCell<Vec<ReadKey>>);
impl TextHost for Ledger {
    fn has_read(&self, key: &ReadKey) -> bool {
        self.0.borrow().contains(key)
    }
    fn resolve_display(&self, _: &ScriptImage<'_>, _: usize, raw: &[u8]) -> String {
        String::from_utf8(raw.to_vec()).unwrap()
    }
}
fn bytes(hex: &str) -> Vec<u8> {
    hex.as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn receipt(session: &Session<'_>, id: usize, tag: &str, ran: usize) {
    let vm = session.vm();
    let s = vm.snapshot();
    let text = vm.text().unwrap();
    let state = match session.state() {
        State::Stopped(_) => "halt",
        State::Ready => "ready",
        State::Budget => "budget",
        State::Waiting(Wait::Text(TextBarrier::Presentation {
            phase: PresentationPhase::VisibilityYield,
            ..
        })) => "visibility",
        State::Waiting(Wait::Text(TextBarrier::Reveal(_))) => "reveal",
        State::Waiting(Wait::Text(TextBarrier::Click { .. })) => "click",
        State::Waiting(Wait::Timer(t)) if t.phase == TimerPhase::Hosted => "timer",
        State::Waiting(Wait::Timer(t)) if t.phase == TimerPhase::Released => "released",
        _ => panic!("unexpected {:?}", session.state()),
    };
    let (date, rem, _) = vm.calendar().unwrap().snapshot();
    let (m, d, h, min) = date.parts();
    println!(
        "SESSION\t{id}\t{tag}\t{ran}\t{state}\t{}\t{}\t{}\t{m},{d},{h},{min},{rem}\t{}\t{}\t{}",
        s.pc,
        s.executed,
        s.ret_reg,
        u8::from(text.was_read()),
        vm.timer_snapshot().remaining_ms,
        text.message()
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut id = 0;
    for line in corpus.lines() {
        let f: Vec<_> = line.split('\t').collect();
        let raw = bytes(f[0]);
        let digest = bytes(f[1]).try_into().unwrap();
        let budget = f[2].parse().unwrap();
        let skipping = f[3] == "1";
        let ledger = Ledger::default();
        let services = Services {
            text: Some(&ledger),
            ..Default::default()
        };
        let vm = Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            Calendar::new(Date::new(11, 28, 9, 0).unwrap(), 321, None).unwrap(),
            TextSession::new(Some(digest), false, false),
        );
        let mut session = Session::new(vm);
        let batch = session.dispatch(&services, budget);
        receipt(&session, id, "pump", batch.ran);
        let deltas = [
            0.,
            0.001,
            1. / 120.,
            1. / 60.,
            0.999,
            0.001,
            1. / 30.,
            1. / 30.,
            0.5,
            1.0,
        ];
        let mut delivery = 0;
        while !matches!(session.state(), State::Stopped(_)) {
            let (tag, ran) = match session.state() {
                State::Waiting(Wait::Text(TextBarrier::Reveal(g))) => {
                    assert_eq!(
                        session.confirm(&services, budget, TextBarrier::Reveal(g)),
                        Advance::RevealRequested(g)
                    );
                    (
                        "reveal",
                        session
                            .reveal_presented(&services, budget, g, |key| {
                                ledger.0.borrow_mut().push(key)
                            })
                            .unwrap()
                            .ran,
                    )
                }
                State::Waiting(Wait::Text(wait @ TextBarrier::Click { .. })) => {
                    let Advance::Dispatched(batch) = session.confirm(&services, budget, wait)
                    else {
                        panic!("click")
                    };
                    ("click", batch.ran)
                }
                _ => {
                    let a =
                        session.tick(&services, budget, deltas[delivery % deltas.len()], skipping);
                    delivery += 1;
                    (
                        "tick",
                        match a {
                            Advance::Dispatched(batch) => batch.ran,
                            Advance::Waiting(_) => 0,
                            _ => panic!("tick {a:?}"),
                        },
                    )
                }
            };
            receipt(&session, id, tag, ran);
            assert!(delivery < 400);
        }
        id += 1;
    }
    println!("HY_SESSION_ORACLE={id}");
}
