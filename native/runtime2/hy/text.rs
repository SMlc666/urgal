//! Hy SR01 authored TEXT (0x40) index and panel-commit lifecycle.
//! Only the qualified text accounting/barrier slice; not the full VM or renderer.
#![forbid(unsafe_code)]

use super::calendar::{Calendar, text_time_ms, text_units};

/// Existing UHR1 ledger entry payload: exact image digest + packed native pair.
pub type ReadKey = [u8; 36];

pub struct AuthoredTextTable {
    units: Vec<u16>,
}

impl AuthoredTextTable {
    /// The image parser supplies authored strings without the reserved index zero.
    /// The legacy parser inserts an empty string and zero timing at that index,
    /// and truncates each raw string at its first NUL before counting CP932.
    /// Display decoding/interpolation remains the caller's responsibility.
    pub fn from_raw(raw_entries: &[&[u8]]) -> Self {
        Self {
            units: std::iter::once(0)
                .chain(raw_entries.iter().map(|raw| {
                    let end = raw.iter().position(|&b| b == 0).unwrap_or(raw.len());
                    text_units(&raw[..end])
                }))
                .collect(),
        }
    }

    fn index(&self, operand: i64) -> Option<usize> {
        usize::try_from(operand)
            .ok()
            .filter(|&index| index < self.units.len())
    }

    fn key(&self, image_digest: &[u8], script_id: i64, operand: i64) -> Option<ReadKey> {
        // hy_authored_read_ledger.gd key_for: exact image, native packed 16-bit pair.
        if self.index(operand).is_none() || !(1..=0xffff).contains(&operand) {
            return None;
        }
        let digest: &[u8; 32] = image_digest.try_into().ok()?;
        let script_id = u16::try_from(script_id).ok()?;
        let operand = operand as u16;
        let mut key = [0; 36];
        key[..32].copy_from_slice(digest);
        key[32..]
            .copy_from_slice(&((u32::from(script_id) << 16) | u32::from(operand)).to_le_bytes());
        Some(key)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum TextDispatch {
    Blocked,
    Deferred,
    Committed,
}

enum Phase {
    Ready,
    PanelOpening { text: String, elapsed: i64 },
    Revealing,
}

/// One TEXT barrier. The host decides when the panel/paint actually releases.
/// The visible buffer is owned here; speaker, voice, backlog, VM PC, save/ledger
/// persistence and translated string interpolation remain outside this slice.
pub struct TextFlow {
    phase: Phase,
    message_buffer: String,
    message_visible: bool,
    was_read: bool,
    pending_read: Option<ReadKey>,
}

impl TextFlow {
    pub fn new(message_visible: bool, message_buffer: String) -> Self {
        Self {
            phase: Phase::Ready,
            message_buffer,
            message_visible,
            was_read: false,
            pending_read: None,
        }
    }

    pub fn message(&self) -> &str {
        &self.message_buffer
    }

    pub fn visible(&self) -> bool {
        self.message_visible
    }

    pub fn revealing(&self) -> bool {
        matches!(self.phase, Phase::Revealing)
    }

    pub fn was_read(&self) -> bool {
        self.was_read
    }

    /// The caller provides resolved display strings (including interpolation or
    /// translation), independent of authored CP932 units. The raw signed operand
    /// indexes the exact image table, not the translated spelling or log ordinal.
    /// A blocked TEXT has no effect and does not invoke either callback.
    #[allow(clippy::too_many_arguments)]
    pub fn dispatch(
        &mut self,
        table: &AuthoredTextTable,
        image_digest: &[u8],
        script_id: i64,
        operand: i64,
        text_speed: i64,
        hosted: bool,
        novel_mode: bool,
        resolve_display: impl FnOnce(usize) -> String,
        has_read: impl FnOnce(&ReadKey) -> bool,
        calendar: &mut Calendar,
    ) -> TextDispatch {
        if !matches!(self.phase, Phase::Ready) {
            return TextDispatch::Blocked;
        }
        let index = table.index(operand);
        let text = index
            .filter(|&i| i != 0)
            .map_or_else(String::new, resolve_display);
        let elapsed = index
            .filter(|&i| i != 0)
            .map_or(0, |i| text_time_ms(table.units[i], text_speed));
        self.pending_read = hosted
            .then(|| table.key(image_digest, script_id, operand))
            .flatten();
        self.was_read = self.pending_read.as_ref().is_some_and(has_read);
        if hosted && novel_mode && !self.message_visible {
            // _begin_novel_panel sets visibility before the pending text commits.
            self.message_visible = true;
            self.phase = Phase::PanelOpening { text, elapsed };
            TextDispatch::Deferred
        } else {
            self.append(text, elapsed, calendar);
            TextDispatch::Committed
        }
    }

    fn append(&mut self, text: String, elapsed: i64, calendar: &mut Calendar) {
        self.message_buffer.push_str(&text);
        self.message_visible = true;
        self.phase = Phase::Revealing;
        calendar.add_script_time(elapsed);
    }

    /// Only the pending panel-open phase owns uncharged text. Capture time at
    /// dispatch, then consume the pending value before committing it.
    pub fn commit_panel(&mut self, calendar: &mut Calendar) -> bool {
        if !matches!(self.phase, Phase::PanelOpening { .. }) {
            return false;
        }
        if let Phase::PanelOpening { text, elapsed } =
            std::mem::replace(&mut self.phase, Phase::Ready)
        {
            self.append(text, elapsed, calendar);
            true
        } else {
            unreachable!("only a pending panel may commit");
        }
    }

    /// Logical paint+dispatch release offers the captured raw identity once.
    /// The real ledger owner decides whether/how to persist this entry. Analysis
    /// fast-forward never creates reads; no proofless key is inferred on resume.
    pub fn release_reveal(&mut self, completed: bool) -> Option<ReadKey> {
        if !self.revealing() {
            return None;
        }
        self.phase = Phase::Ready;
        let key = self.pending_read.take();
        if completed { key } else { None }
    }
}
