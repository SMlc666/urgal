//! Hy SR01 authored TEXT (0x40) index and panel-commit lifecycle.
//! Only the qualified text accounting/barrier slice; not the full VM or renderer.
#![forbid(unsafe_code)]

use super::{
    calendar::{Calendar, text_time_ms, text_units},
    image::ScriptImage,
};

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

/// The game host resolves decoded/translated text from the exact admitted raw
/// string table and queries the persistent read ledger. It does not own VM PC,
/// operand stack, authored timing or dispatch barriers.
pub trait TextHost {
    fn resolve_display(&self, index: usize, raw: &[u8]) -> String;
    fn has_read(&self, key: &ReadKey) -> bool;
}

/// One generation-scoped presentation/dispatch barrier. A receipt for an old
/// generation (including after reset) cannot release a later text or click.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextBarrier {
    Panel(u64),
    Reveal(u64),
    Click { generation: u64, source_epoch: u64 },
}

/// The native VM text owner. Hosted identity is supplied by the caller from
/// the exact image digest; None means analysis, never a read-ledger write.
/// Initial novel/visibility is explicitly bound; mode switch animation is
/// not synthesized by this slice.
pub struct TextSession {
    flow: TextFlow,
    digest: Option<[u8; 32]>,
    novel: bool,
    speed: i64,
    dispatch_override: bool,
    generation: u64,
    click_epoch: u64,
    waiting_click: bool,
}

impl TextSession {
    pub fn new(digest: Option<[u8; 32]>, novel: bool, visible: bool) -> Self {
        Self {
            flow: TextFlow::new(visible, String::new()),
            digest,
            novel,
            speed: 100,
            dispatch_override: false,
            generation: 0,
            click_epoch: 0,
            waiting_click: false,
        }
    }

    pub fn message(&self) -> &str {
        self.flow.message()
    }
    pub fn visible(&self) -> bool {
        self.flow.visible()
    }
    pub fn was_read(&self) -> bool {
        self.flow.was_read()
    }
    pub fn speed(&self) -> i64 {
        self.speed
    }
    pub fn dispatch_override(&self) -> bool {
        self.dispatch_override
    }
    pub fn barrier(&self) -> Option<TextBarrier> {
        match self.flow.phase {
            Phase::PanelOpening { .. } => Some(TextBarrier::Panel(self.generation)),
            Phase::Revealing => Some(TextBarrier::Reveal(self.generation)),
            Phase::Ready if self.waiting_click => Some(TextBarrier::Click {
                generation: self.generation,
                source_epoch: self.click_epoch,
            }),
            Phase::Ready => None,
        }
    }

    pub(crate) fn reset(&mut self) {
        self.flow = TextFlow::new(false, String::new());
        self.novel = false;
        self.speed = 100;
        self.dispatch_override = false;
        self.waiting_click = false;
        // Source click_wait_epoch survives reset; generation also must not
        // reuse an earlier host receipt.
    }

    pub(crate) fn can_dispatch(&self, op: u16) -> bool {
        !matches!(op, 0x40 | 0x49)
            || (self.generation < u64::MAX && (op != 0x49 || self.click_epoch < u64::MAX))
    }

    pub(crate) fn dispatch(
        &mut self,
        image: &ScriptImage<'_>,
        operand: i64,
        host: &dyn TextHost,
        calendar: &mut Calendar,
    ) {
        self.generation += 1; // preflight verified
        let outcome = self.flow.dispatch(
            image.text_table(),
            self.digest.as_ref().map_or(&[][..], |d| &d[..]),
            i64::from(image.id()),
            operand,
            self.speed,
            self.digest.is_some(),
            self.novel,
            |index| {
                host.resolve_display(
                    index,
                    image.raw_string(operand).expect("admitted text index"),
                )
            },
            |key| host.has_read(key),
            calendar,
        );
        assert_ne!(outcome, TextDispatch::Blocked);
    }

    pub(crate) fn newline(&mut self) {
        self.flow.message_buffer.push('\n');
    }
    pub(crate) fn clear(&mut self) {
        self.flow.message_buffer.clear();
    }
    pub(crate) fn set_speed(&mut self, speed: i64) {
        if (0..=3000).contains(&speed) {
            self.speed = speed;
        }
    }
    pub(crate) fn set_override(&mut self, value: bool) {
        self.dispatch_override = value;
    }
    pub(crate) fn wait_click(&mut self) {
        self.generation += 1;
        self.click_epoch += 1;
        self.dispatch_override = false;
        self.waiting_click = true;
    }

    pub(crate) fn commit_panel(&mut self, generation: u64, calendar: &mut Calendar) -> bool {
        self.barrier() == Some(TextBarrier::Panel(generation)) && self.flow.commit_panel(calendar)
    }
    /// The caller acknowledges logical paint AND dispatch release, not merely
    /// visible glyphs. Only that event emits the captured authored read key.
    pub(crate) fn release_reveal(
        &mut self,
        generation: u64,
        completed: bool,
    ) -> Option<Option<ReadKey>> {
        (self.barrier() == Some(TextBarrier::Reveal(generation)))
            .then(|| self.flow.release_reveal(completed))
    }
    pub(crate) fn consume_click(&mut self, generation: u64) -> bool {
        if self.barrier()
            != Some(TextBarrier::Click {
                generation,
                source_epoch: self.click_epoch,
            })
        {
            return false;
        }
        self.waiting_click = false;
        true
    }
}
