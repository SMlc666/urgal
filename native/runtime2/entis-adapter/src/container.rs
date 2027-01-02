//! Read-only CSX code-container admission. Source: csx_index.gd::inspect /
//! _read_functions and csx_vm.gd::load_csx / _decode_conststr_section.
//! Separate pure storage initialization is admitted by admit_program; no execution.

use crate::image::{ImageError, MAX_IMAGE_SIZE, ValidatedImage, validate_image};
use crate::storage::{InitError, ParseError, Storage, StorageDescriptors};
use std::ops::Range;

const HEADER: usize = 64;
const MAX_FILE: usize = 512 * 1024 * 1024;
const MAX_FUNCTIONS: u32 = 100_000;
const MAX_STRING_UNITS: u32 = 65_536;
const MAX_CONSTSTR_ENTRIES: u32 = 1_000_000;
const MAX_CONSTSTR_BYTES: usize = 67_108_864;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ContainerError {
    HeaderIncomplete,
    FileTooLarge,
    Magic,
    Identity,
    Marker,
    DeclaredLength,
    SectionHeader,
    SectionReserved,
    SectionRange(String),
    DuplicateFunction,
    MissingFunction,
    AddressTableIncomplete,
    AddressCount,
    MissingFunctionCount,
    FunctionCount,
    FunctionIncomplete,
    FunctionReferenceIncomplete,
    FunctionNameLength,
    FunctionNameEmpty,
    /// Godot may preserve malformed surrogate values that cannot be represented
    /// as Rust String. Do not guess replacement behavior.
    OutsideQualifiedUtf16,
    MissingImage,
    ImageLength,
    ConststrLength,
    ConststrCount,
    ConststrEntryLength(u32),
    ConststrEntryTooLong(u32),
    ConststrEntryData(u32),
    ConststrEntryDwords(u32),
    ConststrTail,
    Image(ImageError),
    FunctionBoundary {
        name: String,
        address: u32,
    },
    PrologueBoundary(u32),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Section {
    name: String,
    range: Range<usize>,
}

impl Section {
    pub fn name(&self) -> &str {
        &self.name
    }
    pub fn range(&self) -> Range<usize> {
        self.range.clone()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Function {
    pub name: String,
    pub address: u32,
}

/// This type proves only the container's code admission lane, never the
/// global/data store or executable VM. It retains the borrowed source.
#[derive(Debug)]
pub struct CodeAdmission<'a> {
    source: &'a [u8],
    sections: Vec<Section>,
    declared: usize,
    image: ValidatedImage<'a>,
    constants: Vec<String>,
    functions: Vec<Function>,
    prologues: Vec<u32>,
    epilogues_unvalidated: Vec<u32>,
}

impl<'a> CodeAdmission<'a> {
    pub fn sections(&self) -> &[Section] {
        &self.sections
    }
    pub fn section_bytes(&self, ordinal: usize) -> Option<&'a [u8]> {
        self.sections
            .get(ordinal)
            .map(|s| &self.source[s.range.clone()])
    }
    pub fn declared_size(&self) -> usize {
        self.declared
    }
    pub fn trailing_bytes(&self) -> usize {
        self.source.len() - HEADER - self.declared
    }
    pub fn image(&self) -> &ValidatedImage<'a> {
        &self.image
    }
    pub fn const_strings(&self) -> &[String] {
        &self.constants
    }
    /// Ordered records only: exact-name and case-folded last-write function
    /// lookup belong to the later executable VM, not this admission slice.
    pub fn functions(&self) -> &[Function] {
        &self.functions
    }
    pub fn prologues(&self) -> &[u32] {
        &self.prologues
    }
    /// The source index reads this table; load_csx does not admit it as an
    /// executable entrypoint. Never dispatch based on these raw addresses.
    pub fn epilogues_unvalidated(&self) -> &[u32] {
        &self.epilogues_unvalidated
    }
    /// Global/data contents are opaque here, including malformed objects.
    /// Pure storage admission uses the separate admit_program path.
    pub fn has_unadmitted_storage(&self) -> bool {
        self.sections
            .iter()
            .any(|s| matches!(s.name.as_str(), "global" | "data"))
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProgramError {
    Code(ContainerError),
    StorageDescriptor(ParseError),
    StorageInitialization(InitError),
}

impl From<ContainerError> for ProgramError {
    fn from(value: ContainerError) -> Self {
        Self::Code(value)
    }
}

/// Pure data initialization is admitted, but no script execution,
/// constructor side effects, host bindings or epilogue dispatch.
#[derive(Debug)]
pub struct ProgramAdmission<'a> {
    pub code: CodeAdmission<'a>,
    pub descriptors: StorageDescriptors,
    pub storage: Storage,
}

/// Code plus parsed descriptors, before any value construction or execution.
pub(crate) fn admit_descriptors(
    source: &[u8],
) -> Result<(CodeAdmission<'_>, StorageDescriptors), ProgramError> {
    let mut descriptors = StorageDescriptors::default();
    let code = admit(source, Some(&mut descriptors))?;
    Ok((code, descriptors))
}

pub fn admit_program(source: &[u8]) -> Result<ProgramAdmission<'_>, ProgramError> {
    let (code, descriptors) = admit_descriptors(source)?;
    let storage = descriptors
        .initialize(code.functions())
        .map_err(ProgramError::StorageInitialization)?;
    Ok(ProgramAdmission {
        code,
        descriptors,
        storage,
    })
}

pub fn admit_code(source: &[u8]) -> Result<CodeAdmission<'_>, ContainerError> {
    match admit(source, None) {
        Ok(code) => Ok(code),
        Err(ProgramError::Code(error)) => Err(error),
        Err(_) => unreachable!("code-only admission does not parse storage"),
    }
}

fn admit<'a>(
    source: &'a [u8],
    mut storage: Option<&mut StorageDescriptors>,
) -> Result<CodeAdmission<'a>, ProgramError> {
    use ContainerError as E;
    if source.len() < HEADER {
        return Err(E::HeaderIncomplete.into());
    }
    if source.len() > MAX_FILE {
        return Err(E::FileTooLarge.into());
    }
    if source[..8] != *b"Entis\x1a\0\0" {
        return Err(E::Magic.into());
    }
    if dword(&source[8..12]) != u32::MAX || dword(&source[12..16]) != 0 {
        return Err(E::Identity.into());
    }
    if source[16..34] != *b"Cotopha Image file" {
        return Err(E::Marker.into());
    }
    let declared = dword(&source[56..60]) as usize;
    if dword(&source[60..64]) != 0 || declared > source.len() - HEADER {
        return Err(E::DeclaredLength.into());
    }
    let mut reader = Reader::new(&source[HEADER..HEADER + declared]);
    let mut sections = Vec::new();
    let mut tables = None;
    while reader.remaining() != 0 {
        let header = reader.take(16).ok_or(E::SectionHeader)?;
        let name = section_name(&header[..8]);
        let size = dword(&header[8..12]) as usize;
        if dword(&header[12..16]) != 0 {
            return Err(E::SectionReserved.into());
        }
        let start = HEADER + reader.pos;
        let bytes = reader
            .take(size)
            .ok_or_else(|| E::SectionRange(name.clone()))?;
        if name == "function" {
            if tables.is_some() {
                return Err(E::DuplicateFunction.into());
            }
            tables = Some(function_table(bytes)?);
        } else if matches!(name.as_str(), "global" | "data")
            && let Some(storage) = storage.as_deref_mut()
        {
            storage
                .read_section(&name, bytes)
                .map_err(ProgramError::StorageDescriptor)?;
        }
        sections.push(Section {
            name,
            range: start..start + size,
        });
    }
    let Tables {
        functions,
        prologues,
        epilogues,
    } = tables.ok_or(E::MissingFunction)?;
    // Source load_csx uses the first image and conststr in section order.
    let image_section = sections
        .iter()
        .find(|s| s.name == "image")
        .ok_or(E::MissingImage)?;
    if image_section.range.is_empty() || image_section.range.len() > MAX_IMAGE_SIZE {
        return Err(E::ImageLength.into());
    }
    let constants = if let Some(section) = sections.iter().find(|s| s.name == "conststr") {
        if !(4..=MAX_CONSTSTR_BYTES).contains(&section.range.len()) {
            return Err(E::ConststrLength.into());
        }
        conststr(&source[section.range.clone()])?
    } else {
        Vec::new()
    };
    let image = validate_image(
        &source[image_section.range.clone()],
        Some(constants.len() as u32),
    )
    .map_err(E::Image)?;
    for function in &functions {
        if !image.is_instruction_boundary(i64::from(function.address)) {
            return Err(E::FunctionBoundary {
                name: function.name.clone(),
                address: function.address,
            }
            .into());
        }
    }
    for &address in &prologues {
        if !image.is_instruction_boundary(i64::from(address)) {
            return Err(E::PrologueBoundary(address).into());
        }
    }
    Ok(CodeAdmission {
        source,
        sections,
        declared,
        image,
        constants,
        functions,
        prologues,
        epilogues_unvalidated: epilogues,
    })
}

fn section_name(bytes: &[u8]) -> String {
    // Godot get_string_from_ascii() decodes Latin-1 up to NUL; strip_edges
    // strips ASCII controls/space. Preserve unknown names, not normalize case.
    bytes
        .iter()
        .copied()
        .take_while(|&b| b != 0)
        .map(char::from)
        .collect::<String>()
        .trim_matches(|c| c <= ' ')
        .to_owned()
}

fn dword(bytes: &[u8]) -> u32 {
    u32::from_le_bytes(bytes.try_into().expect("checked four-byte span"))
}

pub(crate) struct Reader<'a> {
    bytes: &'a [u8],
    pos: usize,
}
impl<'a> Reader<'a> {
    pub(crate) fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, pos: 0 }
    }
    fn remaining(&self) -> usize {
        self.bytes.len() - self.pos
    }
    pub(crate) fn take(&mut self, n: usize) -> Option<&'a [u8]> {
        if n > self.remaining() {
            return None;
        }
        let span = &self.bytes[self.pos..self.pos + n];
        self.pos += n;
        Some(span)
    }
    pub(crate) fn u32(&mut self) -> Option<u32> {
        self.take(4).map(dword)
    }
}

struct Tables {
    functions: Vec<Function>,
    prologues: Vec<u32>,
    epilogues: Vec<u32>,
}

fn addresses(r: &mut Reader<'_>) -> Result<Vec<u32>, ContainerError> {
    use ContainerError as E;
    let count = r.u32().ok_or(E::AddressTableIncomplete)?;
    if count > MAX_FUNCTIONS || count as usize > r.remaining() / 4 {
        return Err(E::AddressCount);
    }
    Ok((0..count)
        .map(|_| r.u32().expect("checked table"))
        .collect())
}

pub(crate) fn utf16(bytes: &[u8]) -> Result<String, ContainerError> {
    let (bytes, be) = if bytes.starts_with(&[0xff, 0xfe]) {
        (&bytes[2..], false)
    } else if bytes.starts_with(&[0xfe, 0xff]) {
        (&bytes[2..], true)
    } else {
        (bytes, false)
    };
    let units: Vec<u16> = bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|c| {
            if be {
                u16::from_be_bytes([c[0], c[1]])
            } else {
                u16::from_le_bytes([c[0], c[1]])
            }
        })
        .take_while(|&unit| unit != 0)
        .collect();
    String::from_utf16(&units).map_err(|_| ContainerError::OutsideQualifiedUtf16)
}

fn function_table(bytes: &[u8]) -> Result<Tables, ContainerError> {
    use ContainerError as E;
    let mut r = Reader::new(bytes);
    let prologues = addresses(&mut r)?;
    let epilogues = addresses(&mut r)?;
    let count = r.u32().ok_or(E::MissingFunctionCount)?;
    if count > MAX_FUNCTIONS {
        return Err(E::FunctionCount);
    }
    let mut functions = Vec::new();
    for _ in 0..count {
        if r.remaining() < 8 {
            return Err(E::FunctionIncomplete);
        }
        let address = r.u32().expect("checked function header");
        let units = r.u32().expect("checked function header");
        let name = if units >= 0x8000_0000 {
            let index = r.u32().ok_or(E::FunctionReferenceIncomplete)?;
            // Current source retains this placeholder literally, not a table
            // lookup. Do not invent a reference resolution rule.
            format!("[conststr #{index}]")
        } else {
            if units > MAX_STRING_UNITS {
                return Err(E::FunctionNameLength);
            }
            let text = r.take(units as usize * 2).ok_or(E::FunctionNameLength)?;
            let name = utf16(text)?;
            if units != 0 && name.is_empty() {
                return Err(E::FunctionNameEmpty);
            }
            name
        };
        functions.push(Function { name, address });
    }
    // Legacy index seeks to section end, ignoring unconsumed function tail.
    Ok(Tables {
        functions,
        prologues,
        epilogues,
    })
}

fn conststr(bytes: &[u8]) -> Result<Vec<String>, ContainerError> {
    use ContainerError as E;
    let mut r = Reader::new(bytes);
    let count = r.u32().ok_or(E::ConststrLength)?;
    if count > MAX_CONSTSTR_ENTRIES || count as usize > r.remaining() / 8 {
        return Err(E::ConststrCount);
    }
    let mut constants = Vec::with_capacity(count as usize);
    for index in 0..count {
        let units = r.u32().ok_or(E::ConststrEntryLength(index))?;
        if units > MAX_STRING_UNITS {
            return Err(E::ConststrEntryTooLong(index));
        }
        let width = units as usize * 2;
        if r.remaining() < 4 || width > r.remaining() - 4 {
            return Err(E::ConststrEntryData(index));
        }
        let value = utf16(r.take(width).expect("checked conststr span"))?;
        let count = r.u32().expect("checked dword count");
        if count as usize > r.remaining() / 4 {
            return Err(E::ConststrEntryDwords(index));
        }
        r.take(count as usize * 4).expect("checked dword array");
        constants.push(value);
    }
    if r.remaining() != 0 {
        return Err(E::ConststrTail);
    }
    Ok(constants)
}
