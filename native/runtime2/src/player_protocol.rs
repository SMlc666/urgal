//! Bounded, generated-only desktop player process control grammar.
use std::io::BufRead;

const MAX_CONTROL_LINE: u64 = 128;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Control {
    Close(u64),
    Eof,
    Invalid,
    InputError,
}

pub(crate) fn session_id(value: &str) -> Option<u64> {
    if value.is_empty()
        || value.starts_with('0')
        || !value.bytes().all(|byte| byte.is_ascii_digit())
    {
        return None;
    }
    value.parse::<u64>().ok()
}

pub(crate) fn read_control(reader: impl BufRead) -> Control {
    // Exactly one terminal request. Never allocate more than 129 input bytes.
    // Empty EOF closes; truncated, malformed or overlong lines do not.
    let mut line = Vec::with_capacity((MAX_CONTROL_LINE + 1) as usize);
    match reader
        .take(MAX_CONTROL_LINE + 1)
        .read_until(b'\n', &mut line)
    {
        Ok(0) => Control::Eof,
        Ok(n) if n as u64 <= MAX_CONTROL_LINE => {
            let Some(raw) = line
                .strip_suffix(b"\n")
                .and_then(|s| s.strip_prefix(b"URGAL/1 CLOSE "))
            else {
                return Control::Invalid;
            };
            std::str::from_utf8(raw)
                .ok()
                .and_then(session_id)
                .map(Control::Close)
                .unwrap_or(Control::Invalid)
        }
        Ok(_) => Control::Invalid,
        Err(_) => Control::InputError,
    }
}

pub(crate) fn accepts_close(id: u64, control: Control) -> bool {
    id != 0
        && (matches!(control, Control::Eof)
            || matches!(control, Control::Close(received) if received == id))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn positive_canonical_ids_and_matching_close_or_eof() {
        assert_eq!(session_id("1"), Some(1));
        assert_eq!(session_id("18446744073709551615"), Some(u64::MAX));
        for invalid in [
            "",
            "0",
            "01",
            "+1",
            "-1",
            "18446744073709551616",
            "1 ",
            "１",
        ] {
            assert_eq!(session_id(invalid), None);
        }
        assert_eq!(read_control(&b"URGAL/1 CLOSE 42\n"[..]), Control::Close(42));
        assert_eq!(read_control(&b""[..]), Control::Eof);
        assert!(accepts_close(42, Control::Close(42)));
        assert!(accepts_close(42, Control::Eof));
        assert!(!accepts_close(42, Control::Close(41)));
        assert!(!accepts_close(0, Control::Eof));
        assert!(!accepts_close(0, Control::Close(0)));
    }

    #[test]
    fn malformed_overlap_partial_and_long_input_are_refused() {
        for raw in [
            "URGAL/1 START 42\n",
            "URGAL/1 CLOSE 0\n",
            "URGAL/1 CLOSE 042\n",
            "URGAL/1 CLOSE 42",
            "URGAL/1 CLOSE 42 \n",
            "URGAL/1 CLOSE 42\r\n",
            "URGAL/1 CLOSE 18446744073709551616\n",
            "URGAL/1 CLOSE 42 CLOSE 42\n",
            "STOP 42\n",
            "URGAL/2 CLOSE 42\n",
        ] {
            assert_eq!(read_control(raw.as_bytes()), Control::Invalid);
        }
        assert_eq!(read_control(&[0xff, b'\n'][..]), Control::Invalid);
        let overlong = [b'x'; 1024];
        let mut reader = std::io::Cursor::new(overlong);
        assert_eq!(read_control(&mut reader), Control::Invalid);
        assert_eq!(reader.position(), MAX_CONTROL_LINE + 1);
        assert!(!accepts_close(42, Control::Invalid));
        assert!(!accepts_close(42, Control::InputError));
    }
}
