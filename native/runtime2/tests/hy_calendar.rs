#[path = "../hy/calendar.rs"]
mod calendar;

use calendar::{Calendar, Date, text_time_ms, text_units};

fn date(m: u8, d: u8, h: u8, min: u8) -> Date {
    Date::new(m, d, h, min).unwrap()
}

#[test]
fn subminute_signed_rollover_and_cap_match_generated_source() {
    let mut c = Calendar::new(date(12, 31, 23, 59), 0, None).unwrap();
    c.add_script_time(59999);
    assert_eq!(c.snapshot(), (date(12, 31, 23, 59), 59999, None));
    c.add_script_time(1);
    assert_eq!(c.snapshot(), (date(1, 1, 0, 0), 0, None));
    c.add_script_time(-1);
    assert_eq!(c.snapshot(), (date(12, 31, 23, 59), 59999, None));

    let cap = date(1, 1, 0, 0);
    let mut c = Calendar::new(date(12, 31, 23, 59), 59999, Some(cap)).unwrap();
    c.add_script_time(120001);
    assert_eq!(c.snapshot(), (cap, 0, Some(cap)));
    c.add_script_time(59);
    assert_eq!(c.snapshot(), (cap, 59, Some(cap)));
    c.add_minutes(1);
    assert_eq!(c.snapshot(), (cap, 0, Some(cap)));
    c.set_time(17, 45);
    assert_eq!(c.snapshot(), (date(1, 1, 17, 45), 0, Some(cap)));
    c.set_time(90, 30); // HHMM 9030
    assert_eq!(c.snapshot(), (date(1, 1, 17, 30), 0, Some(cap)));
    c.set_time(12, 61);
    assert_eq!(c.snapshot(), (date(1, 1, 12, 30), 0, Some(cap)));
}

#[test]
fn authored_year_limit_and_signed_endpoint_controls() {
    let mut c = Calendar::new(date(11, 1, 0, 0), 0, None).unwrap();
    c.add_days(366_000_000_001);
    assert_eq!(c.snapshot().0, date(11, 2, 0, 0));
    c.add_minutes(-527_040_000_000_001);
    assert_eq!(c.snapshot().0, date(11, 1, 23, 59));

    let cap = date(11, 2, 12, 0);
    let mut c = Calendar::new(date(11, 1, 0, 0), 0, Some(cap)).unwrap();
    c.add_script_time(-1);
    assert_eq!(c.snapshot(), (cap, 0, Some(cap)));

    let cap = date(10, 31, 23, 59);
    let mut c = Calendar::new(cap, 0, Some(cap)).unwrap();
    c.add_script_time(60001);
    assert_eq!(c.snapshot(), (date(11, 1, 0, 0), 1, Some(cap)));

    let mut c = Calendar::new(date(2, 28, 0, 0), 1234, None).unwrap();
    c.add_days(1);
    assert_eq!(c.snapshot().0, date(2, 29, 0, 0));
    c.add_days(1);
    assert_eq!(c.snapshot().0, date(3, 1, 0, 0));
    c.add_days(-1);
    assert_eq!(c.snapshot().0, date(2, 29, 0, 0));
    assert!(c.set_date(11, 1));
    assert_eq!(c.snapshot(), (date(11, 1, 0, 0), 1234, None));

    // Compare actual full-range signed minute deltas to independent i128 cycle math.
    for delta in [i64::MIN, -1, 0, 1, i64::MAX] {
        let start = date(12, 31, 23, 59);
        let mut c = Calendar::new(start, 0, None).unwrap();
        c.add_minutes(delta);
        let expected = (i128::from(start.cycle_minute()) + i128::from(delta)).rem_euclid(527040);
        assert_eq!(i128::from(c.snapshot().0.cycle_minute()), expected);
    }
}

#[test]
fn relative_and_authored_limits_remain_distinct() {
    let cap = date(11, 2, 12, 0);
    let start = date(11, 1, 0, 0);
    let mut relative = Calendar::new(start, 59, Some(cap)).unwrap();
    relative.add_minutes(527040 + 5); // final folded minute is allowed
    assert_eq!(relative.snapshot(), (date(11, 1, 0, 5), 59, Some(cap)));
    relative.add_days(90); // explicit relative day clamps final date
    assert_eq!(relative.snapshot(), (cap, 0, Some(cap)));
    relative.set_time(17, 45); // valid absolute components can exceed cap
    let before = relative.snapshot();
    relative.add_script_time(-60_000);
    relative.add_minutes(-1);
    relative.add_days(-1);
    assert_eq!(relative.snapshot(), before); // all relative changes refused

    let mut authored = Calendar::new(date(11, 2, 11, 59), 59, Some(cap)).unwrap();
    authored.add_script_time(120000);
    assert_eq!(authored.snapshot(), (cap, 0, Some(cap)));
}

#[test]
fn signed_native_millisecond_wrap_and_invalid_state_admission() {
    let start = date(11, 1, 0, 0);
    let mut c = Calendar::new(start, 1, None).unwrap();
    c.add_script_time(0x7fff_ffff);
    let expected = i64::from(i32::MIN);
    assert_eq!(c.snapshot().1, expected.rem_euclid(60000) as u16);
    assert_eq!(
        c.snapshot().0.cycle_minute(),
        expected.div_euclid(60000).rem_euclid(527040)
    );
    let mut c = Calendar::new(start, 0, None).unwrap();
    c.add_script_time(0x1_0000_0000);
    assert_eq!(c.snapshot(), (start, 0, None));
    assert!(Date::new(2, 30, 0, 0).is_none());
    assert!(Calendar::new(start, 60000, None).is_none());
    assert!(!c.set_date(0, 1));
    assert_eq!(c.snapshot(), (start, 0, None));
}

// Independent materializing algorithm from the existing generated Godot
// fixture; it does not call the Rust streaming implementation.
fn materialized(raw: &[u8]) -> u16 {
    let lead = |b| matches!(b, 0x81..=0x9f | 0xe0..=0xfc);
    let mut normalized = Vec::new();
    let mut i = 0;
    while i < raw.len() {
        let b = raw[i];
        if b == 0 {
            break;
        }
        let width = if lead(b) && i + 1 < raw.len() { 2 } else { 1 };
        if width == 1 && matches!(b, 32 | 9 | 10 | 13) {
            i += 1;
            continue;
        }
        if width == 1 && b == b'%' {
            if raw
                .get(i + 1)
                .is_some_and(|b| matches!(*b, b'r' | b'v' | b's'))
            {
                return 0;
            }
            i += 1;
            continue;
        }
        if normalized.len() + width > 255 {
            break;
        }
        normalized.extend_from_slice(&raw[i..i + width]);
        i += width;
    }
    let segment = |raw: &[u8]| {
        if raw.starts_with(&[0x81, 0x79]) {
            0
        } else {
            (raw.len() / 2) as u16
        }
    };
    let mut start = 0;
    let mut units = 0;
    i = 0;
    while i < normalized.len() {
        let b = normalized[i];
        if b == b'\\' && i + 1 < normalized.len() && matches!(normalized[i + 1], b'n' | b'p') {
            units += segment(&normalized[start..i]);
            i += 2;
            start = i;
        } else {
            i += if lead(b) && i + 1 < normalized.len() {
                2
            } else {
                1
            };
        }
    }
    units + segment(&normalized[start..])
}

#[test]
fn raw_cp932_units_match_independent_materialized_oracle() {
    let tokens: &[&[u8]] = &[
        &[0x81, 0x40],
        &[0x83, 0x5c],
        &[0x81, 0x79],
        b"A",
        b"\\n",
        b"\\p",
        b"\\ n",
        b"\\%n",
        b"\\\\p",
        b"n",
        b" \t\r\n",
        b"%A",
    ];
    let suffixes: Vec<&[u8]> = tokens
        .iter()
        .copied()
        .chain([&[0x81][..], &[0, 0x41], b"%v", b"%r", b"%s"])
        .collect();
    for length in [0, 1, 2, 3, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258] {
        for suffix in &suffixes {
            let mut raw = vec![b'A'; length];
            raw.extend_from_slice(suffix);
            assert_eq!(text_units(&raw), materialized(&raw), "byte-limit vector");
        }
    }
    // Reproducible generated mixed vectors; not Godot RNG equivalence.
    let mut seed = 0x4275e8u32;
    let mut next = || {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        (seed >> 8) as usize
    };
    for trial in 0..900 {
        let mut raw = Vec::new();
        for _ in 0..next() % 231 {
            raw.extend_from_slice(tokens[next() % tokens.len()]);
        }
        if trial % 4 == 0 {
            raw.insert(next() % (raw.len() + 1), 0);
        }
        assert_eq!(text_units(&raw), materialized(&raw), "mixed vector {trial}");
    }
    assert_eq!(text_units(&[0x81, 0x40, 0x83, 0x5c, 0x6e]), 2);
    assert_eq!(
        text_units(&[0x81, 0x79, 0x81, 0x40, 0x5c, 0x6e, 0x81, 0x40]),
        1
    );
    assert_eq!(text_units(b" A B\\pD \\nEFG"), 2);
    assert_eq!(text_units(&[0x81, 0x40].repeat(130)), 127);
    assert_eq!(text_units(b"AB%vCD"), 0);
    assert_eq!(text_time_ms(text_units(&[0x81, 0x40].repeat(3)), 60), 1500);
    assert_eq!(text_time_ms(3, 0), 0);
}

#[path = "../hy/text.rs"]
mod text;

use std::collections::HashSet;
use text::{AuthoredTextTable, TextDispatch, TextFlow};

#[test]
fn deferred_novel_charges_original_cells_once_and_latches_read_at_dispatch() {
    let raw = &[0x81, 0x40, 0x81, 0x40, 0x81, 0x40];
    let table = AuthoredTextTable::from_raw(&[raw, raw]);
    let mut c = Calendar::new(date(11, 27, 18, 0), 0, None).unwrap();
    let mut flow = TextFlow::new(false, String::new());
    let translated = "A different display length".repeat(30);
    let digest = [7; 32];
    let mut ledger = HashSet::new();
    assert_eq!(
        flow.dispatch(
            &table,
            &digest,
            2,
            1,
            60,
            true,
            true,
            |i| {
                assert_eq!(i, 1);
                translated.clone()
            },
            |k| ledger.contains(k),
            &mut c
        ),
        TextDispatch::Deferred
    );
    assert!(flow.visible());
    assert!(!flow.revealing() && !flow.was_read());
    assert!(flow.message().is_empty());
    assert_eq!(c.snapshot().1, 0);
    assert_eq!(flow.release_reveal(true), None); // not issued before commit
    assert_eq!(
        flow.dispatch(
            &table,
            &digest,
            2,
            2,
            100,
            true,
            true,
            |_| panic!("blocked resolver"),
            |_| panic!("blocked read probe"),
            &mut c
        ),
        TextDispatch::Blocked
    );
    assert!(flow.commit_panel(&mut c));
    assert_eq!(flow.message(), translated);
    assert_eq!(c.snapshot().1, 1500);
    assert!(flow.revealing());
    assert!(!flow.commit_panel(&mut c));
    assert_eq!(c.snapshot().1, 1500);
    let key = flow.release_reveal(true).unwrap();
    assert_eq!(&key[..32], &digest);
    assert_eq!(&key[32..], &[1, 0, 2, 0]);
    assert!(ledger.insert(key));
    assert!(!flow.was_read()); // release doesn't relatch current encounter
    assert_eq!(flow.release_reveal(true), None);
    assert_eq!(c.snapshot().1, 1500);

    assert_eq!(
        flow.dispatch(
            &table,
            &digest,
            2,
            1,
            100,
            true,
            true,
            |_| translated.clone(),
            |k| ledger.contains(k),
            &mut c
        ),
        TextDispatch::Committed
    );
    assert!(flow.was_read()); // next occurrence is already read
    assert_eq!(c.snapshot().1, 2400);
    assert_eq!(flow.release_reveal(true), Some(key));

    assert_eq!(
        flow.dispatch(
            &table,
            &digest,
            2,
            2,
            100,
            true,
            false,
            |_| translated.clone(),
            |k| ledger.contains(k),
            &mut c
        ),
        TextDispatch::Committed
    );
    assert!(!flow.was_read()); // same display does not alias another index
    assert_eq!(c.snapshot().1, 3300);
    let second = flow.release_reveal(true).unwrap();
    assert_ne!(second, key);
    assert_eq!(&second[32..], &[2, 0, 2, 0]);

    assert_eq!(
        flow.dispatch(
            &table,
            &[8; 32],
            2,
            1,
            0,
            true,
            false,
            |_| translated.clone(),
            |k| ledger.contains(k),
            &mut c
        ),
        TextDispatch::Committed
    );
    assert!(flow.revealing() && !flow.was_read());
    assert_eq!(c.snapshot().1, 3300); // zero speed still reveals without charge
    assert_ne!(flow.release_reveal(true).unwrap(), key);
}

#[test]
fn raw_signed_indices_and_missing_read_identity_do_not_invent_authored_time() {
    let table = AuthoredTextTable::from_raw(&[b"%r", &[0x81, 0x40]]);
    let mut c = Calendar::new(date(11, 1, 0, 0), 0, None).unwrap();
    let mut flow = TextFlow::new(true, "existing".into());
    for raw in [i64::MIN, -1, 0, 3, i64::MAX] {
        assert_eq!(
            flow.dispatch(
                &table,
                &[7; 32],
                2,
                raw,
                100,
                true,
                false,
                |_| panic!("invalid resolver"),
                |_| panic!("invalid read probe"),
                &mut c
            ),
            TextDispatch::Committed
        );
        assert_eq!(flow.message(), "existing");
        assert_eq!(c.snapshot().1, 0);
        assert!(flow.revealing() && !flow.was_read());
        assert_eq!(flow.release_reveal(true), None);
    }
    assert_eq!(
        flow.dispatch(
            &table,
            &[7; 32],
            2,
            1,
            100,
            true,
            false,
            |_| "resolved substitution".into(),
            |_| false,
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(c.snapshot().1, 0); // live percent marker remains zero units
    assert!(flow.release_reveal(true).is_some()); // valid raw index can be read

    for (digest, sid) in [
        (&[9; 31][..], 2),
        (&[9; 32][..], -1),
        (&[9; 32][..], 65_536),
    ] {
        assert_eq!(
            flow.dispatch(
                &table,
                digest,
                sid,
                2,
                100,
                true,
                false,
                |_| "one authored cell".into(),
                |_| panic!("invalid identity"),
                &mut c
            ),
            TextDispatch::Committed
        );
        assert_eq!(flow.release_reveal(true), None);
    }
    assert_eq!(c.snapshot().1, 900);

    assert_eq!(
        flow.dispatch(
            &table,
            &[9; 32],
            2,
            2,
            100,
            false,
            true,
            |_| "offline analysis".into(),
            |_| panic!("offline read probe"),
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(flow.release_reveal(true), None);
    assert_eq!(c.snapshot().1, 1200);

    assert_eq!(
        flow.dispatch(
            &table,
            &[9; 32],
            2,
            2,
            100,
            true,
            true,
            |_| "hosted but fast-forwarded".into(),
            |_| false,
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(flow.release_reveal(false), None);
    assert_eq!(flow.release_reveal(true), None);
    assert_eq!(c.snapshot().1, 1500);
}

#[test]
fn text_charge_uses_same_calendar_wrap_and_cap_as_authored_time() {
    let table = AuthoredTextTable::from_raw(&[&[0x81, 0x40, 0x81, 0x40, 0x81, 0x40]]);
    let cap = date(11, 27, 18, 1);
    let mut c = Calendar::new(date(11, 27, 18, 0), 59_500, Some(cap)).unwrap();
    let mut flow = TextFlow::new(false, "prefix".into());
    assert_eq!(
        flow.dispatch(
            &table,
            &[0; 32],
            0,
            1,
            60,
            true,
            true,
            |_| "suffix".into(),
            |_| false,
            &mut c
        ),
        TextDispatch::Deferred
    );
    assert_eq!(c.snapshot().1, 59_500);
    assert!(flow.commit_panel(&mut c));
    assert_eq!(c.snapshot(), (cap, 1000, Some(cap)));
    assert_eq!(flow.message(), "prefixsuffix");
    assert!(flow.release_reveal(true).is_some());
    c.add_script_time(59_000); // literal 0x48 timing, distinct from wall-clock/paint
    assert_eq!(c.snapshot(), (cap, 0, Some(cap)));
}

#[test]
fn native_read_pair_limits_are_distinct_from_valid_authored_string_indices() {
    let raw = &[0x81, 0x40][..];
    // MAX_STRINGS=65536 raw entries plus the reserved zero slot. The last
    // valid table entry has timing but no representable 16-bit read operand.
    let table = AuthoredTextTable::from_raw(&vec![raw; 65536]);
    let mut c = Calendar::new(date(11, 1, 0, 0), 0, None).unwrap();
    let mut flow = TextFlow::new(true, String::new());
    assert_eq!(
        flow.dispatch(
            &table,
            &[42; 32],
            65535,
            65535,
            100,
            true,
            false,
            |i| {
                assert_eq!(i, 65535);
                "x".into()
            },
            |_| false,
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(&flow.release_reveal(true).unwrap()[32..], &[255; 4]);
    assert_eq!(
        flow.dispatch(
            &table,
            &[42; 32],
            65535,
            65536,
            100,
            true,
            false,
            |i| {
                assert_eq!(i, 65536);
                "y".into()
            },
            |_| panic!("unrepresentable read key"),
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(flow.release_reveal(true), None);
    assert_eq!(flow.message(), "xy");
    assert_eq!(c.snapshot().1, 600);
}

#[test]
fn authored_table_truncates_at_first_nul_before_cp932_unit_count() {
    let table = AuthoredTextTable::from_raw(&[
        &[0, 0x81, 0x40],
        &[0x81, 0], // dangling lead, not a CP932 pair ending with NUL
        &[0x81, 0x40, 0, 0x81, 0x40],
        b"AB\0CD",
        &[b'A', 0x81, 0, 0x40], // two pre-NUL bytes, incomplete lead
    ]);
    let mut flow = TextFlow::new(true, String::new());
    let mut c = Calendar::new(date(11, 1, 0, 0), 0, None).unwrap();
    for (i, expected) in [0, 0, 300, 600, 900].into_iter().enumerate() {
        assert_eq!(
            flow.dispatch(
                &table,
                &[0; 32],
                1,
                i as i64 + 1,
                100,
                true,
                false,
                |_| "resolved display supplied by image parser".into(),
                |_| false,
                &mut c
            ),
            TextDispatch::Committed
        );
        assert_eq!(c.snapshot().1, expected, "raw entry {}", i + 1);
        // Empty/truncated authored text is still a valid raw table operand.
        assert!(flow.release_reveal(true).is_some());
    }
}

#[path = "../hy/image.rs"]
mod image;

use image::{DecodeError, Function, Instruction, ScriptImage};

fn put_u16(bytes: &mut [u8], at: usize, n: u16) {
    bytes[at..at + 2].copy_from_slice(&n.to_le_bytes());
}

fn put_u32(bytes: &mut [u8], at: usize, n: u32) {
    bytes[at..at + 4].copy_from_slice(&n.to_le_bytes());
}

fn function(name: &[u8], body: &[u8], padding: &[u8]) -> Vec<u8> {
    let mut raw = vec![0; 12];
    put_u32(
        &mut raw,
        0,
        (12 + name.len() + body.len() + padding.len()) as u32,
    );
    put_u16(&mut raw, 4, name.len() as u16);
    put_u32(&mut raw, 8, body.len() as u32);
    raw.extend_from_slice(name);
    raw.extend_from_slice(body);
    raw.extend_from_slice(padding);
    raw
}

fn string_record(raw: &[u8]) -> Vec<u8> {
    let mut result = ((raw.len() + 2) as u16).to_le_bytes().to_vec();
    result.extend_from_slice(raw);
    result
}

fn script_image(
    functions: &[Vec<u8>],
    strings: &[Vec<u8>],
    code_tail: &[u8],
    text_tail: &[u8],
) -> Vec<u8> {
    let mut raw = vec![0; 52];
    raw[..4].copy_from_slice(b"SR01");
    put_u32(&mut raw, 8, 1000);
    put_u32(&mut raw, 12, 0xf51a3421);
    put_u32(&mut raw, 28, 52);
    let code_size = functions.iter().map(Vec::len).sum::<usize>() + code_tail.len();
    let text_size = strings.iter().map(Vec::len).sum::<usize>() + text_tail.len();
    put_u32(&mut raw, 32, code_size as u32);
    put_u32(&mut raw, 36, functions.len() as u32);
    put_u32(&mut raw, 40, (52 + code_size) as u32);
    put_u32(&mut raw, 44, text_size as u32);
    put_u32(&mut raw, 48, strings.len() as u32);
    for record in functions {
        raw.extend_from_slice(record);
    }
    raw.extend_from_slice(code_tail);
    for record in strings {
        raw.extend_from_slice(record);
    }
    raw.extend_from_slice(text_tail);
    raw
}

#[test]
fn sr01_image_admits_exact_generated_halt_and_reserved_string() {
    // test_hy_generic_architecture.gd _build_synthetic_sr01 candidate.
    let raw = script_image(&[function(b"main\0", &[0x0f, 0], &[])], &[], &[], &[]);
    let img = ScriptImage::parse(&raw).unwrap();
    assert_eq!(img.image_bytes(), &raw);
    assert_eq!(img.id(), 1000);
    assert_eq!(img.checksum(), 0xf51a3421);
    assert_eq!(img.code(), &raw[52..]);
    assert_eq!(
        img.functions(),
        &[Function {
            raw_name: b"main",
            header_pc: 0,
            entry_pc: 17,
            end_pc: 19,
            code_len: 2,
        }]
    );
    assert_eq!(img.raw_string(0), Some(&[][..]));
    assert_eq!(img.raw_string(-1), None);
    assert_eq!(img.raw_string(1), None);
    assert_eq!(img.raw_string(i64::MAX), None);
    assert_eq!(
        img.instruction(17),
        Ok(Instruction {
            opcode: 0x0f,
            immediate: None,
            next_pc: 19,
        })
    );
    for bad in [i64::MIN, -1, 0, 16, 18, 19, i64::MAX] {
        assert_eq!(img.instruction(bad), Err(DecodeError::InvalidPc));
    }

    // The source accepts an unused string offset when length and count are zero.
    let mut no_strings = raw.clone();
    put_u32(&mut no_strings, 40, u32::MAX);
    assert!(ScriptImage::parse(&no_strings).is_some());
    // A separate valid image does not alter the first admitted image.
    assert_eq!(img.image_bytes(), &raw);
}

#[test]
fn sr01_image_text_table_feeds_authored_novel_commit() {
    // Same authored cells and raw index as test_hy_script_calendar.gd.
    let mut body = vec![1, 0];
    body.extend_from_slice(&1i32.to_le_bytes());
    body.extend_from_slice(&[0x40, 0]);
    let raw = script_image(
        &[function(b"A\0", &body, &[])],
        &[
            string_record(&[0x81, 0x40, 0x81, 0x40, 0x81, 0x40, 0]),
            string_record(&[0x81, 0, 0x40]), // dangling CP932 lead after truncation
            string_record(&[]),
        ],
        &[],
        &[0xaa], // table padding is accepted by the source
    );
    let img = ScriptImage::parse(&raw).unwrap();
    let push = img.instruction(14).unwrap();
    assert_eq!(push.immediate, Some(1));
    let text = img.instruction(push.next_pc as i64).unwrap();
    assert_eq!(text.opcode, 0x40);
    assert_eq!(text.next_pc, 22);
    assert_eq!(
        img.raw_string(1),
        Some(&[0x81, 0x40, 0x81, 0x40, 0x81, 0x40][..])
    );
    assert_eq!(img.raw_string(2), Some(&[0x81][..]));
    assert_eq!(img.raw_string(3), Some(&[][..]));
    assert_eq!(img.raw_string(4), None);
    let mut c = Calendar::new(date(11, 27, 18, 0), 0, None).unwrap();
    let mut flow = TextFlow::new(false, String::new());
    assert_eq!(
        flow.dispatch(
            img.text_table(),
            &[1; 32],
            i64::from(img.id()),
            i64::from(push.immediate.unwrap()),
            60,
            true,
            true,
            |_| "a different translated length".repeat(10),
            |_| false,
            &mut c
        ),
        TextDispatch::Deferred
    );
    assert_eq!(c.snapshot().1, 0);
    assert!(flow.commit_panel(&mut c));
    assert!(!flow.commit_panel(&mut c));
    assert_eq!(c.snapshot().1, 1500);
    assert_eq!(&flow.release_reveal(true).unwrap()[32..], &[1, 0, 232, 3]);

    assert_eq!(
        flow.dispatch(
            img.text_table(),
            &[1; 32],
            i64::from(img.id()),
            2,
            60,
            true,
            true,
            |_| "decoded by caller".into(),
            |_| false,
            &mut c
        ),
        TextDispatch::Committed
    );
    assert_eq!(c.snapshot().1, 1500);
    assert!(flow.release_reveal(true).is_some());
}

#[test]
fn sr01_function_body_admission_respects_padding_and_signed_immediates() {
    let mut body = vec![0x01, 0];
    body.extend_from_slice(&i32::MIN.to_le_bytes());
    body.extend_from_slice(&[0x06, 0]); // truncated immediate, padding is not executable
    let raw = script_image(
        &[
            function(&[0x82, 0xa0, 0, 0xff], &body, &[9, 9, 9, 9]),
            function(b"empty", &[], &[1, 2]),
            function(b"Z", &[0xff, 0, 0x42], &[3, 4]),
        ],
        &[],
        &[0xcc, 0xdd],
        &[],
    );
    let img = ScriptImage::parse(&raw).unwrap();
    let f = img.functions();
    assert_eq!(f[0].raw_name, &[0x82, 0xa0]);
    assert_eq!(
        (f[0].header_pc, f[0].entry_pc, f[0].end_pc, f[0].code_len),
        (0, 16, 28, 8)
    );
    assert_eq!(img.instruction_end(16), Some(24));
    assert_eq!(
        img.instruction(16),
        Ok(Instruction {
            opcode: 1,
            immediate: Some(i32::MIN),
            next_pc: 22
        })
    );
    assert_eq!(img.instruction(22), Err(DecodeError::TruncatedImmediate));
    for bad in [15, 23, 24, 27, f[1].header_pc as i64, f[1].entry_pc as i64] {
        assert_eq!(img.instruction(bad), Err(DecodeError::InvalidPc));
    }
    let pc = f[2].entry_pc as i64;
    assert_eq!(img.instruction(pc).unwrap().opcode, 0xff); // raw unsupported opcode
    assert_eq!(img.instruction(pc + 1).unwrap().opcode, 0x4200); // unaligned byte PC
    assert_eq!(img.instruction(pc + 2), Err(DecodeError::InvalidPc));
    assert_eq!(
        img.instruction(f[2].end_pc as i64),
        Err(DecodeError::InvalidPc)
    );

    for opcode in [1u16, 3, 4, 5, 6] {
        let mut b = opcode.to_le_bytes().to_vec();
        b.extend_from_slice(&(-17i32).to_le_bytes());
        let raw = script_image(&[function(b"", &b, &[])], &[], &[], &[]);
        let img = ScriptImage::parse(&raw).unwrap();
        assert_eq!(img.instruction(12).unwrap().immediate, Some(-17));
    }
}

#[test]
fn sr01_image_rejects_malformed_size_count_overlap_and_records_transactionally() {
    let raw = script_image(
        &[function(b"main\0", &[0x0f, 0], &[])],
        &[string_record(b"AB\0")],
        &[],
        &[],
    );
    let admitted = ScriptImage::parse(&raw).unwrap();
    // Four cases extend the exact generic architecture fixture mutations;
    // the remaining controls exercise independently distinct bounds.
    for (at, value) in [
        (0, 0),
        (28, 51),
        (28, u32::MAX),
        (32, u32::MAX),
        (36, 0),
        (36, 65537),
        (36, 2),
        (52, 0),
        (52, 11),
        (52, u32::MAX),
        (60, 0xffffff),
        (60, 1),
        (40, 51),
        (40, 52),
        (40, u32::MAX),
        (44, u32::MAX),
        (44, 0),
        (48, 3),
        (48, 65537),
    ] {
        let mut bad = raw.clone();
        put_u32(&mut bad, at, value);
        assert!(ScriptImage::parse(&bad).is_none(), "field {at}={value}");
        assert_eq!(admitted.id(), 1000);
        assert_eq!(admitted.image_bytes(), &raw);
    }
    let mut bad = raw.clone();
    put_u16(&mut bad, 56, u16::MAX);
    assert!(ScriptImage::parse(&bad).is_none());
    // Record length includes its own two-byte header and cannot extend beyond table.
    for len in [0, 1, 6, u16::MAX] {
        let mut bad = raw.clone();
        put_u16(&mut bad, 52 + 19, len);
        assert!(ScriptImage::parse(&bad).is_none(), "record length {len}");
    }
    for cut in [0, 1, 51, 52, 64, raw.len() - 1] {
        assert!(ScriptImage::parse(&raw[..cut]).is_none(), "cut {cut}");
    }
}

#[test]
fn sr01_image_accepts_nonoverlapping_reversed_tables_and_exact_count_limits() {
    let f = function(b"", &[0x0f, 0], &[]);
    let s = string_record(b"XY\0");
    let mut raw = script_image(std::slice::from_ref(&f), std::slice::from_ref(&s), &[], &[]);
    // Source only validates interval overlap, not table order.
    raw.truncate(52);
    raw.extend_from_slice(&s);
    raw.extend_from_slice(&f);
    put_u32(&mut raw, 28, (52 + s.len()) as u32);
    put_u32(&mut raw, 40, 52);
    let img = ScriptImage::parse(&raw).unwrap();
    assert_eq!(img.raw_string(1), Some(&b"XY"[..]));
    assert_eq!(img.instruction(12).unwrap().opcode, 0x0f);

    let mut funcs = vec![function(b"", &[], &[]); 65536];
    funcs[0] = f;
    let strings = vec![string_record(&[]); 65536];
    let raw = script_image(&funcs, &strings, &[], &[]);
    let img = ScriptImage::parse(&raw).unwrap();
    assert_eq!(img.functions().len(), 65536);
    assert_eq!(img.raw_string(65536), Some(&[][..]));
    assert_eq!(img.raw_string(65537), None);
    for (at, value) in [(36, 65537), (48, 65537)] {
        let mut bad = raw.clone();
        put_u32(&mut bad, at, value);
        assert!(ScriptImage::parse(&bad).is_none());
    }

    // The original 32 MiB input cap is independent of unused trailing bytes.
    let mut large = script_image(&[function(b"", &[0x0f, 0], &[])], &[], &[], &[]);
    large.resize(32 * 1024 * 1024, 0);
    assert!(ScriptImage::parse(&large).is_some());
    large.push(0);
    assert!(ScriptImage::parse(&large).is_none());
}
