#[path = "opacity_reference.rs"]
mod opacity_reference;
#[path = "host_scene.rs"]
mod host_scene;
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
// Rust Debug escapes codepoints as \u{...}; JSON receipt strings need
// standard JSON escapes for source control-character formatting cases.
fn json_string(s:&str)->String{
    let mut out=String::from("\"");
    for c in s.chars(){
        match c {
            '\"'=>out.push_str("\\\""),
            '\\'=>out.push_str("\\\\"),
            c if c<='\u{1f}'=>out.push_str(&format!("\\u{:04x}",c as u32)),
            c=>out.push(c)
        }
    }
    out.push('\"');out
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
        Value::String(v) if v.chars().any(|c| c<'\u{20}'||matches!(c,'\u{85}'|'\u{2028}'|'\u{2029}')) => format!("[\"str_hex\",\"{}\"]",v.as_bytes().iter().map(|b|format!("{b:02x}")).collect::<String>()),
        Value::String(v) => format!("[\"str\",{}]",json_string(v)),
        Value::Array(v) => format!(
            "[\"array\",[{}]]",
            v.iter().map(receipt).collect::<Vec<_>>().join(",")
        ),
        Value::HostObject(object)=>format!("[\"host_{}\",{}]",object.class().to_ascii_lowercase(),object.id()),
        Value::RuntimeArray(_) | Value::RuntimeHash(_) | Value::RuntimeObject(_) => panic!("live compound in admission-only receipt"),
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
        E::NewLocalFrameMissing(name) => format!("在全局作用域尝试创建本地变量 {name}"),
        E::TryScope => "CSX 异常作用域无效或超过上限。".into(),
        E::CatchInvalid => "CSX catch 参数或作用域无效。".into(),
        E::InvalidExceptionTarget(target) => format!("异常处理目标不是有效指令边界：0x{target:X}"),
        E::ThrowForm {name,argc} => format!("不支持的 CSX throw 形式: {name} ({argc})"),
        E::ThrowCorruptStack => "CSX throw 损坏了调用方求值栈。".into(),
        E::UnhandledException {code,message} => format!("未捕获的 CSX 异常 {code}: {message}"),
        E::ConstructorFailure{class,cause,possible_effects}=>format!("创建 {class} 失败：{}{}", vm_error(*cause),if possible_effects {"（构造函数可能已产生副作用）"} else {""}),
        E::SyncDepthLimit => "同步调用嵌套深度超过上限 (32)。".into(),
        E::SyncTimeout{budget,ip}=>format!("同步调用超过步数上限 ({budget}，含嵌套调用) @ 0x{ip:X}"),
        E::SyncBudget=>"同步调用预算无效（允许 1..10000000 步）。".into(),
        E::SyncArguments=>"同步调用参数超过上限 (4096)。".into(),
        E::EntryArguments=>"脚本入口实参数超过上限 (4096)。".into(),
        E::FunctionMissing(name)=>format!("函数不存在: {name}"),
        E::ObjectFieldLimit => "对象成员数量超过上限 (65536)。".into(),
        E::MemberReceiverMissing(name)=>format!("Member call 缺少 receiver 参数: {name}"),
        E::MemberMissing{class,name}=>format!("脚本类 {class} 缺少方法 {name}"),
        E::LocalLimit => "函数局部变量数量超过上限 (65536)。".into(),
        E::LocalFrameMissing => "无法读取栈变量，栈帧为空。".into(),
        E::LocalIndex(i) => format!("局部变量索引超出范围：{i}"),
        E::CallDepthLimit => "调用深度超过上限 (1000)。".into(),
        E::BlockLimit => "函数作用域或局部变量数量超过上限。".into(),
        E::CallStackUnderflow { name, required, actual } => format!("call {name} 指令求值栈不足（需要 {required}，实际 {actual}）。"),
        E::StringMethodWriteLimit(name)=>format!("{name} 数组/字段索引超过上限。"),
        E::IntegerMethodWriteLimit(name)=>format!("{name} 数组/字段索引超过上限。"),
        E::IntegerShiftArguments(name)=>format!("{name} 需要一个移位实参。"),
        E::IntegerBitRange{method,bit}=>format!("{method} 位索引超出范围：{bit}"),
        E::NullMemberMissing(name)=>format!("未知 receiver 类型 (<null>) 调用方法 {name}"),
        E::StringFunctionMissing(name)=>format!("未找到函数: {name}"),
        E::ArrayMethodLimit => "数组长度超过上限 (65536)。".into(),
        E::ArrayConcatLimit => "数组拼接结果超过上限 (65536)。".into(),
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
fn key_receipt(key:&storage::HashKey)->String{
    receipt(&key.value())
}
fn same_owner(a:&Value,b:&Value)->bool{
    match(a,b){
        (Value::RuntimeArray(a),Value::RuntimeArray(b))=>a.same_owner(b),
        (Value::RuntimeHash(a),Value::RuntimeHash(b))=>a.same_owner(b),
        (Value::RuntimeObject(a),Value::RuntimeObject(b))=>a.same_owner(b),
        _=>false
    }
}
fn exec_value(value:&Value, arrays:&mut Vec<Value>)->String {
    if matches!(value,Value::RuntimeArray(_)|Value::RuntimeHash(_)|Value::RuntimeObject(_)){
        let id=if let Some(i)=arrays.iter().position(|a|same_owner(a,value)){i+1}else{arrays.push(value.clone());arrays.len()};
        match value {
            Value::RuntimeArray(array)=>{
                let values=array.snapshot().iter().map(|v|exec_value(v,arrays)).collect::<Vec<_>>().join(",");
                format!("[\"array_live\",{id},[{values}]]")
            }
            Value::RuntimeHash(hash)=>{
                let values=hash.snapshot().iter().map(|(k,v)|format!("[{},{}]",key_receipt(k),exec_value(v,arrays))).collect::<Vec<_>>().join(",");
                format!("[\"hash_live\",{id},[{values}]]")
            }
            Value::RuntimeObject(object)=>{
                let (names,fields)=object.snapshot();
                let values=fields.iter().map(|e|format!("[{:?},{}]",e.name,exec_value(&e.value,arrays))).collect::<Vec<_>>().join(",");
                format!("[\"object_live\",{id},{:?},{names:?},[{values}]]",object.class())
            }
            _=>unreachable!()
        }
    } else {receipt(value)}
}
fn exec_names(fields:&storage::Fields,arrays:&mut Vec<Value>)->String {
    format!("[{}]",fields.entries().iter().map(|e|format!("[{:?},{}]",e.name,exec_value(&e.value,arrays))).collect::<Vec<_>>().join(","))
}
fn runtime_slots(slots:&[Named<Value>], arrays:&mut Vec<Value>)->String {
    format!("[{}]",slots.iter().map(|e|format!("[{:?},{}]",e.name,exec_value(&e.value,arrays))).collect::<Vec<_>>().join(","))
}
fn runtime_storage(i:usize,bytes:&[u8]) {
    use pure_vm::{PureVm,PureLoad,Lane,Error};
    use storage::InitScope;
    let (vm,ok,error)=match PureVm::load_pure(bytes).unwrap(){
        PureLoad::Ready(vm)=>(vm,true,String::new()),
        PureLoad::Failed{vm,error}=>{
            let prefix=match error.scope {
                InitScope::Global(n)=>format!("全局变量 {n}"),
                InitScope::Data(n)=>format!("数据变量 {n}"),
                InitScope::Group{name,tag}=>format!("数据组 {name}.{tag}"),
            };
            let Error::ConstructorFailure{cause,possible_effects,..}=error.cause else {panic!("unqualified runtime storage: {:?}",error.cause)};
            (vm,false,format!("{prefix} 对象创建失败：{}{}",vm_error(*cause),if possible_effects {"（构造函数可能已产生副作用）"} else {""}))
        }
    };
    let mut arrays=Vec::new();
    println!("RUNTIME_STORAGECASE\t{i}\t[{ok},{error:?},{},{},{},{},{},{}]",vm.ip(),vm.executed(),runtime_slots(vm.slots(Lane::Global),&mut arrays),runtime_slots(vm.slots(Lane::Data),&mut arrays),exec_names(vm.names(Lane::Global),&mut arrays),exec_names(vm.names(Lane::Data),&mut arrays));
}
fn item_receipt(vm: &pure_vm::PureVm, item:&pure_vm::Item, arrays:&mut Vec<Value>) -> String {
    use pure_vm::{Item,Lane};
    match item {
        Item::Value(v)=>exec_value(v,arrays),
        Item::Ref{lane,name}=>format!("[\"ref\",\"{}\",{name:?},{}]",match lane{Lane::Global=>"global",Lane::Data=>"data"},exec_value(&vm.resolve(item).unwrap(),arrays)),
        Item::LocalRef(r)=>format!("[\"localref\",{},{:?},{}]",r.id(),r.name(),exec_value(&vm.resolve(item).unwrap(),arrays)),
        Item::NullRef(key)=>format!("[\"nullref\",{},{}]",key_receipt(key),receipt(&Value::Null)),
        Item::ObjectRef{owner,key}=>format!("[\"objectref\",{},{},{}]",exec_value(&Value::RuntimeObject(owner.clone()),arrays),key_receipt(key),exec_value(&vm.resolve(item).unwrap(),arrays)),
        Item::HashRef{owner,key}=>format!("[\"hashref\",{},{},{}]",exec_value(&Value::RuntimeHash(owner.clone()),arrays),key_receipt(key),exec_value(&vm.resolve(item).unwrap(),arrays)),
        Item::ArrayRef{owner,index,key}=>{let raw=if matches!(key,storage::HashKey::Integer(_)){index.to_string()}else{key_receipt(key)};format!("[\"arrayref\",{},{raw},{}]",exec_value(&Value::RuntimeArray(owner.clone()),arrays),exec_value(&vm.resolve(item).unwrap(),arrays))},
    }
}
fn items(vm:&pure_vm::PureVm, items:&[pure_vm::Item],arrays:&mut Vec<Value>)->String {
    items.iter().map(|v|item_receipt(vm,v,arrays)).collect::<Vec<_>>().join(",")
}
fn startup_state(vm:&pure_vm::PureVm,arrays:&mut Vec<Value>)->String {
    use pure_vm::Lane;
    let frames=vm.frames().iter().map(|frame|{
        let locals=frame.locals().iter().map(|(n,v)|format!("[{n:?},{}]",item_receipt(vm,v,arrays))).collect::<Vec<_>>().join(",");
        format!("[{},{:?},{},{:?},[{locals}]]",frame.id,frame.name,frame.return_ip,frame.local_order)
    }).collect::<Vec<_>>().join(",");
    let stack=items(vm,vm.stack(),arrays);
    let pending=items(vm,vm.pending_args(),arrays);
    let returned=vm.returned().filter(|v|!matches!(v,Value::Null)).map(|v|exec_value(v,arrays)).unwrap_or("null".into());
    format!("[{},{},[{stack}],{returned},{:?},[{frames}],[{pending}],{},{},{}]",vm.ip(),vm.executed(),vm.completed_entry_name(),vm.pending_return_ip(),exec_names(vm.names(Lane::Global),arrays),exec_names(vm.names(Lane::Data),arrays))
}
fn startup_steps(vm:&mut pure_vm::PureVm,receipts:&mut Vec<String>,arrays:&mut Vec<Value>,limit:usize){
    use pure_vm::Step;
    for _ in 0..limit {
        if vm.returned().is_some(){break;}
        let (status,error)=match vm.step(){Ok(Step::Running)=>("running",String::new()),Ok(Step::Halted)=>("halted",String::new()),Err(e)=>("error",vm_error(e))};
        receipts.push(format!("[\"step\",{status:?},{error:?},{}]",startup_state(vm,arrays)));
        if status=="error"{break;}
    }
}
fn startup_entry(vm:&mut pure_vm::PureVm,receipts:&mut Vec<String>,arrays:&mut Vec<Value>,label:&str,name:&str,args:Vec<Value>)->bool{
    let (ok,error)=match vm.start_entry(name,args){Ok(())=>(true,String::new()),Err(e)=>(false,vm_error(e))};
    receipts.push(format!("[{label:?},{ok},{error:?},{}]",startup_state(vm,arrays)));ok
}
fn startup_case(i:usize,bytes:&[u8]){
    use pure_vm::{PureVm,PureLoad};
    let PureLoad::Ready(mut vm)=PureVm::load_pure(bytes).unwrap() else{panic!("expected pure startup load")};
    let mut arrays=Vec::new();let mut receipts=vec![format!("[\"load\",{}]",startup_state(&vm,&mut arrays))];
    let (ok,executed,error)=match vm.execute_prologues(){Ok(n)=>(true,n,String::new()),Err(e)=>(false,e.executed,format!("初始化 prologue 失败 @ 0x{:X}: {}",e.address,vm_error(e.failure.cause)))};
    receipts.push(format!("[\"pro\",{ok},{executed},{error:?},{}]",startup_state(&vm,&mut arrays)));
    if ok&&startup_entry(&mut vm,&mut receipts,&mut arrays,"main","MAIN",vec![Value::Integer(4)]){
        startup_steps(&mut vm,&mut receipts,&mut arrays,2);
        startup_entry(&mut vm,&mut receipts,&mut arrays,"missing","Missing",vec![]);
        let (ok,value,steps,effects,error,ip)=match vm.call_function_sync("Warm",vec![Value::Integer(3)],6){Ok(r)=>(true,exec_value(&r.result,&mut arrays),r.steps,r.possible_effects,String::new(),-1),Err(e)=>(false,"null".into(),e.steps,e.possible_effects,vm_error(e.cause),e.ip.unwrap_or(-1))};
        receipts.push(format!("[\"sync\",{ok},{value},{steps},{effects},{error:?},{ip},{}]",startup_state(&vm,&mut arrays)));
        startup_steps(&mut vm,&mut receipts,&mut arrays,8);
        if startup_entry(&mut vm,&mut receipts,&mut arrays,"restart","MAIN",vec![Value::Integer(4)]) {
            startup_steps(&mut vm,&mut receipts,&mut arrays,1);
            if startup_entry(&mut vm,&mut receipts,&mut arrays,"replay","Replay",vec![Value::Integer(9)]) {startup_steps(&mut vm,&mut receipts,&mut arrays,8);}
        }
    }
    println!("STARTUPCASE\t{i}\t[{}]",receipts.join(","));
}
fn execution_case(i: usize, bytes: &[u8], window: bool, scene: bool, geometry:bool) {
    use pure_vm::{Lane, PureLoad, PureVm, Step, WindowUpdates};
    let seen=std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let redraws=std::rc::Rc::new(std::cell::RefCell::new(Vec::<host_scene::WindowRedrawRequest>::new()));
    let mut vm = if scene {
        let sink=redraws.clone();
        let PureLoad::Ready(vm)=PureVm::load_with_host_scene(bytes,host_scene::HostScene::new(move |req|sink.borrow_mut().push(req)),Some(WindowUpdates::new(|_|{}))).unwrap() else{panic!("scene load")};
        vm
    } else if window {
        let sink=seen.clone();
        let PureLoad::Ready(vm)=PureVm::load_with_window_updates(bytes,WindowUpdates::new(move |req|sink.borrow_mut().push(req.revision))).unwrap() else {panic!("window load")};
        vm
    } else {
        PureVm::new(admit_program(bytes).unwrap(), 0)
    };
    let mut steps = Vec::new();
    let mut arrays=Vec::new();
    let mut geometry_seen=std::collections::BTreeMap::<u64,i64>::new();
    for step in 0..if geometry {128} else if scene {64} else {16} {
        if window && ((i%3==1&&step==0)||(i%3==2&&step==2)) {vm.window_updates_mut().unwrap().shutdown();}
        let result = vm.step();
        let (status, error) = match result {
            Ok(Step::Running) => ("running", String::new()),
            Ok(Step::Halted) => ("halted", String::new()),
            Err(e) => ("error", vm_error(e)),
        };
        let frames = vm.frames().iter().map(|frame| {
            let locals = frame.locals().iter().map(|(n,v)| format!("[{n:?},{}]",item_receipt(&vm,v,&mut arrays))).collect::<Vec<_>>().join(",");
            let handlers=frame.exception_handlers.iter().map(|h|format!("[{},{},{},{}]",h.target,h.depth,h.locals,h.stack)).collect::<Vec<_>>().join(",");
            let pending=frame.pending_catch.as_ref().map(|p|format!("[{},{}]",p.code,receipt(&Value::String(p.message.clone())))).unwrap_or("null".into());
            let this_state=frame.this_obj.as_ref().map(|o|exec_value(&Value::RuntimeObject(o.clone()),&mut arrays)).unwrap_or("null".into());
            format!("[{},{:?},{},{:?},{:?},[{locals}],{:?},{},[{handlers}],{pending},{this_state}]",frame.id,frame.name,frame.return_ip,frame.local_order,frame.block_locals,frame.last_new_var_name,frame.last_new_stack_size)
        }).collect::<Vec<_>>().join(",");
        let stack = items(&vm,vm.stack(),&mut arrays);
        let pending = items(&vm,vm.pending_args(),&mut arrays);
        let returned = vm.returned().map(|v|exec_value(v,&mut arrays)).unwrap_or("null".into());
        let host=if scene {
            let graph=vm.host_scene().unwrap();
            let windows=graph.windows();
            let sprites=graph.sprites();
            let log=redraws.borrow();
            for w in &windows {
                let revisions=log.iter().filter(|r|r.window==w.id).map(|r|r.revision).collect::<Vec<_>>();
                assert_eq!(revisions,(1..=w.revision).collect::<Vec<_>>());
            }
            let windows=windows.iter().map(|w|format!("[{},{},{:?}]",w.id,w.revision,w.roots)).collect::<Vec<_>>().join(",");
            let sprites=sprites.iter().map(|s|{
                let opt=|v:Option<u64>|v.map_or("null".into(),|n|n.to_string());
                format!("[{},{},{},{},{},{},{},{:?}]",s.id,s.z,s.visible,s.transparency,opt(s.parent),opt(s.window),s.attachment_generation,s.children)
            }).collect::<Vec<_>>().join(",");
            format!(",[{},[{windows}],[{sprites}]]",vm.window_updates().unwrap().revision())
        } else if let Some(updates)=vm.window_updates() {
            let got=seen.borrow();
            assert_eq!(got.len(),updates.revision() as usize);
            assert!(got.iter().enumerate().all(|(n,r)|*r==(n+1) as i64));
            format!(",[{},{}]",updates.revision(),updates.is_shutdown())
        } else {String::new()};
        let geometry_receipt=if geometry {
            let graph=vm.host_scene().unwrap();
            let windows=graph.windows();let sprites=graph.sprites();
            let mut frames=Vec::new();
            for w in &windows {
                if w.revision>0 && geometry_seen.get(&w.id)!=Some(&w.revision){
                    geometry_seen.insert(w.id,w.revision);
                    let request=host_scene::WindowRedrawRequest{window:w.id,revision:w.revision};
                    let (status,bytes)=match graph.project_blank_window(request){
                        Ok(plan)=>{
                            // Test-only exact rasterization of the qualified
                            // integer plan. No production CPU renderer exists.
                            let mut pixels=vec![0u8;plan.extent[0] as usize*plan.extent[1] as usize*4];
                            for rect in plan.regions{
                                for y in rect.y..rect.y+rect.height{
                                    for x in rect.x..rect.x+rect.width{
                                        let at=(y as usize*plan.extent[0] as usize+x as usize)*4;
                                        let dst=pixels[at..at+4].try_into().unwrap();
                                        let blended=opacity_reference::source_over(dst,rect.rgba,rect.opacity_bits);
                                        pixels[at..at+4].copy_from_slice(&blended);
                                    }
                                }
                            }
                            (0,pixels.iter().map(|b|format!("{b:02x}")).collect::<String>())
                        }
                        Err(host_scene::ProjectionError::Empty)=>(1,String::new()),
                        Err(e)=>panic!("unexpected unqualified generated projection {e:?}"),
                    };
                    frames.push(format!("[{},{},{},0,{}]",w.id,w.revision,status,json_string(&bytes)));
                }
            }
            let windows=windows.iter().map(|w|format!("[{},{:?}]",w.id,w.extent)).collect::<Vec<_>>().join(",");
            let sprites=sprites.iter().map(|s|format!("[{},{:?},{:?},{},{},{},{}]",s.id,s.position,s.size,s.blank_bitmap,s.back_color,s.back_overridden,s.fill_back_color)).collect::<Vec<_>>().join(",");
            format!(",[[{windows}],[{sprites}],[{}]]",frames.join(","))
        }else{String::new()};
        steps.push(format!(
            "[{status:?},{},{},[{stack}],{returned},{},{},{},[{frames}],{},[{pending}]{host}{geometry_receipt}]",
            vm.ip(),vm.executed(),json_string(&error),exec_names(vm.names(Lane::Global),&mut arrays),
            exec_names(vm.names(Lane::Data),&mut arrays),vm.pending_return_ip()
        ));
        if status != "running" { break; }
    }
    println!("{}\t{i}\t[{}]", if geometry {"GEOMETRYCASE"}else if scene {"SCENECASE"} else if window {"WINDOWCASE"} else {"EXECUTIONCASE"},steps.join(","));
}
fn main() {
    let storage_mode = std::env::args().any(|arg| arg == "--storage");
    let window_mode = std::env::args().any(|arg| arg == "--window-updates");
    let geometry_mode=std::env::args().any(|arg|arg=="--host-geometry");
    let scene_mode=std::env::args().any(|arg|arg=="--host-scene")||geometry_mode;
    let execution_mode = std::env::args().any(|arg| arg == "--execution") || window_mode || scene_mode;
    let runtime_storage_mode = std::env::args().any(|arg| arg == "--runtime-storage");
    let startup_mode = std::env::args().any(|arg| arg == "--startup");
    for (i, line) in io::stdin().lock().lines().enumerate() {
        let hex = line.unwrap();
        let bytes = (0..hex.len())
            .step_by(2)
            .map(|p| u8::from_str_radix(&hex[p..p + 2], 16).unwrap())
            .collect::<Vec<_>>();
        if startup_mode {startup_case(i,&bytes);continue;}
        if runtime_storage_mode { runtime_storage(i,&bytes); continue; }
        if execution_mode {
            execution_case(i, &bytes, window_mode, scene_mode, geometry_mode);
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
