//! Frame-free pure CSX execution: an initial qualified VM opcode family.
//! Source: csx_vm.gd::step, _apply_operate/_apply_unary/_apply_compare,
//! _to_int/_to_float/is_truthy, scalar store and resolve_value. No host/call/constructor,
//! compound alias mutation or asynchronous state is synthesized.

use crate::{
    container::{ProgramAdmission, utf16},
    storage::{Fields, Value},
};

const MAX_STACK: usize = 65_536;
const MAX_DICTIONARY_ENTRIES: usize = 65_536;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lane {
    Global,
    Data,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Item {
    Value(Value),
    Ref { lane: Lane, name: String },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Step {
    Running,
    Halted,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Unsupported {
    Opcode(u8),
    Load { mode: u8, kind: u8 },
    CompoundValue,
    Utf16,
    StringNumericCoercion,
    RealStringFormat,
    IntegerConversion,
    SignedDivisionOverflow,
    ShiftCount(i64),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Error {
    IpRange(i64),
    IpBoundary(i64),
    StackLimit,
    StoreStackUnderflow {
        actual: usize,
    },
    StoreIndexLimit,
    StackUnderflow {
        operation: &'static str,
        required: usize,
        actual: usize,
    },
    StorageIndex {
        lane: Lane,
        index: i32,
    },
    InvalidTarget {
        operation: &'static str,
        target: i64,
    },
    Unsupported(Unsupported),
    AlreadyHalted,
    UnsupportedStopped,
}

impl From<Unsupported> for Error {
    fn from(value: Unsupported) -> Self {
        Self::Unsupported(value)
    }
}

pub struct PureVm<'a> {
    program: ProgramAdmission<'a>,
    globals: Fields,
    data: Fields,
    ip: i64,
    stack: Vec<Item>,
    executed: u64,
    returned: Option<Value>,
    unsupported_stopped: bool,
}

impl<'a> PureVm<'a> {
    /// Starts a frame-free, host-free instruction entry; no prologue or
    /// constructor is automatically dispatched.
    pub fn new(program: ProgramAdmission<'a>, ip: i64) -> Self {
        // Legacy initialization keeps the ordered indexed descriptor slots
        // distinct from its mutable name dictionaries. A duplicate name
        // updates the first dictionary position without altering slot order.
        let mut globals = Fields::default();
        let mut data = Fields::default();
        for entry in program.storage.globals.entries() {
            globals.set(entry.name.clone(), entry.value.clone());
        }
        for entry in program.storage.data.entries() {
            data.set(entry.name.clone(), entry.value.clone());
        }
        Self {
            program,
            globals,
            data,
            ip,
            stack: Vec::new(),
            executed: 0,
            returned: None,
            unsupported_stopped: false,
        }
    }
    pub fn ip(&self) -> i64 {
        self.ip
    }
    pub fn stack(&self) -> &[Item] {
        &self.stack
    }
    pub fn executed(&self) -> u64 {
        self.executed
    }
    pub fn returned(&self) -> Option<&Value> {
        self.returned.as_ref()
    }

    /// Name dictionaries retain source insertion order. Indexed operands
    /// still address the immutable original descriptor list.
    pub fn names(&self, lane: Lane) -> &Fields {
        match lane {
            Lane::Global => &self.globals,
            Lane::Data => &self.data,
        }
    }

    /// Resolve the live name-map entry. Missing names yield null, and an
    /// original duplicate index resolves to the same mutable named slot.
    pub fn resolve(&self, item: &Item) -> Result<Value, Unsupported> {
        let value = match item {
            Item::Value(v) => v,
            Item::Ref { lane, name } => self.names(*lane).get(name).unwrap_or(&Value::Null),
        };
        scalar(value)?;
        Ok(value.clone())
    }

    pub fn step(&mut self) -> Result<Step, Error> {
        if self.unsupported_stopped {
            return Err(Error::UnsupportedStopped);
        }
        if self.returned.is_some() {
            return Err(Error::AlreadyHalted);
        }
        let result = self.step_inner();
        if matches!(result, Err(Error::Unsupported(_))) {
            // This is an explicit unsupported-domain stop, not a claim that
            // the legacy VM would stop or an invented continuation.
            self.unsupported_stopped = true;
        }
        result
    }

    fn step_inner(&mut self) -> Result<Step, Error> {
        let image = self.program.code.image();
        if self.ip < 0 || self.ip >= image.bytes().len() as i64 {
            return Err(Error::IpRange(self.ip));
        }
        if self.stack.len() > MAX_STACK {
            return Err(Error::StackLimit);
        }
        if !image.is_instruction_boundary(self.ip) {
            return Err(Error::IpBoundary(self.ip));
        }
        let op = self.u8();
        self.executed += 1;
        match op {
            1 => {
                self.stack.pop();
            } // free on empty stack is a no-op
            2 => self.load()?,
            3 => self.store()?,
            6 => {
                let relative = self.i32();
                self.ip = self.target(relative, "jump")?;
                // Backward idle-input commitment is host/frame-specific and
                // cannot exist in this deliberately frame-free machine.
            }
            7 => {
                let condition = self.u8();
                let relative = self.i32();
                let target = self.target(relative, "cjump")?;
                self.require(1, "cjump")?;
                let value = self.pop_resolved()?;
                let yes = truthy(&value);
                if yes == (condition & 1 != 0) {
                    self.ip = target;
                    if condition & 2 != 0 {
                        self.push(boolean(yes));
                    }
                }
            }
            9 => {
                let kind = self.u8();
                let value = if kind != 1 && !self.stack.is_empty() {
                    self.pop_resolved()?
                } else {
                    Value::Integer(0)
                };
                self.returned = Some(value);
                return Ok(Step::Halted);
            }
            12 => {
                let kind = self.u8();
                self.require(2, "operate")?;
                let rhs = self.pop_resolved()?;
                let lhs = self.pop_resolved()?;
                self.push(operate(kind, lhs, rhs)?);
            }
            13 => {
                let kind = self.u8();
                self.require(1, "unary")?;
                let value = self.pop_resolved()?;
                self.push(unary(kind, value)?);
            }
            14 => {
                let kind = self.u8();
                self.require(2, "compare")?;
                let rhs = self.pop_resolved()?;
                let lhs = self.pop_resolved()?;
                self.push(compare(kind, lhs, rhs)?);
            }
            _ => return Err(Unsupported::Opcode(op).into()),
        }
        if self.stack.len() > MAX_STACK {
            return Err(Error::StackLimit);
        }
        Ok(Step::Running)
    }

    // Admission proves the consumed instruction operands are present.
    fn read<const N: usize>(&mut self) -> [u8; N] {
        let start = self.ip as usize;
        let bytes = self.program.code.image().bytes()[start..start + N]
            .try_into()
            .expect("validated immediate span");
        self.ip += N as i64;
        bytes
    }
    fn u8(&mut self) -> u8 {
        self.read::<1>()[0]
    }
    fn i32(&mut self) -> i32 {
        i32::from_le_bytes(self.read())
    }
    fn string(&mut self) -> Result<String, Error> {
        let length = self.i32();
        if length == i32::MIN {
            let index = self.i32() as usize;
            return Ok(self.program.code.const_strings()[index].clone());
        }
        let start = self.ip as usize;
        let end = start + length as usize * 2;
        self.ip = end as i64;
        utf16(&self.program.code.image().bytes()[start..end]).map_err(|_| Unsupported::Utf16.into())
    }
    fn load(&mut self) -> Result<(), Error> {
        let mode = self.u8();
        let kind = self.u8();
        match mode {
            0 => {
                let value = match kind {
                    1 => Value::Null,
                    4 => Value::Integer(i64::from(self.i32())),
                    5 => Value::Real(f64::from_le_bytes(self.read())),
                    6 => Value::String(self.string()?),
                    _ => return Err(Unsupported::Load { mode, kind }.into()),
                };
                self.push(value);
            }
            3 | 4 => {
                let lane = if mode == 3 { Lane::Global } else { Lane::Data };
                let name = match kind {
                    4 => {
                        let index = self.i32();
                        let entries = match lane {
                            Lane::Global => self.program.storage.globals.entries(),
                            Lane::Data => self.program.storage.data.entries(),
                        };
                        let entry = usize::try_from(index)
                            .ok()
                            .and_then(|i| entries.get(i))
                            .ok_or(Error::StorageIndex { lane, index })?;
                        entry.name.clone()
                    }
                    6 => self.string()?,
                    _ => return Err(Unsupported::Load { mode, kind }.into()),
                };
                self.stack.push(Item::Ref { lane, name });
            }
            _ => return Err(Unsupported::Load { mode, kind }.into()),
        }
        Ok(())
    }
    fn store(&mut self) -> Result<(), Error> {
        let kind = self.u8();
        if self.stack.len() < 2 {
            return Err(Error::StoreStackUnderflow {
                actual: self.stack.len(),
            });
        }
        let rhs = self.pop_resolved()?;
        let lhs = self.stack.last().expect("checked stack").clone();
        let result = match lhs {
            Item::Ref { lane, name } => {
                let current = self.names(lane).get(&name).unwrap_or(&Value::Null);
                // Compound alias mutation is not part of this scalar slice.
                scalar(current)?;
                let value = if kind == 255 {
                    rhs
                } else {
                    operate(kind, current.clone(), rhs)?
                };
                let names = match lane {
                    Lane::Global => &mut self.globals,
                    Lane::Data => &mut self.data,
                };
                if names.get(&name).is_none() && names.entries().len() >= MAX_DICTIONARY_ENTRIES {
                    return Err(Error::StoreIndexLimit);
                }
                names.set(name, value.clone());
                value
            }
            Item::Value(Value::String(_)) => Value::String(text(&rhs)?),
            Item::Value(Value::Integer(_)) => Value::Integer(to_int(&rhs)?),
            Item::Value(Value::Real(_)) => Value::Real(to_float(&rhs)?),
            Item::Value(Value::Null) => rhs,
            Item::Value(_) => return Err(Unsupported::CompoundValue.into()),
        };
        *self.stack.last_mut().expect("checked stack") = Item::Value(result);
        Ok(())
    }
    fn target(&self, relative: i32, operation: &'static str) -> Result<i64, Error> {
        let target = self.ip + i64::from(relative);
        if !self.program.code.image().is_instruction_boundary(target) {
            return Err(Error::InvalidTarget { operation, target });
        }
        Ok(target)
    }
    fn require(&self, required: usize, operation: &'static str) -> Result<(), Error> {
        if self.stack.len() < required {
            return Err(Error::StackUnderflow {
                operation,
                required,
                actual: self.stack.len(),
            });
        }
        Ok(())
    }
    fn pop_resolved(&mut self) -> Result<Value, Error> {
        let item = self.stack.pop().expect("checked stack");
        Ok(self.resolve(&item)?)
    }
    fn push(&mut self, value: Value) {
        self.stack.push(Item::Value(value));
    }
}

fn scalar(value: &Value) -> Result<(), Unsupported> {
    match value {
        Value::Null | Value::Integer(_) | Value::Real(_) | Value::String(_) => Ok(()),
        _ => Err(Unsupported::CompoundValue),
    }
}
fn boolean(value: bool) -> Value {
    Value::Integer(if value { -1 } else { 0 })
}
fn truthy(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Integer(v) => *v != 0,
        Value::Real(v) => *v != 0.0,
        Value::String(v) => !v.is_empty(),
        _ => unreachable!("resolved scalar"),
    }
}
fn numeric(value: &Value) -> bool {
    matches!(value, Value::Integer(_) | Value::Real(_))
}

// The source uses Godot's unusual String::to_int/to_float. This slice
// qualifies only ordinary signed decimal integers here; other strings are
// admitted as text but refused for numeric coercion.
fn decimal(value: &str) -> Result<i64, Unsupported> {
    let digits = value.strip_prefix(['+', '-']).unwrap_or(value);
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return Err(Unsupported::StringNumericCoercion);
    }
    value
        .parse()
        .map_err(|_| Unsupported::StringNumericCoercion)
}
fn to_int(value: &Value) -> Result<i64, Unsupported> {
    match value {
        Value::Null => Ok(0),
        Value::Integer(v) => Ok(*v),
        Value::Real(v)
            if v.is_finite() && *v >= i64::MIN as f64 && *v < 9_223_372_036_854_775_808.0 =>
        {
            Ok(*v as i64)
        }
        Value::Real(_) => Err(Unsupported::IntegerConversion),
        Value::String(v) => decimal(v),
        _ => Err(Unsupported::CompoundValue),
    }
}
fn to_float(value: &Value) -> Result<f64, Unsupported> {
    match value {
        Value::Null => Ok(0.0),
        Value::Integer(v) => Ok(*v as f64),
        Value::Real(v) => Ok(*v),
        Value::String(v) => {
            // Godot's float parser counts leading zeroes in its mantissa
            // budget; long decimal strings can differ even when to_int fits.
            // Only the verified short decimal domain is admitted here.
            if v.strip_prefix(['+', '-']).unwrap_or(v).len() > 10 {
                return Err(Unsupported::StringNumericCoercion);
            }
            let n = i32::try_from(decimal(v)?).map_err(|_| Unsupported::StringNumericCoercion)?;
            // Godot parses a negative decimal zero with the float sign bit.
            Ok(if n == 0 && v.starts_with('-') {
                -0.0
            } else {
                f64::from(n)
            })
        }
        _ => Err(Unsupported::CompoundValue),
    }
}
fn text(value: &Value) -> Result<String, Unsupported> {
    match value {
        Value::Null => Ok(String::new()),
        Value::String(v) => Ok(v.clone()),
        Value::Integer(v) => Ok(v.to_string()),
        Value::Real(_) => Err(Unsupported::RealStringFormat),
        _ => Err(Unsupported::CompoundValue),
    }
}
fn operate(op: u8, a: Value, b: Value) -> Result<Value, Unsupported> {
    use Value::{Integer as I, Real as R};
    Ok(match op {
        0 if matches!(a, Value::String(_)) || matches!(b, Value::String(_)) => {
            Value::String(text(&a)? + &text(&b)?)
        }
        0..=3 => {
            if let (I(x), I(y)) = (&a, &b) {
                I(match op {
                    0 => x.wrapping_add(*y),
                    1 => x.wrapping_sub(*y),
                    2 => x.wrapping_mul(*y),
                    3 if *y == 0 => 0,
                    3 => x
                        .checked_div(*y)
                        .ok_or(Unsupported::SignedDivisionOverflow)?,
                    _ => unreachable!(),
                })
            } else {
                let x = to_float(&a)?;
                let y = to_float(&b)?;
                R(match op {
                    0 => x + y,
                    1 => x - y,
                    2 => x * y,
                    3 if y == 0.0 => 0.0,
                    3 => x / y,
                    _ => unreachable!(),
                })
            }
        }
        4 => {
            let x = to_int(&a)?;
            let y = to_int(&b)?;
            I(if y == 0 {
                0
            } else {
                x.checked_rem(y)
                    .ok_or(Unsupported::SignedDivisionOverflow)?
            })
        }
        5 => I(to_int(&a)? & to_int(&b)?),
        6 => I(to_int(&a)? | to_int(&b)?),
        7 => I(to_int(&a)? ^ to_int(&b)?),
        8 => boolean(truthy(&a) && truthy(&b)),
        9 => boolean(truthy(&a) || truthy(&b)),
        10 | 11 => {
            let x = to_int(&a)?;
            let y = to_int(&b)?;
            if !(0..64).contains(&y) {
                return Err(Unsupported::ShiftCount(y));
            }
            I(if op == 10 { x >> y } else { x << y })
        }
        _ => I(0), // source-qualified unknown operate default
    })
}
fn unary(op: u8, a: Value) -> Result<Value, Unsupported> {
    use Value::{Integer as I, Real as R};
    Ok(match op {
        0 if matches!(a, Value::Null) => I(0),
        0 => a,
        1 => match a {
            Value::Null => I(0),
            I(v) => I(v.wrapping_neg()),
            _ => R(-to_float(&a)?),
        },
        2 => I(!to_int(&a)?),
        3 => boolean(!truthy(&a)),
        _ => a,
    })
}
fn compare(op: u8, mut a: Value, mut b: Value) -> Result<Value, Unsupported> {
    use Value::{Integer as I, Real as R};
    if matches!(a, Value::Null) && matches!(b, Value::Null) {
        return Ok(boolean(matches!(op, 1 | 3 | 5)));
    }
    if matches!(a, Value::Null) {
        a = if numeric(&b) {
            I(0)
        } else {
            Value::String(String::new())
        };
    }
    if matches!(b, Value::Null) {
        b = if numeric(&a) {
            I(0)
        } else {
            Value::String(String::new())
        };
    }
    let result = match op {
        0 | 1 => {
            let equal = match (&a, &b) {
                (I(x), I(y)) => x == y,
                (R(x), R(y)) => x == y,
                (I(_), R(_)) | (R(_), I(_)) => to_float(&a)? == to_float(&b)?,
                (Value::String(x), Value::String(y)) => x == y,
                _ => false,
            };
            if op == 1 { equal } else { !equal }
        }
        2..=5 => {
            if numeric(&a) && numeric(&b) {
                let x = to_float(&a)?;
                let y = to_float(&b)?;
                match op {
                    2 => x < y,
                    3 => x <= y,
                    4 => x > y,
                    5 => x >= y,
                    _ => unreachable!(),
                }
            } else {
                let x = text(&a)?;
                let y = text(&b)?;
                match op {
                    2 => x < y,
                    3 => x <= y,
                    4 => x > y,
                    5 => x >= y,
                    _ => unreachable!(),
                }
            }
        }
        _ => false,
    };
    Ok(boolean(result))
}
