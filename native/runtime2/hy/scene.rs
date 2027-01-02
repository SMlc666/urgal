//! Source-qualified Script/Scene index and read-only scene image provider.
//! No filesystem, player history, game media, or title-specific defaults.
use std::collections::BTreeMap;

use super::super::calendar::Date;
use super::ResolvedScript;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SceneRecord {
    pub alias: String,
    pub script_file: String,
    pub script_id: u32,
    pub start_pc: u32,
    pub date: (i64, i64),
    pub time: (i64, i64),
    pub limit: Option<Date>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SceneError {
    InvalidTable,
    UnsupportedAlias,
    MissingScene,
    InvalidImage,
    MissingDigest,
    CalendarNotBound,
    InvalidDate,
    StaleRequest,
}

/// Exact source table behavior for admitted ASCII names, including partial
/// records, ordered duplicates and last case-insensitive match.
#[derive(Default)]
pub struct SceneTable {
    ordered: Vec<SceneRecord>,
    names: BTreeMap<String, usize>,
}

fn trimmed(value: &str) -> &str {
    value.trim_matches(|ch: char| ch <= ' ')
}

impl SceneTable {
    pub fn parse(raw: &[u8]) -> Result<Self, SceneError> {
        let read16 = |off| u16::from_le_bytes(raw[off..off + 2].try_into().unwrap());
        let read32 = |off| u32::from_le_bytes(raw[off..off + 4].try_into().unwrap());
        if raw.len() < 8 || u64::from(read32(0)) + 8 > raw.len() as u64 {
            return Err(SceneError::InvalidTable);
        }
        let mut table = Self::default();
        let mut off = 8usize;
        for _ in 0..read32(4) {
            if raw.len() - off < 32 {
                break;
            }
            let size = read16(off) as usize;
            if size < 24 || size > raw.len() - off {
                break;
            }
            let script_id = read32(off + 4);
            let (md, hm) = (i64::from(read16(off + 12)), i64::from(read16(off + 14)));
            let (lm, lt) = (read16(off + 16), read16(off + 18));
            let limit = u8::try_from(lm / 100).ok().and_then(|m| {
                Date::new(
                    m,
                    (lm % 100) as u8,
                    u8::try_from(lt / 100).ok()?,
                    (lt % 100) as u8,
                )
            });
            let name = &raw[off + 20..off + size];
            let name = &name[..name.iter().position(|b| *b == 0).unwrap_or(name.len())];
            if !name.is_ascii() {
                return Err(SceneError::UnsupportedAlias);
            }
            let alias = trimmed(std::str::from_utf8(name).unwrap());
            if !alias.is_empty() {
                let rec = SceneRecord {
                    alias: alias.to_owned(),
                    script_file: format!("scr{script_id:04}"),
                    script_id,
                    start_pc: read32(off + 8),
                    date: (md / 100, md % 100),
                    time: (hm / 100, hm % 100),
                    limit,
                };
                table
                    .names
                    .insert(alias.to_ascii_lowercase(), table.ordered.len());
                table.ordered.push(rec);
            }
            off += size;
        }
        if table.ordered.is_empty() {
            return Err(SceneError::InvalidTable);
        }
        Ok(table)
    }

    pub fn ordered(&self) -> &[SceneRecord] {
        &self.ordered
    }

    pub fn resolve(&self, name: &str) -> Option<&SceneRecord> {
        self.names
            .get(&trimmed(name).to_ascii_lowercase())
            .map(|i| &self.ordered[*i])
    }

    /// Explicit provider only; direct logical script name fallback is limited
    /// to simple ASCII names. No path traversal or filesystem interpretation.
    pub(super) fn candidate(&self, name: &str) -> Result<SceneRecord, SceneError> {
        let name = trimmed(name);
        if name.is_empty() {
            return Err(SceneError::MissingScene);
        }
        if let Some(record) = self.resolve(name) {
            return Ok(record.clone());
        }
        if !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
        {
            return Err(SceneError::UnsupportedAlias);
        }
        Ok(SceneRecord {
            alias: name.into(),
            script_file: name.into(),
            script_id: 0,
            start_pc: 0,
            date: (0, 0),
            time: (-1, -1),
            limit: None,
        })
    }
}

pub trait SceneResolver<'a> {
    fn script(&self, logical_name: &str) -> Option<ResolvedScript<'a>>;
}
