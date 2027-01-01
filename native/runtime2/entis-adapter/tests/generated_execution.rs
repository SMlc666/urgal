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
    let source = program(&[2, 0, 2, 9, 1], &[]);
    let mut vm = PureVm::new(admit_program(&source).unwrap(), 0);
    assert_eq!(
        vm.step(),
        Err(Error::Unsupported(Unsupported::Load { mode: 0, kind: 2 }))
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
    // The qualified scalar family does not overwrite a compound target.
    let mut globals = dw(1).to_vec();
    globals.extend(name("compound"));
    globals.extend(dw(2));
    globals.extend(dw(0));
    let code = [
        vec![2, 3, 6],
        name("compound"),
        integer(8),
        vec![3, 255, 9, 0],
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
    assert_eq!(
        vm.names(Lane::Global).get("compound"),
        Some(&Value::Array(vec![]))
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
    assert_eq!(vm.step(), Err(Error::Unsupported(Unsupported::LocalWrite)));
    assert_eq!(vm.step(), Err(Error::UnsupportedStopped));
}
