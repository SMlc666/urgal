//! SR01 script image validation and raw instruction admission.
//! Keeps source bytes for exact image digest ownership and decoded tables for lookup.
#![forbid(unsafe_code)]

use super::text::AuthoredTextTable;

#[path = "strings.rs"]
pub(super) mod strings;

const HEADER_BYTES: usize = 52;
const FUNCTION_HEADER_BYTES: usize = 12;
const MAX_SCRIPT_BYTES: usize = 32 * 1024 * 1024;
const MAX_FUNCTIONS: usize = 65536;
const MAX_STRINGS: usize = 65536;

#[derive(Debug, PartialEq, Eq)]
pub struct Function<'a> {
    pub raw_name: &'a [u8],
    pub header_pc: usize,
    pub entry_pc: usize,
    pub end_pc: usize,
    pub code_len: usize,
}

pub struct ScriptImage<'a> {
    bytes: &'a [u8],
    id: u32,
    checksum: u32,
    code: &'a [u8],
    functions: Vec<Function<'a>>,
    raw_strings: Vec<&'a [u8]>,
    decoded_strings: Vec<String>,
    decoded_names: Vec<String>,
    authored_text: AuthoredTextTable,
}

fn le_u16(data: &[u8], at: usize) -> Option<u16> {
    Some(u16::from_le_bytes(
        data.get(at..at.checked_add(2)?)?.try_into().ok()?,
    ))
}

fn le_u32(data: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_le_bytes(
        data.get(at..at.checked_add(4)?)?.try_into().ok()?,
    ))
}

fn first_nul(raw: &[u8]) -> &[u8] {
    &raw[..raw.iter().position(|&b| b == 0).unwrap_or(raw.len())]
}

impl<'a> ScriptImage<'a> {
    /// sr01_vm.gd parse_script_image: reject malformed image before exposing
    /// any table. No execution state receives a partially parsed image.
    pub fn parse(data: &'a [u8]) -> Option<Self> {
        if !(HEADER_BYTES..=MAX_SCRIPT_BYTES).contains(&data.len()) || data.get(..4)? != b"SR01" {
            return None;
        }
        let code_off = le_u32(data, 28)? as usize;
        let code_size = le_u32(data, 32)? as usize;
        let func_cnt = le_u32(data, 36)? as usize;
        let str_off = le_u32(data, 40)? as usize;
        let str_size = le_u32(data, 44)? as usize;
        let str_cnt = le_u32(data, 48)? as usize;
        let code_end = code_off.checked_add(code_size)?;
        if code_off < HEADER_BYTES
            || code_end > data.len()
            || !(1..=MAX_FUNCTIONS).contains(&func_cnt)
            || func_cnt > code_size / FUNCTION_HEADER_BYTES
        {
            return None;
        }
        if str_cnt > MAX_STRINGS || str_cnt > str_size / 2 {
            return None;
        }
        let str_end = str_off.checked_add(str_size)?;
        if str_size > 0
            && (str_off < HEADER_BYTES
                || str_end > data.len()
                || (str_off < code_end && code_off < str_end))
        {
            return None;
        }

        let mut functions = Vec::with_capacity(func_cnt);
        let mut pos = code_off;
        for _ in 0..func_cnt {
            if pos > code_end - FUNCTION_HEADER_BYTES {
                return None;
            }
            let total = le_u32(data, pos)? as usize;
            let name_len = usize::from(le_u16(data, pos + 4)?);
            let code_len = le_u32(data, pos + 8)? as usize;
            if total < FUNCTION_HEADER_BYTES
                || total > code_end - pos
                || name_len > total - FUNCTION_HEADER_BYTES
                || code_len > total - FUNCTION_HEADER_BYTES - name_len
            {
                return None;
            }
            let body = pos + FUNCTION_HEADER_BYTES + name_len;
            functions.push(Function {
                raw_name: first_nul(&data[pos + FUNCTION_HEADER_BYTES..body]),
                header_pc: pos - code_off,
                entry_pc: body - code_off,
                end_pc: pos - code_off + total,
                code_len,
            });
            pos += total;
        }
        if functions[0].code_len < 2 {
            return None;
        }

        let mut raw_strings = Vec::with_capacity(str_cnt + 1);
        // Native index zero is the reserved empty string.
        raw_strings.push(&data[..0]);
        pos = str_off;
        for _ in 0..str_cnt {
            if pos > str_end - 2 {
                return None;
            }
            let len = usize::from(le_u16(data, pos)?);
            if len < 2 || len > str_end - pos {
                return None;
            }
            raw_strings.push(first_nul(&data[pos + 2..pos + len]));
            pos += len;
        }
        // Existing validated-table accounting uses these exact CP932 bytes,
        // independent of the decoded or translated display string.
        let authored_text = AuthoredTextTable::from_raw(&raw_strings[1..]);
        // Decode once only after entire image admission, like the predecessor.
        let decoded_strings = raw_strings.iter().map(|raw| strings::decode(raw)).collect();
        let decoded_names = functions
            .iter()
            .map(|f| strings::decode(f.raw_name))
            .collect();
        Some(Self {
            bytes: data,
            id: le_u32(data, 8)?,
            checksum: le_u32(data, 12)?,
            code: &data[code_off..code_end],
            functions,
            raw_strings,
            decoded_strings,
            decoded_names,
            authored_text,
        })
    }

    /// Exact admitted source, including bytes outside the tables. The eventual
    /// caller owns the existing SHA-256 image identity; do not derive it from
    /// a reconstructed decoded table or the SR01 header checksum.
    pub fn image_bytes(&self) -> &'a [u8] {
        self.bytes
    }

    pub fn id(&self) -> u32 {
        self.id
    }

    pub fn checksum(&self) -> u32 {
        self.checksum
    }

    pub fn code(&self) -> &'a [u8] {
        self.code
    }

    pub fn functions(&self) -> &[Function<'a>] {
        &self.functions
    }

    /// Raw signed index admission is distinct from the 16-bit read ledger.
    /// The VM decodes/interpolates authored strings; the display host may patch templates.
    pub fn raw_string(&self, operand: i64) -> Option<&'a [u8]> {
        self.raw_strings
            .get(usize::try_from(operand).ok()?)
            .copied()
    }

    pub fn decoded_string(&self, operand: i64) -> Option<&str> {
        self.decoded_strings
            .get(usize::try_from(operand).ok()?)
            .map(String::as_str)
    }

    pub fn decoded_function_name(&self, index: usize) -> Option<&str> {
        self.decoded_names.get(index).map(String::as_str)
    }

    pub fn text_table(&self) -> &AuthoredTextTable {
        &self.authored_text
    }

    /// sr01_vm.gd _instruction_end: code_len bounds executable bytes; record
    /// padding, names and headers are not executable. No alignment rule is
    /// invented: the source permits any byte PC with two bytes in the body.
    pub fn instruction_end(&self, at: i64) -> Option<usize> {
        let at = usize::try_from(at).ok()?;
        if at > self.code.len().checked_sub(2)? {
            return None;
        }
        let before = self.functions.partition_point(|f| f.entry_pc <= at);
        let function = self.functions.get(before.checked_sub(1)?)?;
        let end = (function.entry_pc + function.code_len).min(self.code.len());
        (at <= end.checked_sub(2)?).then_some(end)
    }

    /// Decode the instruction header exactly as step() admits it, preserving
    /// the raw signed immediate. Unsupported opcodes remain raw values;
    /// no claim about their interpretation or execution is made here.
    pub fn instruction(&self, at: i64) -> Result<Instruction, DecodeError> {
        let end = self.instruction_end(at).ok_or(DecodeError::InvalidPc)?;
        let at = usize::try_from(at).map_err(|_| DecodeError::InvalidPc)?;
        let opcode = le_u16(self.code, at).ok_or(DecodeError::InvalidPc)?;
        let immediate = if matches!(opcode, 0x01 | 0x03 | 0x04 | 0x05 | 0x06) {
            if end - at < 6 {
                return Err(DecodeError::TruncatedImmediate);
            }
            Some(le_u32(self.code, at + 2).ok_or(DecodeError::TruncatedImmediate)? as i32)
        } else {
            None
        };
        Ok(Instruction {
            opcode,
            immediate,
            next_pc: at + if immediate.is_some() { 6 } else { 2 },
        })
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Instruction {
    pub opcode: u16,
    pub immediate: Option<i32>,
    pub next_pc: usize,
}

#[derive(Debug, PartialEq, Eq)]
pub enum DecodeError {
    InvalidPc,
    TruncatedImmediate,
}
