//! Executable SR01 families: relative and same-image named control transfer, operand stack,
//! return register, signed arithmetic/logic, valid authored calendar and
//! explicit text barriers. No external script lookup or actual host rendering.
#![forbid(unsafe_code)]

use std::{cell::Cell, rc::Rc};

use super::{
    calendar::{Calendar, Date},
    image::{DecodeError, ScriptImage},
    text::{ReadKey, TextHost, TextSession},
};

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
    /// Direct same-image ASCII calls are qualified; external image lookup,
    /// dynamic string targets and unqualified decoded names are not.
    UnsupportedNamedTarget,
    /// Calendar arithmetic is qualified only with an explicitly bound valid date.
    CalendarNotBound,
    TextHostNotBound,
    SystemFlagsNotBound,
    TextGenerationExhausted,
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

pub struct Vm<'a> {
    image: ScriptImage<'a>,
    pc: i64,
    stack: Vec<i64>,
    frames: Vec<RelativeFrame>,
    named_depths: Vec<usize>,
    popped_cells: [i64; STACK_LIMIT],
    ret_reg: i64,
    flags: [i32; SLOT_BANK_LEN],
    vars: [i32; SLOT_BANK_LEN],
    system_flags: Option<SystemFlags>,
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
            named_depths: Vec::new(),
            popped_cells: [0; STACK_LIMIT],
            ret_reg: 0,
            flags: [0; SLOT_BANK_LEN],
            vars: [0; SLOT_BANK_LEN],
            system_flags: None,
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

    pub fn has_named_call(&self) -> bool {
        !self.named_depths.is_empty()
    }

    /// The two independent slot-local signed32 banks. Execution reset does
    /// not erase them; system/profile flags and dynamic strings are separate.
    pub fn slot_banks(&self) -> (&[i32; SLOT_BANK_LEN], &[i32; SLOT_BANK_LEN]) {
        (&self.flags, &self.vars)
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
        self.named_depths.clear();
        self.popped_cells.fill(0);
        self.ret_reg = 0;
        self.executed = 0;
        self.stop = None;
        if let Some(text) = &mut self.text {
            text.reset();
        }
    }

    fn pop(&mut self) -> i64 {
        let Some(value) = self.stack.pop() else {
            return 0;
        };
        if self.has_named_call() {
            self.popped_cells[self.stack.len()] = value;
        }
        value
    }

    /// Resolve only the source's direct, same-image ASCII name domain. Source
    /// unresolved (including malformed prefix) is distinct from an unported
    /// external/dynamic target. Capacity failure happens before target lookup.
    fn named_target(&self) -> Result<Option<i64>, Stop> {
        if self.stack.is_empty()
            || self.stack.len() >= STACK_LIMIT
            || self.frames.len() >= FRAME_LIMIT
        {
            return Ok(None);
        }
        let index = *self.stack.last().expect("checked nonempty stack");
        if index & 0x8000_0000 != 0 {
            return Err(Stop::UnsupportedNamedTarget);
        }
        let raw = self.image.raw_string(index).unwrap_or_default();
        if !raw.is_ascii()
            || self
                .image
                .functions()
                .iter()
                .any(|f| !f.raw_name.is_ascii())
        {
            return Err(Stop::UnsupportedNamedTarget);
        }
        let target = std::str::from_utf8(raw).expect("qualified ASCII");
        let name = if let Some((prefix, name)) = target.split_once("::") {
            if !prefix.is_empty() {
                if prefix.len() != 7
                    || !prefix[..3].eq_ignore_ascii_case("scr")
                    || !prefix[3..].bytes().all(|b| b.is_ascii_digit())
                {
                    return Ok(None);
                }
                let id = prefix[3..].parse::<u32>().expect("four decimal digits");
                if id != self.image.id() {
                    return Err(Stop::UnsupportedNamedTarget);
                }
            }
            name
        } else {
            target
        };
        Ok(self
            .image
            .functions()
            .iter()
            .find(|f| {
                f.raw_name == name.as_bytes()
                    && f.entry_pc + 2 <= f.end_pc
                    && f.end_pc <= self.image.code().len()
            })
            .map(|f| f.entry_pc as i64))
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
        self.named_depths.pop();
        self.pc = i64::from(frame.words[2]);
        self.ret_reg = i64::from(frame.words[5]);
        while self.stack.len() < saved {
            self.stack.push(self.popped_cells[self.stack.len()]);
        }
        while self.stack.len() > saved {
            self.pop();
        }
        self.stack.push(value);
        if !self.has_named_call() {
            self.popped_cells.fill(0);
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
        self.step_inner(None)
    }

    pub fn step_with_text(&mut self, host: &dyn TextHost) -> bool {
        self.step_inner(Some(host))
    }

    fn step_inner(&mut self, host: Option<&dyn TextHost>) -> bool {
        if self.stop.is_some()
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
        if !matches!(op, 0x00..=0x0b | 0x0e..=0x10 | 0x13..=0x27 | 0x29..=0x2b | 0x40..=0x42 | 0x45 | 0x49..=0x4a | 0x6d..=0x75 | 0x81..=0x82)
        {
            // Outside this slice do not pretend the instruction executed or
            // consume its operand; this is deliberately not a legacy fault
            // classification for otherwise implemented opcodes (e.g. mode switch).
            return self.fault(cur_pc, Stop::UnsupportedOpcode(op));
        }
        // Exact subset of GROWING_STACK_OPS present in this family.
        if matches!(op, 0x01 | 0x08 | 0x0a | 0x2b | 0x6e..=0x71 | 0x73..=0x75)
            && self.stack.len() >= STACK_LIMIT
        {
            return self.fault(cur_pc, Stop::OperandStackLimit);
        }
        if op == 0x06 && (self.frames.len() >= FRAME_LIMIT || self.stack.len() > STACK_LIMIT) {
            return self.fault(cur_pc, Stop::CallStackLimit);
        }
        if matches!(op, 0x6d..=0x75 | 0x81..=0x82) {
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
        if matches!(op, 0x40..=0x42 | 0x45 | 0x49..=0x4a) {
            let Some(text) = &self.text else {
                return self.fault(cur_pc, Stop::TextHostNotBound);
            };
            if op == 0x40 && host.is_none() {
                return self.fault(cur_pc, Stop::TextHostNotBound);
            }
            if !text.can_dispatch(op) {
                return self.fault(cur_pc, Stop::TextGenerationExhausted);
            }
        }
        if matches!(op, 0x22 | 0x23) && self.system_flags.is_none() {
            return self.fault(cur_pc, Stop::SystemFlagsNotBound);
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
                    self.named_depths.push(self.frames.len());
                    self.ret_reg = 0;
                    self.pop();
                    self.pc = target;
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
                    if self.named_depths.last() == Some(&(self.frames.len() + 1)) {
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
            0x29 => {
                let value = self.pop();
                self.stack.push(value);
            }
            0x2a => self.ret_reg = self.pop(),
            0x2b => self.stack.push(self.ret_reg),
            0x40 => {
                let operand = self.pop();
                self.text.as_mut().expect("checked text binding").dispatch(
                    &self.image,
                    operand,
                    host.expect("checked text host"),
                    self.calendar.as_mut().expect("calendar with text binding"),
                );
            }
            0x41 => self.text.as_mut().expect("checked text binding").newline(),
            0x42 => self.text.as_mut().expect("checked text binding").clear(),
            0x45 => {
                let speed = self.pop();
                self.text
                    .as_mut()
                    .expect("checked text binding")
                    .set_speed(speed);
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
            0x6d | 0x72 | 0x81 | 0x82 => {
                let value = self.pop();
                let cal = self
                    .calendar
                    .as_mut()
                    .expect("bound calendar checked before dispatch");
                match op {
                    0x6d => {
                        assert!(cal.set_date((value / 100) as u8, (value % 100) as u8));
                    }
                    0x72 => cal.set_time(value / 100, value % 100),
                    0x81 => cal.add_days(value),
                    0x82 => cal.add_minutes(value),
                    _ => unreachable!(),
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
