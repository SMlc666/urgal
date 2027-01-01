//! Generated-fixture executable for direct comparison to unchanged legacy VM.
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
use vm::{Stop, Vm};

fn parse_date(parts: &[&str]) -> Option<Date> {
    Date::new(
        parts[0].parse().unwrap(),
        parts[1].parse().unwrap(),
        parts[2].parse().unwrap(),
        parts[3].parse().unwrap(),
    )
}
fn receipt(vm: &Vm<'_>) -> String {
    let (date, remainder, _) = vm.calendar().unwrap().snapshot();
    let (m, d, h, min) = date.parts();
    format!("{m},{d},{h},{min},{remainder}")
}
fn main() {
    let corpus = std::fs::read_to_string(std::env::args().nth(1).expect("fixture path")).unwrap();
    let mut count = 0;
    for line in corpus.lines() {
        let fields: Vec<_> = line.split('\t').collect();
        let (hex, tail) = fields[0].as_bytes().as_chunks::<2>();
        assert!(tail.is_empty());
        let raw: Vec<_> = hex
            .iter()
            .map(|c| u8::from_str_radix(std::str::from_utf8(c).unwrap(), 16).unwrap())
            .collect();
        let calendar = Calendar::new(
            parse_date(&fields[1..5]).unwrap(),
            fields[5].parse().unwrap(),
            parse_date(&fields[6..10]),
        )
        .unwrap();
        let mut vm = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), calendar);
        while vm.step() {
            let snap = vm.snapshot();
            let stack = snap
                .stack
                .iter()
                .map(i64::to_string)
                .collect::<Vec<_>>()
                .join(",");
            println!(
                "CALENDAR\t{count}\t{}\t{}\t{}\t{stack}\t{}",
                snap.executed,
                snap.pc,
                receipt(&vm),
                u8::from(snap.stop.is_some())
            );
            assert!(snap.executed <= 513);
        }
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
        vm.reset(0);
        println!("RESET\t{count}\t{}", receipt(&vm));
        count += 1;
    }
    println!("HY_CALENDAR_ORACLE={count}");
}
