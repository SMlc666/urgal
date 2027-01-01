//! Actual source stage variant + source logical typewriter comparison.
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
use text::{ReadKey, TextBarrier, TextHost, TextSession};
use vm::{
    Vm,
    audio::{AudioCommand, AudioHost, AudioState},
    session::{Advance, Services, Session, State, Wait},
    view::{RetainedView, RevealClock},
};
#[derive(Default)]
struct Host(RefCell<Vec<ReadKey>>);
impl TextHost for Host {
    fn resolve_display(&self, image: &ScriptImage<'_>, i: usize, _: &[u8]) -> String {
        image.decoded_string(i as i64).unwrap().into()
    }
    fn has_read(&self, key: &ReadKey) -> bool {
        self.0.borrow().contains(key)
    }
}
impl AudioHost for Host {
    fn accepts(&self, command: &AudioCommand) -> bool {
        matches!(command, AudioCommand::RainPair(_))
    }
    fn command(&self, _: &ScriptImage<'_>, _: &AudioState, _: AudioCommand) {}
}
fn bytes(hex: &str) -> Vec<u8> {
    hex.as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn receipt(s: &Session<'_>, view: &RetainedView, clock: &RevealClock, id: usize, tag: &str) {
    let plan = view.frame(s.vm(), clock).unwrap();
    let state = match s.state() {
        State::Stopped(_) => "halt",
        State::Waiting(Wait::Stage(_)) => "stage",
        State::Waiting(Wait::Text(TextBarrier::Reveal(_))) => "reveal",
        State::Waiting(Wait::Text(TextBarrier::Click { .. })) => "click",
        _ => "ready",
    };
    let variant = plan.variant.map_or("-".into(), |v| {
        format!(
            "{},{},{}",
            v.asset,
            u8::from(v.perspective_rain),
            u8::from(v.masked_window_rain)
        )
    });
    let actors = plan
        .actors
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",");
    let (m, d, h, min) = plan.date;
    let message = plan
        .message
        .as_bytes()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<String>();
    println!(
        "VIEW\t{id}\t{tag}\t{state}\t{}\t{}\t{actors}\t{variant}\t{m},{d},{h},{min}\t{}\t{message}\t{}\t{}",
        s.vm().snapshot().pc,
        plan.bg,
        plan.weekday,
        plan.visible_chars,
        u8::from(plan.waiting_click)
    );
}
fn bind(s: &Session<'_>, clock: &mut RevealClock, delay: i64) {
    if matches!(
        s.state(),
        State::Waiting(Wait::Text(TextBarrier::Reveal(_)))
    ) {
        assert!(clock.bind(s.vm(), delay, false));
    }
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut id = 0;
    for line in corpus.lines() {
        let f: Vec<_> = line.split('\t').collect();
        let raw = bytes(f[0]);
        let sha = bytes(f[1]).try_into().unwrap();
        let hour = f[2].parse().unwrap();
        let delay = f[3].parse().unwrap();
        let host = Host::default();
        let view = RetainedView::default();
        let mut clock = RevealClock::default();
        let services = Services {
            text: Some(&host),
            audio: Some(&host),
            stage: Some(&view),
            flow: None,
        };
        let vm = Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            Calendar::new(Date::new(11, 28, hour, 59).unwrap(), 59999, None).unwrap(),
            TextSession::new(Some(sha), false, false),
        );
        let mut s = Session::new(vm);
        s.dispatch(&services, 64);
        bind(&s, &mut clock, delay);
        receipt(&s, &view, &clock, id, "pump");
        while !matches!(s.state(), State::Stopped(_)) {
            match s.state() {
                State::Waiting(Wait::Stage(w)) => {
                    assert!(matches!(
                        view.acknowledge_draw(&mut s, &services, 64, w.generation),
                        Advance::Dispatched(_)
                    ));
                    bind(&s, &mut clock, delay);
                    receipt(&s, &view, &clock, id, "stage");
                }
                State::Waiting(Wait::Text(TextBarrier::Reveal(g))) => {
                    for delta in [0.0, 0.001, 1.0 / 30.0, 0.1, 1.0] {
                        assert!(clock.advance(g, delta));
                        receipt(&s, &view, &clock, id, "reveal");
                    }
                    assert!(clock.fill(g));
                    assert!(clock.complete(g));
                    receipt(&s, &view, &clock, id, "filled");
                    assert!(
                        clock
                            .acknowledge_paint(&mut s, &services, 64, g, |k| host
                                .0
                                .borrow_mut()
                                .push(k))
                            .is_some()
                    );
                    bind(&s, &mut clock, delay);
                    receipt(&s, &view, &clock, id, "painted");
                }
                State::Waiting(Wait::Text(w @ TextBarrier::Click { .. })) => {
                    assert!(matches!(
                        s.confirm(&services, 64, w),
                        Advance::Dispatched(_)
                    ));
                    bind(&s, &mut clock, delay);
                    receipt(&s, &view, &clock, id, "click");
                }
                state => panic!("unexpected state {state:?}"),
            }
        }
        id += 1;
    }
    println!("HY_VIEW_ORACLE={id}");
}
