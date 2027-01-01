//! Generated choice state and actual source input outcome probe.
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

fn receipt(vm: &Vm<'_>, id: usize, label: &str, consumed: &str) {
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
    let choice = vm.choice_wait().map_or_else(String::new, |wait| {
        let operands = wait
            .operands
            .iter()
            .map(i64::to_string)
            .collect::<Vec<_>>()
            .join(",");
        let labels = wait
            .labels
            .iter()
            .map(|s| {
                s.as_bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect::<String>()
            })
            .collect::<Vec<_>>()
            .join(",");
        let navigation = (-2..=5)
            .flat_map(|current| {
                (-1..=1).map(move |direction| wait.next_choice(current, direction).to_string())
            })
            .collect::<Vec<_>>()
            .join(",");
        format!(
            "{}:{}:{}:{}:{operands}:{labels}:{navigation}",
            wait.epoch,
            wait.script_id,
            wait.site,
            wait.enabled_mask()
        )
    });
    println!(
        "CHOICE\t{id}\t{label}\t{}\t{}\t{stack}\t{frames}\t{}\t{halt}\t{choice}\t{consumed}",
        snap.executed, snap.pc, snap.ret_reg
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
        let mut consumed = String::new();
        loop {
            let ok = vm.step();
            receipt(&vm, id, if ok { "step" } else { "false" }, &consumed);
            if !ok {
                break;
            }
            if vm.choice_wait().is_some() {
                assert!(!vm.step());
                receipt(&vm, id, "blocked", &consumed);
                let epoch = vm.choice_wait().unwrap().epoch;
                for candidate in [-1, 4, 1, 2, 3] {
                    if !vm.choice_wait().unwrap().enabled(candidate) {
                        assert!(!vm.consume_choice(epoch, candidate));
                        receipt(&vm, id, "invalid", &consumed);
                    }
                }
                let selected = (0..4)
                    .map(|offset| ((id + offset) % 4) as i64)
                    .find(|&candidate| vm.choice_wait().unwrap().enabled(candidate))
                    .unwrap();
                assert!(vm.consume_choice(epoch, selected));
                consumed = format!("{epoch}:{selected}");
                receipt(&vm, id, "consume", &consumed);
                assert!(!vm.consume_choice(epoch, selected));
                receipt(&vm, id, "duplicate", &consumed);
            }
            assert!(vm.snapshot().executed <= 300);
        }
        vm.reset(0);
        receipt(&vm, id, "reset", &consumed);
        count += 1;
    }
    println!("HY_CHOICE_ORACLE={count}");
}
