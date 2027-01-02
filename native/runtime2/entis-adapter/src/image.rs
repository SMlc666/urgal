//! Read-only Cotopha Image instruction validation.
//! Ported from apps/entis/godot_port/scripts/csx_bytecode.gd at fd9e1f0:
//! validate_image, _decode(index_only), scalar reads and operand layout.
//! A validated index borrows the immutable input that established its boundaries;
//! it cannot accidentally be reused against a replaced image.

pub const MAX_IMAGE_SIZE: usize = 67_108_864;
pub const MAX_IMAGE_INSTRUCTIONS: usize = 10_000_000;
const MAX_INSTRUCTIONS_PER_BATCH: usize = 10_000;
const MAX_STRING_UNITS: i32 = 65_536;
const MAX_ARGUMENTS: i32 = 4_096;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InstructionError {
    Incomplete,
    UnknownOpcode(u8),
    UnknownType(u8),
    NewMode,
    LoadMode,
    CallMode,
    CallArgumentCount,
    EnterArgumentCount,
    ConstStringIndex,
    StringMarker,
    StringTooLong,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImageError {
    EmptyOrOversized,
    TooManyInstructions,
    Instruction {
        address: u32,
        kind: InstructionError,
    },
    InvalidBranch(i64),
    ConstStringOutOfRange {
        index: u32,
        count: u32,
    },
}

#[derive(Debug)]
pub struct ValidatedImage<'a> {
    bytes: &'a [u8],
    starts: Vec<u32>,
    const_refs: Vec<u32>,
}

impl<'a> ValidatedImage<'a> {
    pub fn bytes(&self) -> &'a [u8] {
        self.bytes
    }

    pub fn instruction_starts(&self) -> &[u32] {
        &self.starts
    }

    pub fn conststr_references(&self) -> &[u32] {
        &self.const_refs
    }

    pub fn is_instruction_boundary(&self, address: i64) -> bool {
        u32::try_from(address).is_ok_and(|address| self.starts.binary_search(&address).is_ok())
    }
}

/// `None` means validate reference encoding but not table membership,
/// matching the source's negative conststr_count. No UTF-16 materialization:
/// the existing index lane validates spans, not text decoding.
pub fn validate_image(
    bytes: &[u8],
    conststr_count: Option<u32>,
) -> Result<ValidatedImage<'_>, ImageError> {
    if bytes.is_empty() || bytes.len() > MAX_IMAGE_SIZE {
        return Err(ImageError::EmptyOrOversized);
    }
    let mut parser = Parser {
        bytes,
        pos: 0,
        error: None,
        targets: Vec::new(),
        const_refs: Vec::new(),
    };
    let mut starts = Vec::new();
    while parser.pos < bytes.len() {
        // Source decodes each full 10,000-instruction batch first, then checks
        // the aggregate limit. A malformed instruction within that batch takes
        // precedence over the aggregate limit.
        let mut batch = Vec::new();
        for _ in 0..MAX_INSTRUCTIONS_PER_BATCH {
            if parser.pos == bytes.len() {
                break;
            }
            let start = parser.pos as u32;
            parser.instruction();
            if let Some(kind) = parser.error {
                return Err(ImageError::Instruction {
                    address: start,
                    kind,
                });
            }
            batch.push(start);
        }
        if batch.len() > MAX_IMAGE_INSTRUCTIONS - starts.len() {
            return Err(ImageError::TooManyInstructions);
        }
        starts.extend(batch);
    }
    // The source tests all branch targets before the conststr membership pass,
    // in encounter order. An instruction start at EOF is never valid.
    for target in parser.targets {
        if !u32::try_from(target).is_ok_and(|target| starts.binary_search(&target).is_ok()) {
            return Err(ImageError::InvalidBranch(i64::from(target)));
        }
    }
    if let Some(count) = conststr_count {
        for &index in &parser.const_refs {
            if index >= count {
                return Err(ImageError::ConstStringOutOfRange { index, count });
            }
        }
    }
    Ok(ValidatedImage {
        bytes,
        starts,
        const_refs: parser.const_refs,
    })
}

struct Parser<'a> {
    bytes: &'a [u8],
    pos: usize,
    error: Option<InstructionError>,
    targets: Vec<i32>,
    const_refs: Vec<u32>,
}

impl Parser<'_> {
    // Source scalar reads return zero without advancing on truncation; later
    // checks may overwrite the recorded error. Do not early-return from a
    // malformed instruction, except where the source does.
    fn read<const N: usize>(&mut self) -> [u8; N] {
        if N > self.bytes.len() - self.pos {
            self.error = Some(InstructionError::Incomplete);
            [0; N]
        } else {
            let mut value = [0; N];
            value.copy_from_slice(&self.bytes[self.pos..self.pos + N]);
            self.pos += N;
            value
        }
    }

    fn u8(&mut self) -> u8 {
        self.read::<1>()[0]
    }

    fn i32(&mut self) -> i32 {
        i32::from_le_bytes(self.read())
    }

    fn ty(&mut self) -> u8 {
        let ty = self.u8();
        if ty >= 7 && self.error.is_none() {
            self.error = Some(InstructionError::UnknownType(ty));
        }
        ty
    }

    fn string(&mut self) {
        let count = self.i32();
        match count {
            i32::MIN => {
                let index = self.i32();
                if index < 0 {
                    self.error = Some(InstructionError::ConstStringIndex);
                } else {
                    self.const_refs.push(index as u32);
                }
            }
            count if count < 0 => self.error = Some(InstructionError::StringMarker),
            count if count > MAX_STRING_UNITS => self.error = Some(InstructionError::StringTooLong),
            _ => {
                let width = count as usize * 2;
                if width > self.bytes.len() - self.pos {
                    self.error = Some(InstructionError::Incomplete);
                } else {
                    self.pos += width;
                }
            }
        }
    }

    fn class(&mut self, ty: u8) {
        if ty == 0 {
            self.string();
        }
    }

    fn immediate(&mut self) {
        let ty = self.ty();
        match ty {
            4 => {
                self.read::<4>();
            }
            5 => {
                self.read::<8>();
            }
            6 => self.string(),
            _ => self.class(ty),
        }
    }

    fn relative_target(&mut self) {
        let relative = self.i32();
        // The source appends the computed target to PackedInt32Array.
        // Overflow wraps to a negative target and still fails admission.
        self.targets
            .push((self.pos as i64 + i64::from(relative)) as i32);
    }

    fn instruction(&mut self) {
        let op = self.u8();
        match op {
            0 => {
                let mode = self.u8();
                let ty = self.ty();
                if mode > 2 {
                    self.error = Some(InstructionError::NewMode);
                }
                self.class(ty);
                self.string();
            }
            1 | 5 | 11 => {}
            2 => {
                if self.u8() > 4 {
                    self.error = Some(InstructionError::LoadMode);
                }
                self.immediate();
            }
            3 | 9 | 12 | 13 | 14 => {
                self.u8();
            }
            4 => {
                self.string();
                let count = self.i32();
                if count == -1 {
                    self.u8(); // exception marker, unchanged unconstrained
                    self.relative_target();
                } else if !(0..=MAX_ARGUMENTS).contains(&count) {
                    self.error = Some(InstructionError::EnterArgumentCount);
                } else {
                    for _ in 0..count {
                        let ty = self.ty();
                        self.class(ty);
                        self.string();
                        if self.error.is_some() {
                            break;
                        }
                    }
                }
            }
            6 => self.relative_target(),
            7 => {
                self.u8();
                self.relative_target();
            }
            8 => {
                let mode = self.u8();
                let argc = self.i32();
                if mode > 5 {
                    self.error = Some(InstructionError::CallMode);
                }
                if !(0..=MAX_ARGUMENTS).contains(&argc) {
                    self.error = Some(InstructionError::CallArgumentCount);
                }
                self.string();
                if mode == 0 {
                    self.read::<2>(); // throw marker
                }
            }
            10 => self.immediate(),
            _ => self.error = Some(InstructionError::UnknownOpcode(op)),
        }
    }
}
