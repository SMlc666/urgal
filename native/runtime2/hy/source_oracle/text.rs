//! Direct generated source-only TEXT state comparison probe.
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
use text::{ReadKey, TextBarrier, TextHost, TextSession};
use vm::{Stop, Vm};

struct Host(BTreeSet<ReadKey>);
impl TextHost for Host {
    fn resolve_display(&self, _: &ScriptImage<'_>, _: usize, raw: &[u8]) -> String {
        String::from_utf8(raw.to_vec()).unwrap()
    }
    fn has_read(&self, key: &ReadKey) -> bool {
        self.0.contains(key)
    }
}
fn decode(hex: &str) -> Vec<u8> {
    let (pairs, tail) = hex.as_bytes().as_chunks::<2>();
    assert!(tail.is_empty());
    pairs
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn receipt(vm: &Vm<'_>, host: &Host, id: usize, label: &str, keys: &[ReadKey; 2], clicks: u64) {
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
    let phase = match text.barrier() {
        Some(TextBarrier::Panel(_)) => "panel",
        Some(TextBarrier::Reveal(_)) => "reveal",
        Some(TextBarrier::Click { .. }) => "click",
        Some(TextBarrier::Presentation { .. }) => panic!("unexpected presentation opcode"),
        None => "ready",
    };
    let message = text
        .message()
        .as_bytes()
        .iter()
        .map(|n| format!("{n:02x}"))
        .collect::<String>();
    println!(
        "TEXT\t{id}\t{label}\t{}\t{}\t{stack}\t{m},{d},{h},{min},{ms}\t{phase}\t{},{},{},{},{clicks},{},{}\t{message}\t{}",
        snap.executed,
        snap.pc,
        u8::from(text.visible()),
        u8::from(text.was_read()),
        text.speed(),
        u8::from(text.dispatch_override()),
        u8::from(host.has_read(&keys[0])),
        u8::from(host.has_read(&keys[1])),
        u8::from(snap.stop.is_some())
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let v: Vec<_> = line.split('\t').collect();
        let raw = decode(v[0]);
        let digest: [u8; 32] = decode(v[1]).try_into().unwrap();
        let keys = [1u32, 2].map(|index| {
            let mut k = [0; 36];
            k[..32].copy_from_slice(&digest);
            k[32..].copy_from_slice(&((1000u32 << 16) | index).to_le_bytes());
            k
        });
        let mut host = Host(BTreeSet::new());
        if v[5] == "1" {
            host.0.insert(keys[0]);
        }
        let cal = Calendar::new(Date::new(11, 1, 23, 59).unwrap(), 59999, None).unwrap();
        let mut vm = Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            cal,
            TextSession::new((v[2] == "1").then_some(digest), v[3] == "1", v[4] == "1"),
        );
        let mut clicks = 0;
        while vm.step_with_text(&host) {
            if let Some(TextBarrier::Click { source_epoch, .. }) = vm.text().unwrap().barrier() {
                clicks = source_epoch;
            }
            receipt(&vm, &host, id, "step", &keys, clicks);
            if let Some(TextBarrier::Panel(generation)) = vm.text().unwrap().barrier() {
                assert!(!vm.step_with_text(&host));
                receipt(&vm, &host, id, "blocked", &keys, clicks);
                assert!(vm.commit_text_panel(generation));
                receipt(&vm, &host, id, "panel", &keys, clicks);
            }
            if let Some(TextBarrier::Reveal(generation)) = vm.text().unwrap().barrier() {
                assert!(!vm.step_with_text(&host));
                receipt(&vm, &host, id, "blocked", &keys, clicks);
                if let Some(key) = vm.release_text_reveal(generation, true).unwrap() {
                    host.0.insert(key);
                }
                receipt(&vm, &host, id, "reveal", &keys, clicks);
            }
            if let Some(TextBarrier::Click { generation, .. }) = vm.text().unwrap().barrier() {
                assert!(!vm.step_with_text(&host));
                receipt(&vm, &host, id, "blocked", &keys, clicks);
                assert!(vm.consume_text_click(generation));
                receipt(&vm, &host, id, "click", &keys, clicks);
            }
            assert!(vm.snapshot().executed <= 16);
        }
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
        vm.reset(0);
        receipt(&vm, &host, id, "reset", &keys, clicks);
        count += 1;
    }
    println!("HY_TEXT_ORACLE={count}");
}
