//! Generated source VM-to-VM scene load receipts; no commercial data.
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
use std::cell::Cell;
use vm::{
    ResolvedScript, Stop, Vm,
    flow::{FlowCommand, FlowHost, FlowRequest, FlowState},
    scene::{SceneResolver, SceneTable},
};
#[derive(Default)]
struct Host(Cell<u64>);
impl FlowHost for Host {
    fn accepts(&self, _: &ScriptImage<'_>, _: &FlowCommand) -> bool {
        true
    }
    fn command(&self, _: &ScriptImage<'_>, _: &FlowState, halted: bool, req: FlowRequest) {
        assert!(halted);
        assert!(matches!(req.command, FlowCommand::Scene(_)));
        self.0.set(req.generation);
    }
}
struct Resolver<'a>(&'a [u8]);
impl<'a> SceneResolver<'a> for Resolver<'a> {
    fn script(&self, name: &str) -> Option<ResolvedScript<'a>> {
        matches!(name, "scr1002" | "Direct").then_some(ResolvedScript {
            bytes: self.0,
            authored_digest: None,
        })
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
fn receipt(vm: &Vm<'_>, id: usize, tag: &str, entered: &str) {
    assert_eq!(vm.current_scene_alias(), entered);
    let s = vm.snapshot();
    let stack = s
        .stack
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(",");
    let (date, rem, cap) = vm.calendar().unwrap().snapshot();
    let (m, d, h, min) = date.parts();
    let (lm, ld, lh, lmin) = cap.map_or((0, 0, 0, 0), |d| d.parts());
    println!(
        "SCENE\t{id}\t{tag}\t{}\t{}\t{}\t{}\t{stack}\t{}\t{m},{d},{h},{min},{rem}\t{lm},{ld},{lh},{lmin}\t{entered}",
        vm.image().id(),
        s.pc,
        s.executed,
        u8::from(s.stop.is_some()),
        vm.slot_banks().1[3]
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    let mut count = 0;
    for line in corpus.lines() {
        let items: Vec<_> = line.split('\t').map(bytes).collect();
        let table = SceneTable::parse(&items[2]).unwrap();
        let resolver = Resolver(&items[1]);
        let host = Host::default();
        let mut vm = Vm::with_calendar(
            ScriptImage::parse(&items[0]).unwrap(),
            Calendar::new(
                Date::new(11, 27, 8, 37).unwrap(),
                321,
                Date::new(12, 31, 23, 59),
            )
            .unwrap(),
        );
        let entered = loop {
            let ok = vm.step_with_services(None, None, None, Some(&host));
            if ok {
                receipt(&vm, count, "step", "");
                continue;
            }
            assert_eq!(vm.snapshot().stop, Some(Stop::SceneTransferRequested));
            let entered = vm
                .complete_scene_transfer(host.0.get(), &table, &resolver)
                .map_or(String::new(), |r| r.alias);
            receipt(&vm, count, "false", &entered);
            break entered;
        };
        while vm.snapshot().stop.is_none() {
            assert!(vm.step());
            receipt(&vm, count, "next", &entered);
        }
        count += 1;
    }
    println!("HY_SCENE_ORACLE={count}");
}
