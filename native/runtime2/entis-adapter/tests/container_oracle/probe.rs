#[path = "container.rs"]
mod container;
#[path = "image.rs"]
mod image;
#[path = "pure_vm.rs"]
mod pure_vm;
#[path = "storage.rs"]
mod storage;
use container::{ContainerError as C, ProgramError, admit_code, admit_program};
use image::{ImageError as I, InstructionError as E};
use std::io::{self, BufRead};
use storage::{Named, ParseError, Value};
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

fn image_error(err: I) -> String {
    match err {
        I::EmptyOrOversized => "image 区段为空或超过大小上限。".into(),
        I::TooManyInstructions => "image 指令数量超过上限。".into(),
        I::Instruction { address, kind } => format!("{}（image + 0x{address:X}）", reason(kind)),
        I::InvalidBranch(target) => format!(
            "分支目标不是有效指令边界（image + 0x{}）。",
            if target < 0 {
                format!("-{:X}", target.unsigned_abs())
            } else {
                format!("{target:X}")
            }
        ),
        I::ConstStringOutOfRange { index, count } => {
            format!("conststr 索引超出范围：{index}（共 {count} 项）。")
        }
    }
}
fn diagnostic(error: C) -> String {
    match error {
        C::HeaderIncomplete => "CSX 文件头不完整。".into(),
        C::FileTooLarge => "CSX 文件超过读取上限 (536870912 bytes)。".into(),
        C::Magic => "文件头不是 Entis 格式。".into(),
        C::Identity => "CSX 文件标识不匹配。".into(),
        C::Marker => "文件不是 Cotopha Image。".into(),
        C::DeclaredLength => "CSX 声明的内容长度无效。".into(),
        C::SectionHeader => "CSX section 头不完整。".into(),
        C::SectionReserved => "CSX section 保留字段不为零。".into(),
        C::SectionRange(name) => format!("CSX section 超出声明范围：{name}"),
        C::DuplicateFunction => "CSX 包含多个 function section。".into(),
        C::MissingFunction => "CSX 缺少 function section。".into(),
        C::AddressTableIncomplete => "CSX 函数地址表不完整。".into(),
        C::AddressCount => "CSX 函数地址数量无效。".into(),
        C::MissingFunctionCount => "CSX 函数表缺少函数数量。".into(),
        C::FunctionCount => "CSX 函数数量超出上限。".into(),
        C::FunctionIncomplete => "CSX 函数表不完整。".into(),
        C::FunctionReferenceIncomplete => "CSX 常量字符串引用不完整。".into(),
        C::FunctionNameLength => "CSX 函数名长度无效。".into(),
        C::FunctionNameEmpty => "CSX 函数名不是有效 UTF-16。".into(),
        C::OutsideQualifiedUtf16 => panic!("unqualified malformed UTF-16 in corpus"),
        C::MissingImage => "CSX 缺少 image 区段。".into(),
        C::ImageLength => "CSX image 区段为空或超过 67108864 bytes。".into(),
        C::ConststrLength => "CSX conststr 区段为空、不完整或超过大小上限。".into(),
        C::ConststrCount => "conststr 字符串数量无效。".into(),
        C::ConststrEntryLength(i) => format!("conststr[{i}] 长度不完整。"),
        C::ConststrEntryTooLong(i) => format!("conststr[{i}] 字符串过长。"),
        C::ConststrEntryData(i) => format!("conststr[{i}] 字符串数据不完整。"),
        C::ConststrEntryDwords(i) => format!("conststr[{i}] DWORD 数组不完整。"),
        C::ConststrTail => "conststr 区段包含无法识别的尾随数据。".into(),
        C::Image(err) => format!("CSX image 验证失败：{}", image_error(err)),
        C::FunctionBoundary { name, address } => {
            format!("函数入口不是有效指令边界：{name} @ 0x{address:X}")
        }
        C::PrologueBoundary(address) => format!("初始化入口不是有效指令边界：0x{address:X}"),
    }
}

fn parse_error(e: ParseError) -> String {
    match e {
        ParseError::GlobalCountMissing => "CSX global 区段缺少变量数量。".into(),
        ParseError::GlobalCountLimit => "CSX global 变量数量超出上限。".into(),
        ParseError::DataCountMissing => "CSX data 区段缺少变量数量。".into(),
        ParseError::DataCountLimit => "CSX data 变量数量超出上限。".into(),
        ParseError::StringLengthMissing => "CSX 字符串长度不完整。".into(),
        ParseError::StringReferenceMissing => "CSX 常量字符串索引不完整。".into(),
        ParseError::StringRange => "CSX 字符串超出范围。".into(),
        ParseError::DataLengthMissing => "CSX data 变量长度不完整。".into(),
        ParseError::ObjectTypeMissing => "CSX 对象类型头不完整。".into(),
        ParseError::ArrayLengthMissing => "CSX 数组长度不完整。".into(),
        ParseError::IntegerMissing => "CSX 整数值不完整。".into(),
        ParseError::RealMissing => "CSX 实数值不完整。".into(),
        ParseError::UnknownType(t) => format!("CSX 未知变量类型: {t}"),
        _ => panic!("unqualified descriptor in oracle corpus"),
    }
}
fn ordered(entries: &[Named<Value>]) -> String {
    format!(
        "[{}]",
        entries
            .iter()
            .map(|e| format!("[{:?},{}]", e.name, receipt(&e.value)))
            .collect::<Vec<_>>()
            .join(",")
    )
}
fn ordered_fields(fields: &storage::Fields) -> String {
    for entry in fields.entries() {
        assert!(std::ptr::eq(fields.get(&entry.name).unwrap(), &entry.value));
    }
    ordered(fields.entries())
}
fn receipt(value: &Value) -> String {
    match value {
        Value::Integer(v) => format!("[\"int\",{v}]"),
        Value::Real(v) => format!(
            "[\"real\",\"{}\"]",
            v.to_le_bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        ),
        Value::String(v) => format!("[\"str\",{v:?}]"),
        Value::Array(v) => format!(
            "[\"array\",[{}]]",
            v.iter().map(receipt).collect::<Vec<_>>().join(",")
        ),
        Value::Null => "[\"null\"]".into(),
        Value::Hash(v) | Value::Group(v) => format!("[\"dict\",{}]", ordered_fields(v)),
        Value::Object(v) => format!("[\"object\",{:?},{}]", v.class, ordered_fields(&v.fields)),
    }
}
fn storage_case(i: usize, bytes: &[u8]) {
    match admit_program(bytes) {
        Ok(a) => {
            let g = &a.storage.globals;
            let d = &a.storage.data;
            // Ordered slot and exact-name lookup, no copied value.
            let names = |entries: &[Named<Value>]| {
                let mut out = Vec::new();
                for e in entries {
                    if !out.contains(&e.name) {
                        out.push(e.name.clone());
                    }
                }
                out
            };
            let lookups = |names: Vec<String>, slots: &storage::Slots| {
                format!(
                    "[{}]",
                    names
                        .into_iter()
                        .map(|n| format!("[{n:?},{}]", receipt(slots.get(&n).unwrap())))
                        .collect::<Vec<_>>()
                        .join(",")
                )
            };
            let _ = (
                a.descriptors.globals(),
                a.descriptors.data(),
                a.code.image().bytes(),
            );
            println!(
                "STORAGECASE\t{i}\t[{},{},{},{}]",
                ordered(g.entries()),
                ordered(d.entries()),
                lookups(names(g.entries()), g),
                lookups(names(d.entries()), d)
            );
        }
        Err(ProgramError::Code(e)) => println!("STORAGECASE\t{i}\t{}", diagnostic(e)),
        Err(ProgramError::StorageDescriptor(e)) => println!("STORAGECASE\t{i}\t{}", parse_error(e)),
        Err(ProgramError::StorageInitialization(e)) => {
            panic!("unqualified initializer in corpus: {e:?}")
        }
    }
}

fn vm_error(error: pure_vm::Error) -> String {
    use pure_vm::{Error as E, Lane};
    match error {
        E::IpRange(ip) => format!("指令指针超出范围: 0x{ip:X}"),
        E::IpBoundary(ip) => format!("指令指针不在已验证的指令边界：0x{ip:X}"),
        E::StoreStackUnderflow { actual } => format!("store 指令栈元素不足（需要至少2个，实际 {actual}）"),
        E::LocalFrameMissing => "无法读取栈变量，栈帧为空。".into(),
        E::LocalIndex(i) => format!("局部变量索引超出范围：{i}"),
        E::CallDepthLimit => "调用深度超过上限 (1000)。".into(),
        E::BlockLimit => "函数作用域或局部变量数量超过上限。".into(),
        E::CallStackUnderflow { name, required, actual } => format!("call {name} 指令求值栈不足（需要 {required}，实际 {actual}）。"),
        E::StoreIndexLimit => "store 数组/字段索引超过上限。".into(),
        E::StackLimit => "求值栈超过上限 (65536)。".into(),
        E::StackUnderflow {
            operation,
            required,
            actual,
        } => format!("{operation} 指令求值栈不足（需要 {required}，实际 {actual}）。"),
        E::StorageIndex { lane, index } => format!(
            "{}变量索引超出范围：{index}",
            match lane {
                Lane::Global => "全局",
                Lane::Data => "数据",
            }
        ),
        E::InvalidTarget { operation, target } => {
            format!("{operation} 目标不是有效指令边界：0x{target:X}")
        }
        _ => panic!("unqualified execution in corpus: {error:?}"),
    }
}
fn item_receipt(vm: &pure_vm::PureVm, item:&pure_vm::Item) -> String {
    use pure_vm::{Item,Lane};
    match item {
        Item::Value(v)=>receipt(v),
        Item::Ref{lane,name}=>format!("[\"ref\",\"{}\",{name:?},{}]",match lane{Lane::Global=>"global",Lane::Data=>"data"},receipt(&vm.resolve(item).unwrap())),
        Item::LocalRef(r)=>format!("[\"localref\",{},{:?},{}]",r.id(),r.name(),receipt(&vm.resolve(item).unwrap())),
    }
}
fn items(vm:&pure_vm::PureVm, items:&[pure_vm::Item])->String {
    items.iter().map(|v|item_receipt(vm,v)).collect::<Vec<_>>().join(",")
}
fn execution_case(i: usize, bytes: &[u8]) {
    use pure_vm::{Lane, PureVm, Step};
    let mut vm = PureVm::new(admit_program(bytes).unwrap(), 0);
    let mut steps = Vec::new();
    for _ in 0..16 {
        let result = vm.step();
        let (status, error) = match result {
            Ok(Step::Running) => ("running", String::new()),
            Ok(Step::Halted) => ("halted", String::new()),
            Err(e) => ("error", vm_error(e)),
        };
        let stack = items(&vm,vm.stack());
        let pending = items(&vm,vm.pending_args());
        let frames = vm.frames().iter().map(|frame| {
            let locals = frame.locals().iter().map(|(n,v)| format!("[{n:?},{}]",item_receipt(&vm,v))).collect::<Vec<_>>().join(",");
            format!("[{},{:?},{},{:?},{:?},[{locals}]]",frame.id,frame.name,frame.return_ip,frame.local_order,frame.block_locals)
        }).collect::<Vec<_>>().join(",");
        let returned = vm.returned().map(receipt).unwrap_or("null".into());
        steps.push(format!(
            "[{status:?},{},{},[{stack}],{returned},{error:?},{},{},[{frames}],{},[{pending}]]",
            vm.ip(),vm.executed(),ordered_fields(vm.names(Lane::Global)),
            ordered_fields(vm.names(Lane::Data)),vm.pending_return_ip()
        ));
        if status != "running" {
            break;
        }
    }
    println!("EXECUTIONCASE\t{i}\t[{}]", steps.join(","));
}
fn main() {
    let storage_mode = std::env::args().any(|arg| arg == "--storage");
    let execution_mode = std::env::args().any(|arg| arg == "--execution");
    for (i, line) in io::stdin().lock().lines().enumerate() {
        let hex = line.unwrap();
        let bytes = (0..hex.len())
            .step_by(2)
            .map(|p| u8::from_str_radix(&hex[p..p + 2], 16).unwrap())
            .collect::<Vec<_>>();
        if execution_mode {
            execution_case(i, &bytes);
            continue;
        }
        if storage_mode {
            storage_case(i, &bytes);
            continue;
        }
        match admit_code(&bytes) {
            Ok(a) => {
                assert!(!a.has_unadmitted_storage());
                assert_eq!(a.declared_size() + 64 + a.trailing_bytes(), bytes.len());
                for n in 0..a.sections().len() {
                    assert_eq!(a.section_bytes(n), Some(&bytes[a.sections()[n].range()]));
                }
                assert!(
                    a.image()
                        .instruction_starts()
                        .iter()
                        .all(|&x| a.image().is_instruction_boundary(i64::from(x)))
                );
                assert!(!a.image().bytes().is_empty());
                let _ = a.image().conststr_references();
                let s = a
                    .sections()
                    .iter()
                    .map(|s| (s.name(), s.range().start, s.range().len()))
                    .collect::<Vec<_>>();
                let f = a
                    .functions()
                    .iter()
                    .map(|f| (&f.name, f.address))
                    .collect::<Vec<_>>();
                println!(
                    "CONTAINERCASE\t{i}\t{:?}\t{:?}\t{:?}\t{:?}\t{:?}\t{:?}",
                    s,
                    f,
                    a.prologues(),
                    a.epilogues_unvalidated(),
                    a.const_strings(),
                    a.image().instruction_starts()
                );
            }
            Err(e) => println!("CONTAINERCASE\t{i}\t{}", diagnostic(e)),
        }
    }
}
