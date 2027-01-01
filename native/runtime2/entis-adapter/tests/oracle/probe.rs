#[path = "image.rs"]
mod image;
use image::{ImageError as I, InstructionError as E, validate_image};
use std::io::{self, BufRead};
fn reason(kind: E) -> String {
    match kind {
        E::Incomplete => "指令数据不完整。".into(),
        E::UnknownOpcode(o) => format!("未知指令 0x{o:02X}"),
        E::UnknownType(t) => format!("未知数据类型 {t}。"),
        E::NewMode => "new 指令的存储模式无效。".into(),
        E::LoadMode => "load 指令的存储模式无效。".into(),
        E::CallMode => "call 指令的调用模式无效。".into(),
        E::CallArgumentCount => "call 指令的参数数量无效。".into(),
        E::EnterArgumentCount => "参数数量无效。".into(),
        E::ConstStringIndex => "conststr 索引无效。".into(),
        E::StringMarker => "字符串长度标记无效。".into(),
        E::StringTooLong => "字符串过长。".into(),
    }
}
fn main() {
    for (i, line) in io::stdin().lock().lines().enumerate() {
        let line = line.unwrap();
        let (count, hex) = line.split_once('\t').unwrap();
        let count: i64 = count.parse().unwrap();
        let bytes = (0..hex.len())
            .step_by(2)
            .map(|p| u8::from_str_radix(&hex[p..p + 2], 16).unwrap())
            .collect::<Vec<_>>();
        match validate_image(&bytes, u32::try_from(count).ok()) {
            Ok(v) => {
                assert_eq!(v.bytes(), &bytes);
                assert!(
                    v.instruction_starts()
                        .iter()
                        .all(|&address| v.is_instruction_boundary(i64::from(address)))
                );
                assert!(!v.is_instruction_boundary(bytes.len() as i64));
                println!(
                    "CSXCASE\t{i}\t{:?}\t{:?}",
                    v.instruction_starts(),
                    v.conststr_references()
                )
            }
            Err(err) => println!(
                "CSXCASE\t{i}\t{}",
                match err {
                    I::EmptyOrOversized => "image 区段为空或超过大小上限。".into(),
                    I::TooManyInstructions => "image 指令数量超过上限。".into(),
                    I::Instruction { address, kind } =>
                        format!("{}（image + 0x{address:X}）", reason(kind)),
                    I::InvalidBranch(target) => format!(
                        "分支目标不是有效指令边界（image + 0x{}）。",
                        if target < 0 {
                            format!("-{:X}", target.unsigned_abs())
                        } else {
                            format!("{target:X}")
                        }
                    ),
                    I::ConstStringOutOfRange { index, count } =>
                        format!("conststr 索引超出范围：{index}（共 {count} 项）。"),
                }
            ),
        }
    }
}
