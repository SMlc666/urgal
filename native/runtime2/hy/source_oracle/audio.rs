//! Generated audio-command witness only: no audio backend or payload.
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
    audio::{AudioChannel as Ch, AudioCommand as C, AudioHost, AudioState, PositionPair},
};

fn pair(p: PositionPair) -> String {
    format!("{},{}", p[0], p[1])
}
fn state(a: &AudioState) -> String {
    format!(
        "{},{},{},{},{},{},{}:{}:{}:{}:{}",
        a.pending_voice_id,
        a.voice_volume_pct,
        a.bgm_volume_pct,
        a.se_volume_pct,
        a.env_volume_pct,
        a.looping_bgm_id,
        a.active_env_id,
        pair(a.active_env_pair),
        pair(a.pending_voice_pair),
        pair(a.pending_se_pair),
        pair(a.pending_env_pair)
    )
}
#[derive(Default)]
struct Host(RefCell<String>);
impl AudioHost for Host {
    fn accepts(&self, _: &C) -> bool {
        true
    }
    fn command(&self, image: &ScriptImage<'_>, audio: &AudioState, c: C) {
        assert!(self.0.borrow().is_empty());
        let (tag, args) = match c {
            C::VoicePlay { id, pair: p } => ("VOICE_PLAY", format!("{id};{}", pair(p))),
            C::Volume { channel, percent } => {
                let tag = match channel {
                    Ch::Voice => "VOICE_VOLUME",
                    Ch::Bgm => "BGM_VOLUME",
                    Ch::Se => "SE_VOLUME",
                    Ch::Environment => "ENV_VOLUME",
                    Ch::Rain => "RAIN_VOLUME",
                };
                (tag, percent.to_string())
            }
            C::BgmPlay { id, looped, option } => (
                "BGM_PLAY",
                format!("{id};{};{}", u8::from(looped), u8::from(option)),
            ),
            C::BgmStop { option } => ("BGM_STOP", u8::from(option).to_string()),
            C::SeOnce { id, pair: p } => ("SE_ONCE", format!("{id};{}", pair(p))),
            C::SeStop => ("SE_STOP", String::new()),
            C::EnvironmentPlay {
                id,
                option,
                pair: p,
            } => ("ENV_PLAY", format!("{id};{};{}", u8::from(option), pair(p))),
            C::EnvironmentStop { option } => ("ENV_STOP", u8::from(option).to_string()),
            C::RainPair(id) => ("RAIN_PAIR", id.to_string()),
        };
        *self.0.borrow_mut() = format!("{}/{tag}/{args}/{}", image.id(), state(audio));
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
        "AUDIO\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{halt}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        state(vm.audio_state()),
        host.0.borrow()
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
            let ok = vm.step_with_services(None, Some(&host), None, None);
            receipt(&vm, &host, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            assert!(vm.snapshot().executed <= 400);
        }
        vm.reset(0);
        host.0.borrow_mut().clear();
        receipt(&vm, &host, id, "reset");
        count += 1;
    }
    println!("HY_AUDIO_ORACLE={count}");
}
