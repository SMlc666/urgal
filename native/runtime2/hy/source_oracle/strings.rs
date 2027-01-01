//! Direct generated CP932 string and dynamic same-image call source-only probe.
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
use vm::{Stop, Vm};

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
        "STRINGS\t{id}\t{label}\t{}\t{}\t{values}\t{frames}\t{}\t{}\t{halt}\t{}",
        snap.executed,
        snap.pc,
        snap.ret_reg,
        u8::from(vm.has_named_call()),
        variables(vm)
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
    println!("HY_STRINGS_ORACLE={count}");
}
