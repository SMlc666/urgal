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

#[path = "../hy/vm.rs"]
mod vm;

use vm::{RelativeFrame, Stop, Vm};

fn emit_op(body: &mut Vec<u8>, op: u16) {
    body.extend_from_slice(&op.to_le_bytes());
}

fn emit_imm(body: &mut Vec<u8>, op: u16, imm: i32) {
    emit_op(body, op);
    body.extend_from_slice(&imm.to_le_bytes());
}

#[test]
fn sr01_vm_relative_call_preserves_stack_and_live_return_register() {
    let mut main = Vec::new();
    for op in [2, 8, 0x0a, 9, 0x0b, 0x29, 0x2a] {
        emit_op(&mut main, op);
    }
    for operand in [i32::MIN, 2, 3] {
        emit_imm(&mut main, 1, operand);
    }
    for op in [0x0b, 9, 0x0a, 8, 2, 0x2a, 0x2b] {
        emit_op(&mut main, op);
    }
    let call = main.len();
    emit_imm(&mut main, 6, 0);
    emit_op(&mut main, 0x2b);
    emit_op(&mut main, 0x0f);
    let mut callee = Vec::new();
    emit_imm(&mut callee, 1, 42);
    emit_op(&mut callee, 0x2a);
    emit_imm(&mut callee, 1, -7);
    emit_op(&mut callee, 0x0e);
    let entry = 17; // first record's 12-byte header + "main\0"
    let callee_entry = entry + main.len() + 12 + 4;
    let call_pc = entry + call;
    put_u32(&mut main, call + 2, (callee_entry - call_pc) as u32);
    let raw = script_image(
        &[
            function(b"main\0", &main, &[]),
            function(b"sub\0", &callee, &[]),
        ],
        &[],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.image().image_bytes(), &raw);
    assert_eq!(vm.run_steps(17), 17);
    let before = vm.snapshot();
    assert_eq!(before.pc, call_pc as i64);
    assert_eq!(before.stack, &[2, 3, i64::from(i32::MIN), 3]);
    assert_eq!(before.ret_reg, 3);
    assert!(before.frames.is_empty());

    assert!(vm.step());
    let during = vm.snapshot();
    assert_eq!(during.pc, callee_entry as i64);
    assert_eq!(
        during.frames,
        &[RelativeFrame {
            words: [1000, 0xf51a3421u32 as i32, (call_pc + 6) as i32, 0, 4, 3]
        }]
    );
    assert_eq!(during.stack, &[2, 3, i64::from(i32::MIN), 3]);

    assert_eq!(vm.run_steps(4), 4);
    let returned = vm.snapshot();
    assert_eq!(returned.pc, (call_pc + 6) as i64);
    assert!(returned.frames.is_empty());
    assert_eq!(returned.ret_reg, 42); // relative RET does not restore saved register
    assert_eq!(returned.stack, &[2, 3, i64::from(i32::MIN), 3, -7]);
    assert_eq!(vm.run_steps(10), 2);
    let halted = vm.snapshot();
    assert_eq!(halted.stop, Some(Stop::Halt));
    assert_eq!(halted.pc, (entry + main.len()) as i64);
    assert_eq!(halted.stack, &[2, 3, i64::from(i32::MIN), 3, -7, 42]);
    assert_eq!(halted.executed, 24);

    vm.reset(1);
    assert_eq!(vm.snapshot().pc, callee_entry as i64);
    assert!(vm.snapshot().frames.is_empty());
    assert!(vm.snapshot().stack.is_empty());
    assert_eq!(vm.snapshot().ret_reg, 0);
    assert_eq!(vm.snapshot().executed, 0);
    assert_eq!(vm.run_steps(10), 4); // terminal RET with no frame counts as executed
    assert_eq!(vm.snapshot().stop, Some(Stop::Return));
    assert_eq!(vm.snapshot().pc, (callee_entry + callee.len()) as i64);
    vm.reset(-1);
    assert!(!vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::InvalidPc));
    assert_eq!(vm.snapshot().pc, 0);
    assert_eq!(vm.snapshot().executed, 0);
}

#[test]
fn sr01_vm_branch_targets_are_signed_opcode_relative_and_condition_pop_is_exact() {
    // Actual opcode-relative byte offsets, not immediate-end offsets.
    for (op, cond, taken) in [
        (3, None, true),
        (3, Some(-1), true), // JMP must preserve an existing operand
        (4, None, true),     // missing operand pops zero
        (5, None, false),
        (4, Some(-1), false),
        (4, Some(0), true),
        (5, Some(-1), true),
        (5, Some(0), false),
    ] {
        let mut body = Vec::new();
        if let Some(value) = cond {
            emit_imm(&mut body, 1, value);
        }
        let branch = body.len();
        emit_imm(&mut body, op, 8);
        emit_op(&mut body, 0x0f);
        emit_op(&mut body, 0x00);
        emit_op(&mut body, 0x0f);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        if cond.is_some() {
            assert!(vm.step());
        }
        assert!(vm.step());
        assert_eq!(
            vm.snapshot().pc,
            (12 + branch + if taken { 8 } else { 6 }) as i64
        );
        if op == 3
            && let Some(value) = cond
        {
            assert_eq!(vm.snapshot().stack, &[i64::from(value)]);
        } else {
            assert!(vm.snapshot().stack.is_empty());
        }
        assert_eq!(vm.run_steps(10), if taken { 2 } else { 1 });
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    }

    // Untaken invalid target is not checked. Taken invalid branch consumes
    // the condition, increments attempted count, and faults at its own PC.
    for op in [4, 5] {
        for cond in [0, -1] {
            let mut body = Vec::new();
            emit_imm(&mut body, 1, cond);
            emit_imm(&mut body, op, i32::MIN);
            emit_op(&mut body, 0x0f);
            let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
            let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
            assert!(vm.step());
            let taken = (cond == 0) == (op == 4);
            assert_eq!(vm.step(), !taken);
            assert!(vm.snapshot().stack.is_empty());
            assert_eq!(vm.snapshot().executed, 2);
            if taken {
                assert_eq!(vm.snapshot().pc, 18);
                assert_eq!(vm.snapshot().stop, Some(Stop::InvalidJumpTarget));
            } else {
                assert_eq!(vm.snapshot().pc, 24);
                assert_eq!(vm.snapshot().stop, None);
                assert!(vm.step());
                assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
            }
        }
    }

    // Negative relative delta and deliberately unaligned byte PC are both
    // admitted by the source's body range rule.
    let mut body = Vec::new();
    emit_op(&mut body, 0);
    emit_imm(&mut body, 3, -2);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(4), 4);
    assert_eq!(vm.snapshot().pc, 12);
    assert_eq!(vm.snapshot().stop, None);
    let mut body = Vec::new();
    emit_imm(&mut body, 3, 7);
    body.extend_from_slice(&[0xaa, 0x0f, 0]);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 19);
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_vm_bounds_and_fault_order_match_generated_recursive_fixture() {
    // Existing test_hy_generic_architecture.gd recursive CALL_REL fixture.
    let raw = script_image(
        &[function(b"main\0", &[6, 0, 0, 0, 0, 0, 0x0f, 0], &[])],
        &[],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(100), 64);
    assert_eq!(vm.snapshot().frames.len(), 64);
    assert_eq!(vm.snapshot().executed, 64);
    assert_eq!(vm.snapshot().pc, 17);
    assert_eq!(vm.snapshot().stop, Some(Stop::CallStackLimit));
    assert!(!vm.step());

    for (body, stop, executed, pc) in [
        (vec![1, 0], Stop::TruncatedImmediate, 0, 12),
        (vec![0, 0], Stop::InvalidPc, 1, 14),
        (
            vec![6, 0, 0xff, 0xff, 0xff, 0x7f],
            Stop::InvalidCallTarget,
            1,
            12,
        ),
        (
            vec![3, 0, 0xff, 0xff, 0xff, 0x7f],
            Stop::InvalidJumpTarget,
            1,
            12,
        ),
    ] {
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        vm.run_steps(10);
        assert_eq!(vm.snapshot().stop, Some(stop));
        assert_eq!(vm.snapshot().executed, executed);
        assert_eq!(vm.snapshot().pc, pc);
        assert!(vm.snapshot().frames.is_empty());
        assert!(vm.snapshot().stack.is_empty());
    }
}

#[test]
fn sr01_vm_growth_limits_and_unsupported_ops_are_explicit() {
    for op in [1, 8, 0x0a, 0x2b] {
        let mut body = Vec::new();
        for i in 0..256 {
            emit_imm(&mut body, 1, i);
        }
        let full_pc = 12 + body.len();
        if op == 1 {
            emit_imm(&mut body, op, 999);
        } else {
            emit_op(&mut body, op);
        }
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(300), 256);
        assert_eq!(vm.snapshot().stop, Some(Stop::OperandStackLimit));
        assert_eq!(vm.snapshot().pc, full_pc as i64);
        assert_eq!(vm.snapshot().executed, 256);
        assert_eq!(vm.snapshot().stack, &(0..256i64).collect::<Vec<_>>());
    }
    // Relative calls allow exactly STACK_LIMIT, then fail at the frame cap.
    let mut body = Vec::new();
    for i in 0..256 {
        emit_imm(&mut body, 1, i);
    }
    let full_pc = 12 + body.len();
    emit_imm(&mut body, 6, 0);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(400), 320);
    assert_eq!(vm.snapshot().stop, Some(Stop::CallStackLimit));
    assert_eq!(vm.snapshot().pc, full_pc as i64);
    assert_eq!(vm.snapshot().frames.len(), 64);
    assert!(
        vm.snapshot()
            .frames
            .iter()
            .all(|frame| frame.words[4] == 256)
    );

    // Absent arithmetic selectors, scene transfer, and unknown values are outside this
    // pure family. Refusal is explicit, not a fake executed instruction.
    for op in [0x11, 0x12, 0x30, 0x00ff] {
        let mut body = Vec::new();
        emit_imm(&mut body, 1, 5);
        emit_op(&mut body, op);
        emit_op(&mut body, 0x0f);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(10), 1);
        assert_eq!(vm.snapshot().stop, Some(Stop::UnsupportedOpcode(op)));
        assert_eq!(vm.snapshot().stack, &[5]);
        assert_eq!(vm.snapshot().pc, 18);
        assert_eq!(vm.snapshot().executed, 1);
    }
}

#[test]
fn sr01_vm_generated_stack_vectors_match_independent_materialized_oracle() {
    let mut random = 0x13579bdfu32;
    let variants = [0u16, 1, 2, 8, 9, 0x0a, 0x0b, 0x29, 0x2a, 0x2b];
    // This materialized oracle computes the original source's effect on the
    // operand vector from the authored operation list, never from Vm::step,
    // ScriptImage::instruction or Vm's stack implementation.
    for _ in 0..32 {
        let mut body = Vec::new();
        let mut expected = Vec::new();
        let mut reg = 0i64;
        let mut states = Vec::new();
        for _ in 0..100 {
            random = random.wrapping_mul(1664525).wrapping_add(1013904223);
            let op = variants[(random >> 16) as usize % variants.len()];
            let operand = random as i32;
            if op == 1 {
                emit_imm(&mut body, op, operand);
            } else {
                emit_op(&mut body, op);
            }
            let n = expected.len();
            match op {
                0 => (),
                1 => expected.push(i64::from(operand)),
                2 => expected.truncate(n.saturating_sub(1)),
                8 if n >= 1 => expected.extend_from_within(n - 1..n),
                9 if n >= 2 => {
                    let before = expected[n - 2..n].to_vec();
                    expected[n - 2..n].copy_from_slice(&[before[1], before[0]]);
                }
                0x0a if n >= 2 => expected.extend_from_within(n - 2..n - 1),
                0x0b if n >= 3 => {
                    let before = expected[n - 3..n].to_vec();
                    expected[n - 3..n].copy_from_slice(&[before[1], before[0], before[2]]);
                }
                0x29 if n == 0 => expected.push(0),
                0x2a => {
                    reg = expected.last().copied().unwrap_or(0);
                    expected.truncate(n.saturating_sub(1));
                }
                0x2b => expected.push(reg),
                _ => (),
            }
            states.push((expected.clone(), reg, (12 + body.len()) as i64));
        }
        emit_op(&mut body, 0x0f);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        for (i, (stack, reg, pc)) in states.iter().enumerate() {
            assert!(vm.step());
            let actual = vm.snapshot();
            assert_eq!(actual.stack, stack);
            assert_eq!(actual.ret_reg, *reg);
            assert_eq!(actual.pc, *pc);
            assert_eq!(actual.executed, i as u64 + 1);
            assert!(actual.frames.is_empty());
            assert_eq!(actual.stop, None);
        }
        assert!(vm.step());
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
        assert_eq!(vm.snapshot().executed, 101);
        assert!(!vm.step());
    }
}

#[test]
fn sr01_vm_nested_relative_return_is_lifo_and_does_not_prevalidate_saved_pc() {
    let mut main = Vec::new();
    emit_imm(&mut main, 6, 20); // first entry 12 -> B entry32
    emit_op(&mut main, 0x0f);
    let mut b = Vec::new();
    emit_imm(&mut b, 6, 20); // B entry32 -> C entry52
    emit_op(&mut b, 0x0e);
    let mut raw = script_image(
        &[
            function(b"", &main, &[]),
            function(b"", &b, &[]),
            function(b"", &[0x0e, 0], &[]),
        ],
        &[],
        &[],
        &[],
    );
    put_u32(&mut raw, 8, u32::MAX); // packed frame keeps signed 32-bit bits
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 32);
    assert_eq!(vm.snapshot().frames[0].words[0], -1);
    assert_eq!(vm.snapshot().frames[0].words[2], 18);
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 52);
    assert_eq!(vm.snapshot().frames[1].words[2], 38);
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 38);
    assert_eq!(vm.snapshot().frames.len(), 1);
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 18);
    assert!(vm.snapshot().frames.is_empty());
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));

    let mut last = Vec::new();
    // CALL at end of first body: saved return points at the next header,
    // which is not executable. Only the next step faults at that PC.
    emit_imm(&mut last, 6, 18);
    let raw = script_image(
        &[function(b"", &last, &[]), function(b"", &[0x0e, 0], &[])],
        &[],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 30);
    assert!(vm.step());
    assert_eq!(vm.snapshot().pc, 18);
    assert!(vm.snapshot().frames.is_empty());
    assert!(!vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::InvalidPc));
    assert_eq!(vm.snapshot().executed, 2);
}

#[test]
fn sr01_vm_arithmetic_matches_signed_source_vectors() {
    // Independent materialized widened oracle: signed mathematical results
    // reduced to the source's signed64 operand array; division truncates
    // toward zero and zero divisor returns zero. No implementation helpers.
    fn result(op: u16, a: i64, b: i64) -> i64 {
        let x = i128::from(a);
        let y = i128::from(b);
        let wide = match op {
            0x13 => x * y,
            0x14 => {
                if y == 0 {
                    0
                } else {
                    x / y
                }
            }
            0x15 => {
                if y == 0 {
                    0
                } else {
                    x % y
                }
            }
            0x16 => x + y,
            0x17 => x - y,
            0x18 => i128::from(x < y),
            0x19 => i128::from(x <= y),
            0x1a => i128::from(x > y),
            0x1b => i128::from(x >= y),
            0x1c => i128::from(x == y),
            0x1d => i128::from(x != y),
            0x1e => i128::from(x != 0 && y != 0),
            0x1f => i128::from(x != 0 || y != 0),
            _ => unreachable!(),
        };
        wide as i64
    }
    // Build arbitrary 64-bit values from valid signed32 PUSH operands only.
    // Each intermediate high word shift is a legal multiply, never injected state.
    fn push64(body: &mut Vec<u8>, n: i64) {
        emit_imm(body, 1, (n >> 32) as i32);
        for _ in 0..2 {
            emit_imm(body, 1, 65536);
            emit_op(body, 0x13);
        }
        emit_imm(body, 1, ((n >> 16) & 65535) as i32);
        emit_imm(body, 1, 65536);
        emit_op(body, 0x13);
        emit_imm(body, 1, (n & 65535) as i32);
        emit_op(body, 0x16);
        emit_op(body, 0x16);
    }
    let mut values = vec![
        0,
        1,
        -1,
        2,
        -2,
        i64::MIN,
        i64::MAX,
        i32::MIN as i64,
        i32::MAX as i64,
        1i64 << 32,
        -(1i64 << 32),
    ];
    let mut random = 0x5851_f42d_4c95_7f2du64;
    for _ in 0..12 {
        random = random.wrapping_mul(6364136223846793005).wrapping_add(1);
        values.push(random as i64);
    }
    for op in 0x13..=0x1f {
        for &a in &values {
            for &b in &values {
                let mut body = Vec::new();
                emit_imm(&mut body, 1, 987); // unrelated prefix must survive
                push64(&mut body, a);
                push64(&mut body, b);
                let op_pc = 12 + body.len();
                emit_op(&mut body, op);
                emit_op(&mut body, 0x2a);
                emit_op(&mut body, 0x2b);
                emit_op(&mut body, 0x0f);
                let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
                let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
                assert_eq!(vm.run_steps(23), 23);
                assert_eq!(vm.snapshot().pc, op_pc as i64);
                assert_eq!(vm.snapshot().stack, &[987, a, b]);
                assert!(vm.step());
                let expected = result(op, a, b);
                assert_eq!(
                    vm.snapshot().stack,
                    &[987, expected],
                    "op={op:#x} a={a} b={b}"
                );
                assert_eq!(vm.snapshot().executed, 24);
                assert_eq!(vm.snapshot().pc, (op_pc + 2) as i64);
                assert_eq!(vm.run_steps(4), 3);
                assert_eq!(vm.snapshot().ret_reg, expected);
                assert_eq!(vm.snapshot().stack, &[987, expected]);
                assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
            }
        }
    }
    // Unconsumed operand underflow is source zero, not a stack fault.
    for op in 0x13..=0x1f {
        for b in [None, Some(-7), Some(0), Some(7)] {
            let mut body = Vec::new();
            if let Some(v) = b {
                emit_imm(&mut body, 1, v);
            }
            emit_op(&mut body, op);
            emit_op(&mut body, 0x0f);
            let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
            let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
            assert_eq!(vm.run_steps(4), 2 + usize::from(b.is_some()));
            assert_eq!(vm.snapshot().stack, &[result(op, 0, b.unwrap_or(0).into())]);
        }
    }
    for value in [None, Some(0), Some(-4), Some(4)] {
        let mut body = Vec::new();
        if let Some(v) = value {
            emit_imm(&mut body, 1, v);
        }
        emit_op(&mut body, 0x10);
        emit_op(&mut body, 0x0f);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(4), 2 + usize::from(value.is_some()));
        assert_eq!(vm.snapshot().stack, &[i64::from(value.unwrap_or(0) == 0)]);
    }
}

#[test]
fn sr01_vm_arithmetic_consumes_before_pushing_at_full_stack() {
    for op in [
        0x10, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
    ] {
        let mut body = Vec::new();
        for i in 0..256 {
            emit_imm(&mut body, 1, i);
        }
        let pc = 12 + body.len();
        emit_op(&mut body, op);
        emit_op(&mut body, 0x0f);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(256), 256);
        assert_eq!(vm.snapshot().pc, pc as i64);
        assert!(vm.step());
        assert_eq!(vm.snapshot().executed, 257);
        assert_eq!(vm.snapshot().pc, pc as i64 + 2);
        assert_eq!(
            vm.snapshot().stack.len(),
            if op == 0x10 { 256 } else { 255 }
        );
        assert_eq!(&vm.snapshot().stack[..254], &(0..254).collect::<Vec<i64>>());
        assert!(vm.step());
        assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    }
}

#[test]
fn sr01_vm_calendar_dispatches_bound_valid_states_and_preserves_reset() {
    let mut body = Vec::new();
    emit_imm(&mut body, 1, 229);
    emit_op(&mut body, 0x6d);
    for op in 0x6e..=0x71 {
        emit_op(&mut body, op);
    }
    emit_imm(&mut body, 1, 9030);
    emit_op(&mut body, 0x72);
    for op in 0x73..=0x75 {
        emit_op(&mut body, op);
    }
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x81);
    emit_imm(&mut body, 1, -61);
    emit_op(&mut body, 0x82);
    for op in [0x6e, 0x73] {
        emit_op(&mut body, op);
    }
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let calendar = Calendar::new(date(11, 2, 17, 15), 59999, None).unwrap();
    let mut vm = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), calendar);
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(2, 29, 17, 15), 59999, None)
    );
    assert_eq!(vm.run_steps(4), 4);
    assert_eq!(vm.snapshot().stack, &[229, 2, 29, 3]); // (92+29+1)%7
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(2, 29, 17, 30), 0, None)
    );
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(vm.snapshot().stack, &[229, 2, 29, 3, 1730, 17, 30]);
    assert_eq!(vm.run_steps(10), 7);
    assert_eq!(vm.snapshot().executed, 18);
    assert_eq!(
        vm.snapshot().stack,
        &[229, 2, 29, 3, 1730, 17, 30, 301, 1629]
    );
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(3, 1, 16, 29), 0, None)
    );
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    vm.reset(0);
    assert_eq!(vm.snapshot().executed, 0);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(3, 1, 16, 29), 0, None)
    );
}

#[test]
fn sr01_vm_calendar_limits_and_unqualified_states_are_explicit() {
    for op in [
        0x6d, 0x6e, 0x6f, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x81, 0x82,
    ] {
        let body = [op, 0];
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert!(!vm.step());
        assert_eq!(vm.snapshot().stop, Some(Stop::CalendarNotBound));
        assert_eq!(vm.snapshot().executed, 0);
    }
    for packed in [0, 1329, 230, -101, 100000101] {
        let mut body = Vec::new();
        emit_imm(&mut body, 1, packed);
        emit_op(&mut body, 0x6d);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::with_calendar(
            ScriptImage::parse(&raw).unwrap(),
            Calendar::new(date(1, 1, 0, 0), 37, None).unwrap(),
        );
        assert!(vm.step());
        assert!(!vm.step());
        assert_eq!(
            vm.snapshot().stop,
            Some(Stop::UnsupportedCalendarDate(i64::from(packed)))
        );
        assert_eq!(vm.snapshot().stack, &[i64::from(packed)]);
        assert_eq!(vm.snapshot().executed, 1);
        assert_eq!(
            vm.calendar().unwrap().snapshot(),
            (date(1, 1, 0, 0), 37, None)
        );
    }
    for op in [0x6e, 0x6f, 0x70, 0x71, 0x73, 0x74, 0x75] {
        let mut body = Vec::new();
        for i in 0..256 {
            emit_imm(&mut body, 1, i);
        }
        emit_op(&mut body, op);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::with_calendar(
            ScriptImage::parse(&raw).unwrap(),
            Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        );
        assert_eq!(vm.run_steps(300), 256);
        assert_eq!(vm.snapshot().stop, Some(Stop::OperandStackLimit));
        assert_eq!(vm.snapshot().stack.len(), 256);
    }
    let mut body = Vec::new();
    emit_imm(&mut body, 1, 2);
    emit_op(&mut body, 0x81);
    emit_imm(&mut body, 1, -20);
    emit_op(&mut body, 0x82);
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let cap = date(11, 2, 3, 4);
    let mut vm = Vm::with_calendar(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(11, 1, 1, 0), 500, Some(cap)).unwrap(),
    );
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(vm.calendar().unwrap().snapshot(), (cap, 0, Some(cap)));
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(11, 2, 2, 44), 0, Some(cap))
    );
}

struct GeneratedTextHost {
    reads: std::cell::Cell<usize>,
    resolves: std::cell::Cell<usize>,
    expected: [u8; 36],
}
impl text::TextHost for GeneratedTextHost {
    fn resolve_display(&self, _: &ScriptImage<'_>, index: usize, raw: &[u8]) -> String {
        self.resolves.set(self.resolves.get() + 1);
        match index {
            1 => {
                assert_eq!(raw, b"AB");
                "Long translated output".into()
            }
            2 => {
                assert_eq!(raw, &[0x81, 0x40]);
                "第二".into()
            }
            _ => panic!("unexpected raw index"),
        }
    }
    fn has_read(&self, key: &text::ReadKey) -> bool {
        self.reads.set(self.reads.get() + 1);
        key == &self.expected
    }
}
fn generated_text_host() -> GeneratedTextHost {
    let mut expected = [0x42; 36];
    expected[32..].copy_from_slice(&((1000u32 << 16) | 1).to_le_bytes());
    GeneratedTextHost {
        reads: std::cell::Cell::new(0),
        resolves: std::cell::Cell::new(0),
        expected,
    }
}

#[test]
fn sr01_vm_text_bound_host_commits_once_and_consumes_separate_click() {
    use text::{TextBarrier as B, TextSession as T};
    let mut body = Vec::new();
    emit_imm(&mut body, 1, 10);
    emit_op(&mut body, 0x45);
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x40);
    emit_op(&mut body, 0x41);
    emit_imm(&mut body, 1, -1);
    emit_op(&mut body, 0x4a);
    emit_op(&mut body, 0x49);
    emit_op(&mut body, 0x42);
    emit_imm(&mut body, 1, -1);
    emit_op(&mut body, 0x45);
    emit_imm(&mut body, 1, 2);
    emit_op(&mut body, 0x40);
    emit_op(&mut body, 0x0f);
    let raw = script_image(
        &[function(b"", &body, &[])],
        &[string_record(b"AB\0ignored"), string_record(&[0x81, 0x40])],
        &[],
        &[],
    );
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(11, 1, 0, 0), 0, None).unwrap(),
        T::new(Some([0x42; 32]), false, false),
    );
    let host = generated_text_host();
    for _ in 0..4 {
        assert!(vm.step_with_text(&host));
    }
    let snap = vm.snapshot();
    let pc = snap.pc;
    assert_eq!(snap.executed, 4);
    assert!(snap.stack.is_empty());
    assert_eq!(vm.text().unwrap().barrier(), Some(B::Reveal(1)));
    assert_eq!(vm.text().unwrap().message(), "Long translated output");
    assert!(vm.text().unwrap().visible());
    assert!(vm.text().unwrap().was_read());
    assert_eq!(vm.calendar().unwrap().snapshot().1, 3000);
    assert!(!vm.step_with_text(&host));
    assert_eq!(vm.snapshot().pc, pc);
    assert_eq!(vm.snapshot().executed, 4);
    assert_eq!(vm.snapshot().stop, None);
    assert!(!vm.commit_text_panel(1));
    assert!(!vm.consume_text_click(1));
    assert_eq!(vm.release_text_reveal(0, true), None);
    assert_eq!(vm.release_text_reveal(1, true), Some(Some(host.expected)));
    assert_eq!(vm.release_text_reveal(1, true), None);
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(vm.text().unwrap().message(), "Long translated output\n");
    assert!(vm.text().unwrap().dispatch_override());
    assert!(vm.step());
    assert_eq!(
        vm.text().unwrap().barrier(),
        Some(B::Click {
            generation: 2,
            source_epoch: 1
        })
    );
    assert!(!vm.text().unwrap().dispatch_override());
    assert!(!vm.step());
    assert_eq!(vm.snapshot().executed, 8);
    assert!(!vm.consume_text_click(1));
    assert!(vm.consume_text_click(2));
    assert!(!vm.consume_text_click(2));
    assert_eq!(vm.run_steps(4), 4);
    assert_eq!(vm.text().unwrap().speed(), 10);
    assert!(vm.step_with_text(&host));
    assert_eq!(vm.text().unwrap().barrier(), Some(B::Reveal(3)));
    assert_eq!(vm.text().unwrap().message(), "第二");
    assert!(!vm.text().unwrap().was_read());
    assert_eq!(vm.calendar().unwrap().snapshot().1, 6000);
    assert_eq!(vm.release_text_reveal(3, false), Some(None));
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(host.reads.get(), 2);
    assert_eq!(host.resolves.get(), 2);
    vm.reset(0);
    assert_eq!(vm.text().unwrap().message(), "");
    assert!(!vm.text().unwrap().visible());
    assert_eq!(vm.text().unwrap().speed(), 100);
    assert_eq!(vm.calendar().unwrap().snapshot().1, 6000);
    for _ in 0..4 {
        assert!(vm.step_with_text(&host));
    }
    assert_eq!(vm.text().unwrap().barrier(), Some(B::Reveal(4)));
    assert_eq!(vm.release_text_reveal(3, true), None);
    assert_eq!(vm.release_text_reveal(4, true), Some(Some(host.expected)));
}

#[test]
fn sr01_vm_text_novel_deferred_analysis_and_unbound_are_explicit() {
    use text::{TextBarrier as B, TextSession as T};
    let mut body = Vec::new();
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x40);
    emit_imm(&mut body, 1, -1);
    emit_op(&mut body, 0x40);
    emit_op(&mut body, 0x40); // underflow is reserved index zero
    emit_op(&mut body, 0x0f);
    let raw = script_image(
        &[function(b"", &body, &[])],
        &[string_record(b"AB\0ignored")],
        &[],
        &[],
    );
    let host = generated_text_host();
    let calendar = Calendar::new(date(11, 1, 0, 0), 37, None).unwrap();
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        calendar.clone(),
        T::new(Some([0x42; 32]), true, false),
    );
    assert!(vm.step());
    assert!(vm.step_with_text(&host));
    assert_eq!(vm.text().unwrap().barrier(), Some(B::Panel(1)));
    assert_eq!(vm.text().unwrap().message(), "");
    assert!(vm.text().unwrap().visible());
    assert!(vm.text().unwrap().was_read());
    assert_eq!(vm.calendar().unwrap().snapshot().1, 37);
    assert_eq!(vm.release_text_reveal(1, true), None);
    assert!(!vm.commit_text_panel(2));
    assert!(!vm.step_with_text(&host));
    assert!(vm.commit_text_panel(1));
    assert!(!vm.commit_text_panel(1));
    assert_eq!(vm.text().unwrap().barrier(), Some(B::Reveal(1)));
    assert_eq!(vm.calendar().unwrap().snapshot().1, 337);
    assert_eq!(vm.text().unwrap().message(), "Long translated output");
    assert!(!vm.step());
    assert_eq!(vm.release_text_reveal(1, true), Some(Some(host.expected)));
    for generation in [2, 3] {
        if generation == 2 {
            assert!(vm.step());
        }
        assert!(vm.step_with_text(&host));
        assert_eq!(vm.text().unwrap().barrier(), Some(B::Reveal(generation)));
        assert!(!vm.text().unwrap().was_read());
        assert_eq!(vm.release_text_reveal(generation, true), Some(None));
        assert_eq!(vm.calendar().unwrap().snapshot().1, 337);
    }
    assert_eq!(host.reads.get(), 1);
    assert_eq!(host.resolves.get(), 1);
    assert!(vm.step());
    let mut analysis = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        calendar.clone(),
        T::new(None, true, false),
    );
    assert!(analysis.step());
    assert!(analysis.step_with_text(&host));
    assert_eq!(analysis.text().unwrap().barrier(), Some(B::Reveal(1)));
    assert_eq!(analysis.calendar().unwrap().snapshot().1, 337);
    assert_eq!(analysis.release_text_reveal(1, true), Some(None));
    assert_eq!(host.reads.get(), 1);
    let mut unbound = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), calendar.clone());
    assert!(unbound.step());
    assert!(!unbound.step_with_text(&host));
    assert_eq!(unbound.snapshot().stop, Some(Stop::TextHostNotBound));
    assert_eq!(unbound.snapshot().stack, &[1]);
    assert_eq!(unbound.snapshot().executed, 1);
    let mut no_host = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        calendar,
        T::new(None, false, false),
    );
    assert!(no_host.step());
    assert!(!no_host.step());
    assert_eq!(no_host.snapshot().stop, Some(Stop::TextHostNotBound));
}

#[test]
fn sr01_named_call_restores_popped_cells_and_truncated_register() {
    let mut main = Vec::new();
    emit_imm(&mut main, 1, 65536);
    emit_imm(&mut main, 1, 65536);
    emit_op(&mut main, 0x13);
    emit_imm(&mut main, 1, 7);
    emit_op(&mut main, 0x16);
    emit_op(&mut main, 0x2a);
    emit_imm(&mut main, 1, 100);
    emit_imm(&mut main, 1, 200);
    emit_imm(&mut main, 1, 1);
    let call_pc = 12 + main.len();
    emit_op(&mut main, 7);
    emit_op(&mut main, 0x0f);
    let mut f = Vec::new();
    emit_op(&mut f, 0x09);
    emit_op(&mut f, 2);
    emit_op(&mut f, 2);
    emit_imm(&mut f, 1, 5);
    emit_op(&mut f, 2);
    emit_imm(&mut f, 1, 42);
    emit_op(&mut f, 0x2a); // replaces callee register and popped slot zero
    emit_op(&mut f, 0x0e);
    let raw = script_image(
        &[function(b"", &main, &[]), function(b"F\0", &f, &[])],
        &[string_record(b"SCR1000::F")],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(9), 9);
    assert_eq!(vm.snapshot().pc, call_pc as i64);
    assert_eq!(vm.snapshot().ret_reg, (1i64 << 32) + 7);
    assert!(vm.step());
    assert!(vm.has_named_call());
    assert_eq!(vm.snapshot().stack, &[100, 200]);
    assert_eq!(vm.snapshot().ret_reg, 0);
    assert_eq!(
        vm.snapshot().frames[0].words,
        [1000, 0xf51a3421u32 as i32, (call_pc + 2) as i32, 0, 3, 7]
    );
    assert_eq!(vm.run_steps(8), 8);
    assert!(!vm.has_named_call());
    assert!(vm.snapshot().frames.is_empty());
    assert_eq!(vm.snapshot().stack, &[42, 100, 1, 0]);
    assert_eq!(vm.snapshot().ret_reg, 7);
    assert_eq!(vm.snapshot().pc, (call_pc + 2) as i64);
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_named_call_failures_and_first_exact_definition_are_distinct() {
    for (target, expected) in [
        (b"F".as_slice(), None),
        (b"::F", None),
        (b"scr1000::F", None),
        (b"f", Some(Stop::UnresolvedNamedCall)),
        (b"bad::F", Some(Stop::UnresolvedNamedCall)),
        (b"scr1001::F", Some(Stop::UnsupportedNamedTarget)),
        (&[0x81, 0x40], Some(Stop::UnresolvedNamedCall)),
    ] {
        let mut main = Vec::new();
        emit_imm(&mut main, 1, 1);
        emit_op(&mut main, 7);
        emit_op(&mut main, 0x0f);
        let first = [0x0f, 0];
        let second = [0x0e, 0];
        let raw = script_image(
            &[
                function(b"", &main, &[]),
                function(b"F", &first, &[]),
                function(b"F", &second, &[]),
            ],
            &[string_record(target)],
            &[],
            &[],
        );
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert!(vm.step());
        assert_eq!(vm.step(), expected != Some(Stop::UnsupportedNamedTarget));
        assert_eq!(vm.snapshot().stop, expected);
        if expected.is_none() {
            assert_eq!(vm.snapshot().pc, vm.image().functions()[1].entry_pc as i64);
        } else {
            assert_eq!(vm.snapshot().stack, &[1]);
            assert!(!vm.has_named_call());
        }
    }
    for index in [None, Some(0), Some(-1)] {
        let mut body = Vec::new();
        if let Some(i) = index {
            emit_imm(&mut body, 1, i);
        }
        emit_op(&mut body, 7);
        let raw = script_image(&[function(b"Main", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        if index.is_some() {
            assert!(vm.step());
        }
        // Missing dynamic variable resolves to empty just like a missing
        // direct target (the fixture has no empty function name).
        assert!(vm.step());
        assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
        assert_eq!(vm.snapshot().executed, u64::from(index.is_some()) + 1);
    }
    let mut body = Vec::new();
    for _ in 0..256 {
        emit_imm(&mut body, 1, 1);
    }
    emit_op(&mut body, 7);
    let raw = script_image(
        &[function(b"F", &body, &[])],
        &[string_record(b"F")],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(300), 257);
    assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
    assert_eq!(vm.snapshot().stack.len(), 256);
    assert!(!vm.has_named_call());
    let mut main = Vec::new();
    emit_imm(&mut main, 1, 1);
    emit_op(&mut main, 7);
    let raw = script_image(
        &[function(b"F", &main, &[])],
        &[string_record(b"F")],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(300), 130);
    assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
    assert_eq!(vm.snapshot().frames.len(), 64);
    assert!(vm.has_named_call());
    vm.reset(0);
    assert!(!vm.has_named_call());
    assert!(vm.snapshot().frames.is_empty());
}

#[test]
fn sr01_named_call_uses_declared_record_geometry_not_body_length() {
    let mut main = Vec::new();
    emit_imm(&mut main, 1, 1);
    emit_op(&mut main, 7);
    emit_op(&mut main, 0x0f);
    for short in [b"".as_slice(), b"x"] {
        let mut good = Vec::new();
        emit_imm(&mut good, 1, 42);
        emit_op(&mut good, 0x0e);
        let strings = [string_record(b"F")];
        let raw = script_image(
            &[
                function(b"Main", &main, &[]),
                function(b"F", short, &[]),
                function(b"F", &good, &[]),
            ],
            &strings,
            &[],
            &[],
        );
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(2), 2);
        assert_eq!(vm.snapshot().pc, vm.image().functions()[2].entry_pc as i64);
        assert!(vm.has_named_call());
        let raw = script_image(
            &[function(b"Main", &main, &[]), function(b"F", short, &[])],
            &strings,
            &[],
            &[],
        );
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(2), 2);
        assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
        assert_eq!(vm.snapshot().stack, &[1]);
        assert!(!vm.has_named_call());
        let raw = script_image(
            &[
                function(b"Main", &main, &[]),
                function(b"F", short, b"xx"),
                function(b"F", &good, &[]),
            ],
            &strings,
            &[],
            &[],
        );
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(2), 2);
        assert_eq!(vm.snapshot().pc, vm.image().functions()[1].entry_pc as i64);
        assert!(vm.has_named_call());
        assert!(!vm.step());
        assert_eq!(vm.snapshot().stop, Some(Stop::InvalidPc));
        assert_eq!(vm.snapshot().executed, 2);
    }
}

#[test]
fn sr01_slot_banks_signed32_bounds_and_reset_preserve_values() {
    let mut body = Vec::new();
    for (index, value, op) in [
        (0, i32::MAX, 0x24),
        (511, i32::MIN, 0x24),
        (0, -91, 0x20),
        (511, 77, 0x20),
        (-1, 56, 0x24),
        (512, 88, 0x20),
    ] {
        emit_imm(&mut body, 1, index);
        emit_imm(&mut body, 1, value);
        emit_op(&mut body, op);
    }
    for (index, op) in [
        (0, 0x25),
        (511, 0x26),
        (-1, 0x25),
        (512, 0x26),
        (0, 0x21),
        (511, 0x21),
        (0, 0x27),
        (511, 0x27),
        (-1, 0x21),
        (512, 0x27),
    ] {
        emit_imm(&mut body, 1, index);
        emit_op(&mut body, op);
    }
    // 2^32 + 1 is not a valid index and must not alias index one.
    emit_imm(&mut body, 1, 65536);
    emit_imm(&mut body, 1, 65536);
    emit_op(&mut body, 0x13);
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x16);
    emit_imm(&mut body, 1, 999);
    emit_op(&mut body, 0x24);
    // Signed64 value is packed to signed32, unlike the index.
    emit_imm(&mut body, 1, 1);
    emit_imm(&mut body, 1, 65536);
    emit_imm(&mut body, 1, 65536);
    emit_op(&mut body, 0x13);
    emit_imm(&mut body, 1, -1);
    emit_op(&mut body, 0x16);
    emit_op(&mut body, 0x20);
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.run_steps(100);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(
        vm.snapshot().stack,
        &[-91, 77, i32::MIN as i64, i32::MAX as i64, 0, 0]
    );
    let (flags, vars) = vm.slot_banks();
    assert_eq!((flags[0], flags[1], flags[511]), (-91, -1, 77));
    assert_eq!((vars[0], vars[1], vars[511]), (i32::MIN, 0, i32::MAX));
    let expected = (*flags, *vars);
    vm.reset(0);
    assert_eq!(vm.slot_banks(), (&expected.0, &expected.1));
    assert_eq!(vm.snapshot().executed, 0);
}

#[test]
fn sr01_slot_banks_underflow_full_read_and_external_bank_refusal() {
    let mut body = Vec::new();
    emit_op(&mut body, 0x25); // underflow index 0
    emit_op(&mut body, 0x20); // underflow index/value 0
    emit_op(&mut body, 0x27);
    emit_op(&mut body, 0x02);
    for _ in 0..256 {
        emit_imm(&mut body, 1, 0);
    }
    emit_op(&mut body, 0x27); // pop before push; no growing-stack guard
    emit_op(&mut body, 0x22); // system profile bank is not a slot bank
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.run_steps(300);
    assert_eq!(vm.snapshot().executed, 261);
    assert_eq!(vm.snapshot().stack.len(), 256);
    assert_eq!(vm.snapshot().stack[255], 1);
    assert_eq!(vm.snapshot().stop, Some(Stop::SystemFlagsNotBound));
    assert_eq!(vm.slot_banks().1[0], 1);
    for op in [0x23, 0x30] {
        let mut body = Vec::new();
        emit_imm(&mut body, 1, 4);
        emit_op(&mut body, op);
        let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        assert_eq!(vm.run_steps(2), 1);
        assert_eq!(
            vm.snapshot().stop,
            Some(if op == 0x23 {
                Stop::SystemFlagsNotBound
            } else {
                Stop::UnsupportedOpcode(op)
            })
        );
        assert_eq!(vm.snapshot().stack, &[4]);
    }
}

#[test]
fn sr01_system_flags_explicit_shared_profile_boolean_dirty_semantics() {
    use vm::SystemFlags;
    let mut body = Vec::new();
    for (index, value) in [(0, -8), (63, 1), (62, 0), (-1, 1), (64, 1)] {
        emit_imm(&mut body, 1, index);
        emit_imm(&mut body, 1, value);
        emit_op(&mut body, 0x22);
    }
    for index in [0, 63, 62, -1, 64] {
        emit_imm(&mut body, 1, index);
        emit_op(&mut body, 0x23);
    }
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let profile = SystemFlags::new((1u64 << 62) | 1, false);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_system_flags(profile.clone());
    // Redundant true assignment does not dirty the profile.
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(profile.snapshot(), ((1u64 << 62) | 1, false));
    vm.run_steps(100);
    assert_eq!(vm.snapshot().stack, &[1, 1, 0, 0, 0]);
    assert_eq!(profile.snapshot(), ((1u64 << 63) | 1, true));
    assert_eq!(vm.slot_banks().0, [0; 512].as_slice());
    vm.reset(0);
    assert_eq!(profile.snapshot(), ((1u64 << 63) | 1, true));
    let second = SystemFlags::new(0, false);
    let mut second_vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    second_vm.bind_system_flags(second.clone());
    second_vm.run_steps(100);
    assert_eq!(second.snapshot(), ((1u64 << 63) | 1, true));
    let mut clear = Vec::new();
    emit_imm(&mut clear, 1, 63);
    emit_imm(&mut clear, 1, 0);
    emit_op(&mut clear, 0x22);
    emit_op(&mut clear, 0x0f);
    let clear_raw = script_image(&[function(b"", &clear, &[])], &[], &[], &[]);
    let mut shared = Vm::new(ScriptImage::parse(&clear_raw).unwrap());
    shared.bind_system_flags(profile.clone());
    shared.run_steps(100);
    assert_eq!(profile.snapshot(), (1, true));
    assert_eq!(second.snapshot(), ((1u64 << 63) | 1, true));
}

#[test]
fn sr01_system_flags_underflow_full_read_invalid_wide_index_and_dirty_latch() {
    use vm::SystemFlags;
    let mut body = Vec::new();
    emit_op(&mut body, 0x22);
    emit_op(&mut body, 0x23);
    emit_op(&mut body, 0x02);
    emit_imm(&mut body, 1, 65536);
    emit_imm(&mut body, 1, 65536);
    emit_op(&mut body, 0x13);
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x22);
    for _ in 0..256 {
        emit_imm(&mut body, 1, 63);
    }
    emit_op(&mut body, 0x23);
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"", &body, &[])], &[], &[], &[]);
    let profile = SystemFlags::new(1u64 << 63, false);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_system_flags(profile.clone());
    vm.run_steps(300);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(vm.snapshot().stack.len(), 256);
    assert_eq!(vm.snapshot().stack[255], 1);
    assert_eq!(profile.snapshot(), (1u64 << 63, false));
    let dirty = SystemFlags::new(1u64 << 63, true);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_system_flags(dirty.clone());
    vm.run_steps(300);
    assert_eq!(dirty.snapshot(), (1u64 << 63, true));
}

#[test]
fn sr01_string_variables_canonical_interpolation_and_dynamic_named_call() {
    let mut body = Vec::new();
    // Source data contains literal tokens; expansion is one pass at assignment.
    for (idx, source) in [(1, 1), (2, 2), (-1, 3), (10, 4), (2, 5)] {
        emit_imm(&mut body, 1, idx);
        emit_imm(&mut body, 1, source);
        emit_op(&mut body, 0x28);
    }
    emit_imm(&mut body, 1, 0x80000001u32 as i32);
    emit_op(&mut body, 7);
    emit_op(&mut body, 0x0f);
    let mut named = Vec::new();
    emit_imm(&mut named, 1, 42);
    emit_op(&mut named, 0x0e);
    let raw = script_image(
        &[function(b"Main", &body, &[]), function(b"F", &named, &[])],
        &[
            string_record(b"F"),
            string_record(b"$s1"),
            string_record(&[0x81, 0x40]),
            string_record(b"$s-1/$s1"),
            string_record(b"$s2"),
            string_record(b"$s1|$s01|$s-0|$s-1|$s10|$s99999999999999999999"),
        ],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(100), 20);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(vm.string_vars().get(&1).unwrap(), "F");
    assert_eq!(vm.string_vars().get(&2).unwrap(), "F");
    assert_eq!(vm.string_vars().get(&-1).unwrap(), "　");
    assert_eq!(
        vm.resolve_string(6),
        "F|$s01|$s-0|　|　/F|$s99999999999999999999"
    );
    assert_eq!(vm.snapshot().stack.last(), Some(&0));
    let before = vm.string_vars().clone();
    vm.reset(0);
    assert_eq!(vm.string_vars(), &before);
}

#[test]
fn sr01_string_interpolation_nonrecursive_wide_index_and_display_template() {
    use text::{ReadKey, TextBarrier, TextHost, TextSession};
    struct Host;
    impl TextHost for Host {
        fn resolve_display(&self, _: &ScriptImage<'_>, _: usize, _: &[u8]) -> String {
            "Translated $s1 / $s2".into()
        }
        fn has_read(&self, _: &ReadKey) -> bool {
            false
        }
    }
    let mut b = Vec::new();
    for (idx, source) in [(1, 1), (2, 2)] {
        emit_imm(&mut b, 1, idx);
        emit_imm(&mut b, 1, source);
        emit_op(&mut b, 0x28);
    }
    emit_imm(&mut b, 1, 65536);
    emit_imm(&mut b, 1, 65536);
    emit_op(&mut b, 0x13);
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x16);
    emit_imm(&mut b, 1, 3);
    emit_op(&mut b, 0x28);
    emit_imm(&mut b, 1, 3);
    emit_op(&mut b, 0x40);
    emit_op(&mut b, 0x0f);
    let raw = script_image(
        &[function(b"", &b, &[])],
        &[
            string_record(b"$s2"),
            string_record(b"second"),
            string_record(&[0x81, 0x40]),
            string_record(b"$s4294967297"),
        ],
        &[],
        &[],
    );
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        TextSession::new(None, false, false),
    );
    while vm.step_with_text(&Host) {}
    let t = vm.text().unwrap();
    assert_eq!(t.message(), "Translated $s2 / second");
    assert!(matches!(t.barrier(), Some(TextBarrier::Reveal(_))));
    assert_eq!(vm.resolve_string(4), "　");
    assert_eq!(vm.string_vars().get(&4294967297).unwrap(), "　");
}

#[test]
fn sr01_string_unicode_scalar_expansion_limit_and_original_template_fallback() {
    let mut body = Vec::new();
    for (idx, source) in [(1, 1), (2, 2), (3, 3), (4, 4)] {
        emit_imm(&mut body, 1, idx);
        emit_imm(&mut body, 1, source);
        emit_op(&mut body, 0x28);
    }
    emit_op(&mut body, 0x0f);
    // 32,768 double-byte characters would not fit the u16 record; use 32,000.
    let base = [0x81, 0x40].repeat(32000);
    let eight = b"$s1".repeat(8);
    let nine = b"$s1".repeat(9);
    // Cap counts scheduled replacements, not the unmatched final suffix.
    let mut suffix = eight.clone();
    suffix.extend(b"x".repeat(10000));
    let raw = script_image(
        &[function(b"", &body, &[])],
        &[
            string_record(&base),
            string_record(&eight),
            string_record(&nine),
            string_record(&suffix),
        ],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.run_steps(30);
    assert_eq!(vm.string_vars()[&1].chars().count(), 32000);
    assert_eq!(vm.string_vars()[&2].chars().count(), 256000);
    assert_eq!(vm.string_vars()[&3], String::from_utf8(nine).unwrap());
    assert_eq!(vm.string_vars()[&4].chars().count(), 266000);
}

struct GeneratedScriptResolver<'a> {
    entries: std::collections::BTreeMap<u32, &'a [u8]>,
    calls: std::cell::Cell<usize>,
}
impl<'a> vm::ScriptResolver<'a> for GeneratedScriptResolver<'a> {
    fn image(&self, id: u32) -> Option<vm::ResolvedScript<'a>> {
        self.calls.set(self.calls.get() + 1);
        self.entries.get(&id).map(|&bytes| vm::ResolvedScript {
            bytes,
            authored_digest: None,
        })
    }
}

#[test]
fn sr01_cross_image_calls_restore_exact_image_and_nested_same_image_frame() {
    // Main -> external F -> same-image G -> external H from main image.
    let mut main = Vec::new();
    emit_imm(&mut main, 1, 1);
    emit_op(&mut main, 0x07);
    emit_op(&mut main, 0x0f);
    let mut h = Vec::new();
    emit_imm(&mut h, 1, 77);
    emit_op(&mut h, 0x0e);
    let raw = script_image(
        &[function(b"Main", &main, &[]), function(b"H", &h, &[])],
        &[string_record(b"SCR1001::F")],
        &[],
        &[],
    );
    let mut f = Vec::new();
    emit_imm(&mut f, 1, 1);
    emit_op(&mut f, 0x07);
    emit_op(&mut f, 0x0e);
    let mut g = Vec::new();
    emit_imm(&mut g, 1, 2);
    emit_op(&mut g, 0x07);
    emit_op(&mut g, 0x0e);
    let mut foreign = script_image(
        &[function(b"F", &f, &[]), function(b"G", &g, &[])],
        &[string_record(b"G"), string_record(b"scr1000::H")],
        &[],
        &[],
    );
    put_u32(&mut foreign, 8, 1001);
    put_u32(&mut foreign, 12, 0x11112222);
    let resolver = GeneratedScriptResolver {
        entries: std::collections::BTreeMap::from([
            (1000, raw.as_slice()),
            (1001, foreign.as_slice()),
        ]),
        calls: 0.into(),
    };
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_script_resolver(&resolver);
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(vm.image().id(), 1001);
    assert_eq!(vm.snapshot().frames[0].words[0], 1000);
    assert_eq!(vm.snapshot().frames[0].words[1], 0xf51a3421_u32 as i32);
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(vm.image().id(), 1001);
    assert_eq!(vm.snapshot().frames[1].words[1], 0x11112222);
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(vm.image().id(), 1000);
    assert_eq!(resolver.calls.get(), 2);
    assert_eq!(vm.run_steps(2), 2);
    assert_eq!(vm.image().id(), 1001);
    assert_eq!(vm.run_steps(1), 1);
    assert_eq!(vm.image().id(), 1001);
    assert_eq!(vm.run_steps(1), 1);
    assert_eq!(vm.image().id(), 1000);
    assert!(!vm.has_named_call());
    assert_eq!(vm.run_steps(1), 1);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(vm.image().image_bytes(), raw);
}

#[test]
fn sr01_cross_image_admission_failure_and_reset_do_not_install_wrong_image() {
    let mut main = Vec::new();
    emit_imm(&mut main, 1, 1);
    emit_op(&mut main, 0x07);
    emit_op(&mut main, 0x0f);
    let raw = script_image(
        &[function(b"Main", &main, &[])],
        &[string_record(b"scr1001::F")],
        &[],
        &[],
    );
    let mut foreign = script_image(&[function(b"F", &[0x0f, 0], &[])], &[], &[], &[]);
    // Wrong ID is a counted unresolved call, not partial installation.
    let mut correct = foreign.clone();
    put_u32(&mut correct, 8, 1001);
    put_u32(&mut foreign, 8, 999);
    for entries in [
        std::collections::BTreeMap::new(),
        std::collections::BTreeMap::from([(1001, b"broken".as_slice())]),
        std::collections::BTreeMap::from([(1001, foreign.as_slice())]),
    ] {
        let resolver = GeneratedScriptResolver {
            entries,
            calls: 0.into(),
        };
        let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
        vm.bind_script_resolver(&resolver);
        assert_eq!(vm.run_steps(3), 2);
        assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
        assert_eq!(vm.snapshot().stack, &[1]);
        assert!(vm.snapshot().frames.is_empty());
        assert_eq!(vm.image().id(), 1000);
        assert_eq!(resolver.calls.get(), 1);
    }
    let resolver = GeneratedScriptResolver {
        entries: std::collections::BTreeMap::from([(1001, correct.as_slice())]),
        calls: 0.into(),
    };
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_script_resolver(&resolver);
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    assert_eq!(vm.image().id(), 1001);
    assert!(vm.has_named_call());
    vm.reset(0);
    assert_eq!(vm.image().id(), 1001);
    assert!(!vm.has_named_call());
    assert!(vm.snapshot().frames.is_empty());
    assert_eq!(vm.run_steps(1), 1);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    // Missing external digest refuses without borrowing the caller identity.
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        text::TextSession::new(Some([42; 32]), false, false),
    );
    vm.bind_script_resolver(&resolver);
    let before = resolver.calls.get();
    assert_eq!(vm.run_steps(3), 1);
    assert_eq!(vm.snapshot().stop, Some(Stop::ExternalTextDigestNotBound));
    assert_eq!(vm.snapshot().stack, &[1]);
    assert_eq!(resolver.calls.get(), before + 1);
}

#[test]
fn sr01_cross_image_capacity_preflight_never_calls_resolver() {
    let mut main = Vec::new();
    for _ in 0..256 {
        emit_imm(&mut main, 1, 1);
    }
    emit_op(&mut main, 0x07);
    let raw = script_image(
        &[function(b"Main", &main, &[])],
        &[string_record(b"scr1001::F")],
        &[],
        &[],
    );
    let resolver = GeneratedScriptResolver {
        entries: std::collections::BTreeMap::new(),
        calls: 0.into(),
    };
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_script_resolver(&resolver);
    assert_eq!(vm.run_steps(300), 257);
    assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
    assert_eq!(vm.snapshot().stack.len(), 256);
    assert_eq!(vm.image().id(), 1000);
    assert_eq!(resolver.calls.get(), 0);

    // Alternating external calls with unchanged stack depth reach exact frame
    // capacity; the terminal call must not lookup/parse a 65th image.
    let mut body = Vec::new();
    emit_imm(&mut body, 1, 1);
    emit_op(&mut body, 0x07);
    let raw = script_image(
        &[function(b"F", &body, &[])],
        &[string_record(b"scr1001::F")],
        &[],
        &[],
    );
    let mut foreign = script_image(
        &[function(b"F", &body, &[])],
        &[string_record(b"scr1000::F")],
        &[],
        &[],
    );
    put_u32(&mut foreign, 8, 1001);
    let resolver = GeneratedScriptResolver {
        entries: std::collections::BTreeMap::from([
            (1000, raw.as_slice()),
            (1001, foreign.as_slice()),
        ]),
        calls: 0.into(),
    };
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    vm.bind_script_resolver(&resolver);
    assert_eq!(vm.run_steps(200), 130);
    assert_eq!(vm.snapshot().stop, Some(Stop::UnresolvedNamedCall));
    assert_eq!(vm.snapshot().frames.len(), 64);
    assert_eq!(vm.snapshot().stack, &[1]);
    assert_eq!(resolver.calls.get(), 64);
}

#[test]
fn sr01_cross_image_text_exact_digest_and_generation_restore() {
    use text::{ReadKey, TextBarrier, TextHost, TextSession};
    struct Host {
        images: std::cell::RefCell<Vec<u32>>,
        reads: std::cell::RefCell<std::collections::BTreeSet<ReadKey>>,
    }
    impl TextHost for Host {
        fn resolve_display(&self, image: &ScriptImage<'_>, _: usize, raw: &[u8]) -> String {
            self.images.borrow_mut().push(image.id());
            String::from_utf8(raw.to_vec()).unwrap()
        }
        fn has_read(&self, key: &ReadKey) -> bool {
            self.reads.borrow().contains(key)
        }
    }
    struct Resolver<'a>(&'a [u8], [u8; 32]);
    impl<'a> vm::ScriptResolver<'a> for Resolver<'a> {
        fn image(&self, id: u32) -> Option<vm::ResolvedScript<'a>> {
            (id == 1001).then_some(vm::ResolvedScript {
                bytes: self.0,
                authored_digest: Some(self.1),
            })
        }
    }
    fn sha(hex: &str) -> [u8; 32] {
        hex.as_bytes()
            .as_chunks::<2>()
            .0
            .iter()
            .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect::<Vec<_>>()
            .try_into()
            .unwrap()
    }
    fn key(digest: [u8; 32], id: u32) -> ReadKey {
        let mut k = [0; 36];
        k[..32].copy_from_slice(&digest);
        k[32..].copy_from_slice(&((id << 16) | 1).to_le_bytes());
        k
    }
    let mut root_body = Vec::new();
    for (operand, op) in [(1, 0x40), (2, 7), (1, 0x40)] {
        emit_imm(&mut root_body, 1, operand);
        emit_op(&mut root_body, op);
    }
    emit_op(&mut root_body, 0x0f);
    let root = script_image(
        &[function(b"Main", &root_body, &[])],
        &[string_record(b"ROOT"), string_record(b"scr1001::F")],
        &[],
        &[],
    );
    let mut child_body = Vec::new();
    emit_imm(&mut child_body, 1, 1);
    emit_op(&mut child_body, 0x40);
    emit_op(&mut child_body, 0x0e);
    let mut child = script_image(
        &[function(b"F", &child_body, &[])],
        &[string_record(b"CHILD")],
        &[],
        &[],
    );
    put_u32(&mut child, 8, 1001);
    // SHA-256 independently generated from these exact authored fixtures;
    // old parser independently checks all corpus digests in cross_text.gd.
    let root_sha = sha("3bd004c149fde56ff21109b9a178f9a83ea2b8bd48ed6bcf2b4513d6f938127a");
    let child_sha = sha("270e66c1b502ab70b57f265953c2481244469c842e547686740fe22512a83879");
    let root_key = key(root_sha, 1000);
    let child_key = key(child_sha, 1001);
    let resolver = Resolver(&child, child_sha);
    let host = Host {
        images: Vec::new().into(),
        reads: std::collections::BTreeSet::from([root_key]).into(),
    };
    let mut vm = Vm::with_text(
        ScriptImage::parse(&root).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        TextSession::new(Some(root_sha), true, false),
    );
    vm.bind_script_resolver(&resolver);
    assert!(vm.step_with_text(&host));
    assert!(vm.step_with_text(&host));
    assert_eq!(vm.text().unwrap().barrier(), Some(TextBarrier::Panel(1)));
    assert!(vm.text().unwrap().was_read());
    assert!(!vm.step_with_text(&host));
    assert!(vm.commit_text_panel(1));
    assert_eq!(vm.release_text_reveal(1, true), Some(Some(root_key)));
    assert!(vm.step_with_text(&host));
    assert!(vm.step_with_text(&host));
    assert_eq!(vm.image().id(), 1001);
    assert_eq!(vm.text().unwrap().image_digest(), Some(child_sha));
    assert!(vm.step_with_text(&host));
    assert!(vm.step_with_text(&host));
    assert!(!vm.text().unwrap().was_read());
    assert_eq!(vm.text().unwrap().barrier(), Some(TextBarrier::Reveal(2)));
    assert_eq!(vm.release_text_reveal(1, true), None);
    assert!(!vm.step_with_text(&host));
    assert_eq!(vm.release_text_reveal(2, true), Some(Some(child_key)));
    host.reads.borrow_mut().insert(child_key);
    assert!(vm.step_with_text(&host)); // RET
    assert_eq!(vm.image().id(), 1000);
    assert_eq!(vm.text().unwrap().image_digest(), Some(root_sha));
    assert!(vm.step_with_text(&host));
    assert!(vm.step_with_text(&host));
    assert!(vm.text().unwrap().was_read());
    assert_eq!(vm.release_text_reveal(3, true), Some(Some(root_key)));
    assert_eq!(&*host.images.borrow(), &[1000, 1001, 1000]);
    assert_eq!(vm.text().unwrap().message(), "ROOTCHILDROOT");
    assert!(vm.step_with_text(&host));
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));

    // An analysis text session never acquires hosted identity from resolver.
    let mut vm = Vm::with_text(
        ScriptImage::parse(&root).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        TextSession::new(None, false, false),
    );
    vm.bind_script_resolver(&resolver);
    let mut releases = 0;
    while vm.step_with_text(&host) {
        if let Some(TextBarrier::Reveal(generation)) = vm.text().unwrap().barrier() {
            assert_eq!(vm.release_text_reveal(generation, true), Some(None));
            releases += 1;
        }
        assert_eq!(vm.text().unwrap().image_digest(), None);
    }
    assert_eq!(releases, 3);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_choice_authored_operands_mask_navigation_and_one_shot_receipt() {
    let mut b = Vec::new();
    // Slot 0 is empty but enabled, 1 is empty/disabled, 2 is substituted,
    // 3 is invalid signed index/disabled. Source pushes selected index only.
    emit_imm(&mut b, 1, 7);
    emit_op(&mut b, 0x2a);
    emit_imm(&mut b, 1, 1);
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x28);
    for i in [0, 99, 2, -1] {
        emit_imm(&mut b, 1, i);
    }
    emit_op(&mut b, 0x78);
    emit_op(&mut b, 0x2a);
    emit_op(&mut b, 0x2b);
    emit_op(&mut b, 0x0f);
    let raw = script_image(
        &[function(b"Main", &b, &[])],
        &[string_record(b"chosen"), string_record(b"$s1")],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(20), 10);
    let choice = vm.choice_wait().unwrap();
    assert_eq!(
        (choice.epoch, choice.script_id, choice.site),
        (1, 1000, vm.snapshot().pc - 2)
    );
    assert_eq!(choice.operands, [0, 99, 2, -1]);
    assert_eq!(choice.labels, ["", "", "chosen", ""]);
    assert_eq!(choice.enabled_mask(), 0b0101);
    assert_eq!(choice.next_choice(0, 1), 2);
    assert_eq!(choice.next_choice(2, -1), 0);
    assert_eq!(choice.next_choice(2, 1), 2);
    assert_eq!(choice.next_choice(0, -1), 0);
    assert_eq!(choice.next_choice(0, 3), 0);
    assert!(!vm.step());
    assert!(!vm.consume_choice(0, 2));
    assert!(!vm.consume_choice(1, 1));
    assert!(!vm.consume_choice(1, -1));
    assert!(!vm.consume_choice(1, 4));
    assert!(vm.consume_choice(1, 2));
    assert!(!vm.consume_choice(1, 0));
    assert_eq!(vm.snapshot().stack, &[2]);
    assert_eq!(vm.snapshot().ret_reg, 7);
    assert_eq!(vm.run_steps(5), 3);
    assert_eq!(vm.snapshot().ret_reg, 2);
    assert_eq!(vm.snapshot().stack, &[2]);
}

#[test]
fn sr01_choice_underflow_full_stack_and_reset_epoch_remain_distinct() {
    let raw = script_image(
        &[function(b"Main", &[0x78, 0, 0x78, 0, 0x0f, 0], &[])],
        &[],
        &[],
        &[],
    );
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert!(vm.step());
    assert_eq!(vm.choice_wait().unwrap().operands, [0; 4]);
    assert_eq!(vm.choice_wait().unwrap().enabled_mask(), 1);
    assert!(vm.consume_choice(1, 0));
    assert!(vm.step());
    assert_eq!(vm.choice_wait().unwrap().epoch, 2);
    vm.reset(0);
    assert!(vm.choice_wait().is_none());
    assert!(vm.step());
    assert_eq!(vm.choice_wait().unwrap().epoch, 3);
    assert!(!vm.consume_choice(2, 0));
    assert!(vm.consume_choice(3, 0));

    let mut body = Vec::new();
    for i in 0..256 {
        emit_imm(&mut body, 1, i);
    }
    emit_op(&mut body, 0x78);
    emit_op(&mut body, 0x0f);
    let raw = script_image(&[function(b"Main", &body, &[])], &[], &[], &[]);
    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(300), 257);
    assert_eq!(vm.choice_wait().unwrap().operands, [252, 253, 254, 255]);
    assert_eq!(vm.snapshot().stack.len(), 252);
    assert!(vm.consume_choice(1, 0));
    assert_eq!(vm.snapshot().stack.len(), 253);
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_hosted_timer_requires_negative_unlock_and_separate_resume_delivery() {
    use vm::timer::{TimerAdvance as A, TimerMode, TimerPhase as P};
    let mut b = Vec::new();
    emit_imm(&mut b, 1, 1000);
    emit_op(&mut b, 0x48);
    emit_imm(&mut b, 1, 321);
    emit_op(&mut b, 0x48);
    emit_op(&mut b, 0x0f);
    let raw = script_image(&[function(b"Main", &b, &[])], &[], &[], &[]);
    let cal = Calendar::new(date(11, 1, 23, 59), 59000, None).unwrap();
    let mut vm = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), cal);
    assert!(vm.set_timer_mode(TimerMode::Hosted));
    assert_eq!(vm.run_steps(20), 2);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(11, 2, 0, 0), 0, None)
    );
    let timer = vm.timer_snapshot();
    assert_eq!(
        (
            timer.generation,
            timer.phase,
            timer.remaining_ms,
            timer.pause_ticks
        ),
        (1, P::Hosted, 1000, 30)
    );
    assert!(!vm.set_timer_mode(TimerMode::Analysis));
    assert!(!vm.step());
    assert_eq!(vm.advance_timer(1, 0.999, false), A::Waiting);
    assert_eq!(vm.timer_snapshot().remaining_ms, 1);
    assert_eq!(vm.advance_timer(1, 0.001, false), A::Waiting);
    assert_eq!(vm.timer_snapshot().pause_ticks, 0);
    assert_eq!(vm.timer_snapshot().remaining_ms, 0);
    assert!(!vm.step());
    assert_eq!(vm.advance_timer(1, 1.0 / 30.0, false), A::Released);
    assert_eq!(vm.timer_snapshot().phase, P::Released);
    assert!(!vm.step());
    assert_eq!(vm.advance_timer(1, 0.0, true), A::NoTick);
    assert_eq!(vm.advance_timer(1, 1.0 / 30.0, false), A::Resume);
    assert_eq!(vm.run_steps(20), 2);
    let next = vm.timer_snapshot();
    assert_eq!(
        (
            next.generation,
            next.phase,
            next.remaining_ms,
            next.pause_ticks
        ),
        (2, P::Hosted, 321, 9)
    );
    assert_eq!(vm.advance_timer(1, 100.0, true), A::Rejected);
    assert_eq!(vm.advance_timer(2, f64::NAN, false), A::Rejected);
    assert_eq!(vm.advance_timer(2, -1.0, false), A::Rejected);
    assert_eq!(vm.timer_snapshot(), next);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(11, 2, 0, 0), 321, None)
    );
    assert_eq!(vm.advance_timer(2, 0.0, true), A::NoTick);
    assert_eq!(vm.advance_timer(2, 1.0 / 30.0, true), A::Released);
    assert!(!vm.step());
    assert_eq!(vm.advance_timer(2, 1.0 / 30.0, false), A::Resume);
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_timer_analysis_signed_charge_underflow_and_reset_generation() {
    use vm::timer::{TimerAdvance as A, TimerMode, TimerPhase as P};
    let mut b = Vec::new();
    emit_imm(&mut b, 1, -100);
    emit_op(&mut b, 0x48);
    emit_imm(&mut b, 1, 20);
    emit_op(&mut b, 0x48);
    emit_op(&mut b, 0x48); // underflow zero
    emit_op(&mut b, 0x0f);
    let raw = script_image(&[function(b"Main", &b, &[])], &[], &[], &[]);
    let cal = Calendar::new(date(11, 1, 0, 1), 0, None).unwrap();
    let mut vm = Vm::with_calendar(ScriptImage::parse(&raw).unwrap(), cal.clone());
    assert_eq!(vm.run_steps(20), 4);
    assert_eq!(
        vm.calendar().unwrap().snapshot(),
        (date(11, 1, 0, 0), 59920, None)
    );
    assert_eq!(vm.timer_snapshot().phase, P::Analysis);
    assert_eq!(vm.advance_timer(2, 1.0, false), A::Rejected);
    assert!(vm.tick_wait_ms(2, -5));
    assert_eq!(vm.timer_snapshot().remaining_ms, 25);
    assert!(vm.tick_wait_ms(2, 25));
    assert_eq!(vm.run_steps(20), 2);
    assert_eq!(vm.timer_snapshot().generation, 3);
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
    vm.reset(0);
    assert!(vm.set_timer_mode(TimerMode::Hosted));
    assert_eq!(vm.run_steps(10), 2);
    assert_eq!(
        (
            vm.timer_snapshot().generation,
            vm.timer_snapshot().pause_ticks,
            vm.timer_snapshot().remaining_ms
        ),
        (4, 1, 0)
    );
    assert!(!vm.tick_wait_ms(4, 100));
    assert_eq!(vm.advance_timer(3, 1.0, true), A::Rejected);

    let mut vm = Vm::new(ScriptImage::parse(&raw).unwrap());
    assert_eq!(vm.run_steps(20), 1);
    assert_eq!(vm.snapshot().stop, Some(Stop::CalendarNotBound));
    assert_eq!(vm.snapshot().stack, &[-100]);
}

#[test]
fn sr01_text_visibility_novel_motion_uses_nonzero_delivery_not_batch_ticks() {
    use text::{PresentationAdvance as A, PresentationPhase as P, TextSession};
    let mut b = Vec::new();
    emit_op(&mut b, 0x43);
    emit_op(&mut b, 0x43);
    emit_op(&mut b, 0x44);
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x46);
    emit_op(&mut b, 0x43);
    emit_op(&mut b, 0x44);
    emit_op(&mut b, 0x0f);
    let raw = script_image(&[function(b"Main", &b, &[])], &[], &[], &[]);
    let cal = Calendar::new(date(1, 1, 0, 0), 0, None).unwrap();
    // Logical hosted mode only; no read ledger operations in this fixture.
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        cal,
        TextSession::new(
            Some([
                45, 201, 73, 20, 196, 237, 68, 37, 114, 206, 89, 164, 230, 174, 145, 248, 61, 13,
                209, 98, 216, 17, 8, 145, 97, 234, 45, 140, 148, 51, 224, 222,
            ]),
            false,
            false,
        ),
    );
    assert!(vm.step());
    let p = vm.text().unwrap().presentation_snapshot().unwrap();
    assert_eq!((p.generation, p.phase), (1, P::VisibilityYield));
    assert!(vm.text().unwrap().visible());
    assert!(!vm.step());
    assert!(!vm.consume_visibility_yield(0));
    assert!(vm.consume_visibility_yield(1));
    assert!(vm.step()); // redundant show
    assert!(vm.text().unwrap().barrier().is_none());
    assert!(vm.step()); // hide
    assert!(vm.consume_visibility_yield(2));
    assert!(vm.step());
    assert!(vm.step()); // hidden mode switch
    assert!(vm.text().unwrap().novel_mode());
    let p = vm.text().unwrap().presentation_snapshot().unwrap();
    assert_eq!((p.generation, p.phase), (3, P::Released));
    assert_eq!(vm.advance_text_presentation(3, 0.0, false), A::NoTick);
    assert_eq!(
        vm.advance_text_presentation(3, 1.0 / 30.0, false),
        A::Resume
    );
    assert!(vm.step());
    let p = vm.text().unwrap().presentation_snapshot().unwrap();
    assert_eq!((p.generation, p.phase, p.ticks), (4, P::NovelIn, 5));
    assert_eq!(vm.advance_text_presentation(4, 0.0, true), A::NoTick);
    for expected in (0..5).rev() {
        assert_eq!(vm.advance_text_presentation(4, 1.0, false), A::Waiting);
        assert_eq!(
            vm.text().unwrap().presentation_snapshot().unwrap().ticks,
            expected
        );
    }
    assert!(!vm.step());
    assert_eq!(
        vm.advance_text_presentation(4, 1.0 / 30.0, false),
        A::Released { cut: false }
    );
    assert!(!vm.step());
    assert_eq!(
        vm.advance_text_presentation(4, 1.0 / 30.0, false),
        A::Resume
    );
    assert!(vm.step());
    let p = vm.text().unwrap().presentation_snapshot().unwrap();
    assert_eq!((p.generation, p.phase, p.ticks), (5, P::NovelOut, 5));
    assert_eq!(vm.advance_text_presentation(4, 1.0, true), A::Rejected);
    assert_eq!(
        vm.advance_text_presentation(5, 1.0 / 30.0, true),
        A::Released { cut: true }
    );
    assert_eq!(
        vm.advance_text_presentation(5, 1.0 / 30.0, false),
        A::Resume
    );
    assert!(vm.step());
    assert_eq!(vm.snapshot().stop, Some(Stop::Halt));
}

#[test]
fn sr01_text_mode_confirm_override_and_separate_release_delivery() {
    use text::{PresentationAdvance as A, PresentationPhase as P, TextSession};
    let mut b = Vec::new();
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x4a);
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x46);
    emit_imm(&mut b, 1, 0);
    emit_op(&mut b, 0x4a);
    emit_imm(&mut b, 1, 0);
    emit_op(&mut b, 0x46);
    emit_op(&mut b, 0x0f);
    let raw = script_image(&[function(b"Main", &b, &[])], &[], &[], &[]);
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        TextSession::new(
            Some([
                176, 179, 118, 115, 22, 204, 157, 15, 225, 102, 57, 25, 154, 54, 21, 75, 7, 182,
                141, 204, 28, 164, 194, 217, 207, 126, 193, 46, 229, 211, 147, 240,
            ]),
            false,
            true,
        ),
    );
    assert_eq!(vm.run_steps(20), 4);
    assert!(vm.text().unwrap().novel_mode());
    assert!(vm.request_text_mode_confirm(1));
    assert_eq!(vm.advance_text_presentation(1, 1.0, false), A::Waiting);
    assert_eq!(vm.text().unwrap().presentation_snapshot().unwrap().ticks, 4);
    assert!(
        vm.text()
            .unwrap()
            .presentation_snapshot()
            .unwrap()
            .mode_switch_confirm
    );
    for _ in 0..4 {
        assert_eq!(vm.advance_text_presentation(1, 1.0, false), A::Waiting);
    }
    assert_eq!(
        vm.advance_text_presentation(1, 1.0, false),
        A::Released { cut: false }
    );
    assert!(!vm.request_text_mode_confirm(1));
    assert_eq!(
        vm.text().unwrap().presentation_snapshot().unwrap().phase,
        P::ModeSwitchReleased
    );
    assert!(!vm.step());
    assert_eq!(vm.advance_text_presentation(1, 0.0, false), A::NoTick);
    assert_eq!(
        vm.advance_text_presentation(1, 1.0 / 30.0, false),
        A::Resume
    );
    assert_eq!(vm.run_steps(20), 4);
    assert!(!vm.text().unwrap().novel_mode());
    assert!(vm.request_text_mode_confirm(2));
    assert_eq!(vm.advance_text_presentation(2, 0.0, true), A::NoTick);
    assert_eq!(
        vm.advance_text_presentation(2, 1.0 / 30.0, false),
        A::Released { cut: true }
    );
    assert_eq!(vm.text().unwrap().presentation_snapshot().unwrap().ticks, 0);
    assert_eq!(
        vm.advance_text_presentation(2, 1.0 / 30.0, false),
        A::Resume
    );
    assert!(vm.step());
}

#[test]
fn sr01_text_position_exact_cp932_cells_rows_and_invalid_coordinates() {
    use text::{ReadKey, TextBarrier, TextHost, TextSession};
    struct Host;
    impl TextHost for Host {
        fn resolve_display(&self, image: &ScriptImage<'_>, index: usize, _: &[u8]) -> String {
            image.decoded_string(index as i64).unwrap().into()
        }
        fn has_read(&self, _: &ReadKey) -> bool {
            false
        }
    }
    let mut b = Vec::new();
    emit_imm(&mut b, 1, 1);
    emit_op(&mut b, 0x40);
    for (x, y) in [(2, 0), (3, 2), (26, 1), (1, 1)] {
        emit_imm(&mut b, 1, x);
        emit_imm(&mut b, 1, y);
        emit_op(&mut b, 0x47);
    }
    emit_op(&mut b, 0x0f);
    let raw = script_image(
        &[function(b"Main", &b, &[])],
        &[string_record(&[b'A', 0xa1, 0x81, 0x40, b'B'])],
        &[],
        &[],
    );
    let mut vm = Vm::with_text(
        ScriptImage::parse(&raw).unwrap(),
        Calendar::new(date(1, 1, 0, 0), 0, None).unwrap(),
        TextSession::new(None, false, true),
    );
    assert!(vm.step());
    assert!(vm.step_with_text(&Host));
    assert!(matches!(
        vm.text().unwrap().barrier(),
        Some(TextBarrier::Reveal(1))
    ));
    assert_eq!(vm.release_text_reveal(1, true), Some(None));
    assert_eq!(vm.run_steps(3), 3); // same row, 2*x=4 < used5, clear
    assert_eq!(vm.text().unwrap().message(), "　　");
    assert_eq!(vm.run_steps(3), 3);
    assert_eq!(vm.text().unwrap().message(), "　　\n\n　　　");
    assert_eq!(vm.run_steps(3), 3); // invalid x
    assert_eq!(vm.text().unwrap().message(), "　　\n\n　　　");
    assert_eq!(vm.run_steps(3), 3); // backward row clears all
    assert_eq!(vm.text().unwrap().message(), "\n　");
}
