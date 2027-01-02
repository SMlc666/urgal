//! Lossless SR10/URS1 system-save envelope for generated Hy profiles.
use std::{
    collections::BTreeSet,
    fs::{self, File, OpenOptions},
    io::{ErrorKind, Read, Write},
    path::{Path, PathBuf},
};

use anyhow::{Context, Result, ensure};

use crate::hy::vm::SystemFlags;

const STATE_BYTES: usize = 0x3470;
const MAX_RAW: usize = 8 * 1024 * 1024;
const MAX_COMPRESSED: usize = 0xff_ffff;
const MAX_SCRIPTS: usize = 65_536;
const MAX_INTERVALS: usize = 262_144;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Native,
    Wide,
}

const FILE: &str = "SRSys.sav";
const LOCK: &str = "SRSys.sav.lock";
const MAX_FILE: u64 = (8 + MAX_COMPRESSED) as u64;

pub struct SystemSave {
    directory: PathBuf,
    original: Option<Vec<u8>>,
    format: Format,
    raw: Vec<u8>,
    flags: SystemFlags,
}

impl SystemSave {
    pub fn load(directory: PathBuf) -> Result<Self> {
        ensure!(
            directory.is_absolute(),
            "Hy system save directory must be absolute"
        );
        let original = snapshot(&directory.join(FILE))?;
        let (format, raw) = if let Some(bytes) = &original {
            decode(bytes)?
        } else {
            let mut raw = vec![0; STATE_BYTES];
            raw[0x3459] = 1; // Default first unlocked BGM.
            raw.extend_from_slice(&8u32.to_le_bytes());
            raw.extend_from_slice(&0u32.to_le_bytes());
            (Format::Native, raw)
        };
        let flags = SystemFlags::new(u64::from_le_bytes(raw[..8].try_into()?), false);
        Ok(Self {
            directory,
            original,
            format,
            raw,
            flags,
        })
    }

    pub fn flags(&self) -> SystemFlags {
        self.flags.clone()
    }

    pub fn commit(mut self) -> Result<()> {
        let (bits, dirty) = self.flags.snapshot();
        if !dirty {
            return Ok(());
        }
        self.raw[..8].copy_from_slice(&bits.to_le_bytes());
        let bytes = encode(self.format, &self.raw)?;
        fs::create_dir_all(&self.directory)?;
        let lock = self.directory.join(LOCK);
        fs::create_dir(&lock)?;
        let candidate = lock.join(FILE);
        let target = self.directory.join(FILE);
        let result = (|| -> Result<()> {
            let mut file = OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&candidate)?;
            file.write_all(&bytes)?;
            file.sync_all()?;
            drop(file);
            ensure!(
                snapshot(&target)? == self.original,
                "Hy system save changed before commit"
            );
            fs::rename(&candidate, &target)?;
            Ok(())
        })();
        let cleanup = match fs::remove_file(candidate) {
            Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
            result => result,
        };
        let unlock = fs::remove_dir(lock);
        result?;
        cleanup?;
        unlock?;
        Ok(())
    }
}

fn snapshot(path: &Path) -> Result<Option<Vec<u8>>> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    ensure!(
        metadata.is_file() && (13..=MAX_FILE).contains(&metadata.len()),
        "invalid Hy system save file"
    );
    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    File::open(path)?
        .take(MAX_FILE + 1)
        .read_to_end(&mut bytes)?;
    ensure!(
        bytes.len() as u64 == metadata.len(),
        "Hy system save size changed"
    );
    Ok(Some(bytes))
}

pub fn decode(bytes: &[u8]) -> Result<(Format, Vec<u8>)> {
    ensure!(bytes.len() >= 13, "truncated Hy system save");
    let format = match &bytes[..4] {
        b"SR10" => Format::Native,
        b"URS1" => Format::Wide,
        _ => anyhow::bail!("invalid Hy system save signature"),
    };
    let size = word(&bytes[4..8]) as usize;
    ensure!(
        (STATE_BYTES..=MAX_RAW).contains(&size),
        "invalid Hy system state size"
    );
    let raw = decode_range(&bytes[8..], size)?;
    validate(format, &raw)?;
    Ok((format, raw))
}

pub fn encode(format: Format, raw: &[u8]) -> Result<Vec<u8>> {
    validate(format, raw)?;
    let mut bytes = match format {
        Format::Native => b"SR10".to_vec(),
        Format::Wide => b"URS1".to_vec(),
    };
    bytes.extend_from_slice(&(raw.len() as u32).to_le_bytes());
    bytes.extend_from_slice(&encode_range(raw)?);
    Ok(bytes)
}

fn word(bytes: &[u8]) -> u32 {
    u32::from_le_bytes(bytes[..4].try_into().expect("four-byte field"))
}

fn validate(format: Format, raw: &[u8]) -> Result<()> {
    ensure!(
        (STATE_BYTES..=MAX_RAW).contains(&raw.len()),
        "invalid Hy system state size"
    );
    let table = &raw[STATE_BYTES..];
    if table.is_empty() && format == Format::Native {
        return Ok(());
    }
    ensure!(
        table.len() >= 8 && word(table) as usize == table.len(),
        "invalid Hy interval table size"
    );
    let count = word(&table[4..]) as usize;
    let mut entries = &table[8..];
    ensure!(
        count <= MAX_SCRIPTS && count <= entries.len() / 12,
        "invalid Hy script count"
    );
    let stride = if format == Format::Wide { 8 } else { 4 };
    let mut intervals = 0;
    let mut scripts = BTreeSet::new();
    for _ in 0..count {
        ensure!(entries.len() >= 12, "truncated Hy interval record");
        let size = word(entries) as usize;
        ensure!(
            scripts.insert(word(&entries[4..])),
            "duplicate Hy interval script"
        );
        entries = &entries[12..];
        ensure!(
            size.is_multiple_of(stride) && size <= entries.len(),
            "invalid Hy interval record size"
        );
        intervals += size / stride;
        ensure!(intervals <= MAX_INTERVALS, "too many Hy read intervals");
        let (pairs, rest) = entries.split_at(size);
        for pair in pairs.chunks_exact(stride) {
            let (first, last) = if format == Format::Wide {
                (word(pair), word(&pair[4..]))
            } else {
                (
                    u32::from(u16::from_le_bytes([pair[0], pair[1]])),
                    u32::from(u16::from_le_bytes([pair[2], pair[3]])),
                )
            };
            ensure!(first <= last, "reversed Hy read interval");
        }
        entries = rest;
    }
    ensure!(entries.is_empty(), "trailing Hy interval bytes");
    Ok(())
}

// The legacy range codec uses this fixed initial model with periodic
// rescaling. The cumulative frequencies also serve as the decode index.
const EOS: usize = 256;
const TOTAL: u32 = 1 << 12;
const TOP: u32 = 1 << 31;
const BOTTOM: u32 = TOP >> 8;
const SHIFT: u32 = 23;

struct Model {
    cumulative: [u32; EOS + 2],
    frequencies: [u32; EOS + 1],
    rescale: u32,
    remaining: u32,
    extra: u32,
    increment: u32,
}

impl Model {
    fn new() -> Self {
        let mut frequencies = [2; EOS + 1];
        let head = [1400, 640, 320, 240, 160, 120, 80, 64, 48, 40, 32, 24];
        frequencies[..head.len()].copy_from_slice(&head);
        let mut offset = head.len();
        for (value, count) in [
            (20, 4),
            (16, 4),
            (12, 6),
            (8, 6),
            (6, 16),
            (5, 16),
            (4, 32),
            (3, 38),
        ] {
            frequencies[offset..offset + count].fill(value);
            offset += count;
        }
        let mut model = Self {
            cumulative: [0; EOS + 2],
            frequencies,
            rescale: 18,
            remaining: 0,
            extra: 0,
            increment: 0,
        };
        model.rescale();
        model
    }

    fn rescale(&mut self) {
        if self.extra != 0 {
            self.increment += 1;
            self.remaining = std::mem::take(&mut self.extra);
            return;
        }
        self.rescale = (self.rescale * 2).min(2000);
        let mut cumulative = 0;
        let mut missing = TOTAL;
        for (index, frequency) in self.frequencies.iter_mut().enumerate() {
            cumulative += *frequency;
            self.cumulative[index + 1] = cumulative;
            *frequency = (*frequency >> 1) | 1;
            missing -= *frequency;
        }
        self.increment = missing / self.rescale;
        self.extra = missing % self.rescale;
        self.remaining = self.rescale - self.extra;
    }

    fn interval(&self, symbol: usize, range: u32) -> (u32, u32) {
        let unit = range >> 12;
        let start = self.cumulative[symbol];
        let end = self.cumulative[symbol + 1];
        let offset = unit * start;
        let width = if end == TOTAL {
            range - offset
        } else {
            unit * (end - start)
        };
        (offset, width)
    }

    fn update(&mut self, symbol: usize) {
        if self.remaining == 0 {
            self.rescale();
        }
        self.remaining -= 1;
        self.frequencies[symbol] += self.increment;
    }
}

fn decode_range(bytes: &[u8], size: usize) -> Result<Vec<u8>> {
    let len = bytes.len();
    ensure!(
        (5..=MAX_COMPRESSED).contains(&len),
        "invalid Hy range stream length"
    );
    let footer = u32::from_be_bytes([0, bytes[len - 3], bytes[len - 2], bytes[len - 1]]);
    ensure!(footer as usize == len, "invalid Hy range stream footer");
    let mut model = Model::new();
    let mut raw = Vec::with_capacity(size);
    let mut byte = u32::from(bytes[1]);
    let mut remaining = bytes[2..].iter();
    let mut low = byte >> 1;
    let mut range = 0x80;
    loop {
        while range <= BOTTOM {
            let next = u32::from(*remaining.next().context("truncated Hy range stream")?);
            low = (low << 8) | ((byte & 1) << 7) | (next >> 1);
            byte = next;
            range <<= 8;
        }
        let frequency = (low / (range >> 12)).min(TOTAL - 1);
        let symbol = model.cumulative.partition_point(|&edge| edge <= frequency) - 1;
        if symbol == EOS {
            ensure!(raw.len() == size, "premature Hy range stream end");
            return Ok(raw);
        }
        ensure!(raw.len() < size, "missing Hy range stream end");
        let (offset, width) = model.interval(symbol, range);
        low -= offset;
        range = width;
        raw.push(symbol as u8);
        model.update(symbol);
    }
}

struct Encoder {
    bytes: Vec<u8>,
    low: u32,
    range: u32,
    byte: u8,
    pending: usize,
}

impl Encoder {
    fn emit(&mut self, carry: bool) {
        self.bytes.push(self.byte.wrapping_add(u8::from(carry)));
        let fill = if carry { 0 } else { 255 };
        self.bytes
            .resize(self.bytes.len() + std::mem::take(&mut self.pending), fill);
    }

    fn normalize(&mut self) {
        while self.range <= BOTTOM {
            if self.low < (0xff << SHIFT) || self.low & TOP != 0 {
                self.emit(self.low & TOP != 0);
                self.byte = (self.low >> SHIFT) as u8;
            } else {
                self.pending += 1;
            }
            self.low = (self.low << 8) & (TOP - 1);
            self.range <<= 8;
        }
    }
}

fn encode_range(raw: &[u8]) -> Result<Vec<u8>> {
    let mut model = Model::new();
    let mut encoder = Encoder {
        bytes: Vec::new(),
        low: 0,
        range: TOP,
        byte: 0,
        pending: 0,
    };
    for symbol in raw.iter().copied().map(usize::from).chain([EOS]) {
        encoder.normalize();
        let (offset, width) = model.interval(symbol, encoder.range);
        encoder.low += offset;
        encoder.range = width;
        model.update(symbol);
    }
    encoder.normalize();
    let last = (encoder.low >> SHIFT) + 1;
    encoder.emit(last > 255);
    encoder.bytes.push(last as u8);
    let size = encoder.bytes.len() + 3;
    ensure!(
        size <= MAX_COMPRESSED,
        "Hy range stream exceeds framing limit"
    );
    encoder
        .bytes
        .extend_from_slice(&(size as u32).to_be_bytes()[1..]);
    Ok(encoder.bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use sha2::{Digest, Sha256};

    #[test]
    fn matches_legacy_range_codec_for_native_and_wide_tables() {
        for (format, stride, digest) in [
            (
                Format::Native,
                4u32,
                "22e250d60920f97677e569f24606015b2c4f0cd414f81054d54fcc93773b464c",
            ),
            (
                Format::Wide,
                8u32,
                "21964873365a71bcc105a75f57264774353f72cf0c1f09e0fb519a0943faa2cc",
            ),
        ] {
            let mut raw = vec![0; STATE_BYTES];
            raw[0] = 1;
            for (i, byte) in raw[0x400..0x1000].iter_mut().enumerate() {
                *byte = (i * i + 31 * i + 19) as u8;
            }
            for field in [20 + stride, 1, stride, 23, 0] {
                raw.extend_from_slice(&field.to_le_bytes());
            }
            if format == Format::Native {
                raw.extend_from_slice(&50u16.to_le_bytes());
                raw.extend_from_slice(&100u16.to_le_bytes());
            } else {
                raw.extend_from_slice(&65_536u32.to_le_bytes());
                raw.extend_from_slice(&65_540u32.to_le_bytes());
            }
            let mut encoded = encode(format, &raw).unwrap();
            assert_eq!(format!("{:x}", Sha256::digest(&encoded[8..])), digest);
            assert_eq!(decode(&encoded).unwrap(), (format, raw));
            encoded.pop();
            assert!(decode(&encoded).is_err());
        }
    }
}

#[cfg(test)]
mod profile_tests {
    use super::*;

    #[test]
    fn persist_flags_preserves_opaque_state_and_rejects_stale_owners() -> Result<()> {
        let directory =
            std::env::temp_dir().join(format!("urgal-hy-system-{}", std::process::id()));
        fs::create_dir(&directory)?;
        let path = directory.join(FILE);
        let first = SystemSave::load(directory.clone())?;
        first.commit()?;
        assert!(!path.exists());
        let mut raw = vec![0; STATE_BYTES];
        raw[0x418] = 77;
        raw.extend_from_slice(&[8, 0, 0, 0, 0, 0, 0, 0]);
        fs::write(&path, encode(Format::Wide, &raw)?)?;
        let mut owner = SystemSave::load(directory.clone())?;
        let mut stale = SystemSave::load(directory.clone())?;
        owner.flags = SystemFlags::new(1 << 63, true);
        owner.commit()?;
        let saved = fs::read(&path)?;
        raw[..8].copy_from_slice(&(1u64 << 63).to_le_bytes());
        assert_eq!(decode(&saved)?, (Format::Wide, raw));
        assert_eq!(
            SystemSave::load(directory.clone())?.flags().snapshot(),
            (1 << 63, false)
        );
        stale.flags = SystemFlags::new(7, true);
        assert!(stale.commit().is_err());
        assert_eq!(fs::read(&path)?, saved);
        assert!(!directory.join(LOCK).exists());
        fs::write(&path, b"bad")?;
        assert!(SystemSave::load(directory.clone()).is_err());
        assert_eq!(fs::read(&path)?, b"bad");
        fs::remove_dir_all(directory)?;
        Ok(())
    }
}
