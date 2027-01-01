//! Generated stage command/state and explicit host-wait oracle, no renderer.
#![allow(dead_code)]
#[path = "../calendar.rs"]
mod calendar;
#[path = "../image.rs"]
mod image;
#[path = "../text.rs"]
mod text;
#[path = "../vm.rs"]
mod vm;
use image::ScriptImage;
use std::cell::RefCell;
use vm::{
    Stop, Vm,
    stage::{
        StageCommand as C, StageCommit as K, StageDisposition, StageHost, StageNotification as N,
        StageState,
    },
};
fn ints(values: [i64; 3]) -> String {
    values
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",")
}
fn state(s: &StageState) -> String {
    format!(
        "{},{},{}:{}:{}",
        s.pending_bg,
        s.active_bg,
        s.shift_mode,
        ints(s.pending_chars),
        ints(s.active_chars)
    )
}
struct Host {
    hold: bool,
    events: RefCell<Vec<String>>,
}
impl Host {
    fn observe(&self, image: &ScriptImage<'_>, stage: &StageState, tag: &str, args: String) {
        self.events
            .borrow_mut()
            .push(format!("{}/{tag}/{args}/{}", image.id(), state(stage)));
    }
}
impl StageHost for Host {
    fn accepts(&self, _: &ScriptImage<'_>, _: &StageState, _: &C) -> bool {
        true
    }
    fn notify(&self, image: &ScriptImage<'_>, stage: &StageState, command: N) {
        let (tag, args) = match command {
            N::BackgroundSet(bg) => ("BG_SET", bg.to_string()),
            N::BackgroundBlack => ("BG_BLACK", String::new()),
            N::BackgroundWhite => ("BG_WHITE", String::new()),
            N::ActorSet { id, slot } => ("CHARA_SET", format!("{id};{slot}")),
            N::ActorClear { slot } => ("CHARA_CLEAR", slot.to_string()),
            N::ActorCommit { mode, chars } => ("CHARA_COMMIT", format!("{mode};{}", ints(chars))),
            N::ActorShift { .. } | N::ScreenFx { .. } => {
                panic!("unexpected extended stage selector")
            }
            N::RainLevel(_)
            | N::RainOn(_)
            | N::RainOff
            | N::PlaceLabel(_)
            | N::PlaceSet(_)
            | N::RainIntensity { .. } => panic!("unexpected weather selector"),
        };
        self.observe(image, stage, tag, args);
    }
    fn commit(
        &self,
        image: &ScriptImage<'_>,
        stage: &StageState,
        _: u64,
        command: K,
    ) -> StageDisposition {
        let (tag, args, wait) = match command {
            K::Full {
                bg,
                chars,
                transition,
                move_mode,
                full_bank,
            } => (
                "STAGE_DRAW",
                format!(
                    "{bg};{};{transition};{move_mode};{}",
                    ints(chars),
                    u8::from(full_bank)
                ),
                self.hold,
            ),
            K::ActorBank { chars, move_mode } => (
                "ACTOR_BANK_DRAW",
                format!("{};{move_mode}", ints(chars)),
                true,
            ),
        };
        self.observe(image, stage, tag, args);
        if wait {
            StageDisposition::AwaitPresentation
        } else {
            StageDisposition::Immediate
        }
    }
}
fn receipt(vm: &Vm<'_>, host: &Host, id: usize, label: &str) {
    let snap = vm.snapshot();
    let stack = snap
        .stack
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",");
    let frames = snap
        .frames
        .iter()
        .map(|f| {
            f.words
                .iter()
                .map(i32::to_string)
                .collect::<Vec<_>>()
                .join(",")
        })
        .collect::<Vec<_>>()
        .join(";");
    let halt = match snap.stop {
        None => "",
        Some(Stop::Halt) => "HALT",
        Some(Stop::Return) => "RET",
        _ => panic!("unqualified {:?}", snap.stop),
    };
    println!(
        "STAGE\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{halt}\t{}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        state(vm.stage_state()),
        u8::from(vm.stage_wait().is_some()),
        host.events.borrow().join("|")
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let (pairs, tail) = line.as_bytes().as_chunks::<2>();
        assert!(tail.is_empty());
        let raw = pairs
            .iter()
            .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
            .collect::<Vec<_>>();
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        let host = Host {
            hold: id % 2 == 1,
            events: RefCell::new(Vec::new()),
        };
        loop {
            host.events.borrow_mut().clear();
            let ok = vm.step_with_services(None, None, Some(&host), None);
            receipt(&vm, &host, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            if let Some(wait) = vm.stage_wait() {
                host.events.borrow_mut().clear();
                assert!(!vm.step_with_services(None, None, Some(&host), None));
                receipt(&vm, &host, id, "blocked");
                assert!(vm.complete_stage_wait(wait.generation));
                receipt(&vm, &host, id, "released");
            }
            assert!(vm.snapshot().executed <= 500);
        }
        vm.reset(0);
        host.events.borrow_mut().clear();
        receipt(&vm, &host, id, "reset");
        count += 1;
    }
    println!("HY_STAGE_ORACLE={count}");
}
