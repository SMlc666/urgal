use urgal_entis_native_adapter::{
    container::{ContainerError, ProgramError, admit_code, admit_program},
    storage::{DataDescriptor, Descriptor, InitScope, ParseError, UnsupportedClass, Value},
};
fn dw(n: u32) -> [u8; 4] {
    n.to_le_bytes()
}
fn add(b: &mut Vec<u8>, n: u32) {
    b.extend(dw(n));
}
fn name(s: &str) -> Vec<u8> {
    let u: Vec<_> = s.encode_utf16().collect();
    let mut b = dw(u.len() as u32).to_vec();
    for x in u {
        b.extend(x.to_le_bytes());
    }
    b
}
fn section(n: &str, b: &[u8]) -> Vec<u8> {
    let mut out = n.as_bytes().to_vec();
    out.resize(8, 0);
    add(&mut out, b.len() as u32);
    add(&mut out, 0);
    out.extend(b);
    out
}
fn file(sections: &[Vec<u8>]) -> Vec<u8> {
    let body = sections.concat();
    let mut out = b"Entis\x1a\0\0".to_vec();
    add(&mut out, u32::MAX);
    add(&mut out, 0);
    out.extend(b"Cotopha Image file");
    out.resize(56, 0);
    add(&mut out, body.len() as u32);
    add(&mut out, 0);
    out.extend(body);
    out
}
fn code(functions: &[&str]) -> Vec<Vec<u8>> {
    let mut t = [dw(0), dw(0), dw(functions.len() as u32)].concat();
    for f in functions {
        add(&mut t, 0);
        t.extend(name(f));
    }
    vec![section("image", &[5]), section("function", &t)]
}
fn value(k: u32, b: &[u8]) -> Vec<u8> {
    [dw(k).as_slice(), b].concat()
}
fn int(n: u32) -> Vec<u8> {
    value(4, &dw(n))
}
fn real(n: f64) -> Vec<u8> {
    value(5, &n.to_le_bytes())
}
fn object(n: &str) -> Vec<u8> {
    value(0, &name(n))
}
fn string(n: &str) -> Vec<u8> {
    value(6, &name(n))
}
fn array(items: &[Vec<u8>]) -> Vec<u8> {
    let mut b = dw(items.len() as u32).to_vec();
    b.extend(items.concat());
    value(2, &b)
}
fn vars(kind: &str, items: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut b = dw(items.len() as u32).to_vec();
    for (n, d) in items {
        b.extend(name(n));
        b.extend(d);
    }
    section(kind, &b)
}
fn single(d: &[u8]) -> Vec<u8> {
    [dw(0x8000_0001).as_slice(), d].concat()
}
fn group(fields: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut b = dw(fields.len() as u32).to_vec();
    for (n, d) in fields {
        b.extend(name(n));
        b.extend(d);
    }
    b
}

#[test]
fn initialized_primitive_storage_and_duplicate_lookup() {
    let mut s = code(&[]);
    s.push(vars(
        "data",
        &[
            ("d", single(&int(9))),
            (
                "group",
                group(&[("a", int(1)), ("b", int(2)), ("a", int(3))]),
            ),
        ],
    ));
    s.push(vars(
        "global",
        &[
            ("g", int(u32::MAX)),
            ("g", string("桜光")),
            (
                "arr",
                array(&[dw(1).to_vec(), dw(3).to_vec(), real(-0.0), array(&[int(7)])]),
            ),
        ],
    ));
    s.push(vars("global", &[("other", int(0x80000000))]));
    s.push(vars(
        "data",
        &[("d", single(&int(10))), ("empty", group(&[]))],
    ));
    let source = file(&s);
    let p = admit_program(&source).unwrap();
    let g = &p.storage.globals;
    let d = &p.storage.data;
    assert_eq!(g.entries().len(), 4);
    assert_eq!(g.entries()[0].value, Value::Integer(4294967295));
    assert_eq!(g.get("g"), Some(&Value::String("桜光".into())));
    assert!(g.get("G").is_none());
    assert!(std::ptr::eq(g.get("g").unwrap(), &g.entries()[1].value));
    assert_eq!(g.get("other"), Some(&Value::Integer(2147483648)));
    let Value::Array(a) = g.get("arr").unwrap() else {
        panic!()
    };
    assert_eq!(a[0], Value::Null);
    assert!(matches!(&a[1],Value::Hash(f) if f.entries().is_empty()));
    assert!(matches!(a[2],Value::Real(v) if v.to_bits()==(-0.0f64).to_bits()));
    assert_eq!(a[3], Value::Array(vec![Value::Integer(7)]));
    assert_eq!(d.entries()[0].value, Value::Integer(9));
    assert_eq!(d.get("d"), Some(&Value::Integer(10)));
    let Value::Group(f) = d.get("group").unwrap() else {
        panic!()
    };
    assert_eq!(f.entries()[0].name, "a");
    assert_eq!(f.entries()[0].value, Value::Integer(3));
    assert_eq!(f.entries()[1].name, "b");
    assert_eq!(f.entries()[1].value, Value::Integer(2));
    assert!(matches!(d.get("empty"),Some(Value::Group(f)) if f.entries().is_empty()));
    assert_eq!(
        p.descriptors.globals()[0].value,
        Descriptor::Integer(u32::MAX)
    );
    assert!(matches!(&p.descriptors.data()[1].value,DataDescriptor::Group(f) if f.len()==3));
}
#[test]
fn exact_pure_instance_defaults_and_case_sensitive_constructor() {
    let mut s = code(&["CUSTOM::CUSTOM", "Point::Point"]);
    s.push(vars(
        "global",
        &[
            ("point", object("Point")),
            ("size", object("Size")),
            ("rect", object("Rect")),
            ("time", object("Time")),
            ("param", object("SpriteParam")),
            ("custom", object("Custom")),
        ],
    ));
    let source = file(&s);
    let p = admit_program(&source).unwrap();
    let g = &p.storage.globals;
    for (n, fields) in [
        ("point", vec!["x", "y"]),
        ("size", vec!["w", "h"]),
        ("rect", vec!["left", "top", "right", "bottom"]),
        (
            "time",
            vec![
                "nYear",
                "nMonth",
                "nDay",
                "nWeek",
                "nHour",
                "nMinute",
                "nSecond",
                "nMilliSecond",
                "nDayOfWeek",
            ],
        ),
    ] {
        let Value::Object(o) = g.get(n).unwrap() else {
            panic!()
        };
        assert_eq!(
            o.fields
                .entries()
                .iter()
                .map(|f| f.name.as_str())
                .collect::<Vec<_>>(),
            fields
        );
        assert!(
            o.fields
                .entries()
                .iter()
                .all(|f| f.value == Value::Integer(0))
        );
    }
    let Value::Object(o) = g.get("param").unwrap() else {
        panic!()
    };
    assert_eq!(
        o.fields
            .entries()
            .iter()
            .map(|f| f.name.as_str())
            .collect::<Vec<_>>(),
        [
            "nFlags",
            "ptDstPos",
            "ptRevCenter",
            "rHorzUnit",
            "rVertUnit",
            "rRevAngle",
            "rCrossingAngle",
            "rgbDimColor",
            "rgbLightColor",
            "nTransparency",
            "rZOrder",
            "rgbColorParam1",
            "rZScale"
        ]
    );
    assert_eq!(
        o.fields.get("rgbLightColor"),
        Some(&Value::Integer(0xffffff))
    );
    assert_eq!(o.fields.get("rHorzUnit"), Some(&Value::Real(1.0)));
    assert_eq!(o.fields.get("rCrossingAngle"), Some(&Value::Real(90.0)));
    let a = o.fields.get("ptDstPos").unwrap();
    let b = o.fields.get("ptRevCenter").unwrap();
    assert_eq!(a, b);
    assert!(!std::ptr::eq(a, b));
    assert!(
        matches!(g.get("custom"),Some(Value::Object(o)) if o.class=="Custom" && o.fields.entries().is_empty())
    );
}
#[test]
fn explicit_host_and_constructor_refusal_after_code_admission() {
    for class in [
        "ResourceManager",
        "Sprite",
        "SuperSprite",
        "MessageSprite",
        "MovieSprite",
        "Window",
        "WndSpriteCmd",
        "InputFilter",
        "ToneFilter",
        "Resource",
        "File",
    ] {
        let mut s = code(&[]);
        s.push(vars(
            "data",
            &[("g", group(&[("field", array(&[object(class)]))]))],
        ));
        let source = file(&s);
        let Err(ProgramError::StorageInitialization(e)) = admit_program(&source) else {
            panic!()
        };
        assert_eq!(
            e.scope,
            InitScope::Group {
                name: "g".into(),
                tag: "field".into()
            }
        );
        assert_eq!(e.class, UnsupportedClass::Host(class.into()));
        assert!(admit_code(&source).unwrap().has_unadmitted_storage());
    }
    let mut s = code(&["Custom::Custom"]);
    s.push(vars("data", &[("later", single(&object("Window")))]));
    s.push(vars("global", &[("first", object("Custom"))]));
    let source = file(&s);
    let Err(ProgramError::StorageInitialization(e)) = admit_program(&source) else {
        panic!()
    };
    assert_eq!(e.scope, InitScope::Global("first".into()));
    assert_eq!(
        e.class,
        UnsupportedClass::Constructor("Custom::Custom".into())
    );
    s[0] = section("image", &[255]);
    assert!(matches!(
        admit_program(&file(&s)),
        Err(ProgramError::Code(ContainerError::Image(_)))
    ));
}
#[test]
fn descriptor_errors_and_physical_section_precedence() {
    let bads = [
        (section("global", &[]), ParseError::GlobalCountMissing),
        (section("global", &dw(100001)), ParseError::GlobalCountLimit),
        (section("data", &[]), ParseError::DataCountMissing),
        (section("data", &dw(100001)), ParseError::DataCountLimit),
        (section("global", &dw(1)), ParseError::StringLengthMissing),
        (
            section("global", &[dw(1), dw(u32::MAX)].concat()),
            ParseError::StringReferenceMissing,
        ),
        (
            section("global", &[dw(1), dw(65537)].concat()),
            ParseError::StringRange,
        ),
        (
            section("data", &[dw(1).as_slice(), name("x").as_slice()].concat()),
            ParseError::DataLengthMissing,
        ),
        (
            vars("global", &[("x", vec![])]),
            ParseError::ObjectTypeMissing,
        ),
        (
            vars("global", &[("x", dw(2).to_vec())]),
            ParseError::ArrayLengthMissing,
        ),
        (
            vars("global", &[("x", dw(4).to_vec())]),
            ParseError::IntegerMissing,
        ),
        (
            vars("global", &[("x", dw(5).to_vec())]),
            ParseError::RealMissing,
        ),
        (
            vars("global", &[("x", dw(7).to_vec())]),
            ParseError::UnknownType(7),
        ),
    ];
    for (bad, error) in bads {
        let mut s = vec![bad];
        s.extend(code(&[]));
        assert_eq!(
            admit_program(&file(&s)).unwrap_err(),
            ProgramError::StorageDescriptor(error)
        );
    }
    assert_eq!(
        admit_program(&file(&[section("function", &[]), section("global", &[])])).unwrap_err(),
        ProgramError::Code(ContainerError::AddressTableIncomplete)
    );
    assert_eq!(
        admit_program(&file(&[section("global", &[]), section("function", &[])])).unwrap_err(),
        ProgramError::StorageDescriptor(ParseError::GlobalCountMissing)
    );
}
#[test]
fn unresolved_placeholders_tail_and_bounded_depth() {
    let mut raw = dw(1).to_vec();
    add(&mut raw, 0x80000001);
    add(&mut raw, 127);
    raw.extend(value(6, &[dw(0x80000000), dw(9)].concat()));
    raw.extend([0xff, 0xff]);
    let mut s = code(&[]);
    s.push(section("global", &raw));
    let source = file(&s);
    let p = admit_program(&source).unwrap();
    assert_eq!(
        p.storage.globals.get("[conststr #127]"),
        Some(&Value::String("[conststr #9]".into()))
    );
    let mut deep = Vec::new();
    for _ in 0..256 {
        deep.extend([dw(2), dw(1)].concat());
    }
    deep.extend(dw(1));
    let mut s = code(&[]);
    s.push(vars("global", &[("deep", deep)]));
    assert_eq!(
        admit_program(&file(&s)).unwrap_err(),
        ProgramError::StorageDescriptor(ParseError::OutsideQualifiedDepth)
    );
}
