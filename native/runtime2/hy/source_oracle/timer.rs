//! Generated ordinary timer state and actual hosted timer-delivery comparison.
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
use vm::{
    Stop, Vm,
    timer::{TimerAdvance, TimerMode, TimerPhase},
};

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
    let timer = vm.timer_snapshot();
    let phase = match timer.phase {
        TimerPhase::Idle | TimerPhase::Analysis => 0,
        TimerPhase::Hosted => 1,
        TimerPhase::Released => 4,
    };
    let halt = match snap.stop {
        None => "",
        Some(Stop::Halt) => "HALT",
        Some(Stop::Return) => "RET",
        _ => panic!("unqualified {:?}", snap.stop),
    };
    println!(
        "TIMER\t{id}\t{label}\t{}\t{}\t{stack}\t{m},{d},{h},{min},{ms}\t{phase},{},{}\t{}\t{halt}",
        snap.executed,
        snap.pc,
        timer.pause_ticks,
        timer.remaining_ms,
        u8::from(resumed)
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let p = line.split('\t').collect::<Vec<_>>();
        let (pairs, tail) = p[0].as_bytes().as_chunks::<2>();
        assert!(tail.is_empty());
        let raw = pairs
            .iter()
            .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect::<Vec<_>>();
        let cal = Calendar::new(
            Date::new(11, 1, 23, 59).unwrap(),
            59999,
            (p[3] == "1").then(|| Date::new(11, 2, 0, 1).unwrap()),
        )
        .unwrap();
        let mut vm = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), cal);
        assert!(vm.set_timer_mode(if p[1] == "1" {
            TimerMode::Hosted
        } else {
            TimerMode::Analysis
        }));
        loop {
            let ok = vm.step();
            receipt(&vm, id, if ok { "step" } else { "false" }, false);
            if !ok {
                break;
            }
            let timer = vm.timer_snapshot();
            if timer.phase == TimerPhase::Hosted {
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
                while vm.timer_snapshot().phase != TimerPhase::Idle {
                    assert!(!vm.step());
                    receipt(&vm, id, "blocked", false);
                    let advance =
                        vm.advance_timer(timer.generation, deltas[i % deltas.len()], p[2] == "1");
                    assert_ne!(advance, TimerAdvance::Rejected);
                    receipt(&vm, id, "advance", advance == TimerAdvance::Resume);
                    i += 1;
                    assert!(i < 300);
                }
            } else if timer.phase == TimerPhase::Analysis {
                for delta in [-5, 0, 1] {
                    if vm.timer_snapshot().remaining_ms > 0 {
                        assert!(!vm.step());
                        receipt(&vm, id, "blocked", false);
                        assert!(vm.tick_wait_ms(timer.generation, delta));
                        receipt(&vm, id, "tick", false);
                    }
                }
                let remain = vm.timer_snapshot().remaining_ms;
                if remain > 0 {
                    assert!(!vm.step());
                    receipt(&vm, id, "blocked", false);
                    assert!(vm.tick_wait_ms(timer.generation, remain));
                    receipt(&vm, id, "tick", false);
                }
            }
            assert!(vm.snapshot().executed < 100);
        }
        vm.reset(0);
        receipt(&vm, id, "reset", false);
        count += 1;
    }
    println!("HY_TIMER_ORACLE={count}");
}
