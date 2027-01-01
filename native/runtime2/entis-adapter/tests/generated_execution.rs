use urgal_entis_native_adapter::{
    container::admit_program,
    pure_vm::{Error, Item, Lane, PureVm, Step, Unsupported},
    storage::Value,
};
fn dw(n: u32) -> [u8; 4] {
    n.to_le_bytes()
}
fn name(s: &str) -> Vec<u8> {
    let units: Vec<_> = s.encode_utf16().collect();
    let mut b = dw(units.len() as u32).to_vec();
    for u in units {
        b.extend(u.to_le_bytes());
    }
    b
}
fn section(n: &str, b: &[u8]) -> Vec<u8> {
    let mut out = n.as_bytes().to_vec();
    out.resize(8, 0);
    out.extend(dw(b.len() as u32));
    out.extend(dw(0));
    out.extend(b);
    out
}
fn program(code: &[u8], extra: &[Vec<u8>]) -> Vec<u8> {
    let mut body = section("image", code);
    body.extend(section("function", &[0; 12]));
    body.extend(extra.concat());
    let mut b = b"Entis\x1a\0\0".to_vec();
    b.extend(dw(u32::MAX));
    b.extend(dw(0));
    b.extend(b"Cotopha Image file");
    b.resize(56, 0);
    b.extend(dw(body.len() as u32));
    b.extend(dw(0));
    b.extend(body);
    b
}
fn integer(n: i32) -> Vec<u8> {
    let mut b = vec![2, 0, 4];
    b.extend(n.to_le_bytes());
    b
}
fn real(n: f64) -> Vec<u8> {
    let mut b = vec![2, 0, 5];
    b.extend(n.to_le_bytes());
    b
}
fn string(n: &str) -> Vec<u8> {
    let mut b = vec![2, 0, 6];
    b.extend(name(n));
    b
}
fn run(code: &[u8]) -> Value {
    let source = program(code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..20 {
        if vm.step().unwrap() == Step::Halted {
            return vm.returned().unwrap().clone();
        }
    }
    panic!("non-terminating generated program")
}
fn binary(a: &[u8], b: &[u8], op: u8, kind: u8) -> Value {
    run(&[a, b, &[op, kind, 9, 0]].concat())
}

#[test]
fn executes_all_scalar_arithmetic_selectors_and_types() {
    for (op, result) in [
        (0, 9),
        (1, 3),
        (2, 18),
        (3, 2),
        (4, 0),
        (5, 2),
        (6, 7),
        (7, 5),
        (8, -1),
        (9, -1),
        (10, 0),
        (11, 48),
        (255, 0),
    ] {
        assert_eq!(
            binary(&integer(6), &integer(3), 12, op),
            Value::Integer(result)
        );
    }
    assert_eq!(binary(&integer(-7), &integer(3), 12, 3), Value::Integer(-2));
    assert_eq!(binary(&integer(-7), &integer(3), 12, 4), Value::Integer(-1));
    assert_eq!(binary(&integer(7), &integer(0), 12, 3), Value::Integer(0));
    assert_eq!(binary(&real(7.0), &integer(0), 12, 3), Value::Real(0.0));
    assert_eq!(binary(&integer(3), &real(2.5), 12, 0), Value::Real(5.5));
    assert_eq!(binary(&[2, 0, 1], &integer(5), 12, 0), Value::Real(5.0));
    assert_eq!(
        binary(&string("桜"), &integer(12), 12, 0),
        Value::String("桜12".into())
    );
    assert_eq!(
        binary(&string("+12"), &integer(5), 12, 4),
        Value::Integer(2)
    );
    assert_eq!(
        binary(&string("-12"), &integer(3), 12, 1),
        Value::Real(-15.0)
    );
}

#[test]
fn executes_scalar_unary_compare_and_source_defaults() {
    let value = run(&[string("-0"), vec![13, 1, 9, 0]].concat());
    assert!(matches!(value,Value::Real(v) if v.to_bits()==0.0f64.to_bits()));
    let value = run(&[string("+0"), vec![13, 1, 9, 0]].concat());
    assert!(matches!(value,Value::Real(v) if v.to_bits()==(-0.0f64).to_bits()));
    for (text, expected) in [
        ("0000000123", -123.0),
        ("+2147483647", -2147483647.0),
        ("-2147483648", 2147483648.0),
    ] {
        assert_eq!(
            run(&[string(text), vec![13, 1, 9, 0]].concat()),
            Value::Real(expected)
        );
    }
    // Long decimal strings remain eligible for integer coercion; only
    // real coercion refuses the source's unqualified mantissa limit.
    for text in ["000000000000000000123", "00000000001", "-00000000000"] {
        let expected = if text.starts_with('-') {
            0
        } else if text.ends_with("123") {
            123
        } else {
            1
        };
        assert_eq!(
            run(&[string(text), vec![13, 2, 9, 0]].concat()),
            Value::Integer(!expected)
        );
        let source = program(&[string(text), vec![13, 1, 9, 0]].concat(), &[]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        assert_eq!(vm.step(), Ok(Step::Running));
        assert_eq!(
            vm.step(),
            Err(Error::Unsupported(Unsupported::StringNumericCoercion))
        );
        assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
    }
    let long = string("000000000000000000123");
    assert_eq!(binary(&long, &integer(5), 12, 4), Value::Integer(3));
    let source = program(&[long, integer(1), vec![12, 1, 9, 0]].concat(), &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::StringNumericCoercion))
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
    let code = [integer(1), integer(63), vec![12, 11, 13, 1, 9, 0]].concat();
    assert_eq!(run(&code), Value::Integer(i64::MIN));

    for (op, result) in [(0, 7), (1, -7), (2, -8), (3, 0), (255, 7)] {
        assert_eq!(
            run(&[integer(7), vec![13, op, 9, 0]].concat()),
            Value::Integer(result)
        );
    }
    assert_eq!(run(&[2, 0, 1, 13, 0, 9, 0]), Value::Integer(0));
    assert_eq!(
        run(&[string(""), vec![13, 3, 9, 0]].concat()),
        Value::Integer(-1)
    );
    for (op, result) in [(0, -1), (1, 0), (2, -1), (3, -1), (4, 0), (5, 0), (255, 0)] {
        assert_eq!(
            binary(&integer(2), &real(3.0), 14, op),
            Value::Integer(result)
        );
    }
    assert_eq!(binary(&[2, 0, 1], &integer(0), 14, 1), Value::Integer(-1));
    assert_eq!(binary(&[2, 0, 1], &string(""), 14, 1), Value::Integer(-1));
    assert_eq!(
        binary(&string("桜"), &string("光"), 14, 4),
        Value::Integer(-1)
    );
    assert_eq!(binary(&string("1"), &integer(1), 14, 1), Value::Integer(0));
}
#[test]
fn branches_preserve_source_taken_condition_and_stack_behavior() {
    for cond in 0..8 {
        for val in [0, 2] {
            // load -> cjump to return, otherwise load 9 -> return.
            let code = [
                integer(val),
                vec![7, cond, 7, 0, 0, 0],
                integer(9),
                vec![9, 0],
            ]
            .concat();
            let source = program(&code, &[]);
            let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
            assert_eq!(vm.step(), Ok(Step::Running));
            assert_eq!(vm.ip(), 7);
            assert_eq!(vm.step(), Ok(Step::Running));
            let taken = (val != 0) == (cond & 1 != 0);
            assert_eq!(vm.ip(), if taken { 20 } else { 13 });
            assert_eq!(vm.stack().len(), usize::from(taken && cond & 2 != 0));
            if !taken {
                assert_eq!(vm.step(), Ok(Step::Running));
            }
            assert_eq!(vm.step(), Ok(Step::Halted));
            assert_eq!(
                vm.returned(),
                Some(&Value::Integer(if !taken {
                    9
                } else if cond & 2 != 0 && val != 0 {
                    -1
                } else {
                    0
                }))
            );
        }
    }
    let code = [vec![6], (-5i32).to_le_bytes().to_vec()].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4 {
        assert_eq!(vm.step(), Ok(Step::Running));
        assert_eq!(vm.ip(), 0);
    }
    assert_eq!(vm.executed(), 4);
}
#[test]
fn admitted_storage_refs_conststr_and_missing_names() {
    let mut globals = dw(2).to_vec();
    for n in [7, 12] {
        globals.extend(name("same"));
        globals.extend(dw(4));
        globals.extend(dw(n));
    }
    let mut constants = dw(1).to_vec();
    constants.extend(name("same"));
    constants.extend(dw(0));
    let code = [
        vec![2, 3, 4, 0, 0, 0, 0],
        vec![2, 3, 6, 0, 0, 0, 128, 0, 0, 0, 0],
        vec![12, 0, 9, 0],
    ]
    .concat();
    let source = program(
        &code,
        &[section("global", &globals), section("conststr", &constants)],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.stack(),
        &[Item::Ref {
            lane: Lane::Global,
            name: "same".into()
        }]
    );
    assert_eq!(vm.resolve(&vm.stack()[0]), Ok(Value::Integer(12)));
    vm.step().unwrap();
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.returned(), Some(&Value::Integer(24)));
    let code = [vec![2, 4, 6], name("missing"), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.returned(), Some(&Value::Null));
}

#[test]
fn source_error_order_and_explicit_unsupported_stop() {
    let mut code = vec![2, 0, 1].repeat(65_537);
    code.extend([9, 1]);
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..65_536 {
        assert_eq!(vm.step(), Ok(Step::Running));
    }
    assert_eq!(vm.step(), Err(Error::StackLimit));
    assert_eq!(vm.stack().len(), 65_537);
    assert_eq!(vm.executed(), 65_537);
    assert_eq!(vm.step(), Err(Error::StackLimit));
    assert_eq!(vm.executed(), 65_537);

    for (op, kind, operation, required) in [
        (12, 0, "operate", 2),
        (13, 0, "unary", 1),
        (14, 0, "compare", 2),
    ] {
        let source = program(&[op, kind, 9, 1], &[]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        assert_eq!(
            vm.step(),
            Err(Error::StackUnderflow {
                operation,
                required,
                actual: 0
            })
        );
        assert_eq!(vm.ip(), 2);
        assert_eq!(vm.executed(), 1);
        assert_eq!(vm.step(), Ok(Step::Halted));
    }
    let source = program(&[2, 3, 4, 255, 255, 255, 255, 9, 1], &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(
        vm.step(),
        Err(Error::StorageIndex {
            lane: Lane::Global,
            index: -1
        })
    );
    assert_eq!(vm.ip(), 7);
    let source = program(&[1], &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(vm.step(), Ok(Step::Running));
    assert_eq!(vm.step(), Err(Error::IpRange(1)));
    let code = [vec![2, 0, 0], name("Sprite"), vec![9, 1]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::ObjectClass(
            "Sprite".into()
        )))
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
    let code = [string("abc"), integer(2), vec![12, 4, 9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::StringNumericCoercion))
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
}

#[test]
fn scalar_store_mutates_named_references_without_reindexing() {
    let mut globals = dw(3).to_vec();
    for (key, n) in [("same", 7), ("sibling", 10), ("same", 12)] {
        globals.extend(name(key));
        globals.extend(dw(4));
        globals.extend(dw(n));
    }
    let mut data = dw(1).to_vec();
    data.extend(name("same"));
    data.extend(dw(0x80000000));
    data.extend(dw(4));
    data.extend(dw(20));
    let code = [
        vec![2, 3, 4, 0, 0, 0, 0],
        vec![2, 3, 4, 2, 0, 0, 0],
        integer(5),
        vec![3, 0, 1],
        vec![2, 4, 4, 0, 0, 0, 0],
        integer(9),
        vec![3, 255, 1],
        vec![2, 3, 6],
        name("new"),
        integer(8),
        vec![3, 255, 1, 9, 0],
    ]
    .concat();
    let source = program(
        &code,
        &[section("global", &globals), section("data", &data)],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..16 {
        if vm.step().unwrap() == Step::Halted {
            break;
        }
    }
    assert_eq!(vm.returned(), Some(&Value::Integer(17)));
    assert_eq!(
        vm.names(Lane::Global).get("same"),
        Some(&Value::Integer(17))
    );
    assert_eq!(vm.names(Lane::Global).get("new"), Some(&Value::Integer(8)));
    assert_eq!(vm.names(Lane::Data).get("same"), Some(&Value::Integer(9)));
    assert_eq!(
        vm.names(Lane::Global)
            .entries()
            .iter()
            .map(|e| e.name.as_str())
            .collect::<Vec<_>>(),
        vec!["same", "sibling", "new"]
    );

    let code = [
        vec![2, 3, 6],
        name("new"),
        integer(8),
        vec![3, 255, 1, 2, 3, 4, 3, 0, 0, 0, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4 {
        vm.step().unwrap();
    }
    assert_eq!(
        vm.step(),
        Err(Error::StorageIndex {
            lane: Lane::Global,
            index: 3
        })
    );
    assert_eq!(vm.names(Lane::Global).get("new"), Some(&Value::Integer(8)));
}

#[test]
fn scalar_store_coercion_error_order_and_dictionary_capacity() {
    for kind in [0, 1, 255] {
        assert_eq!(
            binary(&integer(7), &real(-2.75), 3, kind),
            Value::Integer(-2)
        );
        assert_eq!(binary(&real(1.5), &integer(5), 3, kind), Value::Real(5.0));
        assert_eq!(
            binary(&string("old"), &integer(5), 3, kind),
            Value::String("5".into())
        );
        assert_eq!(binary(&[2, 0, 1], &integer(5), 3, kind), Value::Integer(5));
    }
    let source = program(&[3, 255, 9, 1], &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(vm.step(), Err(Error::StoreStackUnderflow { actual: 0 }));
    assert_eq!(vm.ip(), 2);
    assert_eq!(vm.executed(), 1);
    // Runtime object-specific floating conversion is still unqualified.
    let mut globals = dw(1).to_vec();
    globals.extend(name("compound"));
    globals.extend(dw(0));
    globals.extend(name("Point"));
    let code = [
        vec![2, 3, 6],
        name("compound"),
        integer(8),
        vec![12, 1, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::CompoundValue))
    );
    assert!(
        matches!(vm.names(Lane::Global).get("compound"),Some(Value::RuntimeObject(v)) if v.class()=="Point")
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));

    let mut globals = dw(65_536).to_vec();
    for n in 0..65_536 {
        globals.extend(name(&format!("v{n}")));
        globals.extend(dw(4));
        globals.extend(dw(n));
    }
    let code = [
        vec![2, 3, 6],
        name("v0"),
        integer(8),
        vec![3, 255, 1, 2, 3, 6],
        name("new"),
        integer(9),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..6 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
    assert_eq!(vm.names(Lane::Global).entries().len(), 65_536);
    assert_eq!(vm.names(Lane::Global).get("v0"), Some(&Value::Integer(8)));
    assert_eq!(vm.names(Lane::Global).get("new"), None);
    assert_eq!(
        vm.stack(),
        &[Item::Ref {
            lane: Lane::Global,
            name: "new".into()
        }]
    );
}

fn enter(n: &str, args: &[(u8, &str)]) -> Vec<u8> {
    let mut bytes = vec![4];
    bytes.extend(name(n));
    bytes.extend(dw(args.len() as u32));
    for (ty, n) in args {
        bytes.push(*ty);
        if *ty == 0 {
            bytes.extend(name("Pure"));
        }
        bytes.extend(name(n));
    }
    bytes
}
fn call(n: &str, argc: u32, mode: u8) -> Vec<u8> {
    [vec![8, mode], dw(argc).to_vec(), name(n)].concat()
}
fn local_index(i: i32) -> Vec<u8> {
    [vec![2, 1, 4], i.to_le_bytes().to_vec()].concat()
}
fn function_program(main: &[u8], functions: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut body = main.to_vec();
    let mut table = vec![0; 8];
    table.extend(dw(functions.len() as u32));
    for (n, code) in functions {
        table.extend(dw(body.len() as u32));
        table.extend(name(n));
        body.extend(code);
    }
    let mut content = section("image", &body);
    content.extend(section("function", &table));
    let mut bytes = program(&[5], &[]);
    bytes.truncate(56);
    bytes.extend(dw(content.len() as u32));
    bytes.extend(dw(0));
    bytes.extend(content);
    bytes
}
#[test]
fn script_call_frames_and_reference_ownership() {
    for mode in [3, 5] {
        let main = [call("F", 0, mode), vec![9, 0]].concat();
        let source = function_program(
            &main,
            &[
                ("F", [enter("F", &[]), integer(1), vec![9, 0]].concat()),
                ("F", [enter("F", &[]), integer(2), vec![9, 0]].concat()),
                ("f", [enter("f", &[]), integer(3), vec![9, 0]].concat()),
            ],
        );
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        for _ in 0..4 {
            assert_eq!(vm.step(), Ok(Step::Running));
        }
        assert_eq!(vm.step(), Ok(Step::Halted));
        assert_eq!(vm.returned(), Some(&Value::Integer(2)));
    }
    let main = [integer(7), call("FoO", 1, 3), vec![9, 0]].concat();
    let f = [
        enter("foo", &[(4, "arg")]),
        local_index(0),
        call("G", 1, 5),
        vec![9, 0],
    ]
    .concat();
    let g = [enter("G", &[(1, "alias")]), local_index(0), vec![9, 0]].concat();
    let source = function_program(
        &main,
        &[
            ("FOO", [enter("FOO", &[]), integer(99), vec![9, 0]].concat()),
            ("foo", f),
            ("G", g),
        ],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.pending_return_ip(), (main.len() - 2) as i64);
    assert_eq!(vm.pending_args(), &[Item::Value(Value::Integer(7))]);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.frames().len(), 1);
    let r = vm.stack()[0].clone();
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.frames().len(), 2);
    assert_eq!(vm.frames()[1].locals().get("alias"), Some(&r));
    vm.step().unwrap();
    assert_eq!(vm.stack(), &[r.clone()]);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.resolve(&r), Ok(Value::Integer(7)));
    assert!(vm.frames().is_empty());
    assert_eq!(vm.step(), Ok(Step::Halted));
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));
}

#[test]
fn script_frame_scopes_defaults_and_limits() {
    let code = [
        enter(
            "Top",
            &[(4, "n"), (5, "real"), (6, "string"), (1, "reference")],
        ),
        local_index(0),
        enter("", &[(4, "n")]),
        vec![5, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.frames()[0].locals().get("n"),
        Some(&Item::Value(Value::Integer(0)))
    );
    assert_eq!(
        vm.frames()[0].locals().get("real"),
        Some(&Item::Value(Value::Real(0.0)))
    );
    assert_eq!(
        vm.frames()[0].locals().get("string"),
        Some(&Item::Value(Value::String(String::new())))
    );
    assert_eq!(
        vm.frames()[0].locals().get("reference"),
        Some(&Item::Value(Value::Null))
    );
    vm.step().unwrap();
    vm.step().unwrap();
    vm.step().unwrap();
    assert!(!vm.frames()[0].locals().contains_key("n"));
    assert_eq!(vm.step(), Ok(Step::Halted));
    assert_eq!(vm.returned(), Some(&Value::Null));

    let code = [enter("F", &[]), call("F", 0, 3)].concat();
    let source = function_program(&call("F", 0, 3), &[("F", code)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..2001 {
        vm.step().unwrap();
    }
    assert_eq!(vm.frames().len(), 1000);
    assert_eq!(vm.step(), Err(Error::CallDepthLimit));
    assert_eq!(vm.frames().len(), 1000);

    let mut code = enter("Top", &[]);
    code.extend(enter("", &[]).repeat(4097));
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4097 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::BlockLimit));
    assert_eq!(vm.frames()[0].block_locals.len(), 4096);

    let code = [
        enter("Top", &[(4, "n")]),
        local_index(0),
        integer(2),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Ok(Step::Running));
    assert_eq!(
        vm.frames()[0].locals().get("n"),
        Some(&Item::Value(Value::Integer(2)))
    );
    assert_eq!(vm.step(), Ok(Step::Halted));
}

fn new_local(n: &str, ty: u8) -> Vec<u8> {
    [vec![0, 1, ty], name(n)].concat()
}
fn local_name(n: &str) -> Vec<u8> {
    [vec![2, 1, 6], name(n)].concat()
}
#[test]
fn scalar_local_declarations_and_initializer_latch() {
    let code = [
        enter("Top", &[]),
        new_local("n", 4),
        integer(0),
        real(1.9),
        vec![3, 255, 3, 255],
        local_index(0),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.frames()[0].last_new_var_name, "n");
    assert_eq!(vm.frames()[0].last_new_stack_size, 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    assert_eq!(vm.stack(), &[Item::Value(Value::Integer(1))]);
    assert_eq!(vm.frames()[0].last_new_var_name, "n");
    vm.step().unwrap();
    assert!(vm.stack().is_empty());
    assert!(vm.frames()[0].last_new_var_name.is_empty());
    assert_eq!(vm.frames()[0].last_new_stack_size, -1);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.returned(), Some(&Value::Integer(1)));

    let code = [
        enter("Top", &[]),
        enter("", &[]),
        new_local("n", 4),
        vec![5],
        integer(7),
        vec![3, 255],
        local_name("n"),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..6 {
        vm.step().unwrap();
    }
    assert!(vm.frames()[0].local_order.is_empty());
    assert_eq!(
        vm.frames()[0].locals().get("n"),
        Some(&Item::Value(Value::Integer(7)))
    );
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));

    let code = new_local("orphan", 4);
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(vm.step(), Err(Error::NewLocalFrameMissing("orphan".into())));
    assert_eq!(vm.ip(), code.len() as i64);
    let code = [
        enter("Top", &[]),
        vec![0, 1, 0],
        name("Sprite"),
        name("obj"),
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::ObjectClass(
            "Sprite".into()
        )))
    );
}
#[test]
fn scalar_local_reference_writes_and_capacity() {
    for ty in [1, 4] {
        let code = [
            enter("Top", &[]),
            new_local("n", 4),
            integer(7),
            vec![3, 255],
            local_index(0),
            call("F", 1, 3),
            vec![1],
            local_index(0),
            vec![9, 0],
        ]
        .concat();
        let f = [
            enter("F", &[(ty, "arg")]),
            local_index(0),
            integer(9),
            vec![3, 255, 9, 0],
        ]
        .concat();
        let source = function_program(&code, &[("F", f)]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        for _ in 0..20 {
            if vm.step().unwrap() == Step::Halted {
                break;
            }
        }
        assert_eq!(
            vm.returned(),
            Some(&Value::Integer(if ty == 1 { 9 } else { 7 }))
        );
    }
    let body = [enter("F", &[(4, "arg")]), local_index(0), vec![9, 1]].concat();
    let code = [call("F", 0, 3), integer(8), vec![3, 255, 9, 0]].concat();
    let source = function_program(&code, &[("F", body)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4 {
        vm.step().unwrap();
    }
    assert!(vm.frames().is_empty());
    let retained = vm.stack()[0].clone();
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.resolve(&retained), Ok(Value::Integer(8)));
    vm.step().unwrap();
    assert_eq!(vm.returned(), Some(&Value::Integer(8)));

    // Duplicate declarations still consume the ordered-local capacity.
    let mut code = enter("Top", &[]);
    code.extend(new_local("same", 4).repeat(65_537));
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..65_537 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::LocalLimit));
    assert_eq!(vm.frames()[0].local_order.len(), 65_536);
    assert_eq!(vm.frames()[0].locals().len(), 1);

    let mut code = enter("Top", &[]);
    for i in 0..65_536 {
        code.extend(new_local(&format!("v{i}"), 4));
    }
    code.extend(
        [
            local_name("v0"),
            integer(8),
            vec![3, 255, 1],
            local_name("new"),
            integer(5),
            vec![3, 255],
        ]
        .concat(),
    );
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..65_543 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
    assert_eq!(vm.frames()[0].locals().len(), 65_536);
    assert_eq!(
        vm.frames()[0].locals().get("v0"),
        Some(&Item::Value(Value::Integer(8)))
    );
    assert!(!vm.frames()[0].locals().contains_key("new"));
    assert_eq!(vm.stack().len(), 1);
}

fn element(i: i32) -> Vec<u8> {
    [vec![10, 4], i.to_le_bytes().to_vec()].concat()
}
fn immediate_array() -> Vec<u8> {
    vec![2, 0, 2]
}
fn run_existing(vm: &mut PureVm<'_>, limit: usize) {
    for _ in 0..limit {
        if vm.step().unwrap() == Step::Halted {
            return;
        }
    }
    panic!("did not halt")
}
fn array(v: &Value) -> urgal_entis_native_adapter::storage::RuntimeArray {
    match v {
        Value::RuntimeArray(a) => a.clone(),
        _ => panic!("expected runtime array"),
    }
}
#[test]
fn live_array_elements_and_retained_owner_identity() {
    let mut globals = dw(1).to_vec();
    globals.extend(name("a"));
    globals.extend(dw(2));
    globals.extend(dw(2));
    globals.extend(dw(4));
    globals.extend(dw(3));
    globals.extend(dw(2));
    globals.extend(dw(1));
    globals.extend(dw(4));
    globals.extend(dw(7));
    let g = vec![2, 3, 4, 0, 0, 0, 0];
    let code = [
        g.clone(),
        element(1),
        element(0),
        integer(9),
        vec![3, 255, 1],
        g.clone(),
        element(0),
        g.clone(),
        immediate_array(),
        vec![3, 255, 1],
        integer(8),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    let original = array(vm.names(Lane::Global).get("a").unwrap());
    let nested = array(&original.snapshot()[1]);
    run_existing(&mut vm, 20);
    assert_eq!(nested.snapshot(), vec![Value::Integer(9)]);
    assert_eq!(original.snapshot()[0], Value::Integer(8));
    let new = array(vm.names(Lane::Global).get("a").unwrap());
    assert!(!original.same_owner(&new));
    assert!(new.snapshot().is_empty());
    assert_eq!(vm.returned(), Some(&Value::Integer(8)));

    let code = [
        enter("Top", &[]),
        new_local("a", 2),
        new_local("b", 2),
        local_index(0),
        vec![1],
        local_index(1),
        local_index(0),
        vec![3, 255, 1],
        local_index(0),
        element(2),
        integer(7),
        vec![3, 255, 1],
        local_index(1),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    let a = array(match vm.frames()[0].locals().get("a").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    let b = array(match vm.frames()[0].locals().get("b").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    assert!(!a.same_owner(&b));
    run_existing(&mut vm, 30);
    assert!(array(vm.returned().unwrap()).same_owner(&a));
    assert_eq!(
        a.snapshot(),
        vec![Value::Null, Value::Null, Value::Integer(7)]
    );
    assert!(b.snapshot().is_empty());
}
#[test]
fn live_array_growth_index_failures_and_explicit_cycle_stop() {
    let code = [
        immediate_array(),
        element(65535),
        integer(7),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    let a = array(&vm.resolve(&vm.stack()[0]).unwrap());
    run_existing(&mut vm, 8);
    let slots = a.snapshot();
    assert_eq!(slots.len(), 65_536);
    assert_eq!(slots[65535], Value::Integer(7));
    assert!(slots[..65535].iter().all(|v| *v == Value::Null));

    // The growth limit is not an admission/truncation rule for existing
    // descriptor entries. The source accepts and updates an existing slot.
    let mut globals = dw(1).to_vec();
    globals.extend(name("a"));
    globals.extend(dw(2));
    globals.extend(dw(65_537));
    for _ in 0..65_537 {
        globals.extend(dw(1));
    }
    let code = [
        vec![2, 3, 4, 0, 0, 0, 0],
        element(65536),
        integer(8),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    let a = array(vm.names(Lane::Global).get("a").unwrap());
    run_existing(&mut vm, 8);
    assert_eq!(a.snapshot().len(), 65_537);
    assert_eq!(a.snapshot()[65536], Value::Integer(8));

    for i in [-1, 65536] {
        let code = [
            immediate_array(),
            element(i),
            integer(7),
            vec![3, 255, 9, 0],
        ]
        .concat();
        let source = program(&code, &[]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        vm.step().unwrap();
        let a = array(&vm.resolve(&vm.stack()[0]).unwrap());
        vm.step().unwrap();
        assert_eq!(vm.resolve(&vm.stack()[0]), Ok(Value::Null));
        vm.step().unwrap();
        assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
        assert!(a.snapshot().is_empty());
        assert_eq!(vm.stack().len(), 1);
    }
    let code = [
        enter("Top", &[]),
        new_local("a", 2),
        local_index(0),
        element(0),
        local_index(0),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..5 {
        vm.step().unwrap();
    }
    let a = array(match vm.frames()[0].locals().get("a").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::ArrayCycle)));
    assert!(a.snapshot().is_empty());
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));

    let code = [vec![2, 0, 3], real(1.0), vec![11, 9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::ElementKey)));
}

fn key_element(n: &str) -> Vec<u8> {
    [vec![10, 6], name(n)].concat()
}
fn hash(v: &Value) -> urgal_entis_native_adapter::storage::RuntimeHash {
    match v {
        Value::RuntimeHash(h) => h.clone(),
        _ => panic!("expected runtime hash"),
    }
}
#[test]
fn live_hash_typed_keys_and_grouped_data_ownership() {
    use urgal_entis_native_adapter::storage::HashKey as K;
    let mut data = dw(1).to_vec();
    data.extend(name("h"));
    data.extend(dw(3));
    for (key, n) in [("a", 3), ("b", 5), ("a", 8)] {
        data.extend(name(key));
        data.extend(dw(4));
        data.extend(dw(n));
    }
    let d = vec![2, 4, 4, 0, 0, 0, 0];
    let code = [
        d.clone(),
        element(1),
        integer(7),
        vec![3, 255, 1],
        d.clone(),
        key_element("1"),
        integer(9),
        vec![3, 255, 1],
        d.clone(),
        key_element("a"),
        integer(10),
        vec![3, 255, 1],
        d.clone(),
        element(1),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[section("data", &data)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    let h = hash(vm.names(Lane::Data).get("h").unwrap());
    assert_eq!(
        h.snapshot(),
        vec![
            (K::String("a".into()), Value::Integer(8)),
            (K::String("b".into()), Value::Integer(5))
        ]
    );
    run_existing(&mut vm, 30);
    assert_eq!(
        h.snapshot(),
        vec![
            (K::String("a".into()), Value::Integer(10)),
            (K::String("b".into()), Value::Integer(5)),
            (K::Integer(1), Value::Integer(7)),
            (K::String("1".into()), Value::Integer(9))
        ]
    );
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));

    let code = [
        enter("Top", &[]),
        new_local("h", 3),
        local_index(0),
        call("F", 1, 3),
        vec![1],
        local_index(0),
        vec![9, 0],
    ]
    .concat();
    let body = [
        enter("F", &[(3, "arg")]),
        local_index(0),
        key_element("a"),
        integer(7),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = function_program(&code, &[("F", body)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    let h = hash(match vm.frames()[0].locals().get("h").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    run_existing(&mut vm, 30);
    assert!(hash(vm.returned().unwrap()).same_owner(&h));
    assert_eq!(
        h.snapshot(),
        vec![(K::String("a".into()), Value::Integer(7))]
    );
}
#[test]
fn live_hash_capacity_mixed_alias_and_cycle_refusals() {
    use urgal_entis_native_adapter::storage::HashKey as K;
    let mut data = dw(1).to_vec();
    data.extend(name("h"));
    data.extend(dw(65_536));
    for i in 0..65_536 {
        data.extend(name(&format!("v{i}")));
        data.extend(dw(4));
        data.extend(dw(i));
    }
    let d = vec![2, 4, 4, 0, 0, 0, 0];
    let code = [
        d.clone(),
        key_element("v0"),
        integer(8),
        vec![3, 255, 1],
        d,
        key_element("new"),
        integer(7),
        vec![3, 255],
    ]
    .concat();
    let source = program(&code, &[section("data", &data)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    let h = hash(vm.names(Lane::Data).get("h").unwrap());
    for _ in 0..8 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
    assert_eq!(h.snapshot().len(), 65_536);
    assert_eq!(h.snapshot()[0], (K::String("v0".into()), Value::Integer(8)));
    assert_eq!(vm.stack().len(), 1);

    // Shared mixed graph may be acyclic; whichever owner receives the
    // back-edge must refuse without modifying the established graph.
    for hash_target in [true, false] {
        let a_elem = [local_index(0), element(0)].concat();
        let h_elem = [local_index(1), key_element("a")].concat();
        let (first, second) = if hash_target {
            (
                [a_elem.clone(), local_index(1), vec![3, 255, 1]].concat(),
                [h_elem.clone(), local_index(0), vec![3, 255]].concat(),
            )
        } else {
            (
                [h_elem.clone(), local_index(0), vec![3, 255, 1]].concat(),
                [a_elem.clone(), local_index(1), vec![3, 255]].concat(),
            )
        };
        let code = [
            enter("Top", &[]),
            new_local("a", 2),
            new_local("h", 3),
            first,
            second,
        ]
        .concat();
        let source = program(&code, &[]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        for _ in 0..11 {
            vm.step().unwrap();
        }
        let expected = if hash_target {
            Unsupported::HashCycle
        } else {
            Unsupported::ArrayCycle
        };
        assert_eq!(vm.step(), Err(Error::Unsupported(expected)));
        let locals = vm.frames()[0].locals();
        let a = array(match locals.get("a").unwrap() {
            Item::Value(v) => v,
            _ => panic!(),
        });
        let h = hash(match locals.get("h").unwrap() {
            Item::Value(v) => v,
            _ => panic!(),
        });
        if hash_target {
            assert!(hash(&a.snapshot()[0]).same_owner(&h));
            assert!(h.snapshot().is_empty());
        } else {
            assert!(array(&h.snapshot()[0].1).same_owner(&a));
            assert!(a.snapshot().is_empty());
        }
    }

    let code = [immediate_array(), key_element("1"), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::ArrayKey)));
    let code = [vec![2, 0, 3], real(1.0), vec![11, 9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::ElementKey)));
}

fn nested_array_global() -> Vec<u8> {
    let mut globals = dw(1).to_vec();
    globals.extend(name("a"));
    globals.extend(dw(2));
    globals.extend(dw(2));
    globals.extend(dw(4));
    globals.extend(dw(3));
    globals.extend(dw(2));
    globals.extend(dw(1));
    globals.extend(dw(4));
    globals.extend(dw(7));
    globals
}
#[test]
fn compound_array_add_shallow_ownership_and_error_side_effects() {
    let g = vec![2, 3, 4, 0, 0, 0, 0];
    let globals = nested_array_global();
    let code = [g.clone(), g.clone(), vec![12, 0, 9, 0]].concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    let original = array(vm.names(Lane::Global).get("a").unwrap());
    let nested = array(&original.snapshot()[1]);
    run_existing(&mut vm, 8);
    let result = array(vm.returned().unwrap());
    assert!(!result.same_owner(&original));
    assert_eq!(result.snapshot().len(), 4);
    assert!(array(&result.snapshot()[1]).same_owner(&nested));
    assert!(array(&result.snapshot()[3]).same_owner(&nested));
    assert_eq!(original.snapshot().len(), 2);

    for op in [12, 3] {
        let mut globals = dw(1).to_vec();
        globals.extend(name("a"));
        globals.extend(dw(2));
        globals.extend(dw(65_536));
        for _ in 0..65_536 {
            globals.extend(dw(1));
        }
        let code = [g.clone(), integer(1), vec![op, 0, 9, 0]].concat();
        let source = program(&code, &[section("global", &globals)]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        let original = array(vm.names(Lane::Global).get("a").unwrap());
        vm.step().unwrap();
        vm.step().unwrap();
        assert_eq!(vm.step(), Err(Error::ArrayConcatLimit));
        assert_eq!(vm.executed(), 3);
        let result = array(&vm.resolve(&vm.stack()[0]).unwrap());
        assert!(result.snapshot().is_empty());
        assert!(!result.same_owner(&original));
        assert_eq!(original.snapshot().len(), 65_536);
        let current = array(vm.names(Lane::Global).get("a").unwrap());
        assert!(current.same_owner(if op == 3 { &result } else { &original }));
        assert_eq!(vm.step(), Ok(Step::Halted));
    }
    let mut globals = dw(1).to_vec();
    globals.extend(name("a"));
    globals.extend(dw(2));
    globals.extend(dw(65_537));
    for _ in 0..65_537 {
        globals.extend(dw(1));
    }
    let code = [
        enter("Top", &[]),
        new_local("n", 2),
        g,
        vec![3, 0],
        local_index(0),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::ArrayConcatLimit));
    assert!(vm.frames()[0].last_new_var_name.is_empty());
    assert!(vm.stack().is_empty());
    run_existing(&mut vm, 8);
    assert!(array(vm.returned().unwrap()).snapshot().is_empty());
}
#[test]
fn compound_numeric_defaults_truthiness_and_explicit_comparison_boundary() {
    for empty in [immediate_array(), vec![2, 0, 3]] {
        assert_eq!(binary(&empty, &integer(7), 12, 1), Value::Real(-7.0));
        assert_eq!(binary(&integer(7), &empty, 12, 3), Value::Real(0.0));
        assert_eq!(binary(&empty, &integer(7), 12, 6), Value::Integer(7));
        assert_eq!(binary(&empty, &integer(7), 12, 8), Value::Integer(0));
        assert_eq!(binary(&empty, &integer(7), 12, 9), Value::Integer(-1));
        assert_eq!(binary(&empty, &integer(7), 14, 0), Value::Integer(-1));
        assert_eq!(binary(&empty, &integer(7), 14, 1), Value::Integer(0));
        assert_eq!(binary(&integer(7), &empty, 3, 255), Value::Integer(0));
        assert_eq!(binary(&real(1.0), &empty, 3, 255), Value::Real(0.0));
        let v = run(&[empty.clone(), vec![13, 1, 9, 0]].concat());
        assert!(matches!(v,Value::Real(x) if x.to_bits()==(-0.0f64).to_bits()));
        assert_eq!(
            run(&[empty.clone(), vec![13, 2, 9, 0]].concat()),
            Value::Integer(-1)
        );
        assert_eq!(
            run(&[empty.clone(), vec![13, 3, 9, 0]].concat()),
            Value::Integer(-1)
        );
    }
    let globals = nested_array_global();
    let g = vec![2, 3, 4, 0, 0, 0, 0];
    let code = [g.clone(), vec![13, 3, 9, 0]].concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(0)));
    // Compound real stringification remains outside the verified domain.
    // Left array Add appends strings; force the compound into a textual
    // right operand instead.
    let code = [
        string("x"),
        immediate_array(),
        real(1.0),
        vec![12, 0, 12, 0, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4 {
        vm.step().unwrap();
    }
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::RealStringFormat))
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
}

fn descriptor_array(values: &[Vec<u8>]) -> Vec<u8> {
    [
        dw(2).to_vec(),
        dw(values.len() as u32).to_vec(),
        values.concat(),
    ]
    .concat()
}
fn descriptor_int(v: u32) -> Vec<u8> {
    [dw(4), dw(v)].concat()
}
fn descriptor_real(v: f64) -> Vec<u8> {
    [dw(5).to_vec(), v.to_le_bytes().to_vec()].concat()
}
fn descriptor_string(s: &str) -> Vec<u8> {
    [dw(6).to_vec(), name(s)].concat()
}
fn global_pair(a: Vec<u8>, b: Vec<u8>) -> Vec<u8> {
    [dw(2).to_vec(), name("a"), a, name("b"), b].concat()
}
fn global_ref(i: u8) -> Vec<u8> {
    vec![2, 3, 4, i, 0, 0, 0]
}
#[test]
fn compound_structural_equality_is_type_strict_and_owner_aware() {
    let cases = [
        (descriptor_int(1), descriptor_real(1.0), false),
        (descriptor_real(f64::NAN), descriptor_real(f64::NAN), false),
        (descriptor_real(-0.0), descriptor_real(0.0), true),
        (descriptor_int(7), descriptor_int(7), true),
        (
            descriptor_array(&[descriptor_int(7)]),
            descriptor_array(&[descriptor_real(7.0)]),
            false,
        ),
    ];
    for (a, b, equal) in cases {
        let globals = global_pair(descriptor_array(&[a]), descriptor_array(&[b]));
        for (right, expected) in [(0, true), (1, equal)] {
            let code = [global_ref(0), global_ref(right), vec![14, 1, 9, 0]].concat();
            let source = program(&code, &[section("global", &globals)]);
            let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
            run_existing(&mut vm, 8);
            assert_eq!(
                vm.returned(),
                Some(&Value::Integer(if expected { -1 } else { 0 }))
            );
        }
    }
    let mut data = dw(2).to_vec();
    for (name_, pairs) in [("a", [("x", 7), ("y", 8)]), ("b", [("y", 8), ("x", 7)])] {
        data.extend(name(name_));
        data.extend(dw(2));
        for (key, val) in pairs {
            data.extend(name(key));
            data.extend(descriptor_int(val));
        }
    }
    let code = [
        vec![2, 4, 4, 0, 0, 0, 0, 2, 4, 4, 1, 0, 0, 0],
        vec![14, 1, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("data", &data)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(-1)));

    let mut nested = descriptor_int(7);
    for _ in 0..34 {
        nested = descriptor_array(&[nested]);
    }
    let globals = global_pair(nested.clone(), nested);
    let code = [global_ref(0), global_ref(1), vec![14, 1, 9, 0]].concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::CompoundComparisonLimit))
    );
}
#[test]
fn compound_text_formatting_escapes_order_and_bounds() {
    let globals = global_pair(
        descriptor_array(&[
            dw(1).to_vec(),
            descriptor_int(u32::MAX),
            descriptor_string("桜\n\t\"'\\\u{1}"),
            dw(3).to_vec(),
        ]),
        descriptor_array(&[]),
    );
    let code = [string("prefix"), global_ref(0), vec![12, 0, 9, 0]].concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    run_existing(&mut vm, 8);
    assert_eq!(
        vm.returned(),
        Some(&Value::String(
            "prefix[<null>, 4294967295, \"桜\\n\\t\\\"\\'\\\\\u{1}\", {  }]".into()
        ))
    );

    let mut data = dw(1).to_vec();
    data.extend(name("h"));
    data.extend(dw(2));
    data.extend(name("b"));
    data.extend(descriptor_int(2));
    data.extend(name("a"));
    data.extend(descriptor_string("x"));
    let code = [
        vec![2, 4, 4, 0, 0, 0, 0],
        string("suffix"),
        vec![12, 0, 9, 0],
    ]
    .concat();
    let source = program(&code, &[section("data", &data)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    run_existing(&mut vm, 8);
    assert_eq!(
        vm.returned(),
        Some(&Value::String("{ \"b\": 2, \"a\": \"x\" }suffix".into()))
    );

    let long = descriptor_string(&"桜".repeat(65_536));
    let globals = global_pair(descriptor_array(&vec![long; 6]), descriptor_array(&[]));
    let code = [string(""), global_ref(0), vec![12, 0, 9, 0]].concat();
    let source = program(&code, &[section("global", &globals)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::CompoundFormattingLimit))
    );
}

fn try_scope(body: &[u8], catch: &[u8]) -> Vec<u8> {
    [
        vec![4],
        name("@TRY"),
        (-1i32).to_le_bytes().to_vec(),
        vec![255],
        dw(body.len() as u32).to_vec(),
        body.to_vec(),
        catch.to_vec(),
    ]
    .concat()
}
fn throw_named(code: u16, argc: u32, n: &str) -> Vec<u8> {
    [call(n, argc, 0), code.to_le_bytes().to_vec()].concat()
}
fn catch_form() -> Vec<u8> {
    enter("@CATCH", &[(4, "code"), (6, "message")])
}
#[test]
fn script_exception_unwinds_frame_stack_and_lexical_ownership() {
    let catch = [catch_form(), local_index(2), vec![9, 0]].concat();
    let main = [
        enter("Top", &[(4, "base")]),
        integer(77),
        try_scope(&[call("F", 0, 3), vec![9, 0]].concat(), &catch),
    ]
    .concat();
    let body = [
        enter("F", &[(4, "child")]),
        integer(8),
        string("caught child"),
        throw_named(9, 1, "@CATCH"),
        vec![9, 0],
    ]
    .concat();
    let source = function_program(&main, &[("F", body)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    let handler = vm.frames()[0].exception_handlers[0].clone();
    assert_eq!((handler.depth, handler.locals, handler.stack), (1, 1, 1));
    for _ in 0..5 {
        vm.step().unwrap();
    }
    assert_eq!(vm.ip(), handler.target);
    assert_eq!(vm.frames().len(), 1);
    assert_eq!(vm.stack(), &[Item::Value(Value::Integer(77))]);
    assert_eq!(vm.frames()[0].local_order, vec!["base"]);
    assert!(vm.frames()[0].exception_handlers.is_empty());
    assert_eq!(vm.frames()[0].pending_catch.as_ref().unwrap().code, 9);
    assert_eq!(
        vm.frames()[0].pending_catch.as_ref().unwrap().message,
        "caught child"
    );
    assert_eq!(vm.pending_return_ip(), -1);
    assert!(vm.pending_args().is_empty());
    vm.step().unwrap();
    assert!(vm.frames()[0].pending_catch.is_none());
    assert_eq!(vm.frames()[0].local_order, vec!["base", "code", "message"]);
    assert_eq!(vm.frames()[0].block_locals, vec![1, 1]);
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::String("caught child".into())));
    assert_eq!(vm.stack(), &[Item::Value(Value::Integer(77))]);

    let inner = try_scope(
        &throw_named(5, 0, "@CATCH"),
        &[catch_form(), throw_named(6, 0, "@CATCH")].concat(),
    );
    let code = [
        enter("Top", &[]),
        try_scope(&inner, &[catch_form(), local_index(0), vec![9, 0]].concat()),
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    run_existing(&mut vm, 16);
    assert_eq!(vm.returned(), Some(&Value::Integer(6)));
}
#[test]
fn script_exception_ordinary_errors_and_scope_limits() {
    let code = [
        enter("Top", &[]),
        integer(77),
        try_scope(
            &[vec![1], throw_named(9, 0, "@CATCH")].concat(),
            &[catch_form(), vec![9, 0]].concat(),
        ),
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4 {
        vm.step().unwrap();
    }
    let handler = vm.frames()[0].exception_handlers[0].clone();
    assert_eq!(vm.step(), Err(Error::ThrowCorruptStack));
    assert_eq!(vm.frames()[0].exception_handlers, &[handler]);
    assert!(vm.frames()[0].pending_catch.is_none());
    assert!(vm.stack().is_empty());

    let code = [
        enter("Top", &[]),
        try_scope(
            &throw_named(9, 0, "@CATCH"),
            &[enter("@CATCH", &[(4, "only")]), vec![9, 0]].concat(),
        ),
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..3 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::CatchInvalid));
    assert_eq!(vm.frames()[0].pending_catch.as_ref().unwrap().code, 9);
    assert_eq!(vm.frames()[0].block_locals.len(), 1);

    let code = [vec![2, 0, 1], throw_named(65535, 1, "@CATCH"), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::UnhandledException {
            code: 65535,
            message: "<null>".into()
        })
    );
    assert!(vm.stack().is_empty());
    assert_eq!(vm.step(), Ok(Step::Halted));
    let code = [integer(3), throw_named(7, 1, "other"), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::ThrowForm {
            name: "other".into(),
            argc: 1
        })
    );
    assert!(vm.stack().is_empty());

    let code = try_scope(&[], &[9, 0]);
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(vm.step(), Err(Error::TryScope));
    let mut code = enter("Top", &[]);
    code.extend(try_scope(&[], &[]).repeat(4097));
    code.extend([9, 0]);
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..4097 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::TryScope));
    assert_eq!(vm.frames()[0].exception_handlers.len(), 4096);
}

fn object(v: &Value) -> urgal_entis_native_adapter::storage::RuntimeObject {
    match v {
        Value::RuntimeObject(o) => o.clone(),
        _ => panic!("expected runtime object"),
    }
}
fn load_object(class: &str) -> Vec<u8> {
    [vec![2, 0, 0], name(class)].concat()
}
fn new_object(n: &str, class: &str) -> Vec<u8> {
    [vec![0, 1, 0], name(class), name(n)].concat()
}
#[test]
fn pure_object_fields_placeholder_order_and_reference_identity() {
    let code = [
        enter("Top", &[]),
        new_object("o", "Custom"),
        local_index(0),
        element(3),
        integer(7),
        vec![3, 255, 1],
        local_index(0),
        key_element("__f_1"),
        integer(9),
        vec![3, 255, 1],
        local_index(0),
        element(4),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    let o = object(match vm.frames()[0].locals().get("o").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    run_existing(&mut vm, 30);
    let (names, fields) = o.snapshot();
    assert_eq!(names, ["__f_0", "__f_1", "__f_2", "__f_3", "__f_1"]);
    assert_eq!(fields.len(), 2);
    assert_eq!(fields[0].name, "__f_3");
    assert_eq!(fields[1].name, "__f_1");
    assert_eq!(vm.returned(), Some(&Value::Integer(9)));

    let code = [
        load_object("SpriteParam"),
        key_element("ptDstPos"),
        element(0),
        integer(8),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    let param = object(&vm.resolve(&vm.stack()[0]).unwrap());
    let fields = param.snapshot().1;
    let point = object(&fields.iter().find(|e| e.name == "ptDstPos").unwrap().value);
    run_existing(&mut vm, 8);
    assert_eq!(point.snapshot().1[0].value, Value::Integer(8));

    // A reference formal resolves source RefCounted object identity, not
    // the caller slot. Rebasing the formal leaves the caller's owner.
    let main = [
        enter("Top", &[]),
        new_object("o", "Custom"),
        local_index(0),
        call("F", 1, 3),
        vec![1],
        local_index(0),
        vec![9, 0],
    ]
    .concat();
    let body = [
        enter("F", &[(1, "arg")]),
        local_index(0),
        load_object("Point"),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = function_program(&main, &[("F", body)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    let owner = object(match vm.frames()[0].locals().get("o").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    run_existing(&mut vm, 20);
    assert!(object(vm.returned().unwrap()).same_owner(&owner));
}
#[test]
fn pure_object_named_and_indexed_capacities_and_constructor_boundaries() {
    for index in [-1, 65_536] {
        let code = [
            load_object("Custom"),
            element(index),
            integer(7),
            vec![3, 255, 9, 0],
        ]
        .concat();
        let source = program(&code, &[]);
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        vm.step().unwrap();
        let o = object(&vm.resolve(&vm.stack()[0]).unwrap());
        vm.step().unwrap();
        assert_eq!(vm.resolve(&vm.stack()[0]), Ok(Value::Null));
        vm.step().unwrap();
        assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
        assert!(o.snapshot().0.is_empty());
        assert_eq!(vm.stack().len(), 1);
    }
    let code = [
        enter("Top", &[]),
        new_object("o", "Custom"),
        local_index(0),
        element(65_535),
        integer(7),
        vec![3, 255, 1],
        local_index(0),
        key_element("__f_0"),
        integer(9),
        vec![3, 255, 1],
        local_index(0),
        element(65_536),
        vec![9, 0],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    let o = object(match vm.frames()[0].locals().get("o").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    run_existing(&mut vm, 20);
    assert_eq!(o.snapshot().0.len(), 65_537);
    assert_eq!(o.snapshot().1.len(), 2);
    assert_eq!(vm.returned(), Some(&Value::Integer(9)));

    // Named instance reference store ignores set_field(false), unlike
    // indexed store. Existing state remains full, expression returns RHS.
    let mut code = [enter("Top", &[]), new_object("o", "Custom")].concat();
    for i in 0..65_536 {
        code.extend([local_index(0), element(i), integer(i), vec![3, 255, 1]].concat());
    }
    code.extend(
        [
            local_index(0),
            key_element("extra"),
            integer(7),
            vec![3, 255, 9, 0],
        ]
        .concat(),
    );
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    let o = object(match vm.frames()[0].locals().get("o").unwrap() {
        Item::Value(v) => v,
        _ => panic!(),
    });
    run_existing(&mut vm, 327_700);
    assert_eq!(o.snapshot().1.len(), 65_536);
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));
    assert!(!o.snapshot().1.iter().any(|e| e.name == "extra"));

    let code = [load_object("Custom"), vec![9, 0]].concat();
    let source = function_program(
        &code,
        &[("Custom::Custom", [enter("ctor", &[]), vec![9, 0]].concat())],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(vm.step(), Ok(Step::Running));
    assert_eq!(vm.executed(), 3);
    assert!(vm.frames().is_empty());
    assert_eq!(
        object(&vm.resolve(&vm.stack()[0]).unwrap()).class(),
        "Custom"
    );
    let code = [
        enter("Top", &[]),
        new_object("o", "Custom"),
        local_index(0),
        key_element("self"),
        local_index(0),
        vec![3, 255],
    ]
    .concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    for _ in 0..5 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::ObjectCycle)));
}

fn member_field(n: &str) -> Vec<u8> {
    [vec![2, 2, 6], name(n)].concat()
}
fn member_index(i: i32) -> Vec<u8> {
    [vec![2, 2, 4], i.to_le_bytes().to_vec()].concat()
}
fn member_new(n: &str, ty: u8) -> Vec<u8> {
    [vec![0, 2, ty], name(n)].concat()
}
#[test]
fn pure_member_dispatch_current_owner_and_inheritance() {
    let main = [load_object("Custom"), call("Outer", 1, 2), vec![9, 0]].concat();
    let outer = [
        enter("Outer", &[(0, "this")]),
        member_new("n", 4),
        member_field("n"),
        integer(8),
        vec![3, 255, 1],
        call("Inner", 0, 5),
        vec![9, 0],
    ]
    .concat();
    let inner = [
        enter("Inner", &[(0, "this")]),
        call("Helper", 0, 3),
        vec![9, 0],
    ]
    .concat();
    let helper = [enter("Helper", &[]), member_field("n"), vec![9, 0]].concat();
    let source = function_program(
        &main,
        &[
            ("Custom::Outer", outer),
            ("Custom::Inner", inner),
            ("Helper", helper),
        ],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    let owner = object(&vm.resolve(&vm.stack()[0]).unwrap());
    vm.step().unwrap();
    vm.step().unwrap();
    assert!(vm.frames()[0].this_obj.as_ref().unwrap().same_owner(&owner));
    for _ in 0..9 {
        vm.step().unwrap();
    }
    assert_eq!(vm.frames().len(), 3);
    assert!(vm.frames()[1].this_obj.as_ref().unwrap().same_owner(&owner));
    assert!(vm.frames()[2].this_obj.is_none());
    run_existing(&mut vm, 16);
    assert_eq!(vm.returned(), Some(&Value::Integer(8)));

    // Explicit mode2 folds class::method; implicit mode5 uses exact
    // spelling before global fallback.
    for (query, expected) in [("Inner", 7), ("inner", 9)] {
        let outer = [
            enter("Outer", &[(0, "this")]),
            call(query, 0, 5),
            vec![9, 0],
        ]
        .concat();
        let inner = [enter("Inner", &[(0, "this")]), integer(7), vec![9, 0]].concat();
        let g = [enter("inner", &[]), integer(9), vec![9, 0]].concat();
        let source = function_program(
            &main,
            &[
                ("custom::outer", outer),
                ("Custom::Inner", inner),
                ("inner", g),
            ],
        );
        let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
        run_existing(&mut vm, 16);
        assert_eq!(vm.returned(), Some(&Value::Integer(expected)));
    }
}
#[test]
fn pure_member_null_errors_get_type_and_checked_declaration_cap() {
    let code = [member_new("discard", 4), vec![2, 2, 1, 9, 0]].concat();
    assert_eq!(run(&code), Value::Null);
    let code = [member_field("missing"), vec![9, 0]].concat();
    assert_eq!(run(&code), Value::Null);
    let code = [member_field("missing"), integer(7), vec![3, 255, 9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.step(), Err(Error::StoreIndexLimit));
    assert!(matches!(&vm.stack()[0], Item::NullRef(_)));

    for (receiver, ty) in [
        (vec![2, 0, 1], ""),
        (integer(7), "Integer"),
        (real(1.0), "Real"),
        (string("x"), "String"),
        (immediate_array(), "Array"),
        (vec![2, 0, 3], "Hash"),
        (load_object("Point"), "Point"),
    ] {
        let code = [receiver, call("GetType", 1, 2), vec![9, 0]].concat();
        assert_eq!(run(&code), Value::String(ty.into()));
    }
    let code = [call("Missing", 0, 2), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(
        vm.step(),
        Err(Error::MemberReceiverMissing("Missing".into()))
    );
    let code = [load_object("Custom"), call("Missing", 1, 2), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::MemberMissing {
            class: "Custom".into(),
            name: "Missing".into()
        })
    );
    let code = [load_object("Custom"), call("hitret", 1, 2), vec![9, 0]].concat();
    let source = program(&code, &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::Call {
            mode: 2,
            name: "hitret".into()
        }))
    );

    // Member declaration checks set_field(false) unlike ordinary named
    // object reference store. Full fields remain unchanged on error.
    let main = [load_object("Custom"), call("Fill", 1, 2), vec![9, 0]].concat();
    let mut body = enter("Fill", &[(0, "this")]);
    for i in 0..65_536 {
        body.extend([member_index(i), integer(i), vec![3, 255, 1]].concat());
    }
    body.extend(member_new("extra", 4));
    body.extend([9, 0]);
    let source = function_program(&main, &[("Custom::Fill", body)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    vm.step().unwrap();
    let owner = vm.frames()[0].this_obj.as_ref().unwrap().clone();
    for _ in 0..262_144 {
        vm.step().unwrap();
    }
    assert_eq!(vm.step(), Err(Error::ObjectFieldLimit));
    assert_eq!(owner.snapshot().1.len(), 65_536);
    assert!(!owner.snapshot().1.iter().any(|e| e.name == "extra"));
}

#[test]
fn pure_constructor_shared_state_and_isolated_continuation() {
    let main = [
        enter("Top", &[]),
        integer(42),
        load_object("Custom"),
        key_element("x"),
        vec![12, 0, 9, 0],
    ]
    .concat();
    let ctor = [
        enter("ctor", &[(0, "this")]),
        member_new("x", 4),
        member_field("x"),
        integer(7),
        vec![3, 255, 1],
        load_object("Inner"),
        vec![1],
        integer(99),
        vec![9, 0],
    ]
    .concat();
    let inner = [
        enter("inner", &[(0, "this")]),
        vec![2, 3, 6],
        name("shared"),
        integer(5),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let source = function_program(&main, &[("Custom::Custom", ctor), ("Inner::Inner", inner)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    vm.step().unwrap();
    assert_eq!(vm.frames()[0].id, 1);
    assert_eq!(vm.step(), Ok(Step::Running));
    assert_eq!(vm.executed(), 18);
    assert_eq!(vm.frames().len(), 1);
    assert_eq!(vm.frames()[0].id, 1);
    assert_eq!(vm.stack()[0], Item::Value(Value::Integer(42)));
    assert_eq!(
        vm.names(Lane::Global).get("shared"),
        Some(&Value::Integer(5))
    );
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(49)));
}
#[test]
fn pure_constructor_failures_and_nested_budget() {
    let main = [integer(42), load_object("Custom"), vec![9, 0]].concat();
    let ctor = [
        enter("ctor", &[(0, "this")]),
        vec![2, 3, 6],
        name("shared"),
        integer(7),
        vec![3, 255, 1, 12, 0],
    ]
    .concat();
    let source = function_program(&main, &[("Custom::Custom", ctor)]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert!(
        matches!(vm.step(),Err(Error::ConstructorFailure{possible_effects:true,cause,..}) if matches!(*cause, Error::StackUnderflow{operation:"operate",..}))
    );
    assert_eq!(vm.stack(), &[Item::Value(Value::Integer(42))]);
    assert_eq!(
        vm.names(Lane::Global).get("shared"),
        Some(&Value::Integer(7))
    );
    let source = function_program(
        &main,
        &[(
            "Custom::Custom",
            [load_object("Custom"), vec![9, 0]].concat(),
        )],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    let mut err = vm.step().unwrap_err();
    for _ in 0..33 {
        match err {
            Error::ConstructorFailure {
                cause,
                possible_effects: false,
                ..
            } => err = *cause,
            _ => panic!("{err:?}"),
        }
    }
    assert_eq!(err, Error::SyncDepthLimit);
    let source = function_program(
        &main,
        &[(
            "Custom::Custom",
            [vec![6], (-5_i32).to_le_bytes().to_vec()].concat(),
        )],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert!(
        matches!(vm.step(),Err(Error::ConstructorFailure{possible_effects:true,cause,..}) if matches!(*cause,Error::SyncTimeout{..}))
    );
    assert_eq!(vm.executed(), 1_000_002);
    let source = function_program(
        &main,
        &[(
            "Custom::Custom",
            [load_object("Sprite"), vec![9, 0]].concat(),
        )],
    );
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    vm.step().unwrap();
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::ObjectClass(
            "Sprite".into()
        )))
    );
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
}

fn runtime_storage_program(
    main: &[u8],
    functions: &[(&str, Vec<u8>)],
    globals: &[(&str, Vec<u8>)],
    data: &[(&str, Vec<u8>)],
) -> Vec<u8> {
    let mut source = function_program(main, functions);
    let mut g = dw(globals.len() as u32).to_vec();
    for (n, v) in globals {
        g.extend(name(n));
        g.extend(v);
    }
    let mut d = dw(data.len() as u32).to_vec();
    for (n, v) in data {
        d.extend(name(n));
        d.extend(v);
    }
    source.extend(section("global", &g));
    source.extend(section("data", &d));
    let len = (source.len() - 64) as u32;
    source[56..60].copy_from_slice(&dw(len));
    source
}
fn descriptor_obj(class: &str) -> Vec<u8> {
    [dw(0).to_vec(), name(class)].concat()
}
#[test]
fn runtime_storage_constructors_preserve_order_and_live_initial_aliases() {
    use urgal_entis_native_adapter::pure_vm::PureLoad;
    let main = [vec![2, 3, 4], dw(1).to_vec(), key_element("x"), vec![9, 0]].concat();
    let ctor = [
        enter("ctor", &[(0, "this")]),
        member_new("x", 4),
        member_field("x"),
        vec![2, 3, 4],
        dw(0).to_vec(),
        vec![3, 255, 1],
        vec![2, 3, 6],
        name("future"),
        integer(99),
        vec![3, 255, 1],
        vec![2, 3, 6],
        name("saved"),
        vec![2, 2, 1, 3, 255, 9, 0],
    ]
    .concat();
    let source = runtime_storage_program(
        &main,
        &[("Custom::Custom", ctor)],
        &[
            ("previous", descriptor_int(7)),
            ("object", descriptor_obj("Custom")),
            ("future", descriptor_int(11)),
        ],
        &[],
    );
    assert!(admit_program(&source).is_err()); // immutable admission remains static
    let PureLoad::Ready(mut vm) = PureVm::load_pure(&source).unwrap() else {
        panic!()
    };
    assert_eq!(vm.ip(), 0);
    assert!(vm.stack().is_empty());
    assert!(vm.frames().is_empty());
    assert_eq!(
        vm.names(Lane::Global).get("future"),
        Some(&Value::Integer(11))
    );
    let owner = object(&vm.slots(Lane::Global)[1].value);
    assert!(owner.same_owner(&object(vm.names(Lane::Global).get("saved").unwrap())));
    let names: Vec<_> = vm
        .names(Lane::Global)
        .entries()
        .iter()
        .map(|x| x.name.as_str())
        .collect();
    assert_eq!(names, ["previous", "future", "saved", "object"]);
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));
}
#[test]
fn runtime_storage_failure_keeps_prior_effects_and_stops_entry() {
    use urgal_entis_native_adapter::{pure_vm::PureLoad, storage::InitScope};
    let ctor = [
        enter("ctor", &[(0, "this")]),
        vec![2, 3, 6],
        name("effect"),
        integer(88),
        vec![3, 255, 1],
        vec![2, 3, 4],
        dw(1).to_vec(),
        vec![9, 0],
    ]
    .concat();
    let source = runtime_storage_program(
        &[9, 0],
        &[("Custom::Custom", ctor)],
        &[
            ("previous", descriptor_int(7)),
            ("object", descriptor_obj("Custom")),
            ("future", descriptor_int(11)),
        ],
        &[],
    );
    let PureLoad::Failed { mut vm, error } = PureVm::load_pure(&source).unwrap() else {
        panic!()
    };
    assert_eq!(error.scope, InitScope::Global("object".into()));
    assert!(
        matches!(error.cause,Error::ConstructorFailure{possible_effects:true,cause,..} if *cause==Error::StorageIndex{lane:Lane::Global,index:1})
    );
    assert_eq!(vm.slots(Lane::Global).len(), 1);
    assert_eq!(
        vm.names(Lane::Global).get("effect"),
        Some(&Value::Integer(88))
    );
    assert_eq!(vm.step(), Err(Error::InitializationStopped));
    let source = runtime_storage_program(
        &[9, 0],
        &[],
        &[
            ("previous", descriptor_int(7)),
            ("host", descriptor_obj("Sprite")),
        ],
        &[],
    );
    let PureLoad::Failed { mut vm, error } = PureVm::load_pure(&source).unwrap() else {
        panic!()
    };
    assert_eq!(
        error.cause,
        Error::Unsupported(Unsupported::ObjectClass("Sprite".into()))
    );
    assert_eq!(vm.step(), Err(Error::InitializationStopped));
}

fn prologue_program(prologues: &[Vec<u8>], functions: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut image = Vec::new();
    let mut table = dw(prologues.len() as u32).to_vec();
    for code in prologues {
        table.extend(dw(image.len() as u32));
        image.extend(code);
    }
    table.extend(dw(1));
    table.extend(dw(u32::MAX)); // unvalidated epilogue never runs
    table.extend(dw(functions.len() as u32));
    for (n, code) in functions {
        table.extend(dw(image.len() as u32));
        table.extend(name(n));
        image.extend(code);
    }
    let mut content = section("image", &image);
    content.extend(section("function", &table));
    let mut source = program(&[5], &[]);
    source.truncate(56);
    source.extend(dw(content.len() as u32));
    source.extend(dw(0));
    source.extend(content);
    source
}
#[test]
fn pure_startup_prologues_and_named_entry_replacement() {
    use urgal_entis_native_adapter::pure_vm::PureLoad;
    let pro = [vec![2, 3, 6], name("g"), integer(7), vec![3, 255, 9, 0]].concat();
    let main = [
        enter("MainFrame", &[(4, "n")]),
        local_index(0),
        vec![2, 3, 6],
        name("g"),
        vec![12, 0, 9, 0],
    ]
    .concat();
    let warm = [
        enter("WarmFrame", &[(4, "n")]),
        vec![2, 3, 6],
        name("g"),
        local_index(0),
        vec![3, 255, 9, 0],
    ]
    .concat();
    let replay = [
        enter("ReplayFrame", &[(4, "n")]),
        local_index(0),
        vec![9, 0],
    ]
    .concat();
    let source = prologue_program(
        &[pro.clone(), pro],
        &[("main", main), ("Warm", warm), ("Replay", replay)],
    );
    let PureLoad::Ready(mut vm) = PureVm::load_pure(&source).unwrap() else {
        panic!()
    };
    assert_eq!(vm.execute_prologues(), Ok(2));
    assert_eq!(vm.executed(), 8);
    assert_eq!(vm.ip(), 0);
    assert_eq!(vm.names(Lane::Global).get("g"), Some(&Value::Integer(7)));
    vm.start_entry("MAIN", vec![Value::Integer(4)]).unwrap();
    vm.step().unwrap();
    vm.step().unwrap();
    let ip = vm.ip();
    let stack = vm.stack().to_vec();
    let id = vm.frames()[0].id;
    assert_eq!(
        vm.start_entry("Missing", vec![]),
        Err(Error::FunctionMissing("Missing".into()))
    );
    let sync = vm
        .call_function_sync("Warm", vec![Value::Integer(3)], 100)
        .unwrap();
    assert_eq!(sync.result, Value::Integer(3));
    assert_eq!(sync.steps, 5);
    assert!(sync.possible_effects);
    assert_eq!(vm.ip(), ip);
    assert_eq!(vm.stack(), stack);
    assert_eq!(vm.frames()[0].id, id);
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(7)));
    assert_eq!(vm.completed_entry_name(), "MainFrame");
    vm.start_entry("MAIN", vec![Value::Integer(4)]).unwrap();
    vm.step().unwrap();
    vm.start_entry("Replay", vec![Value::Integer(9)]).unwrap();
    assert!(vm.frames().is_empty());
    assert!(vm.stack().is_empty());
    assert_eq!(vm.completed_entry_name(), "");
    run_existing(&mut vm, 8);
    assert_eq!(vm.returned(), Some(&Value::Integer(9)));
    assert_eq!(vm.completed_entry_name(), "ReplayFrame");
}
#[test]
fn pure_startup_first_prologue_failure_and_sync_budget() {
    use urgal_entis_native_adapter::pure_vm::PureLoad;
    let pre = [vec![2, 3, 6], name("g"), integer(7), vec![3, 255, 9, 0]].concat();
    let bad = [
        vec![2, 3, 6],
        name("bad"),
        integer(8),
        vec![3, 255, 1, 12, 0],
    ]
    .concat();
    let never = [vec![2, 3, 6], name("never"), integer(9), vec![3, 255, 9, 0]].concat();
    let warm = [enter("Warm", &[]), load_object("C"), vec![9, 0]].concat();
    let ctor = [
        enter("Ctor", &[(0, "this")]),
        vec![2, 3, 6],
        name("nested"),
        integer(4),
        vec![3, 255, 1, 9, 0],
    ]
    .concat();
    let source = prologue_program(
        &[pre, bad, never],
        &[("Warm", warm), ("C::C", ctor), ("main", vec![9, 0])],
    );
    let PureLoad::Ready(mut vm) = PureVm::load_pure(&source).unwrap() else {
        panic!()
    };
    let fail = vm.execute_prologues().unwrap_err();
    assert_eq!(fail.executed, 1);
    assert_eq!(fail.failure.steps, 4);
    assert!(fail.failure.possible_effects);
    assert_eq!(vm.names(Lane::Global).get("g"), Some(&Value::Integer(7)));
    assert_eq!(vm.names(Lane::Global).get("bad"), Some(&Value::Integer(8)));
    assert!(vm.names(Lane::Global).get("never").is_none());
    assert_eq!(
        vm.call_function_sync("Warm", vec![], 0).unwrap_err().cause,
        Error::SyncBudget
    );
    assert_eq!(
        vm.start_entry("main", vec![Value::Null; 4097]),
        Err(Error::EntryArguments)
    );
    assert_eq!(
        vm.call_function_sync("Warm", vec![Value::Null; 4097], 100)
            .unwrap_err()
            .cause,
        Error::SyncArguments
    );
    let before = vm.executed();
    let err = vm.call_function_sync("Warm", vec![], 4).unwrap_err();
    assert_eq!(vm.executed() - before, 4);
    assert!(err.possible_effects);
    assert!(
        matches!(err.cause,Error::ConstructorFailure{cause,..} if matches!(*cause,Error::SyncTimeout{budget:1_000_000,..}))
    );
    assert!(vm.names(Lane::Global).get("nested").is_none());
    vm.start_entry("main", vec![]).unwrap();
    assert_eq!(vm.step(), Ok(Step::Halted));
}
