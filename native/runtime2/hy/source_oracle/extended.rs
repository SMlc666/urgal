//! Generated remaining source event selectors with numeric-only payloads.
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
    audio::{AudioCommand as A, AudioHost, AudioState, PositionPair},
    stage::{
        CalendarPanel, StageCommand as C, StageCommit as K, StageDisposition, StageHost,
        StageNotification as N, StageState,
    },
};
fn ints(values: [i64; 3]) -> String {
    values
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",")
}
fn pair(p: PositionPair) -> String {
    format!("{},{}", p[0], p[1])
}
fn stage_state(s: &StageState) -> String {
    format!(
        "{},{},{}:{}:{}:{},{}",
        s.pending_bg,
        s.active_bg,
        s.shift_mode,
        ints(s.pending_chars),
        ints(s.active_chars),
        u8::from(s.screen_fx1),
        u8::from(s.screen_fx2)
    )
}
fn audio_state(s: &AudioState) -> String {
    format!(
        "{},{}:{}:{}",
        s.looping_bgm_id,
        s.active_env_id,
        pair(s.active_env_pair),
        pair(s.pending_env_pair)
    )
}
#[derive(Default)]
struct Host(RefCell<Vec<String>>);
impl Host {
    fn stage(&self, image: &ScriptImage<'_>, stage: &StageState, tag: &str, args: String) {
        self.0.borrow_mut().push(format!(
            "S/{}/{tag}/{args}/{}",
            image.id(),
            stage_state(stage)
        ));
    }
}
impl StageHost for Host {
    fn accepts(&self, _: &ScriptImage<'_>, _: &StageState, _: &C) -> bool {
        true
    }
    fn notify(&self, image: &ScriptImage<'_>, s: &StageState, command: N) {
        let (tag, args) = match command {
            N::BackgroundSet(bg) => ("BG_SET", bg.to_string()),
            N::BackgroundBlack => ("BG_BLACK", String::new()),
            N::BackgroundWhite => ("BG_WHITE", String::new()),
            N::ActorSet { id, slot } => ("CHARA_SET", format!("{id};{slot}")),
            N::ActorClear { slot } => ("CHARA_CLEAR", slot.to_string()),
            N::ActorCommit { mode, chars } => ("CHARA_COMMIT", format!("{mode};{}", ints(chars))),
            N::ActorShift { direction, chars } => {
                ("CHARA_SHIFT", format!("{direction};{}", ints(chars)))
            }
            N::ScreenFx {
                panel,
                enabled,
                immediate,
            } => {
                let tag = match panel {
                    CalendarPanel::Date => "SCREEN_FX1",
                    CalendarPanel::Time => "SCREEN_FX2",
                };
                (
                    tag,
                    format!("{};{}", u8::from(enabled), u8::from(immediate)),
                )
            }
            _ => panic!("unexpected weather/map command"),
        };
        self.stage(image, s, tag, args);
    }
    fn commit(
        &self,
        image: &ScriptImage<'_>,
        s: &StageState,
        _: u64,
        command: K,
    ) -> StageDisposition {
        let (tag, args) = match command {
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
            ),
            K::ActorBank { chars, move_mode } => {
                ("ACTOR_BANK_DRAW", format!("{};{move_mode}", ints(chars)))
            }
        };
        self.stage(image, s, tag, args);
        StageDisposition::Immediate
    }
}
impl AudioHost for Host {
    fn accepts(&self, _: &A) -> bool {
        true
    }
    fn command(&self, image: &ScriptImage<'_>, s: &AudioState, command: A) {
        let (tag, args) = match command {
            A::BgmPlay { id, looped, option } => (
                "BGM_PLAY",
                format!("{id};{};{}", u8::from(looped), u8::from(option)),
            ),
            A::BgmStop { option } => ("BGM_STOP", u8::from(option).to_string()),
            A::EnvironmentPlay {
                id,
                option,
                pair: p,
            } => ("ENV_PLAY", format!("{id};{};{}", u8::from(option), pair(p))),
            A::EnvironmentStop { option } => ("ENV_STOP", u8::from(option).to_string()),
            _ => panic!("unexpected ordinary audio command"),
        };
        self.0
            .borrow_mut()
            .push(format!("A/{}/{tag}/{args}/{}", image.id(), audio_state(s)));
    }
    fn accepts_bgm_unlock(&self, _: &ScriptImage<'_>, _: u8) -> bool {
        true
    }
    fn bgm_unlocked(&self, image: &ScriptImage<'_>, track: u8) {
        self.0
            .borrow_mut()
            .push(format!("U/{}/{track}", image.id()));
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
        "EXTENDED\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{halt}\t{}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        stage_state(vm.stage_state()),
        audio_state(vm.audio_state()),
        host.0.borrow().join("|")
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
        let host = Host::default();
        loop {
            host.0.borrow_mut().clear();
            let ok = vm.step_with_services(None, Some(&host), Some(&host), None);
            receipt(&vm, &host, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            assert!(vm.snapshot().executed <= 500);
        }
        vm.reset(0);
        host.0.borrow_mut().clear();
        receipt(&vm, &host, id, "reset");
        count += 1;
    }
    println!("HY_EXTENDED_ORACLE={count}");
}
