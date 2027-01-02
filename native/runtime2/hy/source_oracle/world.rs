//! Generated source weather/place/rain command and map receipt oracle only.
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
    audio::{AudioChannel, AudioCommand as A, AudioHost, AudioState},
    stage::{
        MapWait, StageCommand as C, StageCommit as K, StageDisposition, StageHost,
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
fn stage_state(s: &StageState) -> String {
    format!(
        "{},{},{}:{}:{}:{},{},{},{},{}",
        s.pending_bg,
        s.active_bg,
        s.shift_mode,
        ints(s.pending_chars),
        ints(s.active_chars),
        u8::from(s.rain_active),
        s.rain_level,
        s.rain_intensity,
        s.place_id,
        s.place_label_id
    )
}
fn audio_state(s: &AudioState) -> String {
    format!("{},{}", s.rain_audio_id, s.rain_volume_pct)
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
            N::RainLevel(n) => ("RAIN_LEVEL", n.to_string()),
            N::RainOn(n) => ("RAIN_ON", n.to_string()),
            N::RainOff => ("RAIN_OFF", String::new()),
            N::PlaceLabel(n) => ("PLACE_LABEL", n.to_string()),
            N::PlaceSet(n) => ("PLACE_SET", n.to_string()),
            N::RainIntensity { intensity, tier } => {
                ("RAIN_INTENSITY", format!("{intensity};{tier}"))
            }
        };
        self.stage(image, stage, tag, args);
    }
    fn commit(
        &self,
        image: &ScriptImage<'_>,
        stage: &StageState,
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
        self.stage(image, stage, tag, args);
        StageDisposition::Immediate
    }
    fn accepts_map(&self, _: &ScriptImage<'_>, _: &MapWait) -> bool {
        true
    }
    fn map_requested(&self, image: &ScriptImage<'_>, wait: MapWait) {
        self.0
            .borrow_mut()
            .push(format!("M/{}/{}/{}", image.id(), wait.site, wait.mask));
    }
}
impl AudioHost for Host {
    fn accepts(&self, _: &A) -> bool {
        true
    }
    fn command(&self, image: &ScriptImage<'_>, audio: &AudioState, command: A) {
        let (tag, args) = match command {
            A::RainPair(id) => ("RAIN_PAIR", id.to_string()),
            A::Volume {
                channel: AudioChannel::Rain,
                percent,
            } => ("RAIN_VOLUME", percent.to_string()),
            _ => panic!("unexpected ordinary audio command"),
        };
        self.0.borrow_mut().push(format!(
            "A/{}/{tag}/{args}/{}",
            image.id(),
            audio_state(audio)
        ));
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
    let map = vm
        .map_state()
        .enabled
        .iter()
        .map(|v| u8::from(*v).to_string())
        .collect::<Vec<_>>()
        .join(",");
    println!(
        "WORLD\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{halt}\t{}\t{}\t{map}\t{}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        stage_state(vm.stage_state()),
        audio_state(vm.audio_state()),
        vm.map_state().effective_mask(),
        u8::from(vm.map_wait().is_some()),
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
            if let Some(wait) = vm.map_wait() {
                host.0.borrow_mut().clear();
                assert!(!vm.step_with_services(None, Some(&host), Some(&host), None));
                receipt(&vm, &host, id, "blocked");
                for tag in -1..17 {
                    if !(0..10).contains(&tag) || wait.mask & (1 << tag) == 0 {
                        assert!(!vm.consume_map_choice(wait.generation, tag));
                        receipt(&vm, &host, id, "invalid");
                    }
                }
                let selected = (0..10)
                    .map(|offset| ((id + offset) % 10) as i64)
                    .find(|&tag| wait.mask & (1 << tag) != 0)
                    .unwrap();
                assert!(vm.consume_map_choice(wait.generation, selected));
                receipt(&vm, &host, id, "consume");
                assert!(!vm.consume_map_choice(wait.generation, selected));
                receipt(&vm, &host, id, "duplicate");
            }
            assert!(vm.snapshot().executed <= 600);
        }
        vm.reset(0);
        host.0.borrow_mut().clear();
        receipt(&vm, &host, id, "reset");
        count += 1;
    }
    println!("HY_WORLD_ORACLE={count}");
}
