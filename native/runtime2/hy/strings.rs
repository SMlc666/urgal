//! Authored CP932 string decoding and canonical one-pass SR01 substitutions.
use std::collections::BTreeMap;

const TABLE: &[u8; 22560] = include_bytes!("../../../assets/codepages/cp932.tbl");
const MAX_INTERPOLATED_CHARS: usize = 262144;

pub(super) fn decode(raw: &[u8]) -> String {
    // Match UrgalCp932Decoder's same tracked mapping, including its
    // fallback to the original byte-wise string if any sequence is invalid.
    let mut output = String::with_capacity(raw.len());
    let mut offset = 0;
    while offset < raw.len() {
        let first = raw[offset];
        let single = match first {
            0..=0x7f => Some(u32::from(first)),
            0xa1..=0xdf => Some(0xff61 + u32::from(first - 0xa1)),
            0x80 => Some(0x80),
            0xa0 => Some(0xf8f0),
            0xfd..=0xff => Some(0xf8f1 + u32::from(first - 0xfd)),
            _ => None,
        };
        if let Some(cp) = single {
            output.push(char::from_u32(cp).expect("single CP932 mapping"));
            offset += 1;
            continue;
        }
        let pair = raw.get(offset + 1).and_then(|&trail| {
            let lead = match first {
                0x81..=0x9f => usize::from(first - 0x81),
                0xe0..=0xfc => 31 + usize::from(first - 0xe0),
                _ => return None,
            };
            let trail = match trail {
                0x40..=0x7e => usize::from(trail - 0x40),
                0x80..=0xfc => 63 + usize::from(trail - 0x80),
                _ => return None,
            };
            let index = 2 * (lead * 188 + trail);
            let cp = u16::from_le_bytes([TABLE[index], TABLE[index + 1]]);
            (cp != 0).then(|| char::from_u32(u32::from(cp))).flatten()
        });
        if let Some(ch) = pair {
            output.push(ch);
            offset += 2;
        } else {
            return raw.iter().map(|&b| char::from(b)).collect();
        }
    }
    output
}

pub(crate) fn interpolate(input: &str, vars: &BTreeMap<i64, String>) -> String {
    if vars.is_empty() || !input.contains("$s") {
        return input.to_owned();
    }
    // Source indices and allocation cap are Unicode scalar counts, not UTF8
    // byte positions. Scan the original template only, never replacement text.
    let chars: Vec<char> = input.chars().collect();
    let mut out = String::new();
    let mut copied = 0;
    let mut scheduled = 0;
    let mut cursor = 0;
    while cursor + 1 < chars.len() {
        if chars[cursor] != '$' || chars[cursor + 1] != 's' {
            cursor += 1;
            continue;
        }
        let start = cursor;
        let key_start = start + 2;
        cursor = key_start;
        if chars.get(cursor) == Some(&'-') {
            cursor += 1;
        }
        let digit_start = cursor;
        while chars.get(cursor).is_some_and(char::is_ascii_digit) {
            cursor += 1;
        }
        if cursor > digit_start && cursor - key_start <= 20 {
            let key: String = chars[key_start..cursor].iter().collect();
            if let Ok(index) = key.parse::<i64>()
                && index.to_string() == key
                && let Some(value) = vars.get(&index)
            {
                scheduled += start - copied + value.chars().count();
                if scheduled > MAX_INTERPOLATED_CHARS {
                    return input.to_owned();
                }
                out.extend(chars[copied..start].iter());
                out.push_str(value);
                copied = cursor;
            }
        }
    }
    if copied == 0 {
        return input.to_owned();
    }
    out.extend(chars[copied..].iter());
    out
}
