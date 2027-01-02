use urgal_entis_native_adapter::image::{
    ImageError, InstructionError as E, MAX_IMAGE_INSTRUCTIONS, MAX_IMAGE_SIZE, validate_image,
};

fn append_i32(bytes: &mut Vec<u8>, n: i32) {
    bytes.extend(n.to_le_bytes());
}
fn literal(bytes: &mut Vec<u8>, text: &str) {
    let units: Vec<_> = text.encode_utf16().collect();
    append_i32(bytes, units.len() as i32);
    for unit in units {
        bytes.extend(unit.to_le_bytes());
    }
}
fn reference(bytes: &mut Vec<u8>, index: i32) {
    append_i32(bytes, i32::MIN);
    append_i32(bytes, index);
}
fn instruction_error(bytes: &[u8], address: u32, kind: E) {
    assert_eq!(
        validate_image(bytes, None).unwrap_err(),
        ImageError::Instruction { address, kind }
    );
}

// The exact existing vm_safety_smoke.gd authored fixed-width vectors; each
// original truncated prefix is retained as a negative, not a fabricated VM.
#[test]
fn authored_fixed_width_vectors() {
    let mut forms = vec![vec![1], vec![5], vec![11]];
    for code in [3, 9, 12, 13, 14] {
        forms.push(vec![code, 255]);
    }
    for mode in 0..5 {
        for ty in 1..6 {
            let mut form = vec![2, mode, ty];
            form.resize(
                match ty {
                    4 => 7,
                    5 => 11,
                    _ => 3,
                },
                0,
            );
            forms.push(form);
        }
    }
    assert_eq!(forms.len(), 33);
    for form in forms {
        let mut pair = form.clone();
        pair.push(5);
        let result = validate_image(&pair, None).unwrap();
        assert_eq!(result.instruction_starts(), &[0, form.len() as u32]);
        assert_eq!(result.bytes(), pair);
        for len in 1..form.len() {
            instruction_error(&form[..len], 0, E::Incomplete);
        }
    }
    instruction_error(&[2, 5, 4, 0, 0, 0, 0], 0, E::LoadMode);
    assert_eq!(
        validate_image(&[9, 1], None).unwrap().instruction_starts(),
        &[0]
    );
}

#[test]
fn authored_literal_real_and_reference() {
    let mut text = vec![2, 0, 6];
    literal(&mut text, "桜光");
    let mut real = vec![2, 0, 5];
    real.extend(1.25f64.to_le_bytes());
    let mut mixed = text.clone();
    mixed.extend(&real);
    assert_eq!(
        validate_image(&mixed, None).unwrap().instruction_starts(),
        &[0, text.len() as u32]
    );
    instruction_error(&text[..text.len() - 1], 0, E::Incomplete);
    instruction_error(&real[..real.len() - 1], 0, E::Incomplete);
    let mut referenced = vec![2, 0, 6];
    reference(&mut referenced, 0);
    assert_eq!(
        validate_image(&referenced, Some(1))
            .unwrap()
            .conststr_references(),
        &[0]
    );
    assert_eq!(
        validate_image(&referenced, Some(0)).unwrap_err(),
        ImageError::ConstStringOutOfRange { index: 0, count: 0 }
    );
    assert_eq!(
        validate_image(&referenced, None)
            .unwrap()
            .conststr_references(),
        &[0]
    );
    let mut bad = vec![2, 0, 6];
    reference(&mut bad, -1);
    instruction_error(&bad, 0, E::ConstStringIndex);
}

#[test]
fn all_variable_operand_forms_and_targets() {
    let mut parts = Vec::new();
    // new object with class/name string references; new other type with UTF-16 name.
    let mut new_object = vec![0, 2, 0];
    reference(&mut new_object, 2);
    reference(&mut new_object, 1);
    parts.push(new_object);
    let mut new_int = vec![0, 0, 4];
    literal(&mut new_int, "变量");
    parts.push(new_int);
    let mut load_object = vec![2, 4, 0];
    literal(&mut load_object, "Object");
    parts.push(load_object);
    // enter with typed args, including object class and named conststr ref.
    let mut enter = vec![4];
    literal(&mut enter, "test");
    append_i32(&mut enter, 2);
    enter.push(0);
    literal(&mut enter, "Class");
    reference(&mut enter, 1);
    enter.push(6);
    literal(&mut enter, "name");
    parts.push(enter);
    // enter exception: relative offset zero points at following instruction.
    let mut exception = vec![4];
    literal(&mut exception, "");
    append_i32(&mut exception, -1);
    exception.push(255);
    append_i32(&mut exception, 0);
    parts.push(exception);
    let mut jump = vec![6];
    append_i32(&mut jump, 0);
    parts.push(jump);
    let mut conditional = vec![7, 255];
    append_i32(&mut conditional, 0);
    parts.push(conditional);
    for mode in 0..=5 {
        let mut call = vec![8, mode];
        append_i32(&mut call, 4096);
        literal(&mut call, "call");
        if mode == 0 {
            call.extend([255, 255]);
        }
        parts.push(call);
    }
    for ty in 0..=6 {
        let mut element = vec![10, ty];
        match ty {
            0 => literal(&mut element, "class"),
            4 => append_i32(&mut element, -123),
            5 => element.extend(f64::NAN.to_le_bytes()),
            6 => reference(&mut element, 0),
            _ => {}
        }
        parts.push(element);
    }
    parts.push(vec![9, 1]);
    let mut bytes = Vec::new();
    let mut starts = Vec::new();
    for part in parts {
        starts.push(bytes.len() as u32);
        bytes.extend(part);
    }
    let index = validate_image(&bytes, Some(3)).unwrap();
    assert_eq!(index.instruction_starts(), starts);
    assert_eq!(index.conststr_references(), &[2, 1, 1, 0]);
    for start in starts {
        assert!(index.is_instruction_boundary(i64::from(start)));
    }
    for miss in [-1, 1, 2, bytes.len() as i64, i64::MAX, 0x1_0000_0000] {
        assert!(!index.is_instruction_boundary(miss));
    }
}

#[test]
fn branch_order_and_bounds() {
    // Exact authored branch-into-operand fixture.
    assert_eq!(
        validate_image(&[6, 252, 255, 255, 255, 9, 1], None).unwrap_err(),
        ImageError::InvalidBranch(1)
    );
    for (relative, target) in [(0, 5), (-6, -1), (i32::MAX, -2_147_483_644)] {
        let mut jump = vec![6];
        append_i32(&mut jump, relative);
        assert_eq!(
            validate_image(&jump, None).unwrap_err(),
            ImageError::InvalidBranch(target)
        );
    }
    let mut backward = vec![6];
    append_i32(&mut backward, -5);
    assert!(validate_image(&backward, None).is_ok());
    let mut bad = vec![2, 0, 6];
    reference(&mut bad, 9);
    bad.push(6);
    append_i32(&mut bad, 0);
    let eof = bad.len() as i64;
    assert_eq!(
        validate_image(&bad, Some(1)).unwrap_err(),
        ImageError::InvalidBranch(eof)
    );
    // Decode failure before post-scan branch and conststr checks.
    bad.push(255);
    instruction_error(&bad, eof as u32, E::UnknownOpcode(255));
}

#[test]
fn malformed_scalar_and_source_error_order() {
    instruction_error(&[255], 0, E::UnknownOpcode(255));
    instruction_error(&[2, 0, 7], 0, E::UnknownType(7));
    instruction_error(&[2, 5, 7], 0, E::LoadMode);
    instruction_error(&[2, 5, 4, 0], 0, E::Incomplete);
    instruction_error(&[0, 3, 7, 0, 0, 0, 0], 0, E::NewMode);
    instruction_error(&[0, 3, 7], 0, E::Incomplete);
    let mut call = vec![8, 6];
    append_i32(&mut call, i32::MAX);
    literal(&mut call, "");
    instruction_error(&call, 0, E::CallArgumentCount);
    call[1] = 3;
    instruction_error(&call, 0, E::CallArgumentCount);
    let mut enter = vec![4];
    literal(&mut enter, "");
    append_i32(&mut enter, 4097);
    instruction_error(&enter, 0, E::EnterArgumentCount);
    for (len, kind) in [(-2, E::StringMarker), (65537, E::StringTooLong)] {
        let mut bad = vec![2, 0, 6];
        append_i32(&mut bad, len);
        instruction_error(&bad, 0, kind);
    }
    // Index-only validates UTF-16 spans without materializing/rejecting surrogates.
    let mut raw = vec![2, 0, 6];
    append_i32(&mut raw, 1);
    raw.extend([0, 0xd8]);
    assert!(validate_image(&raw, None).is_ok());
    let mut max = vec![2, 0, 6];
    append_i32(&mut max, 65536);
    max.resize(7 + 2 * 65536, 0);
    assert_eq!(
        validate_image(&max, None).unwrap().instruction_starts(),
        &[0]
    );
}

#[test]
fn authored_batch_boundary_and_size_caps() {
    let batch = vec![5; 10_001];
    let result = validate_image(&batch, None).unwrap();
    assert_eq!(result.instruction_starts().len(), batch.len());
    assert_eq!(result.instruction_starts()[10_000], 10_000);
    assert_eq!(
        validate_image(&[], None).unwrap_err(),
        ImageError::EmptyOrOversized
    );
    assert_eq!(
        validate_image(&vec![5; MAX_IMAGE_SIZE + 1], None).unwrap_err(),
        ImageError::EmptyOrOversized
    );
    let mut limit = vec![5; MAX_IMAGE_INSTRUCTIONS + 1];
    assert_eq!(
        validate_image(&limit, None).unwrap_err(),
        ImageError::TooManyInstructions
    );
    limit.push(255);
    instruction_error(
        &limit,
        (MAX_IMAGE_INSTRUCTIONS + 1) as u32,
        E::UnknownOpcode(255),
    );
}
