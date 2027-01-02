//! Executable SR01 families: relative and same-image named control transfer, operand stack,
//! return register, signed arithmetic/logic, valid authored calendar and
//! explicit text barriers. Explicit generated script resolver; no actual host rendering.
#![forbid(unsafe_code)]

use std::{cell::Cell, collections::BTreeMap, rc::Rc};

use super::{
    calendar::{Calendar, Date},
    image::{DecodeError, ScriptImage, strings},
    text::{PresentationAdvance, ReadKey, TextHost, TextSession},
};

#[path = "audio.rs"]
pub mod audio;
use audio::{AudioHost, AudioState};

#[path = "flow.rs"]
pub mod flow;
use flow::{FlowCommand, FlowHost, FlowRequest, FlowState, FlowWait, FlowWaitKind, MediaKind};

#[path = "scene.rs"]
pub mod scene;
use scene::{SceneError, SceneRecord, SceneResolver, SceneTable};

#[path = "avg.rs"]
pub mod avg;

#[path = "view.rs"]
pub mod view;

#[path = "session.rs"]
pub mod session;

#[path = "stage.rs"]
pub mod stage;
use stage::{
    CalendarNotification, MapState, MapWait, StageCommand, StageDisposition, StageHost, StageState,
    StageWait,
};

#[path = "timer.rs"]
pub mod timer;
use timer::{Timer, TimerAdvance, TimerMode, TimerSnapshot};

const STACK_LIMIT: usize = 256;
const FRAME_LIMIT: usize = 64;
const SLOT_BANK_LEN: usize = 512;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stop {
    Return,
    Halt,
    InvalidPc,
    TruncatedImmediate,
    OperandStackLimit,
    CallStackLimit,
    InvalidJumpTarget,
    InvalidCallTarget,
    /// Legacy CALL_EXT_UNRESOLVED is a successful terminal instruction.
    UnresolvedNamedCall,
    /// External image lookup requires an explicit bounded resolver.
    UnsupportedNamedTarget,
    /// Hosted external call lacks the exact immutable image digest.
    ExternalTextDigestNotBound,
    /// Calendar arithmetic is qualified only with an explicitly bound valid date.
    CalendarNotBound,
    TextHostNotBound,
    AudioHostNotBound,
    UnsupportedAudioCommand(u16),
    StageHostNotBound,
    UnsupportedStageCommand(u16),
    StageGenerationExhausted,
    MapGenerationExhausted,
    MapHostNotBound,
    UnsupportedMapRequest,
    FlowHostNotBound,
    UnsupportedFlowCommand(u16),
    FlowGenerationExhausted,
    SceneTransferRequested,
    InvalidEndingVariant,
    ReturnToTitle,
    SystemFlagsNotBound,
    TextGenerationExhausted,
    ChoiceGenerationExhausted,
    TimerGenerationExhausted,
    /// Source can store invalid MMDD, outside the native valid-date domain.
    UnsupportedCalendarDate(i64),
    /// Explicit port boundary, not a claim that the predecessor lacked the op.
    UnsupportedOpcode(u16),
}

/// CALL records exactly the six packed signed32 words used by SR01.
/// In this qualified family stack_base is zero and call_stack's return PC is
/// identical to frame word 2. Relative RET leaves live stack/register, named
/// RET restores the saved signed32 register and uses the popped-cell history.
#[derive(Debug, PartialEq, Eq)]
pub struct RelativeFrame {
    pub words: [i32; 6],
}

#[derive(Debug, PartialEq, Eq)]
pub struct Snapshot<'a> {
    pub pc: i64,
    pub stack: &'a [i64],
    pub frames: &'a [RelativeFrame],
    pub ret_reg: i64,
    pub executed: u64,
    pub stop: Option<Stop>,
}

/// A host-owned, explicitly shareable subset of HySystemData. No save IO.
/// Cell values allow one owner thread to share flags across VM sessions without
/// a mutable borrow escaping or pretending slot reset is system reset.
#[derive(Clone)]
pub struct SystemFlags {
    state: Rc<Cell<(u64, bool)>>,
}

impl SystemFlags {
    pub fn new(bits: u64, dirty: bool) -> Self {
        Self {
            state: Rc::new(Cell::new((bits, dirty))),
        }
    }

    pub fn snapshot(&self) -> (u64, bool) {
        self.state.get()
    }

    fn get(&self, index: i64) -> bool {
        (0..64).contains(&index) && self.state.get().0 & (1u64 << index) != 0
    }

    fn set(&self, index: i64, enabled: bool) {
        if !(0..64).contains(&index) {
            return;
        }
        let (bits, _) = self.state.get();
        let mask = 1u64 << index;
        let next = if enabled { bits | mask } else { bits & !mask };
        if next != bits {
            self.state.set((next, true));
        }
    }
}

/// Host-owned read-only lookup of an exact authored script image by SR01 ID.
/// The VM owns parsing/admission; no arbitrary filename or filesystem access.
pub struct ResolvedScript<'a> {
    pub bytes: &'a [u8],
    /// The same host owns the exact SHA-256 of these immutable image bytes.
    /// Optional only outside hosted read-ledger mode.
    pub authored_digest: Option<[u8; 32]>,
}

pub trait ScriptResolver<'a> {
    fn image(&self, script_id: u32) -> Option<ResolvedScript<'a>>;
}

struct NamedTarget<'a> {
    pc: i64,
    external: Option<(ScriptImage<'a>, Option<[u8; 32]>)>,
}

struct NamedCaller<'a> {
    depth: usize,
    // Same-image call does not duplicate admitted immutable tables.
    image: Option<(ScriptImage<'a>, Option<[u8; 32]>)>,
}

/// Exact authored four-slot choice wait. The host may display the labels, but
/// only the current one-shot epoch can submit an enabled source index.
#[derive(Debug, PartialEq, Eq)]
pub struct ChoiceWait {
    pub epoch: u64,
    pub script_id: u32,
    pub site: i64,
    pub operands: [i64; 4],
    pub labels: [String; 4],
}

impl ChoiceWait {
    pub fn enabled(&self, index: i64) -> bool {
        usize::try_from(index)
            .ok()
            .and_then(|i| self.labels.get(i).map(|label| i == 0 || !label.is_empty()))
            .unwrap_or(false)
    }

    pub fn enabled_mask(&self) -> u8 {
        (0..4)
            .filter(|&index| self.enabled(index))
            .fold(0, |mask, index| mask | (1 << index))
    }

    pub fn next_choice(&self, current: i64, direction: i64) -> i64 {
        if !matches!(direction, -1 | 1) {
            return current;
        }
        let mut target = current.wrapping_add(direction);
        while (0..4).contains(&target) {
            if self.enabled(target) {
                return target;
            }
            target += direction;
        }
        current
    }
}

pub struct Vm<'a> {
    image: ScriptImage<'a>,
    pc: i64,
    stack: Vec<i64>,
    frames: Vec<RelativeFrame>,
    named_callers: Vec<NamedCaller<'a>>,
    script_resolver: Option<&'a dyn ScriptResolver<'a>>,
    popped_cells: [i64; STACK_LIMIT],
    popped_overflow: BTreeMap<usize, i64>,
    ret_reg: i64,
    flags: [i32; SLOT_BANK_LEN],
    vars: [i32; SLOT_BANK_LEN],
    system_flags: Option<SystemFlags>,
    str_vars: BTreeMap<i64, String>,
    choice: Option<ChoiceWait>,
    choice_epoch: u64,
    timer: Timer,
    audio: AudioState,
    stage: StageState,
    stage_wait: Option<StageWait>,
    stage_generation: u64,
    map: MapState,
    map_wait: Option<MapWait>,
    map_generation: u64,
    flow: FlowState,
    flow_generation: u64,
    current_scene_alias: String,
    executed: u64,
    stop: Option<Stop>,
    calendar: Option<Calendar>,
    text: Option<TextSession>,
}

impl<'a> Vm<'a> {
    /// Bind an already atomically admitted image; the first function entry is
    /// the initial PC, not the code table's header position.
    pub fn new(image: ScriptImage<'a>) -> Self {
        let pc = image.functions()[0].entry_pc as i64;
        Self {
            image,
            pc,
            stack: Vec::with_capacity(STACK_LIMIT),
            frames: Vec::with_capacity(FRAME_LIMIT),
            named_callers: Vec::new(),
            script_resolver: None,
            popped_cells: [0; STACK_LIMIT],
            popped_overflow: BTreeMap::new(),
            ret_reg: 0,
            flags: [0; SLOT_BANK_LEN],
            vars: [0; SLOT_BANK_LEN],
            system_flags: None,
            str_vars: BTreeMap::new(),
            choice: None,
            choice_epoch: 0,
            timer: Timer::new(),
            audio: AudioState::new(),
            stage: StageState::new(),
            stage_wait: None,
            stage_generation: 0,
            map: MapState::new(),
            map_wait: None,
            map_generation: 0,
            flow: FlowState::new(),
            flow_generation: 0,
            current_scene_alias: String::new(),
            executed: 0,
            stop: None,
            calendar: None,
            text: None,
        }
    }

    /// The source's initial date may be invalid (month/day zero). Do not
    /// synthesize one. A caller supplies an already admitted calendar state.
    pub fn with_calendar(image: ScriptImage<'a>, calendar: Calendar) -> Self {
        let mut vm = Self::new(image);
        vm.calendar = Some(calendar);
        vm
    }

    pub fn with_text(image: ScriptImage<'a>, calendar: Calendar, text: TextSession) -> Self {
        let mut vm = Self::with_calendar(image, calendar);
        if text.image_digest().is_some() {
            vm.timer.set_mode(TimerMode::Hosted);
        }
        vm.text = Some(text);
        vm
    }

    /// Bind the active profile flag subset before any system opcode executes.
    /// Shared handles remain independent of slot banks and execution resets.
    pub fn bind_system_flags(&mut self, flags: SystemFlags) {
        self.system_flags = Some(flags);
    }

    pub fn text(&self) -> Option<&TextSession> {
        self.text.as_ref()
    }

    pub fn commit_text_panel(&mut self, generation: u64) -> bool {
        match (&mut self.text, &mut self.calendar) {
            (Some(text), Some(calendar)) => text.commit_panel(generation, calendar),
            _ => false,
        }
    }
    /// None: stale or wrong-phase receipt. Some(None): valid release but no
    /// authored read mark (analysis/abort). Some(Some(key)): persist this key.
    pub fn release_text_reveal(
        &mut self,
        generation: u64,
        completed: bool,
    ) -> Option<Option<ReadKey>> {
        self.text.as_mut()?.release_reveal(generation, completed)
    }
    pub fn consume_visibility_yield(&mut self, generation: u64) -> bool {
        self.text
            .as_mut()
            .is_some_and(|text| text.consume_visibility_yield(generation))
    }
    pub fn request_text_mode_confirm(&mut self, generation: u64) -> bool {
        self.text
            .as_mut()
            .is_some_and(|text| text.request_mode_confirm(generation))
    }
    pub fn advance_text_presentation(
        &mut self,
        generation: u64,
        delta: f64,
        skipping: bool,
    ) -> PresentationAdvance {
        self.text
            .as_mut()
            .map_or(PresentationAdvance::Rejected, |text| {
                text.advance_presentation(generation, delta, skipping)
            })
    }
    pub fn consume_text_click(&mut self, generation: u64) -> bool {
        self.text
            .as_mut()
            .is_some_and(|text| text.consume_click(generation))
    }

    pub fn calendar(&self) -> Option<&Calendar> {
        self.calendar.as_ref()
    }

    pub fn image(&self) -> &ScriptImage<'a> {
        &self.image
    }

    pub fn bind_script_resolver(&mut self, resolver: &'a dyn ScriptResolver<'a>) {
        self.script_resolver = Some(resolver);
    }

    pub fn has_named_call(&self) -> bool {
        !self.named_callers.is_empty()
    }

    /// The two independent slot-local signed32 banks. Execution reset does
    /// not erase them; system/profile flags and dynamic strings are separate.
    pub fn slot_banks(&self) -> (&[i32; SLOT_BANK_LEN], &[i32; SLOT_BANK_LEN]) {
        (&self.flags, &self.vars)
    }

    pub fn string_vars(&self) -> &BTreeMap<i64, String> {
        &self.str_vars
    }

    /// Raw authored table lookup, then exactly one interpolation pass.
    pub fn resolve_string(&self, index: i64) -> String {
        self.image
            .decoded_string(index)
            .map_or_else(String::new, |decoded| {
                strings::interpolate(decoded, &self.str_vars)
            })
    }

    /// A host without TEXT can explicitly bind its ordinary timer delivery.
    /// Mode changes cannot reinterpret a live or already executed wait.
    pub fn set_timer_mode(&mut self, mode: TimerMode) -> bool {
        if self.executed != 0
            || self.timer.blocked()
            || self.stage_wait.is_some()
            || self.map_wait.is_some()
            || self
                .text
                .as_ref()
                .is_some_and(|text| text.image_digest().is_some() != (mode == TimerMode::Hosted))
        {
            return false;
        }
        self.timer.set_mode(mode);
        true
    }
    pub fn flow_state(&self) -> &FlowState {
        &self.flow
    }
    pub fn complete_media_wait(&mut self, generation: u64, kind: MediaKind) -> bool {
        if self.flow.wait
            != Some(FlowWait {
                generation,
                kind: FlowWaitKind::Media(kind),
            })
        {
            return false;
        }
        self.flow.wait = None;
        true
    }
    pub fn submit_rhythm_result(&mut self, generation: u64, final_gauge: i64) -> bool {
        if self.flow.wait
            != Some(FlowWait {
                generation,
                kind: FlowWaitKind::Rhythm,
            })
        {
            return false;
        }
        self.flow.wait = None;
        self.flow.pending_song_id = -1;
        self.stack.push(final_gauge.clamp(0, 59));
        true
    }

    pub fn current_scene_alias(&self) -> &str {
        &self.current_scene_alias
    }

    /// Complete exactly the outstanding GOTO_SCENE request on the same VM.
    /// The source step still returns false; host completion installs only an
    /// admitted immutable image and calendar, preserving slot/system state.
    /// Player history and resource presentation remain outside this API.
    pub fn complete_scene_transfer(
        &mut self,
        generation: u64,
        table: &SceneTable,
        resolver: &dyn SceneResolver<'a>,
    ) -> Result<SceneRecord, SceneError> {
        if self.stop != Some(Stop::SceneTransferRequested) || self.flow_generation != generation {
            return Err(SceneError::StaleRequest);
        }
        let name = self
            .flow
            .scene_request
            .as_deref()
            .ok_or(SceneError::StaleRequest)?;
        let record = table.candidate(name)?;
        let resolved = resolver
            .script(&record.script_file)
            .ok_or(SceneError::MissingScene)?;
        let image = ScriptImage::parse(resolved.bytes).ok_or(SceneError::InvalidImage)?;
        let hosted = self
            .text
            .as_ref()
            .is_some_and(|text| text.image_digest().is_some());
        if hosted && resolved.authored_digest.is_none() {
            return Err(SceneError::MissingDigest);
        }
        let mut calendar = self.calendar.clone().ok_or(SceneError::CalendarNotBound)?;
        let (month, day) = record.date;
        if month > 0 && day > 0 {
            if !u8::try_from(month)
                .ok()
                .zip(u8::try_from(day).ok())
                .is_some_and(|(m, d)| calendar.set_date(m, d))
            {
                return Err(SceneError::InvalidDate);
            }
            if record.time.0 >= 0 && record.time.1 >= 0 {
                calendar.set_time(record.time.0, record.time.1);
            }
        }
        let (date, remainder, _) = calendar.snapshot();
        let calendar = Calendar::new(date, remainder, record.limit).expect("admitted calendar");
        self.image = image;
        self.reset(0);
        if let Some(text) = &mut self.text {
            text.replace_image_digest(if hosted {
                resolved.authored_digest
            } else {
                None
            });
        }
        if record.start_pc > 0 && (record.start_pc as usize) < self.image.code().len() {
            self.pc = i64::from(record.start_pc);
        }
        self.calendar = Some(calendar);
        self.current_scene_alias.clone_from(&record.alias);
        Ok(record)
    }

    pub fn map_state(&self) -> &MapState {
        &self.map
    }
    pub fn map_wait(&self) -> Option<MapWait> {
        self.map_wait
    }
    pub fn consume_map_choice(&mut self, generation: u64, tag: i64) -> bool {
        if !(0..10).contains(&tag)
            || !self
                .map_wait
                .is_some_and(|wait| wait.generation == generation && wait.mask & (1u16 << tag) != 0)
        {
            return false;
        }
        self.map_wait = None;
        // The source's external map receipt can append at full operand
        // capacity; later opcode guards (not the input receipt) own limits.
        self.stack.push(tag);
        true
    }

    pub fn stage_state(&self) -> &StageState {
        &self.stage
    }
    pub fn stage_wait(&self) -> Option<StageWait> {
        self.stage_wait
    }

    /// The actual host acknowledges completed presentation and any required
    /// release delivery; the VM does not guess that a transition has painted.
    pub fn complete_stage_wait(&mut self, generation: u64) -> bool {
        if !self
            .stage_wait
            .is_some_and(|wait| wait.generation == generation)
        {
            return false;
        }
        self.stage_wait = None;
        true
    }

    pub fn audio_state(&self) -> &AudioState {
        &self.audio
    }

    pub fn timer_snapshot(&self) -> TimerSnapshot {
        self.timer.snapshot()
    }
    pub fn tick_wait_ms(&mut self, generation: u64, delta_ms: i64) -> bool {
        self.timer.tick_ms(generation, delta_ms)
    }
    pub fn advance_timer(
        &mut self,
        generation: u64,
        delta_seconds: f64,
        skipping: bool,
    ) -> TimerAdvance {
        self.timer.advance(generation, delta_seconds, skipping)
    }

    pub fn choice_wait(&self) -> Option<&ChoiceWait> {
        self.choice.as_ref()
    }

    pub fn consume_choice(&mut self, epoch: u64, index: i64) -> bool {
        if !self
            .choice
            .as_ref()
            .is_some_and(|choice| choice.epoch == epoch && choice.enabled(index))
        {
            return false;
        }
        self.choice = None;
        // Source pushes the slot index; 0x2a, not selection, owns ret_reg.
        self.stack.push(index);
        true
    }

    pub fn snapshot(&self) -> Snapshot<'_> {
        Snapshot {
            pc: self.pc,
            stack: &self.stack,
            frames: &self.frames,
            ret_reg: self.ret_reg,
            executed: self.executed,
            stop: self.stop,
        }
    }

    /// reset_execution's pure stack/control fields. A bad signed function
    /// index resets PC to zero, which the next step refuses as a header.
    pub fn reset(&mut self, function_index: i64) {
        self.pc = usize::try_from(function_index)
            .ok()
            .and_then(|i| self.image.functions().get(i))
            .map_or(0, |f| f.entry_pc as i64);
        self.stack.clear();
        self.frames.clear();
        self.named_callers.clear();
        self.popped_cells.fill(0);
        self.popped_overflow.clear();
        self.ret_reg = 0;
        self.executed = 0;
        self.stop = None;
        self.choice = None;
        self.timer.reset();
        self.audio = AudioState::new();
        self.stage = StageState::new();
        self.stage_wait = None;
        self.map = MapState::new();
        self.map_wait = None;
        self.flow = FlowState::new();
        if let Some(text) = &mut self.text {
            text.reset();
        }
    }

    fn pop(&mut self) -> i64 {
        let Some(value) = self.stack.pop() else {
            return 0;
        };
        if self.has_named_call() {
            let index = self.stack.len();
            if let Some(cell) = self.popped_cells.get_mut(index) {
                *cell = value;
            } else {
                // Map input is allowed to push past the normal source stack
                // guard. Retain rare overflow cells without penalizing the
                // ordinary fixed operand history.
                self.popped_overflow.insert(index, value);
            }
        }
        value
    }

    /// Resolve source decoded direct/dynamic names. Cross-image resolution
    /// is bounded by parsed image admission and the explicit host resolver.
    /// Capacity failure precedes lookup and no partial image is installed.
    fn named_target(&self) -> Result<Option<NamedTarget<'a>>, Stop> {
        if self.stack.is_empty()
            || self.stack.len() >= STACK_LIMIT
            || self.frames.len() >= FRAME_LIMIT
        {
            return Ok(None);
        }
        let index = *self.stack.last().expect("checked nonempty stack");
        let target = if index & 0x8000_0000 != 0 {
            self.str_vars
                .get(&(index & 0x7fff_ffff))
                .cloned()
                .unwrap_or_default()
        } else {
            self.resolve_string(index)
        };
        let mut external = None;
        let name = if let Some((prefix, name)) = target.split_once("::") {
            if !prefix.is_empty() {
                if !prefix.is_ascii()
                    || prefix.len() != 7
                    || !prefix[..3].eq_ignore_ascii_case("scr")
                    || !prefix[3..].bytes().all(|b| b.is_ascii_digit())
                {
                    return Ok(None);
                }
                let id = prefix[3..].parse::<u32>().expect("four decimal digits");
                if id != self.image.id() {
                    let Some(resolver) = self.script_resolver else {
                        return Err(Stop::UnsupportedNamedTarget);
                    };
                    let Some(resolved) = resolver.image(id) else {
                        return Ok(None);
                    };
                    let Some(image) = ScriptImage::parse(resolved.bytes) else {
                        return Ok(None);
                    };
                    if image.id() != id {
                        return Ok(None);
                    }
                    external = Some((image, resolved.authored_digest));
                }
            }
            name
        } else {
            &target
        };
        let image = external.as_ref().map_or(&self.image, |(image, _)| image);
        let pc = image
            .functions()
            .iter()
            .enumerate()
            .find(|(index, f)| {
                image.decoded_function_name(*index) == Some(name)
                    && f.entry_pc + 2 <= f.end_pc
                    && f.end_pc <= image.code().len()
            })
            .map(|(_, f)| f.entry_pc as i64);
        if pc.is_some()
            && let Some((_, digest)) = &external
            && self
                .text
                .as_ref()
                .is_some_and(|text| text.image_digest().is_some())
            && digest.is_none()
        {
            // A real target was found, but hosted identity is unavailable.
            // Refuse before consuming operands or installing the new image.
            return Err(Stop::ExternalTextDigestNotBound);
        }
        Ok(pc.map(|pc| NamedTarget { pc, external }))
    }

    fn push_frame(&mut self) {
        self.frames.push(RelativeFrame {
            words: [
                self.image.id() as i32,
                self.image.checksum() as i32,
                self.pc as i32,
                0,
                self.stack.len() as i32,
                self.ret_reg as i32,
            ],
        });
    }

    fn return_named(&mut self, frame: RelativeFrame) {
        let saved = frame.words[4] as usize;
        let value = if self.stack.len() > saved {
            self.pop()
        } else {
            0
        };
        let caller = self
            .named_callers
            .pop()
            .expect("named caller at matching frame depth");
        if let Some((image, digest)) = caller.image {
            self.image = image;
            if let Some(text) = &mut self.text {
                text.replace_image_digest(digest);
            }
        }
        self.pc = i64::from(frame.words[2]);
        self.ret_reg = i64::from(frame.words[5]);
        while self.stack.len() < saved {
            self.stack.push(
                self.popped_cells
                    .get(self.stack.len())
                    .copied()
                    .or_else(|| self.popped_overflow.get(&self.stack.len()).copied())
                    .unwrap_or(0),
            );
        }
        while self.stack.len() > saved {
            self.pop();
        }
        self.stack.push(value);
        if !self.has_named_call() {
            self.popped_cells.fill(0);
            self.popped_overflow.clear();
        }
    }

    fn fault(&mut self, pc: i64, reason: Stop) -> bool {
        self.pc = pc;
        self.stop = Some(reason);
        false
    }

    /// Execute a single qualified instruction. Legacy step() returns true
    /// even for a successful terminal RET/HALT, and false for a fault/already
    /// halted state. Header/limit faults precede the instruction counter;
    /// taken invalid branches/calls fault after that counter is incremented.
    pub fn step(&mut self) -> bool {
        self.step_inner(None, None, None, None)
    }

    pub fn step_with_text(&mut self, host: &dyn TextHost) -> bool {
        self.step_inner(Some(host), None, None, None)
    }

    pub fn step_with_services(
        &mut self,
        text: Option<&dyn TextHost>,
        audio: Option<&dyn AudioHost>,
        stage: Option<&dyn StageHost>,
        flow: Option<&dyn FlowHost>,
    ) -> bool {
        self.step_inner(text, audio, stage, flow)
    }

    fn step_inner(
        &mut self,
        host: Option<&dyn TextHost>,
        audio_host: Option<&dyn AudioHost>,
        stage_host: Option<&dyn StageHost>,
        flow_host: Option<&dyn FlowHost>,
    ) -> bool {
        if self.stop.is_some()
            || self.choice.is_some()
            || self.timer.blocked()
            || self.stage_wait.is_some()
            || self.map_wait.is_some()
            || self.flow.wait.is_some()
            || self
                .text
                .as_ref()
                .is_some_and(|text| text.barrier().is_some())
        {
            return false;
        }
        let cur_pc = self.pc;
        let ins = match self.image.instruction(cur_pc) {
            Ok(ins) => ins,
            Err(DecodeError::InvalidPc) => return self.fault(cur_pc, Stop::InvalidPc),
            Err(DecodeError::TruncatedImmediate) => {
                return self.fault(cur_pc, Stop::TruncatedImmediate);
            }
        };
        let op = ins.opcode;
        if !matches!(op, 0x00..=0x0b | 0x0e..=0x10 | 0x13..=0x2b | 0x30 | 0x40..=0x98) {
            // Outside this slice do not pretend the instruction executed or
            // consume its operand; this is deliberately not a legacy fault
            // classification for otherwise implemented opcodes (e.g. mode switch).
            return self.fault(cur_pc, Stop::UnsupportedOpcode(op));
        }
        // Exact subset of GROWING_STACK_OPS present in this family.
        if matches!(op, 0x01 | 0x08 | 0x0a | 0x2b | 0x6e..=0x71 | 0x73..=0x75 | 0x77 | 0x92 | 0x94)
            && self.stack.len() >= STACK_LIMIT
        {
            return self.fault(cur_pc, Stop::OperandStackLimit);
        }
        if op == 0x06 && (self.frames.len() >= FRAME_LIMIT || self.stack.len() > STACK_LIMIT) {
            return self.fault(cur_pc, Stop::CallStackLimit);
        }
        if matches!(op, 0x48 | 0x6d..=0x75 | 0x81..=0x82) {
            let Some(calendar) = &self.calendar else {
                return self.fault(cur_pc, Stop::CalendarNotBound);
            };
            if op == 0x6d {
                let mmdd = *self.stack.last().unwrap_or(&0);
                let (_, _, hour, minute) = calendar.snapshot().0.parts();
                let valid = u8::try_from(mmdd / 100)
                    .ok()
                    .zip(u8::try_from(mmdd % 100).ok())
                    .and_then(|(month, day)| Date::new(month, day, hour, minute));
                if valid.is_none() {
                    return self.fault(cur_pc, Stop::UnsupportedCalendarDate(mmdd));
                }
            }
        }
        if matches!(op, 0x40..=0x47 | 0x49..=0x4a) {
            let Some(text) = &self.text else {
                return self.fault(cur_pc, Stop::TextHostNotBound);
            };
            if op == 0x40 && host.is_none() {
                return self.fault(cur_pc, Stop::TextHostNotBound);
            }
            if !text.can_dispatch(op, *self.stack.last().unwrap_or(&0)) {
                return self.fault(cur_pc, Stop::TextGenerationExhausted);
            }
        }
        if matches!(op, 0x22 | 0x23) && self.system_flags.is_none() {
            return self.fault(cur_pc, Stop::SystemFlagsNotBound);
        }
        if op == 0x78 && self.choice_epoch == u64::MAX {
            return self.fault(cur_pc, Stop::ChoiceGenerationExhausted);
        }
        if op == 0x48 && !self.timer.can_start() {
            return self.fault(cur_pc, Stop::TimerGenerationExhausted);
        }
        let calendar_plan = if matches!(op, 0x6d | 0x72 | 0x81 | 0x82) {
            let mut calendar = self.calendar.as_ref().expect("checked calendar").clone();
            let value = *self.stack.last().unwrap_or(&0);
            match op {
                0x6d => assert!(calendar.set_date((value / 100) as u8, (value % 100) as u8)),
                0x72 => calendar.set_time(value / 100, value % 100),
                0x81 => calendar.add_days(value),
                0x82 => calendar.add_minutes(value),
                _ => unreachable!(),
            }
            let (month, day, hour, minute) = calendar.snapshot().0.parts();
            let command = if matches!(op, 0x6d | 0x81) {
                CalendarNotification::DateSet { month, day }
            } else {
                CalendarNotification::TimeSet { hour, minute }
            };
            if let Some(stage) = stage_host
                && !stage.accepts_calendar(&self.image, &calendar, command)
            {
                return self.fault(cur_pc, Stop::UnsupportedStageCommand(op));
            }
            Some((calendar, command))
        } else {
            None
        };
        let audio_plan = if matches!(op,0x4b..=0x5b|0x83|0x8a..=0x8f) {
            let plan = self.audio.plan(op, &self.stack);
            if let Some(command) = plan.command {
                let Some(audio) = audio_host else {
                    return self.fault(cur_pc, Stop::AudioHostNotBound);
                };
                if !audio.accepts(&command) {
                    return self.fault(cur_pc, Stop::UnsupportedAudioCommand(op));
                }
            }
            Some(plan)
        } else {
            None
        };
        let stage_plan = if matches!(op,0x5c..=0x6c|0x76|0x84..=0x89|0x91|0x93|0x95..=0x98) {
            let plan = self.stage.plan(op, &self.stack);
            if plan.commits() && self.stage_generation == u64::MAX {
                return self.fault(cur_pc, Stop::StageGenerationExhausted);
            }
            if plan.events.iter().flatten().next().is_some() {
                let Some(stage) = stage_host else {
                    return self.fault(cur_pc, Stop::StageHostNotBound);
                };
                if !plan.events.iter().flatten().all(|event| {
                    stage.accepts_at(
                        &self.image,
                        &event.state,
                        self.calendar.as_ref(),
                        &event.command,
                    )
                }) {
                    return self.fault(cur_pc, Stop::UnsupportedStageCommand(op));
                }
            }
            Some(plan)
        } else {
            None
        };
        let rain_plan = stage_plan
            .as_ref()
            .filter(|plan| plan.rain_recheck())
            .and_then(|plan| {
                self.audio
                    .rain_plan(plan.final_state.rain_pair(self.audio.rain_audio_id))
            });
        if let Some(command) = rain_plan.and_then(|plan| plan.command) {
            let Some(audio) = audio_host else {
                return self.fault(cur_pc, Stop::AudioHostNotBound);
            };
            if !audio.accepts(&command) {
                return self.fault(cur_pc, Stop::UnsupportedAudioCommand(op));
            }
        }
        let map_request = if op == 0x80 {
            let Some(generation) = self.map_generation.checked_add(1) else {
                return self.fault(cur_pc, Stop::MapGenerationExhausted);
            };
            let wait = MapWait {
                generation,
                script_id: self.image.id(),
                site: cur_pc,
                mask: self.map.effective_mask(),
            };
            let Some(host) = stage_host else {
                return self.fault(cur_pc, Stop::MapHostNotBound);
            };
            if !host.accepts_map(&self.image, &wait) {
                return self.fault(cur_pc, Stop::UnsupportedMapRequest);
            }
            Some(wait)
        } else {
            None
        };
        let bgm_unlock = if op == 0x90 {
            let track = *self.stack.last().unwrap_or(&0);
            if (1..=20).contains(&track) {
                let Some(audio) = audio_host else {
                    return self.fault(cur_pc, Stop::AudioHostNotBound);
                };
                if !audio.accepts_bgm_unlock(&self.image, track as u8) {
                    return self.fault(cur_pc, Stop::UnsupportedAudioCommand(op));
                }
                Some(track as u8)
            } else {
                None
            }
        } else {
            None
        };
        let flow_command = match op {
            0x30 => Some(FlowCommand::Scene(
                self.resolve_string(*self.stack.last().unwrap_or(&0)),
            )),
            0x79 => Some(FlowCommand::Opening { id: 0 }),
            0x7a => self
                .stack
                .last()
                .copied()
                .filter(|value| (0..4).contains(value))
                .map(|value| FlowCommand::Ending {
                    variant: value as u8,
                }),
            0x7b => Some(FlowCommand::ReturnToTitle),
            0x7c => Some(FlowCommand::Rhythm {
                raw_song_id: *self.stack.last().unwrap_or(&0),
            }),
            _ => None,
        };
        if let Some(command) = &flow_command {
            if self.flow_generation == u64::MAX {
                return self.fault(cur_pc, Stop::FlowGenerationExhausted);
            }
            let Some(host) = flow_host else {
                return self.fault(cur_pc, Stop::FlowHostNotBound);
            };
            if !host.accepts(&self.image, command) {
                return self.fault(cur_pc, Stop::UnsupportedFlowCommand(op));
            }
        }
        let named_target = if op == 0x07 {
            match self.named_target() {
                Ok(target) => target,
                Err(reason) => return self.fault(cur_pc, reason),
            }
        } else {
            None
        };
        self.executed += 1;
        self.pc = ins.next_pc as i64;
        let imm = i64::from(ins.immediate.unwrap_or(0));
        match op {
            0x00 => (),
            0x01 => self.stack.push(imm),
            0x02 => {
                self.pop();
            }
            0x03..=0x05 => {
                // JMP never pops; JZ/JNZ pop even when the branch is invalid.
                // Untaken targets are not inspected.
                let taken = op == 0x03 || (self.pop() == 0) == (op == 0x04);
                if taken {
                    let target = cur_pc + imm;
                    if self.image.instruction_end(target).is_none() {
                        return self.fault(cur_pc, Stop::InvalidJumpTarget);
                    }
                    self.pc = target;
                }
            }
            0x06 => {
                let target = cur_pc + imm;
                if self.image.instruction_end(target).is_none() {
                    return self.fault(cur_pc, Stop::InvalidCallTarget);
                }
                self.push_frame();
                self.pc = target;
            }
            0x07 => {
                if let Some(target) = named_target {
                    self.push_frame();
                    let caller = target.external.map(|(image, digest)| {
                        let old_digest = self.text.as_mut().and_then(|text| {
                            // An analysis session never acquires hosted read identity.
                            let next = text.image_digest().and(digest);
                            text.replace_image_digest(next)
                        });
                        (std::mem::replace(&mut self.image, image), old_digest)
                    });
                    self.named_callers.push(NamedCaller {
                        depth: self.frames.len(),
                        image: caller,
                    });
                    self.ret_reg = 0;
                    self.pop();
                    self.pc = target.pc;
                } else {
                    self.stop = Some(Stop::UnresolvedNamedCall);
                }
            }
            0x08 => {
                if let Some(&top) = self.stack.last() {
                    self.stack.push(top);
                }
            }
            0x09 => {
                let n = self.stack.len();
                if n >= 2 {
                    let a = self.pop();
                    let b = self.pop();
                    self.stack.push(a);
                    self.stack.push(b);
                }
            }
            0x0a => {
                let n = self.stack.len();
                if n >= 2 {
                    self.stack.push(self.stack[n - 2]);
                }
            }
            0x0b => {
                let n = self.stack.len();
                if n >= 3 {
                    // Source pop order is visible to named caller restoration.
                    let a = self.pop();
                    let b = self.pop();
                    let c = self.pop();
                    self.stack.push(b);
                    self.stack.push(c);
                    self.stack.push(a);
                }
            }
            0x0e => {
                if let Some(frame) = self.frames.pop() {
                    if self
                        .named_callers
                        .last()
                        .is_some_and(|caller| caller.depth == self.frames.len() + 1)
                    {
                        self.return_named(frame);
                    } else {
                        self.pc = i64::from(frame.words[2]);
                    }
                } else {
                    self.stop = Some(Stop::Return);
                }
            }
            0x0f => self.stop = Some(Stop::Halt),
            0x10 => {
                let value = self.pop();
                self.stack.push(i64::from(value == 0));
            }
            0x13..=0x1f => {
                let b = self.pop();
                let a = self.pop();
                // Source operands are GDScript int (signed64), not the
                // signed32 words used for immediates or saved CALL frames.
                let result = match op {
                    0x13 => a.wrapping_mul(b),
                    0x14 => {
                        if b == 0 {
                            0
                        } else {
                            a.wrapping_div(b)
                        }
                    }
                    0x15 => {
                        if b == 0 {
                            0
                        } else {
                            a.wrapping_rem(b)
                        }
                    }
                    0x16 => a.wrapping_add(b),
                    0x17 => a.wrapping_sub(b),
                    0x18 => i64::from(a < b),
                    0x19 => i64::from(a <= b),
                    0x1a => i64::from(a > b),
                    0x1b => i64::from(a >= b),
                    0x1c => i64::from(a == b),
                    0x1d => i64::from(a != b),
                    0x1e => i64::from(a != 0 && b != 0),
                    0x1f => i64::from(a != 0 || b != 0),
                    _ => unreachable!("qualified arithmetic selector"),
                };
                self.stack.push(result);
            }
            0x20 | 0x24 => {
                // Source pops the value before the signed index; PackedInt32Array
                // truncates a signed64 stack value to its low signed32 word.
                let value = self.pop() as i32;
                let index = self.pop();
                let bank = if op == 0x20 {
                    &mut self.flags
                } else {
                    &mut self.vars
                };
                if let Ok(index) = usize::try_from(index)
                    && let Some(cell) = bank.get_mut(index)
                {
                    *cell = value;
                }
            }
            0x21 | 0x27 => {
                let index = self.pop();
                let bank = if op == 0x21 { &self.flags } else { &self.vars };
                let value = usize::try_from(index)
                    .ok()
                    .and_then(|i| bank.get(i))
                    .copied()
                    .unwrap_or(0);
                self.stack.push(i64::from(value));
            }
            0x22 => {
                let enabled = self.pop() != 0;
                let index = self.pop();
                self.system_flags
                    .as_ref()
                    .expect("checked profile binding")
                    .set(index, enabled);
            }
            0x23 => {
                let index = self.pop();
                self.stack.push(i64::from(
                    self.system_flags
                        .as_ref()
                        .expect("checked profile binding")
                        .get(index),
                ));
            }
            0x25 | 0x26 => {
                let index = self.pop();
                if let Ok(index) = usize::try_from(index)
                    && let Some(cell) = self.vars.get_mut(index)
                {
                    *cell = if op == 0x25 {
                        cell.wrapping_add(1)
                    } else {
                        cell.wrapping_sub(1)
                    };
                }
            }
            0x28 => {
                let source = self.pop();
                let index = self.pop();
                let value = self.resolve_string(source);
                self.str_vars.insert(index, value);
            }
            0x29 => {
                let value = self.pop();
                self.stack.push(value);
            }
            0x2a => self.ret_reg = self.pop(),
            0x2b => self.stack.push(self.ret_reg),
            0x30 | 0x79..=0x7c => {
                if op == 0x7a && flow_command.is_none() {
                    if !self.stack.is_empty() {
                        self.pop();
                    }
                    self.stop = Some(Stop::InvalidEndingVariant);
                    return true;
                }
                let command = flow_command.expect("qualified flow command");
                if matches!(op, 0x30 | 0x7a | 0x7c) {
                    self.pop();
                }
                self.flow_generation += 1;
                let generation = self.flow_generation;
                match &command {
                    FlowCommand::Scene(name) => {
                        // Source emits from a halted image; the host owns
                        // actual scene-table lookup and replacement.
                        self.flow.scene_request = Some(name.clone());
                        self.stop = Some(Stop::SceneTransferRequested);
                    }
                    FlowCommand::Opening { .. } => {
                        self.flow.wait = Some(FlowWait {
                            generation,
                            kind: FlowWaitKind::Media(MediaKind::Opening),
                        })
                    }
                    FlowCommand::Ending { .. } => {
                        self.flow.wait = Some(FlowWait {
                            generation,
                            kind: FlowWaitKind::Media(MediaKind::Ending),
                        })
                    }
                    FlowCommand::Rhythm { raw_song_id } => {
                        self.flow.pending_song_id = *raw_song_id;
                        self.flow.wait = Some(FlowWait {
                            generation,
                            kind: FlowWaitKind::Rhythm,
                        });
                    }
                    FlowCommand::ReturnToTitle => (),
                }
                flow_host.expect("checked flow host").command(
                    &self.image,
                    &self.flow,
                    self.stop.is_some(),
                    FlowRequest {
                        generation,
                        command,
                    },
                );
                if op == 0x7b {
                    self.stop = Some(Stop::ReturnToTitle);
                }
                // Source GOTO_SCENE is the exceptional counted false return,
                // even when an external handler eventually installs a scene.
                if op == 0x30 {
                    return false;
                }
            }
            0x40 => {
                let operand = self.pop();
                self.text.as_mut().expect("checked text binding").dispatch(
                    &self.image,
                    operand,
                    host.expect("checked text host"),
                    self.calendar.as_mut().expect("calendar with text binding"),
                    |template| strings::interpolate(&template, &self.str_vars),
                );
            }
            0x41 => self.text.as_mut().expect("checked text binding").newline(),
            0x42 => self.text.as_mut().expect("checked text binding").clear(),
            0x43 | 0x44 => self
                .text
                .as_mut()
                .expect("checked text binding")
                .set_visible(op == 0x43),
            0x45 => {
                let speed = self.pop();
                self.text
                    .as_mut()
                    .expect("checked text binding")
                    .set_speed(speed);
            }
            0x46 => {
                let novel = self.pop() != 0;
                self.text
                    .as_mut()
                    .expect("checked text binding")
                    .set_novel_mode(novel);
            }
            0x47 => {
                let row = self.pop();
                let column = self.pop();
                self.text
                    .as_mut()
                    .expect("checked text binding")
                    .position(column, row);
            }
            0x48 => {
                let ms = self.pop();
                self.calendar
                    .as_mut()
                    .expect("checked timer calendar")
                    .add_script_time(ms);
                self.timer.start(ms);
            }
            0x49 => self
                .text
                .as_mut()
                .expect("checked text binding")
                .wait_click(),
            0x4a => {
                let enabled = self.pop() != 0;
                self.text
                    .as_mut()
                    .expect("checked text binding")
                    .set_override(enabled);
            }
            0x4b..=0x5b | 0x83 | 0x8a..=0x8f => {
                let plan = audio_plan.expect("qualified audio plan");
                for _ in 0..plan.operands {
                    self.pop();
                }
                self.audio.apply(plan, &self.image, audio_host);
            }
            0x5c..=0x6c | 0x76 | 0x84..=0x89 | 0x91 | 0x93 | 0x95..=0x98 => {
                let plan = stage_plan.expect("qualified stage plan");
                for _ in 0..plan.operands {
                    self.pop();
                }
                for event in plan.events.iter().flatten() {
                    let host = stage_host.expect("checked stage host");
                    self.stage = event.state;
                    match event.command {
                        StageCommand::Notify(command) => {
                            host.notify(&self.image, &self.stage, command)
                        }
                        StageCommand::Commit(command) => {
                            self.stage_generation += 1;
                            let generation = self.stage_generation;
                            if host.commit_at(
                                &self.image,
                                &self.stage,
                                self.calendar.as_ref(),
                                generation,
                                command,
                            ) == StageDisposition::AwaitPresentation
                            {
                                self.stage_wait = Some(StageWait {
                                    generation,
                                    commit: command,
                                });
                            }
                        }
                    }
                }
                self.stage = plan.final_state;
                // Full stage commit and intensity writes emit rain only after
                // the stage signal and only if the selector actually changes.
                if let Some(plan) = rain_plan {
                    self.audio.apply(plan, &self.image, audio_host);
                }
            }
            0x90 => {
                self.pop();
                if let Some(track) = bgm_unlock {
                    audio_host
                        .expect("checked BGM unlock host")
                        .bgm_unlocked(&self.image, track);
                }
            }
            0x77 => self.stack.push(self.stage.place_id),
            0x92 => self.stack.push(self.stage.rain_intensity),
            0x94 => self.stack.push(self.stage.rain_tier()),
            0x7d => self.map.enabled.fill(false),
            0x7e => self.map.enabled.fill(true),
            0x7f => {
                let enabled = self.pop() != 0;
                let index = self.pop();
                if let Ok(index) = usize::try_from(index)
                    && let Some(cell) = self.map.enabled.get_mut(index)
                {
                    *cell = enabled;
                }
            }
            0x80 => {
                let wait = map_request.expect("checked map host");
                self.map_generation = wait.generation;
                self.map_wait = Some(wait);
                stage_host
                    .expect("checked map host")
                    .map_requested(&self.image, wait);
            }
            0x78 => {
                let c3 = self.pop();
                let c2 = self.pop();
                let c1 = self.pop();
                let c0 = self.pop();
                let operands = [c0, c1, c2, c3];
                let labels = operands.map(|operand| self.resolve_string(operand));
                self.choice_epoch += 1;
                self.choice = Some(ChoiceWait {
                    epoch: self.choice_epoch,
                    script_id: self.image.id(),
                    site: cur_pc,
                    operands,
                    labels,
                });
            }
            0x6d | 0x72 | 0x81 | 0x82 => {
                self.pop();
                let (calendar, command) = calendar_plan.expect("checked calendar plan");
                self.calendar = Some(calendar);
                if let Some(stage) = stage_host {
                    stage.calendar_changed(
                        &self.image,
                        self.calendar.as_ref().expect("committed calendar"),
                        command,
                    );
                }
            }
            0x6e..=0x71 | 0x73..=0x75 => {
                let date = self
                    .calendar
                    .as_ref()
                    .expect("bound calendar checked before dispatch")
                    .snapshot()
                    .0;
                let (month, day, hour, minute) = date.parts();
                let (month, day, hour, minute) = (
                    i64::from(month),
                    i64::from(day),
                    i64::from(hour),
                    i64::from(minute),
                );
                self.stack.push(match op {
                    0x6e => month * 100 + day,
                    0x6f => month,
                    0x70 => day,
                    0x71 => date.weekday(),
                    0x73 => hour * 100 + minute,
                    0x74 => hour,
                    0x75 => minute,
                    _ => unreachable!(),
                });
            }
            _ => unreachable!("qualified opcode checked before dispatch"),
        }
        true
    }

    /// Bounded equivalent of the legacy pure run_steps loop: count only true
    /// step results, including a terminal instruction but excluding fault.
    pub fn run_steps(&mut self, max: usize) -> usize {
        let mut ran = 0;
        while ran < max && self.step() {
            ran += 1;
        }
        ran
    }
}
