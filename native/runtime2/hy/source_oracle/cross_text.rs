//! Direct generated cross-image TEXT state comparison probe.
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
use std::collections::{BTreeMap, BTreeSet};
use text::{ReadKey, TextBarrier, TextHost, TextSession};
use vm::{ResolvedScript, ScriptResolver, Stop, Vm};

struct Resolver<'a>(BTreeMap<u32, (&'a [u8], [u8; 32])>);
impl<'a> ScriptResolver<'a> for Resolver<'a> {
    fn image(&self, id: u32) -> Option<ResolvedScript<'a>> {
        self.0.get(&id).map(|&(bytes, digest)| ResolvedScript {
            bytes,
            authored_digest: Some(digest),
        })
    }
}
fn key(digest: [u8; 32], id: u32, index: u32) -> ReadKey {
    let mut k = [0; 36];
    k[..32].copy_from_slice(&digest);
    k[32..].copy_from_slice(&((id << 16) | index).to_le_bytes());
    k
}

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
fn receipt(vm: &Vm<'_>, host: &Host, id: usize, label: &str, keys: &[ReadKey], clicks: u64) {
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
    let marks = keys
        .iter()
        .map(|key| u8::from(host.has_read(key)).to_string())
        .collect::<Vec<_>>()
        .join(",");
    let digest = text
        .image_digest()
        .map(|d| d.iter().map(|n| format!("{n:02x}")).collect::<String>())
        .unwrap_or_default();
    println!(
        "CROSS_TEXT\t{id}\t{label}\t{}\t{}\t{stack}\t{m},{d},{h},{min},{ms}\t{phase}\t{},{},{},{},{clicks}\t{message}\t{}\t{}\t{}\t{digest}\t{marks}",
        snap.executed,
        snap.pc,
        u8::from(text.visible()),
        u8::from(text.was_read()),
        text.speed(),
        u8::from(text.dispatch_override()),
        u8::from(snap.stop.is_some()),
        vm.image().id(),
        vm.image().checksum()
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let v: Vec<_> = line.split('\t').collect();
        let raw = decode(v[0]);
        let digest: [u8; 32] = decode(v[1]).try_into().unwrap();
        let entries = v[6..]
            .iter()
            .map(|entry| {
                let fields = entry.split(':').collect::<Vec<_>>();
                (
                    fields[0].parse::<u32>().unwrap(),
                    (decode(fields[2]), decode(fields[1]).try_into().unwrap()),
                )
            })
            .collect::<Vec<(u32, (Vec<u8>, [u8; 32]))>>();
        let resolver = Resolver(
            entries
                .iter()
                .map(|(id, (bytes, digest))| (*id, (bytes.as_slice(), *digest)))
                .collect(),
        );
        let mut keys = vec![key(digest, 1000, 1), key(digest, 1000, 2)];
        for (_, (raw, digest)) in &entries {
            let image = ScriptImage::parse(raw).unwrap();
            keys.extend([key(*digest, image.id(), 1), key(*digest, image.id(), 2)]);
        }
        let mut host = Host(BTreeSet::new());
        let seed = v[5].parse::<u64>().unwrap();
        for (j, k) in keys.iter().enumerate() {
            if seed & (1 << j) != 0 {
                host.0.insert(*k);
            }
        }
        let cal = Calendar::new(Date::new(11, 1, 23, 59).unwrap(), 59999, None).unwrap();
        let mut vm = Vm::with_text(
            ScriptImage::parse(&raw).unwrap(),
            cal,
            TextSession::new((v[2] == "1").then_some(digest), v[3] == "1", v[4] == "1"),
        );
        vm.bind_script_resolver(&resolver);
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
            assert!(vm.snapshot().executed <= 100);
        }
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
        vm.reset(0);
        receipt(&vm, &host, id, "reset", &keys, clicks);
        count += 1;
    }
    println!("HY_CROSS_TEXT_ORACLE={count}");
}
