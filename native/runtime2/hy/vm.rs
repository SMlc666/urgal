//! Executable SR01 families: relative control transfer, operand stack,
//! return register, signed arithmetic/logic, valid authored calendar and
//! explicit text barriers. No external script lookup or actual host rendering.
#![forbid(unsafe_code)]

use super::{
    calendar::{Calendar, Date},
    image::{DecodeError, ScriptImage},
    text::{ReadKey, TextHost, TextSession},
};

const STACK_LIMIT: usize = 256;
const FRAME_LIMIT: usize = 64;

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
    /// Calendar arithmetic is qualified only with an explicitly bound valid date.
    CalendarNotBound,
    TextHostNotBound,
    TextGenerationExhausted,
    /// Source can store invalid MMDD, outside the native valid-date domain.
    UnsupportedCalendarDate(i64),
    /// Explicit port boundary, not a claim that the predecessor lacked the op.
    UnsupportedOpcode(u16),
}

/// Relative CALL records exactly the six packed signed32 words used by SR01.
/// In this qualified family stack_base is zero and call_stack's return PC is
/// identical to frame word 2. RET_REL does not restore stack or return register.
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

pub struct Vm<'a> {
    image: ScriptImage<'a>,
    pc: i64,
    stack: Vec<i64>,
    frames: Vec<RelativeFrame>,
    ret_reg: i64,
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
            ret_reg: 0,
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
        self.ret_reg = 0;
        self.executed = 0;
        self.stop = None;
        if let Some(text) = &mut self.text {
            text.reset();
        }
    }

    fn pop(&mut self) -> i64 {
        self.stack.pop().unwrap_or(0)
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
        if !matches!(op, 0x00..=0x06 | 0x08..=0x0b | 0x0e..=0x10 | 0x13..=0x1f | 0x29..=0x2b | 0x40..=0x42 | 0x45 | 0x49..=0x4a | 0x6d..=0x75 | 0x81..=0x82)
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
                self.pc = target;
            }
            0x08 => {
                if let Some(&top) = self.stack.last() {
                    self.stack.push(top);
                }
            }
            0x09 => {
                let n = self.stack.len();
                if n >= 2 {
                    self.stack.swap(n - 2, n - 1);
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
                    // source pop a,b,c then push b,c,a: top unchanged.
                    self.stack.swap(n - 3, n - 2);
                }
            }
            0x0e => {
                if let Some(frame) = self.frames.pop() {
                    self.pc = i64::from(frame.words[2]);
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
