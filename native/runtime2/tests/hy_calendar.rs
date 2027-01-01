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
