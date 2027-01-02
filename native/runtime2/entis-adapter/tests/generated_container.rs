use urgal_entis_native_adapter::container::{ContainerError as E, admit_code};
use urgal_entis_native_adapter::image::ImageError;

fn dw(n: u32) -> [u8; 4] {
    n.to_le_bytes()
}
fn push(bytes: &mut Vec<u8>, n: u32) {
    bytes.extend(dw(n));
}
fn name(text: &str) -> Vec<u8> {
    let words: Vec<_> = text.encode_utf16().collect();
    let mut b = dw(words.len() as u32).to_vec();
    for word in words {
        b.extend(word.to_le_bytes());
    }
    b
}
fn section(tag: &[u8], bytes: &[u8]) -> Vec<u8> {
    assert!(tag.len() <= 8);
    let mut s = tag.to_vec();
    s.resize(8, 0);
    push(&mut s, bytes.len() as u32);
    push(&mut s, 0);
    s.extend(bytes);
    s
}
fn file(body: &[u8]) -> Vec<u8> {
    let mut header = b"Entis\x1a\0\0".to_vec();
    push(&mut header, u32::MAX);
    push(&mut header, 0);
    header.extend(b"Cotopha Image file");
    header.resize(56, 0);
    push(&mut header, body.len() as u32);
    push(&mut header, 0);
    header.extend(body);
    header
}
fn functions(prologues: &[u32], epilogues: &[u32], entries: &[(u32, Vec<u8>)]) -> Vec<u8> {
    let mut b = Vec::new();
    for addresses in [prologues, epilogues] {
        push(&mut b, addresses.len() as u32);
        for &address in addresses {
            push(&mut b, address);
        }
    }
    push(&mut b, entries.len() as u32);
    for (address, n) in entries {
        push(&mut b, *address);
        b.extend(n);
    }
    b
}
fn program(image: &[u8], functions: &[u8]) -> Vec<u8> {
    file(&[section(b"image", image), section(b"function", functions)].concat())
}
fn table(entries: &[(Vec<u8>, Vec<u32>)]) -> Vec<u8> {
    let mut b = dw(entries.len() as u32).to_vec();
    for (n, dwords) in entries {
        b.extend(n);
        push(&mut b, dwords.len() as u32);
        for &word in dwords {
            push(&mut b, word);
        }
    }
    b
}

#[test]
fn authored_hosted_main_and_prologue() {
    // Existing tests/test_entis_hosted_player.gd::_write_fixture finish path.
    let mut code = vec![4];
    code.extend(name("main"));
    push(&mut code, 0);
    code.extend([2, 0, 4]);
    push(&mut code, 73);
    code.extend([9, 1]);
    let prologue = code.len() as u32;
    code.extend([2, 0, 4]);
    push(&mut code, 7);
    code.extend([9, 0]);
    let source = program(&code, &functions(&[prologue], &[], &[(0, name("main"))]));
    let admission = admit_code(&source).unwrap();
    assert_eq!(admission.prologues(), [prologue]);
    assert_eq!(admission.functions()[0].name, "main");
    assert_eq!(admission.functions()[0].address, 0);
    assert_eq!(admission.image().instruction_starts(), [0, 17, 24, 26, 33]);
    assert_eq!(admission.image().bytes(), code);
    assert_eq!(admission.sections()[0].name(), "image");
    assert_eq!(admission.section_bytes(0), Some(code.as_slice()));
    assert!(!admission.has_unadmitted_storage());
}

#[test]
fn first_sections_padding_name_rules_and_unvalidated_epilogues() {
    let mut ft = functions(&[0], &[u32::MAX], &[(0, name("")), (0, name("a"))]);
    ft.extend([0xaa, 0xbb]); // function trailer ignored by index.
    let body = [
        section(b" image ", &[5]),
        section(b"image", &[255]),
        section(b"function", &ft),
        section(b"conststr", &dw(0)),
        section(b"conststr", &[]),
        section(b"global", &[0xff]),
        section(b"data", &[0xcc]),
        section(b"x\0suffix", &[1, 2]),
    ]
    .concat();
    let mut source = file(&body);
    source.extend([1, 2, 3]);
    let a = admit_code(&source).unwrap();
    assert_eq!(
        a.sections().iter().map(|s| s.name()).collect::<Vec<_>>(),
        [
            "image", "image", "function", "conststr", "conststr", "global", "data", "x"
        ]
    );
    assert_eq!(a.image().bytes(), [5]);
    assert_eq!(a.declared_size(), body.len());
    assert_eq!(a.trailing_bytes(), 3);
    assert_eq!(a.epilogues_unvalidated(), [u32::MAX]);
    assert!(a.has_unadmitted_storage());
    assert_eq!(a.section_bytes(5), Some([0xff].as_slice()));
    assert_eq!(a.section_bytes(8), None);
}

#[test]
fn authored_constants_bom_nul_reference_and_unqualified_surrogates() {
    // vm_safety_smoke.gd's exact generated Sora+two DWORD entry.
    let mut image = vec![2, 0, 6];
    push(&mut image, 0x8000_0000);
    push(&mut image, 0);
    image.push(5);
    let mut marker = dw(0x8000_0001).to_vec();
    push(&mut marker, 9876543);
    let mut bom = dw(2).to_vec();
    bom.extend([0xfe, 0xff, 0x00, 0x41]);
    let mut nul = dw(3).to_vec();
    nul.extend([0x42, 0, 0, 0, 0x43, 0]);
    let constants = table(&[
        (name("Sora"), vec![0x10203040, 0x50607080]),
        (bom, vec![]),
        (nul, vec![]),
        (name("😀"), vec![]),
    ]);
    let body = [
        section(b"image", &image),
        section(b"function", &functions(&[11], &[], &[(0, marker)])),
        section(b"conststr", &constants),
    ]
    .concat();
    let source = file(&body);
    let a = admit_code(&source).unwrap();
    assert_eq!(a.const_strings(), ["Sora", "A", "B", "😀"]);
    assert_eq!(a.functions()[0].name, "[conststr #9876543]");
    assert_eq!(a.image().conststr_references(), [0]);
    let mut invalid = dw(1).to_vec();
    invalid.extend([0, 0xd8]);
    let source = program(&[5], &functions(&[], &[], &[(0, invalid)]));
    assert_eq!(admit_code(&source).unwrap_err(), E::OutsideQualifiedUtf16);
}

#[test]
fn header_section_and_function_errors() {
    let valid = program(&[5], &functions(&[], &[], &[]));
    for n in 0..64 {
        assert_eq!(admit_code(&valid[..n]).unwrap_err(), E::HeaderIncomplete);
    }
    for (at, err) in [
        (0, E::Magic),
        (8, E::Identity),
        (12, E::Identity),
        (16, E::Marker),
        (60, E::DeclaredLength),
    ] {
        let mut b = valid.clone();
        b[at] ^= 1;
        assert_eq!(admit_code(&b).unwrap_err(), err);
    }
    let mut bad = valid.clone();
    bad[56..60].copy_from_slice(&dw(u32::MAX));
    assert_eq!(admit_code(&bad).unwrap_err(), E::DeclaredLength);
    assert_eq!(admit_code(&file(&[0; 15])).unwrap_err(), E::SectionHeader);
    let mut bad = valid.clone();
    bad[76] = 1;
    assert_eq!(admit_code(&bad).unwrap_err(), E::SectionReserved);
    bad = valid.clone();
    bad[72..76].copy_from_slice(&dw(u32::MAX));
    assert_eq!(
        admit_code(&bad).unwrap_err(),
        E::SectionRange("image".into())
    );
    assert_eq!(
        admit_code(&file(&section(b"image", &[5]))).unwrap_err(),
        E::MissingFunction
    );
    let ft = functions(&[], &[], &[]);
    assert_eq!(
        admit_code(&file(
            &[section(b"function", &ft), section(b"function", &ft)].concat()
        ))
        .unwrap_err(),
        E::DuplicateFunction
    );
    assert_eq!(
        admit_code(&file(&section(b"function", &ft))).unwrap_err(),
        E::MissingImage
    );
    assert_eq!(admit_code(&program(&[], &ft)).unwrap_err(), E::ImageLength);
    for (ft, err) in [
        (vec![], E::AddressTableIncomplete),
        (dw(100001).to_vec(), E::AddressCount),
        (dw(1).to_vec(), E::AddressCount),
        ([dw(0), dw(0)].concat(), E::MissingFunctionCount),
        ([dw(0), dw(0), dw(100001)].concat(), E::FunctionCount),
        ([dw(0), dw(0), dw(1)].concat(), E::FunctionIncomplete),
        (
            [dw(0), dw(0), dw(1), dw(0), dw(u32::MAX)].concat(),
            E::FunctionReferenceIncomplete,
        ),
        (
            [dw(0), dw(0), dw(1), dw(0), dw(65537)].concat(),
            E::FunctionNameLength,
        ),
    ] {
        assert_eq!(admit_code(&program(&[5], &ft)).unwrap_err(), err);
    }
    let mut n = dw(1).to_vec();
    n.extend([0, 0]);
    assert_eq!(
        admit_code(&program(&[5], &functions(&[], &[], &[(0, n)]))).unwrap_err(),
        E::FunctionNameEmpty
    );
}

#[test]
fn source_admission_order_and_constant_errors() {
    let ft = functions(&[1], &[], &[(1, name("bad"))]);
    let result = admit_code(&program(&[2, 0, 4, 0, 0, 0, 0], &ft)).unwrap_err();
    assert_eq!(
        result,
        E::FunctionBoundary {
            name: "bad".into(),
            address: 1
        }
    );
    let ft = functions(&[1], &[], &[(0, name("good"))]);
    assert_eq!(
        admit_code(&program(&[2, 0, 4, 0, 0, 0, 0], &ft)).unwrap_err(),
        E::PrologueBoundary(1)
    );
    let mut image = vec![2, 0, 6];
    push(&mut image, 0x8000_0000);
    push(&mut image, 0);
    assert_eq!(
        admit_code(&program(&image, &ft)).unwrap_err(),
        E::Image(ImageError::ConstStringOutOfRange { index: 0, count: 0 })
    );
    for (constant, error) in [
        (vec![], E::ConststrLength),
        (dw(1).to_vec(), E::ConststrCount),
        (
            [dw(1), dw(65537), dw(0)].concat(),
            E::ConststrEntryTooLong(0),
        ),
        ([dw(1), dw(1), dw(0)].concat(), E::ConststrEntryData(0)),
        ([dw(1), dw(0), dw(1)].concat(), E::ConststrEntryDwords(0)),
        ([dw(0).as_slice(), &[1]].concat(), E::ConststrTail),
    ] {
        let body = [
            section(b"image", &[255]),
            section(b"function", &ft),
            section(b"conststr", &constant),
        ]
        .concat();
        assert_eq!(admit_code(&file(&body)).unwrap_err(), error);
    }
}
