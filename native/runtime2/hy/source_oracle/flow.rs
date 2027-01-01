//! Generated scene/media/rhythm command state only; no media or audio payload.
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
    flow::{FlowCommand as C, FlowHost, FlowRequest, FlowState, FlowWaitKind as W, MediaKind as M},
};
fn hex(s: &str) -> String {
    s.as_bytes().iter().map(|b| format!("{b:02x}")).collect()
}
fn state(f: &FlowState) -> String {
    let (media, rhythm) = match f.wait.map(|w| w.kind) {
        Some(W::Media(M::Opening)) => (1, 0),
        Some(W::Media(M::Ending)) => (2, 0),
        Some(W::Rhythm) => (0, 1),
        None => (0, 0),
    };
    format!("{media},{rhythm},{}", f.pending_song_id)
}
#[derive(Default)]
struct Host(RefCell<String>);
impl FlowHost for Host {
    fn accepts(&self, _: &ScriptImage<'_>, _: &C) -> bool {
        true
    }
    fn command(
        &self,
        image: &ScriptImage<'_>,
        flow: &FlowState,
        halted: bool,
        request: FlowRequest,
    ) {
        let (tag, arg) = match request.command {
            C::Scene(name) => ("SCENE", hex(&name)),
            C::Opening { id } => ("OPENING", id.to_string()),
            C::Ending { variant } => ("ENDING", variant.to_string()),
            C::ReturnToTitle => ("TITLE", String::new()),
            C::Rhythm { raw_song_id } => ("RHYTHM", raw_song_id.to_string()),
        };
        *self.0.borrow_mut() = format!(
            "{}/{tag}/{arg}/{}/{}",
            image.id(),
            state(flow),
            u8::from(halted)
        );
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
        None => String::new(),
        Some(Stop::Halt) => "HALT".into(),
        Some(Stop::Return) => "RET".into(),
        Some(Stop::SceneTransferRequested) => format!(
            "GOTO_SCENE:{}",
            vm.flow_state().scene_request.as_deref().unwrap()
        ),
        Some(Stop::ReturnToTitle) => "RETURN_TO_TITLE".into(),
        Some(Stop::InvalidEndingVariant) => "INVALID_ENDING_VARIANT".into(),
        _ => panic!("unqualified {:?}", snap.stop),
    };
    println!(
        "FLOW\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        hex(&halt),
        state(vm.flow_state()),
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
        let mut requests = 0;
        loop {
            host.0.borrow_mut().clear();
            let ok = vm.step_with_services(None, None, None, Some(&host));
            receipt(&vm, &host, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            if let Some(wait) = vm.flow_state().wait {
                host.0.borrow_mut().clear();
                assert!(!vm.step_with_services(None, None, None, Some(&host)));
                receipt(&vm, &host, id, "blocked");
                match wait.kind {
                    W::Media(kind) => {
                        assert!(vm.complete_media_wait(wait.generation, kind));
                        receipt(&vm, &host, id, "media");
                    }
                    W::Rhythm => {
                        let gauges = [-99, 0, 17, 59, 60, 999];
                        assert!(vm.submit_rhythm_result(
                            wait.generation,
                            gauges[(id + requests) % gauges.len()]
                        ));
                        receipt(&vm, &host, id, "rhythm");
                        assert!(!vm.submit_rhythm_result(wait.generation, 59));
                        receipt(&vm, &host, id, "duplicate");
                    }
                }
                requests += 1;
            }
            assert!(vm.snapshot().executed <= 400);
        }
        vm.reset(0);
        host.0.borrow_mut().clear();
        receipt(&vm, &host, id, "reset");
        count += 1;
    }
    println!("HY_FLOW_ORACLE={count}");
}
