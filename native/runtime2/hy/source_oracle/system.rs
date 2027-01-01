//! Direct generated explicit in-memory system flag source-only probe.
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
use vm::{Stop, SystemFlags, Vm};

fn bank(values: &[i32]) -> String {
    values
        .iter()
        .enumerate()
        .filter(|(_, value)| **value != 0)
        .map(|(i, value)| format!("{i}:{value}"))
        .collect::<Vec<_>>()
        .join(",")
}

fn receipt(vm: &Vm<'_>, profile: &SystemFlags, id: usize, label: &str) {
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
    let (flags, vars) = vm.slot_banks();
    let (bits, dirty) = profile.snapshot();
    let profile = (0..64)
        .filter(|i| bits & (1u64 << i) != 0)
        .map(|i| i.to_string())
        .collect::<Vec<_>>()
        .join(",");
    println!(
        "SYSTEM\t{id}\t{label}\t{}\t{}\t{values}\t{frames}\t{}\t{}\t{halt}\t{}\t{}\t{profile}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        u8::from(vm.has_named_call()),
        bank(flags),
        bank(vars),
        u8::from(dirty)
    );
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for (id, line) in corpus.lines().enumerate() {
        let (pairs, tail) = line.as_bytes().as_chunks::<2>();
        assert!(tail.is_empty());
        let raw = pairs
            .iter()
            .map(|x| u8::from_str_radix(std::str::from_utf8(x).unwrap(), 16).unwrap())
            .collect::<Vec<_>>();
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        let profile = SystemFlags::new(1 | (1u64 << 63), id % 2 == 1);
        vm.bind_system_flags(profile.clone());
        loop {
            let ok = vm.step();
            receipt(&vm, &profile, id, if ok { "step" } else { "false" });
            if !ok {
                break;
            }
            assert!(vm.snapshot().executed <= 300);
        }
        vm.reset(0);
        receipt(&vm, &profile, id, "reset");
        count += 1;
    }
    println!("HY_SYSTEM_ORACLE={count}");
}
