//! Direct generated explicit cross-image source resolution source-only probe.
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
use std::collections::BTreeMap;
use vm::{ResolvedScript, ScriptResolver, Stop, Vm};
struct Resolver<'a>(BTreeMap<u32, &'a [u8]>);
impl<'a> ScriptResolver<'a> for Resolver<'a> {
    fn image(&self, id: u32) -> Option<ResolvedScript<'a>> {
        self.0.get(&id).map(|&bytes| ResolvedScript {
            bytes,
            authored_digest: None,
        })
    }
}
fn decode(line: &str) -> Vec<u8> {
    let (pairs, tail) = line.as_bytes().as_chunks::<2>();
    assert!(tail.is_empty());
    pairs
        .iter()
        .map(|x| u8::from_str_radix(std::str::from_utf8(x).unwrap(), 16).unwrap())
        .collect()
}

fn variables(vm: &Vm<'_>) -> String {
    vm.string_vars()
        .iter()
        .map(|(key, value)| {
            let hex = value
                .as_bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>();
            format!("{key}:{hex}")
        })
        .collect::<Vec<_>>()
        .join(",")
}

fn receipt(vm: &Vm<'_>, id: usize, label: &str) {
    let snap = vm.snapshot();
    let values = snap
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
        Some(Stop::UnresolvedNamedCall) => "CALL_EXT_UNRESOLVED",
        Some(Stop::InvalidPc) => "INVALID_PC",
        _ => panic!("unqualified {:?}", snap.stop),
    };
    println!(
        "CROSS\t{id}\t{label}\t{}\t{}\t{values}\t{frames}\t{}\t{}\t{halt}\t{}\t{}\t{}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        u8::from(vm.has_named_call()),
        variables(vm),
        vm.image().id(),
        vm.image().checksum(),
        vm.resolve_string(1)
            .as_bytes()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<String>()
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let mut parts = line.split('\t');
        let raw = decode(parts.next().unwrap());
        let entries = parts
            .map(|p| {
                let (id, hex) = p.split_once(':').unwrap();
                (id.parse::<u32>().unwrap(), decode(hex))
            })
            .collect::<BTreeMap<_, _>>();
        let resolver = Resolver(
            entries
                .iter()
                .map(|(id, bytes)| (*id, bytes.as_slice()))
                .collect(),
        );
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        vm.bind_script_resolver(&resolver);
        loop {
            let ok = vm.step();
            receipt(&vm, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            assert!(vm.snapshot().executed <= 300);
        }
        vm.reset(0);
        receipt(&vm, id, "reset");
        count += 1;
    }
    println!("HY_CROSS_ORACLE={count}");
}
