//! Generated authored text presentation state against the real old pause host.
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
use std::collections::BTreeSet;
use text::{
    PresentationAdvance as A, PresentationPhase as P, ReadKey, TextBarrier, TextHost, TextSession,
};
use vm::{Stop, Vm};

#[derive(Default)]
struct Host(BTreeSet<ReadKey>);
impl TextHost for Host {
    fn resolve_display(&self, image: &ScriptImage<'_>, index: usize, _: &[u8]) -> String {
        image.decoded_string(index as i64).unwrap().to_owned()
    }
    fn has_read(&self, key: &ReadKey) -> bool {
        self.0.contains(key)
    }
}
fn decode(s: &str) -> Vec<u8> {
    let (pairs, tail) = s.as_bytes().as_chunks::<2>();
    assert!(tail.is_empty());
    pairs
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn receipt(vm: &Vm<'_>, id: usize, label: &str, resumed: bool) {
    let snap = vm.snapshot();
    let stack = snap
        .stack
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",");
    let (date, ms, _) = vm.calendar().unwrap().snapshot();
    let (m, d, h, min) = date.parts();
    let text = vm.text().unwrap();
    let (phase, ticks, confirm) = text.presentation_snapshot().map_or((0, 0, false), |p| {
        let phase = match p.phase {
            P::VisibilityYield => -1,
            P::NovelIn => 2,
            P::NovelOut => 3,
            P::Released => 4,
            P::ModeSwitch => 5,
            P::ModeSwitchReleased => 6,
        };
        let ticks = if matches!(p.phase, P::NovelIn | P::NovelOut | P::ModeSwitch) {
            p.ticks
        } else {
            0
        };
        (phase, ticks, p.mode_switch_confirm)
    });
    let message = text
        .message()
        .as_bytes()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<String>();
    let halt = match snap.stop {
        None => "",
        Some(Stop::Halt) => "HALT",
        Some(Stop::Return) => "RET",
        _ => panic!("unqualified {:?}", snap.stop),
    };
    println!(
        "PRESENT\t{id}\t{label}\t{}\t{}\t{stack}\t{m},{d},{h},{min},{ms}\t{phase},{ticks},{},{},{},{},{},{}\t{message}\t{}\t{halt}",
        snap.executed,
        snap.pc,
        u8::from(confirm),
        u8::from(text.novel_mode()),
        u8::from(text.visible()),
        u8::from(text.dispatch_override()),
        u8::from(matches!(text.barrier(), Some(TextBarrier::Reveal(_)))),
        u8::from(text.was_read()),
        u8::from(resumed)
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let p = line.split('\t').collect::<Vec<_>>();
        let raw = decode(p[0]);
        let cal = Calendar::new(Date::new(11, 1, 23, 59).unwrap(), 59999, None).unwrap();
        let digest = (p[2] == "1").then(|| decode(p[1]).try_into().unwrap());
        let mut vm = Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            cal,
            TextSession::new(digest, p[3] == "1", p[4] == "1"),
        );
        let mut host = Host::default();
        loop {
            let ok = vm.step_with_text(&host);
            receipt(&vm, id, if ok { "step" } else { "false" }, false);
            if !ok {
                break;
            }
            if let Some(presentation) = vm.text().unwrap().presentation_snapshot() {
                if presentation.phase == P::VisibilityYield {
                    assert!(vm.consume_visibility_yield(presentation.generation));
                } else {
                    if p[6] == "1" && presentation.phase == P::ModeSwitch {
                        assert!(vm.request_text_mode_confirm(presentation.generation));
                        receipt(&vm, id, "confirm", false);
                    }
                    let deltas = [
                        0.0,
                        0.001,
                        1.0 / 120.0,
                        1.0 / 60.0,
                        0.999,
                        0.001,
                        1.0 / 30.0,
                        1.0 / 30.0,
                        0.5,
                        1.0,
                    ];
                    let mut i = 0;
                    while vm.text().unwrap().presentation_snapshot().is_some() {
                        assert!(!vm.step_with_text(&host));
                        receipt(&vm, id, "blocked", false);
                        let advance = vm.advance_text_presentation(
                            presentation.generation,
                            deltas[i % deltas.len()],
                            p[5] == "1",
                        );
                        assert_ne!(advance, A::Rejected);
                        receipt(&vm, id, "advance", advance == A::Resume);
                        i += 1;
                        assert!(i < 100);
                    }
                }
            }
            if let Some(TextBarrier::Reveal(generation)) = vm.text().unwrap().barrier() {
                assert!(!vm.step_with_text(&host));
                receipt(&vm, id, "blocked", false);
                if let Some(key) = vm.release_text_reveal(generation, true).unwrap() {
                    host.0.insert(key);
                }
                receipt(&vm, id, "reveal", false);
            }
            assert!(vm.snapshot().executed < 200);
        }
        vm.reset(0);
        receipt(&vm, id, "reset", false);
        count += 1;
    }
    println!("HY_PRESENT_ORACLE={count}");
}
