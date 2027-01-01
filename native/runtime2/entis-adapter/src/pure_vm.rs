//! Host-free pure CSX execution: qualified scalar, script frame and typed array/hash/object reference families.
//! Source: csx_vm.gd::step, _apply_operate/_apply_unary/_apply_compare,
//! _to_int/_to_float/is_truthy, scalar store and resolve_value. No host,
//! host-specific compound mutation or asynchronous state is synthesized.

use crate::{
    container::{CodeAdmission, ProgramAdmission, ProgramError, admit_descriptors, utf16},
    storage::{
        self, DataDescriptor, Descriptor, Fields, HashKey, InitScope, Named, RuntimeArray,
        RuntimeHash, RuntimeObject, StorageDescriptors, UnsupportedClass, Value,
    },
};

use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet, HashSet},
    fmt,
    rc::Rc,
};

const MAX_STACK: usize = 65_536;
const MAX_DICTIONARY_ENTRIES: usize = 65_536;
const MAX_CALL_DEPTH: usize = 1000;
const MAX_BLOCK_DEPTH: usize = 4096;
const MAX_LOCALS: usize = 65_536;
const CONSTRUCTOR_STEPS: u64 = 1_000_000;
const MAX_SYNC_STEPS: u64 = 10_000_000;
const MAX_CALL_ARGUMENTS: usize = 4096;
const MAX_SYNC_NESTED_DEPTH: usize = 32;
// Source recursively evaluates container equality/stringification. Stay
// within an independently verified shallow domain and bound DAG expansion.
const MAX_COMPOUND_DEPTH: usize = 32;
const MAX_COMPARISON_PAIRS: usize = 1_048_576;
const MAX_COMPOUND_TEXT_BYTES: usize = 1_048_576;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lane {
    Global,
    Data,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Item {
    Value(Value),
    Ref { lane: Lane, name: String },
    LocalRef(LocalRef),
    ArrayRef { owner: RuntimeArray, index: i64 },
    HashRef { owner: RuntimeHash, key: HashKey },
    ObjectRef { owner: RuntimeObject, key: HashKey },
    NullRef(HashKey),
}

/// A source-local reference retains its dictionary after a frame leaves.
#[derive(Clone)]
pub struct LocalRef {
    id: u64,
    name: String,
    values: Rc<RefCell<BTreeMap<String, Item>>>,
}
impl LocalRef {
    pub fn id(&self) -> u64 {
        self.id
    }
    pub fn name(&self) -> &str {
        &self.name
    }
}
impl fmt::Debug for LocalRef {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("LocalRef")
            .field(&self.id)
            .field(&self.name)
            .finish()
    }
}
impl PartialEq for LocalRef {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.values, &other.values) && self.name == other.name
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExceptionHandler {
    pub target: i64,
    pub depth: usize,
    pub locals: usize,
    pub stack: usize,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PendingCatch {
    pub code: u16,
    pub message: String,
}

pub struct Frame {
    pub id: u64,
    pub name: String,
    pub return_ip: i64,
    pub local_order: Vec<String>,
    pub block_locals: Vec<usize>,
    pub this_obj: Option<RuntimeObject>,
    pub exception_handlers: Vec<ExceptionHandler>,
    pub pending_catch: Option<PendingCatch>,
    pub last_new_var_name: String,
    pub last_new_stack_size: i64,
    values: Rc<RefCell<BTreeMap<String, Item>>>,
}
impl Frame {
    pub fn locals(&self) -> std::cell::Ref<'_, BTreeMap<String, Item>> {
        self.values.borrow()
    }
    fn add(&mut self, name: String, item: Item) {
        self.local_order.push(name.clone());
        self.values.borrow_mut().insert(name, item);
    }
    fn leave_block(&mut self) {
        if self
            .exception_handlers
            .last()
            .is_some_and(|h| h.depth == self.block_locals.len())
        {
            self.exception_handlers.pop();
        }
        let count = self.block_locals.pop().unwrap_or(0);
        while self.local_order.len() > count {
            self.values
                .borrow_mut()
                .remove(&self.local_order.pop().unwrap());
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Step {
    Running,
    Halted,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Unsupported {
    Opcode(u8),
    Call { mode: u8, name: String },
    MemberFrame,
    FunctionLookupCase(String),
    New { mode: u8, kind: u8 },
    CompoundFormal(u8),
    LocalReferenceChain,
    ArrayKey,
    ArrayCycle,
    HashCycle,
    ObjectCycle,
    ObjectClass(String),
    ElementKey,
    Load { mode: u8, kind: u8 },
    CompoundValue,
    CompoundComparisonLimit,
    CompoundFormattingLimit,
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
    ArrayConcatLimit,
    LocalFrameMissing,
    NewLocalFrameMissing(String),
    LocalLimit,
    ObjectFieldLimit,
    ConstructorFailure {
        class: String,
        cause: Box<Error>,
        possible_effects: bool,
    },
    SyncDepthLimit,
    SyncTimeout {
        budget: u64,
        ip: i64,
    },
    SyncBudget,
    SyncArguments,
    EntryArguments,
    FunctionMissing(String),
    MemberReceiverMissing(String),
    MemberMissing {
        class: String,
        name: String,
    },
    TryScope,
    CatchInvalid,
    InvalidExceptionTarget(i64),
    ThrowForm {
        name: String,
        argc: usize,
    },
    ThrowCorruptStack,
    UnhandledException {
        code: u16,
        message: String,
    },
    LocalIndex(i32),
    CallStackUnderflow {
        name: String,
        required: usize,
        actual: usize,
    },
    CallDepthLimit,
    BlockLimit,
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
    InitializationStopped,
    UnsupportedStopped,
}

impl From<Unsupported> for Error {
    fn from(value: Unsupported) -> Self {
        Self::Unsupported(value)
    }
}

/// A failed load exposes only evidence of the already-observed effects.
/// Its machine is stopped and cannot execute a subsequent entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StorageError {
    pub scope: InitScope,
    pub cause: Error,
}
pub enum PureLoad<'a> {
    Ready(PureVm<'a>),
    Failed { vm: PureVm<'a>, error: StorageError },
}

#[derive(Debug, Clone, PartialEq)]
pub struct SyncResult {
    pub result: Value,
    pub steps: u64,
    pub possible_effects: bool,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncFailure {
    pub cause: Error,
    pub steps: u64,
    pub possible_effects: bool,
    pub ip: Option<i64>,
}
impl SyncFailure {
    fn preflight(cause: Error) -> Self {
        Self {
            cause,
            steps: 0,
            possible_effects: false,
            ip: None,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PrologueFailure {
    pub address: u32,
    pub executed: usize,
    pub failure: SyncFailure,
}
struct SyncScope {
    deadline: u64,
    nested_effects: bool,
}

pub struct PureVm<'a> {
    code: CodeAdmission<'a>,
    global_slots: Vec<Named<Value>>,
    data_slots: Vec<Named<Value>>,
    initialization_failed: bool,
    frames: Vec<Frame>,
    pending_args: Vec<Item>,
    pending_return_ip: i64,
    next_frame_id: u64,
    globals: Fields,
    data: Fields,
    ip: i64,
    stack: Vec<Item>,
    executed: u64,
    returned: Option<Value>,
    unsupported_stopped: bool,
    sync_ticks: u64,
    sync_scopes: Vec<SyncScope>,
    completed_entry_name: String,
}

impl<'a> PureVm<'a> {
    /// Starts a frame-free, host-free instruction entry from immutable
    /// preadmitted storage; no prologue or constructor is automatically
    /// dispatched. Use load_pure for actual fresh authored initialization.
    pub fn new(program: ProgramAdmission<'a>, ip: i64) -> Self {
        let mut vm = Self::empty(program.code, ip);
        for entry in program.storage.globals.entries() {
            vm.append_storage(Lane::Global, entry.name.clone(), materialize(&entry.value));
        }
        for entry in program.storage.data.entries() {
            vm.append_storage(Lane::Data, entry.name.clone(), materialize(&entry.value));
        }
        vm
    }

    fn empty(code: CodeAdmission<'a>, ip: i64) -> Self {
        Self {
            code,
            global_slots: Vec::new(),
            data_slots: Vec::new(),
            initialization_failed: false,
            frames: Vec::new(),
            pending_args: Vec::new(),
            pending_return_ip: -1,
            next_frame_id: 1,
            globals: Fields::default(),
            data: Fields::default(),
            ip,
            stack: Vec::new(),
            executed: 0,
            returned: None,
            unsupported_stopped: false,
            sync_ticks: 0,
            sync_scopes: Vec::new(),
            completed_entry_name: String::new(),
        }
    }

    /// Fresh source load: validate the full image/descriptors first, then
    /// construct globals in physical order, then data (group fields in order).
    /// A constructor sees only already-committed indexed slots; named
    /// dictionary effects may precede a later slot's authored insertion.
    pub fn load_pure(source: &'a [u8]) -> Result<PureLoad<'a>, ProgramError> {
        let (code, descriptors) = admit_descriptors(source)?;
        let mut vm = Self::empty(code, 0);
        match vm.initialize_storage(&descriptors) {
            Ok(()) => Ok(PureLoad::Ready(vm)),
            Err(error) => {
                vm.initialization_failed = true;
                Ok(PureLoad::Failed { vm, error })
            }
        }
    }

    fn append_storage(&mut self, lane: Lane, name: String, value: Value) {
        let (slots, names) = match lane {
            Lane::Global => (&mut self.global_slots, &mut self.globals),
            Lane::Data => (&mut self.data_slots, &mut self.data),
        };
        slots.push(Named {
            name: name.clone(),
            value: value.clone(),
        });
        names.set(name, value);
    }
    pub fn slots(&self, lane: Lane) -> &[Named<Value>] {
        match lane {
            Lane::Global => &self.global_slots,
            Lane::Data => &self.data_slots,
        }
    }
    fn instantiate_descriptor(&mut self, desc: &Descriptor) -> Result<Value, Error> {
        Ok(match desc {
            Descriptor::Integer(v) => Value::Integer(i64::from(*v)),
            Descriptor::Real(v) => Value::Real(*v),
            Descriptor::String(v) => Value::String(v.clone()),
            Descriptor::Reference => Value::Null,
            Descriptor::Hash => Value::RuntimeHash(RuntimeHash::new()),
            Descriptor::Array(items) => Value::RuntimeArray(RuntimeArray::new(
                items
                    .iter()
                    .map(|item| self.instantiate_descriptor(item))
                    .collect::<Result<Vec<_>, _>>()?,
            )),
            Descriptor::Object(class) => self.create_pure_object(class)?,
        })
    }
    fn initialize_storage(&mut self, descriptors: &StorageDescriptors) -> Result<(), StorageError> {
        for entry in descriptors.globals() {
            let value =
                self.instantiate_descriptor(&entry.value)
                    .map_err(|cause| StorageError {
                        scope: InitScope::Global(entry.name.clone()),
                        cause,
                    })?;
            self.append_storage(Lane::Global, entry.name.clone(), value);
        }
        for entry in descriptors.data() {
            let value = match &entry.value {
                DataDescriptor::Value(desc) => {
                    self.instantiate_descriptor(desc)
                        .map_err(|cause| StorageError {
                            scope: InitScope::Data(entry.name.clone()),
                            cause,
                        })?
                }
                DataDescriptor::Group(fields) => {
                    let group = RuntimeHash::new();
                    for field in fields {
                        let value = self.instantiate_descriptor(&field.value).map_err(|cause| {
                            StorageError {
                                scope: InitScope::Group {
                                    name: entry.name.clone(),
                                    tag: field.name.clone(),
                                },
                                cause,
                            }
                        })?;
                        group.set(HashKey::String(field.name.clone()), value);
                    }
                    Value::RuntimeHash(group)
                }
            };
            self.append_storage(Lane::Data, entry.name.clone(), value);
        }
        Ok(())
    }
    fn ensure_runnable(&self) -> Result<(), Error> {
        if self.initialization_failed {
            Err(Error::InitializationStopped)
        } else if self.unsupported_stopped {
            Err(Error::UnsupportedStopped)
        } else {
            Ok(())
        }
    }
    /// Replace the pure script continuation with a named ordinary entry,
    /// retaining initialized storage and cumulative instruction accounting.
    /// Host interaction/shutdown and suspended host resources are outside
    /// this pure runtime, not simulated by this API.
    pub fn start_entry(&mut self, name: &str, args: Vec<Value>) -> Result<(), Error> {
        self.ensure_runnable()?;
        if args.len() > MAX_CALL_ARGUMENTS {
            return Err(Error::EntryArguments);
        }
        let address = self
            .lookup_function(name, true)?
            .ok_or_else(|| Error::FunctionMissing(name.into()))?;
        for value in &args {
            qualified(value)?;
        }
        self.ip = i64::from(address);
        self.frames.clear();
        self.stack.clear();
        self.pending_args = args.into_iter().map(Item::Value).collect();
        self.pending_return_ip = -1;
        self.returned = None;
        self.completed_entry_name.clear();
        Ok(())
    }
    /// Pure synchronous named call, with source budget accounting and no
    /// retirement of the caller continuation. A failed unsupported call
    /// stops the qualified VM; ordinary source errors remain observable.
    pub fn call_function_sync(
        &mut self,
        name: &str,
        args: Vec<Value>,
        budget: u64,
    ) -> Result<SyncResult, SyncFailure> {
        self.ensure_runnable().map_err(SyncFailure::preflight)?;
        let address = self
            .lookup_function(name, true)
            .map_err(|e| SyncFailure::preflight(e.into()))?
            .ok_or_else(|| SyncFailure::preflight(Error::FunctionMissing(name.into())))?;
        let result = self.run_sync(address, args, budget);
        if matches!(&result,Err(e) if matches!(e.cause, Error::Unsupported(_))) {
            self.unsupported_stopped = true;
        }
        result
    }
    /// Run the authored prologue addresses in stored order. The first
    /// error stops the list, preserving earlier/shared effects and count.
    pub fn execute_prologues(&mut self) -> Result<usize, PrologueFailure> {
        let addresses = self.code.prologues().to_vec();
        if let Err(cause) = self.ensure_runnable() {
            return Err(PrologueFailure {
                address: addresses.first().copied().unwrap_or(0),
                executed: 0,
                failure: SyncFailure::preflight(cause),
            });
        }
        for (executed, address) in addresses.iter().copied().enumerate() {
            if let Err(failure) = self.run_sync(address, Vec::new(), CONSTRUCTOR_STEPS) {
                if matches!(failure.cause, Error::Unsupported(_)) {
                    self.unsupported_stopped = true;
                }
                return Err(PrologueFailure {
                    address,
                    executed,
                    failure,
                });
            }
        }
        Ok(addresses.len())
    }
    pub fn completed_entry_name(&self) -> &str {
        &self.completed_entry_name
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
    pub fn frames(&self) -> &[Frame] {
        &self.frames
    }
    pub fn pending_args(&self) -> &[Item] {
        &self.pending_args
    }
    pub fn pending_return_ip(&self) -> i64 {
        self.pending_return_ip
    }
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
            Item::LocalRef(reference) => {
                return match reference.values.borrow().get(&reference.name) {
                    None => Ok(Value::Null),
                    Some(Item::Value(v)) => {
                        qualified(v)?;
                        Ok(v.clone())
                    }
                    Some(_) => Err(Unsupported::LocalReferenceChain),
                };
            }
            Item::NullRef(_) => return Ok(Value::Null),
            Item::ObjectRef { owner, key } => {
                let value = owner.get(key).unwrap_or(Value::Null);
                qualified(&value)?;
                return Ok(value);
            }
            Item::HashRef { owner, key } => {
                let value = owner.get(key).unwrap_or(Value::Null);
                qualified(&value)?;
                return Ok(value);
            }
            Item::ArrayRef { owner, index } => {
                let elements = owner.entries();
                let v = usize::try_from(*index)
                    .ok()
                    .and_then(|i| elements.get(i))
                    .unwrap_or(&Value::Null);
                qualified(v)?;
                return Ok(v.clone());
            }
        };
        qualified(value)?;
        Ok(value.clone())
    }

    pub fn step(&mut self) -> Result<Step, Error> {
        if self.initialization_failed {
            return Err(Error::InitializationStopped);
        }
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
        let image = self.code.image();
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
            0 => self.new_local()?,
            1 => {
                self.stack.pop();
            } // free on empty stack is a no-op
            2 => self.load()?,
            3 => self.store()?,
            4 => self.enter()?,
            5 => {
                if let Some(frame) = self.frames.last_mut() {
                    if frame.block_locals.is_empty() {
                        self.frames.pop();
                    } else {
                        frame.leave_block();
                    }
                }
            }
            6 => {
                let relative = self.i32();
                self.ip = self.target(relative, "jump")?;
                // Backward idle-input commitment is host/frame-specific and
                // cannot exist in this deliberately host-free machine.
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
            8 => self.call()?,
            9 => {
                let kind = self.u8();
                let value = if kind != 1 && !self.stack.is_empty() {
                    self.pop_resolved()?
                } else {
                    Value::Integer(0)
                };
                let frame = self.frames.pop();
                if let Some(frame) = frame {
                    if frame.return_ip > 0 {
                        self.ip = frame.return_ip;
                        if kind != 1 {
                            self.push(value);
                        }
                    } else {
                        if self.sync_scopes.is_empty() {
                            self.completed_entry_name = frame.name;
                        }
                        self.returned = Some(value);
                        return Ok(Step::Halted);
                    }
                } else {
                    self.returned = Some(value);
                    return Ok(Step::Halted);
                }
            }
            10 => {
                let kind = self.u8();
                let key = match kind {
                    4 => HashKey::Integer(i64::from(self.i32())),
                    6 => HashKey::String(self.string()?),
                    _ => return Err(Unsupported::ElementKey.into()),
                };
                self.require(1, "element")?;
                let owner = self.pop_resolved()?;
                self.element(owner, key)?;
            }
            11 => {
                self.require(2, "element_indirect")?;
                let key = self.pop_resolved()?;
                let owner = self.pop_resolved()?;
                let key = match key {
                    Value::Integer(i) => HashKey::Integer(i),
                    Value::String(s) => HashKey::String(s),
                    _ => return Err(Unsupported::ElementKey.into()),
                };
                self.element(owner, key)?;
            }
            12 => {
                let kind = self.u8();
                self.require(2, "operate")?;
                let rhs = self.pop_resolved()?;
                let lhs = self.pop_resolved()?;
                let mut concat_limit = false;
                let value = operation(kind, lhs, rhs, &mut concat_limit)?;
                self.push(value);
                if concat_limit {
                    return Err(Error::ArrayConcatLimit);
                }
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
        let bytes = self.code.image().bytes()[start..start + N]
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
            return Ok(self.code.const_strings()[index].clone());
        }
        let start = self.ip as usize;
        let end = start + length as usize * 2;
        self.ip = end as i64;
        utf16(&self.code.image().bytes()[start..end]).map_err(|_| Unsupported::Utf16.into())
    }
    fn load(&mut self) -> Result<(), Error> {
        let mode = self.u8();
        let kind = self.u8();
        match mode {
            0 => {
                let value = match kind {
                    0 => {
                        let class = self.string()?;
                        self.create_pure_object(&class)?
                    }
                    1 => Value::Null,
                    2 => Value::RuntimeArray(RuntimeArray::new(Vec::new())),
                    3 => Value::RuntimeHash(RuntimeHash::new()),
                    4 => Value::Integer(i64::from(self.i32())),
                    5 => Value::Real(f64::from_le_bytes(self.read())),
                    6 => Value::String(self.string()?),
                    _ => return Err(Unsupported::Load { mode, kind }.into()),
                };
                self.push(value);
            }
            1 => {
                let index = if kind == 4 { Some(self.i32()) } else { None };
                let named = if kind == 6 {
                    Some(self.string()?)
                } else {
                    None
                };
                let frame = self.frames.last().ok_or(Error::LocalFrameMissing)?;
                let name = if let Some(index) = index {
                    usize::try_from(index)
                        .ok()
                        .and_then(|i| frame.local_order.get(i))
                        .ok_or(Error::LocalIndex(index))?
                        .clone()
                } else if let Some(name) = named {
                    name
                } else {
                    return Err(Unsupported::Load { mode, kind }.into());
                };
                let values = frame.values.borrow();
                let item = match values.get(&name) {
                    Some(
                        item @ (Item::Ref { .. }
                        | Item::LocalRef(_)
                        | Item::ArrayRef { .. }
                        | Item::HashRef { .. }
                        | Item::ObjectRef { .. }
                        | Item::NullRef(_)),
                    ) => item.clone(),
                    _ => Item::LocalRef(LocalRef {
                        id: frame.id,
                        name,
                        values: Rc::clone(&frame.values),
                    }),
                };
                drop(values);
                self.stack.push(item);
            }
            2 => {
                if kind == 1 {
                    self.push(
                        self.current_this()
                            .map_or(Value::Null, Value::RuntimeObject),
                    );
                } else {
                    let key = match kind {
                        4 => HashKey::Integer(i64::from(self.i32())),
                        6 => HashKey::String(self.string()?),
                        _ => return Err(Unsupported::Load { mode, kind }.into()),
                    };
                    self.stack.push(match self.current_this() {
                        Some(owner) => Item::ObjectRef { owner, key },
                        None => Item::NullRef(key),
                    });
                }
            }
            3 | 4 => {
                let lane = if mode == 3 { Lane::Global } else { Lane::Data };
                let name = match kind {
                    4 => {
                        let index = self.i32();
                        let entries = self.slots(lane);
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
    fn create_pure_object(&mut self, class: &str) -> Result<Value, Error> {
        let functions: BTreeSet<&str> = self
            .code
            .functions()
            .iter()
            .map(|f| f.name.as_str())
            .collect();
        match storage::object(class, &functions, &InitScope::Global(String::new())) {
            Ok(admitted) => Ok(materialize(&admitted)),
            Err(error) => match error.class {
                UnsupportedClass::Host(_) => Err(Unsupported::ObjectClass(class.to_owned()).into()),
                UnsupportedClass::Constructor(ctor) => {
                    let address = self
                        .lookup_function(&ctor, false)?
                        .expect("exact constructor admitted");
                    let owner = RuntimeObject::new(class);
                    self.run_constructor(class, address, owner.clone())?;
                    Ok(Value::RuntimeObject(owner))
                }
            },
        }
    }

    fn run_constructor(
        &mut self,
        class: &str,
        address: u32,
        owner: RuntimeObject,
    ) -> Result<(), Error> {
        match self.run_sync(
            address,
            vec![Value::RuntimeObject(owner)],
            CONSTRUCTOR_STEPS,
        ) {
            Ok(_) => Ok(()),
            Err(failure) if matches!(failure.cause, Error::Unsupported(_)) => Err(failure.cause),
            Err(failure) => Err(Error::ConstructorFailure {
                class: class.into(),
                cause: Box::new(failure.cause),
                possible_effects: failure.possible_effects,
            }),
        }
    }

    // Source call_address_sync retires only the temporary continuation. Shared
    // global/data/object effects and cumulative count survive every outcome.
    // A nested constructor inherits the tighter outer deadline.
    fn run_sync(
        &mut self,
        address: u32,
        args: Vec<Value>,
        budget: u64,
    ) -> Result<SyncResult, SyncFailure> {
        if args.len() > MAX_CALL_ARGUMENTS {
            return Err(SyncFailure::preflight(Error::SyncArguments));
        }
        if !(1..=MAX_SYNC_STEPS).contains(&budget) {
            return Err(SyncFailure::preflight(Error::SyncBudget));
        }
        if self.sync_scopes.len() >= MAX_SYNC_NESTED_DEPTH {
            return Err(SyncFailure::preflight(Error::SyncDepthLimit));
        }
        for arg in &args {
            qualified(arg).map_err(|e| SyncFailure::preflight(e.into()))?;
        }
        if self.sync_scopes.is_empty() {
            self.sync_ticks = 0;
        }
        let mut deadline = self.sync_ticks + budget;
        if let Some(parent) = self.sync_scopes.last() {
            deadline = deadline.min(parent.deadline);
        }
        self.sync_scopes.push(SyncScope {
            deadline,
            nested_effects: false,
        });
        let saved_ip = std::mem::replace(&mut self.ip, i64::from(address));
        let saved_args = std::mem::replace(
            &mut self.pending_args,
            args.into_iter().map(Item::Value).collect(),
        );
        let saved_return_ip = std::mem::replace(&mut self.pending_return_ip, -1);
        let saved_frames = std::mem::take(&mut self.frames);
        let saved_stack = std::mem::take(&mut self.stack);
        let saved_return = self.returned.take();
        let saved_frame_id = self.next_frame_id;
        let mut steps = 0;
        let result = loop {
            if self.sync_ticks >= deadline {
                break Err(Error::SyncTimeout {
                    budget,
                    ip: self.ip,
                });
            }
            self.sync_ticks += 1;
            match self.step_inner() {
                Ok(Step::Halted) => {
                    steps += 1;
                    break Ok(self.returned.take().expect("halted return"));
                }
                Ok(Step::Running) => steps += 1,
                Err(error) => break Err(error),
            }
        };
        let error_ip = self.ip;
        self.ip = saved_ip;
        self.pending_args = saved_args;
        self.pending_return_ip = saved_return_ip;
        self.frames = saved_frames;
        self.stack = saved_stack;
        self.returned = saved_return;
        self.next_frame_id = saved_frame_id;
        let scope = self.sync_scopes.pop().expect("sync scope");
        let possible_effects = steps > 0 || scope.nested_effects;
        if let Some(parent) = self.sync_scopes.last_mut() {
            parent.nested_effects |= possible_effects;
        } else {
            self.sync_ticks = 0;
        }
        result
            .map(|result| SyncResult {
                result,
                steps,
                possible_effects,
            })
            .map_err(|cause| SyncFailure {
                cause,
                steps,
                possible_effects,
                ip: Some(error_ip),
            })
    }
    fn new_local(&mut self) -> Result<(), Error> {
        let mode = self.u8();
        let kind = self.u8();
        let class = if kind == 0 {
            Some(self.string()?)
        } else {
            None
        };
        let name = self.string()?;
        if !matches!(mode, 0..=2) {
            return Err(Unsupported::New { mode, kind }.into());
        }
        let value = if let Some(class) = class {
            self.create_pure_object(&class)?
        } else {
            default_value(kind)?
        };
        if mode == 0 {
            return Ok(());
        }
        if mode == 2 {
            if let Some(owner) = self.current_this() {
                if !owner.set_named(name, value) {
                    return Err(Error::ObjectFieldLimit);
                }
            }
            return Ok(());
        }
        let Some(frame) = self.frames.last_mut() else {
            return Err(Error::NewLocalFrameMissing(name));
        };
        if frame.local_order.len() >= MAX_LOCALS {
            return Err(Error::LocalLimit);
        }
        frame.add(name.clone(), Item::Value(value));
        frame.last_new_var_name = name;
        frame.last_new_stack_size = self.stack.len() as i64;
        Ok(())
    }
    fn store(&mut self) -> Result<(), Error> {
        let kind = self.u8();
        let mut concat_limit = false;
        if self.frames.last().is_some_and(|f| {
            !f.last_new_var_name.is_empty() && f.last_new_stack_size + 1 == self.stack.len() as i64
        }) {
            let rhs = self.pop_resolved()?;
            let frame = self.frames.last_mut().unwrap();
            let name = std::mem::take(&mut frame.last_new_var_name);
            frame.last_new_stack_size = -1;
            let mut locals = frame.values.borrow_mut();
            let current = match locals.get(&name) {
                None => Value::Null,
                Some(Item::Value(v)) => {
                    qualified(v)?;
                    v.clone()
                }
                Some(_) => return Err(Unsupported::LocalReferenceChain.into()),
            };
            let value = if kind == 255 {
                rhs
            } else {
                operation(kind, current, rhs, &mut concat_limit)?
            };
            locals.insert(name, Item::Value(value));
            return if concat_limit {
                Err(Error::ArrayConcatLimit)
            } else {
                Ok(())
            };
        }
        if self.stack.len() < 2 {
            return Err(Error::StoreStackUnderflow {
                actual: self.stack.len(),
            });
        }
        let rhs = self.pop_resolved()?;
        let lhs = self.stack.last().expect("checked stack").clone();
        if let Some(frame) = self.frames.last_mut() {
            // The old VM preserves the declaration latch only during a
            // scalar coercion at exactly the final initializer stack height.
            if matches!(
                lhs,
                Item::Ref { .. }
                    | Item::LocalRef(_)
                    | Item::ArrayRef { .. }
                    | Item::HashRef { .. }
                    | Item::ObjectRef { .. }
                    | Item::NullRef(_)
            ) || self.stack.len() as i64 != frame.last_new_stack_size + 1
            {
                frame.last_new_var_name.clear();
                frame.last_new_stack_size = -1;
            }
        }
        let result = match lhs {
            Item::Ref { lane, name } => {
                let current = self.names(lane).get(&name).unwrap_or(&Value::Null);
                qualified(current)?;
                let value = if kind == 255 {
                    rhs
                } else {
                    operation(kind, current.clone(), rhs, &mut concat_limit)?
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
            Item::LocalRef(reference) => {
                let mut locals = reference.values.borrow_mut();
                let current = match locals.get(&reference.name) {
                    None => Value::Null,
                    Some(Item::Value(v)) => {
                        qualified(v)?;
                        v.clone()
                    }
                    Some(_) => return Err(Unsupported::LocalReferenceChain.into()),
                };
                let value = if kind == 255 {
                    rhs
                } else {
                    operation(kind, current, rhs, &mut concat_limit)?
                };
                if !locals.contains_key(&reference.name) && locals.len() >= MAX_DICTIONARY_ENTRIES {
                    return Err(Error::StoreIndexLimit);
                }
                locals.insert(reference.name, Item::Value(value.clone()));
                value
            }
            Item::ArrayRef { owner, index } => {
                let elements = owner.entries();
                let current = usize::try_from(index)
                    .ok()
                    .and_then(|i| elements.get(i))
                    .unwrap_or(&Value::Null);
                qualified(current)?;
                let value = if kind == 255 {
                    rhs
                } else {
                    operation(kind, current.clone(), rhs, &mut concat_limit)?
                };
                let idx = usize::try_from(index)
                    .ok()
                    .filter(|i| *i < elements.len() || *i < MAX_DICTIONARY_ENTRIES)
                    .ok_or(Error::StoreIndexLimit)?;
                drop(elements);
                // Circular array aliases are explicitly unqualified; do not
                // introduce Rc cycles or infer source destructor behavior.
                if reaches_container(&value, (0, owner.identity_key())) {
                    return Err(Unsupported::ArrayCycle.into());
                }
                owner.set(idx, value.clone());
                value
            }
            Item::HashRef { owner, key } => {
                let existing = owner.get(&key);
                let current = existing.as_ref().unwrap_or(&Value::Null);
                qualified(current)?;
                let value = if kind == 255 {
                    rhs
                } else {
                    operation(kind, current.clone(), rhs, &mut concat_limit)?
                };
                if existing.is_none() && owner.entries().len() >= MAX_DICTIONARY_ENTRIES {
                    return Err(Error::StoreIndexLimit);
                }
                if reaches_container(&value, (1, owner.identity_key())) {
                    return Err(Unsupported::HashCycle.into());
                }
                owner.set(key, value.clone());
                value
            }
            Item::NullRef(_) => {
                if kind != 255 {
                    operation(kind, Value::Null, rhs, &mut concat_limit)?;
                }
                return Err(Error::StoreIndexLimit);
            }
            Item::ObjectRef { owner, key } => {
                let existing = owner.get(&key);
                let current = existing.as_ref().unwrap_or(&Value::Null);
                qualified(current)?;
                let value = if kind == 255 {
                    rhs
                } else {
                    operation(kind, current.clone(), rhs, &mut concat_limit)?
                };
                if matches!(key,HashKey::Integer(i) if !(0..65_536).contains(&i)) {
                    return Err(Error::StoreIndexLimit);
                }
                if reaches_container(&value, (2, owner.identity_key())) {
                    return Err(Unsupported::ObjectCycle.into());
                }
                match key {
                    HashKey::Integer(i) => {
                        if !owner.set_index(i, value.clone()) {
                            return Err(Error::StoreIndexLimit);
                        }
                    }
                    // Source CsxRef ignores the boolean from set_field for
                    // named instance keys, unlike the indexed branch.
                    HashKey::String(s) => {
                        owner.set_named(s, value.clone());
                    }
                }
                value
            }
            Item::Value(Value::String(_)) => Value::String(text(&rhs)?),
            Item::Value(Value::Integer(_)) => Value::Integer(to_int(&rhs)?),
            Item::Value(Value::Real(_)) => Value::Real(to_float(&rhs)?),
            Item::Value(
                Value::Null
                | Value::RuntimeArray(_)
                | Value::RuntimeHash(_)
                | Value::RuntimeObject(_),
            ) => rhs,
            Item::Value(_) => return Err(Unsupported::CompoundValue.into()),
        };
        *self.stack.last_mut().expect("checked stack") = Item::Value(result);
        if concat_limit {
            Err(Error::ArrayConcatLimit)
        } else {
            Ok(())
        }
    }
    fn element(&mut self, owner: Value, key: HashKey) -> Result<(), Error> {
        match owner {
            Value::RuntimeArray(owner) => {
                let HashKey::Integer(index) = key else {
                    return Err(Unsupported::ArrayKey.into());
                };
                self.stack.push(Item::ArrayRef { owner, index });
            }
            Value::RuntimeHash(owner) => self.stack.push(Item::HashRef { owner, key }),
            Value::RuntimeObject(owner) => self.stack.push(Item::ObjectRef { owner, key }),
            _ => return Err(Unsupported::CompoundValue.into()),
        }
        Ok(())
    }
    fn call(&mut self) -> Result<(), Error> {
        let mode = self.u8();
        let argc = self.i32() as usize;
        let name = self.string()?;
        let exception_code = if mode == 0 {
            u16::from_le_bytes(self.read())
        } else {
            0
        };
        if self.stack.len() < argc {
            return Err(Error::CallStackUnderflow {
                name,
                required: argc,
                actual: self.stack.len(),
            });
        }
        let args = self.stack.split_off(self.stack.len() - argc);
        if mode == 0 {
            if name != "@CATCH" || argc > 1 {
                return Err(Error::ThrowForm { name, argc });
            }
            let message = if let Some(arg) = args.first() {
                let value = self.resolve(arg)?;
                if matches!(value, Value::Null) {
                    "<null>".into()
                } else {
                    text(&value)?
                }
            } else {
                String::new()
            };
            return self.throw_script(exception_code, message);
        }
        if !matches!(mode, 2 | 3 | 5) {
            return Err(Unsupported::Call { mode, name }.into());
        }
        // Source resolves member receiver and actual args for dispatch, but
        // transfers original raw reference arguments to the formal binder.
        if mode == 2 && args.is_empty() {
            return Err(Error::MemberReceiverMissing(name));
        }
        let resolved = args
            .iter()
            .map(|arg| self.resolve(arg))
            .collect::<Result<Vec<_>, _>>()?;
        if mode == 2 {
            if name == "GetType" {
                let ty = match &resolved[0] {
                    Value::Null => "",
                    Value::String(_) => "String",
                    Value::Integer(_) => "Integer",
                    Value::Real(_) => "Real",
                    Value::RuntimeArray(_) => "Array",
                    Value::RuntimeHash(_) => "Hash",
                    Value::RuntimeObject(object) => object.class(),
                    _ => return Err(Unsupported::CompoundValue.into()),
                };
                self.push(Value::String(ty.into()));
                return Ok(());
            }
            if matches!(name.as_str(), "hitret" | "GetCursorPos" | "GetRectangle") {
                return Err(Unsupported::Call { mode, name }.into());
            }
            let Value::RuntimeObject(receiver) = &resolved[0] else {
                return Err(Unsupported::Call { mode, name }.into());
            };
            let full = format!("{}::{name}", receiver.class());
            let address = self.lookup_function(&full, true)?;
            if let Some(address) = address {
                let mut pending = vec![Item::Value(Value::RuntimeObject(receiver.clone()))];
                pending.extend(args.into_iter().skip(1));
                self.transfer_call(address, pending);
                return Ok(());
            }
            return Err(Error::MemberMissing {
                class: receiver.class().into(),
                name,
            });
        }
        if mode == 5 {
            if let Some(receiver) = self.current_this() {
                if name == "hitret" {
                    return Err(Unsupported::Call { mode, name }.into());
                }
                let full = format!("{}::{name}", receiver.class());
                // Unlike explicit member mode2, implicit current-this
                // dispatch checks the exact authored name only.
                if let Some(address) = self.lookup_function(&full, false)? {
                    let mut pending = vec![Item::Value(Value::RuntimeObject(receiver))];
                    pending.extend(args);
                    self.transfer_call(address, pending);
                    return Ok(());
                }
            }
        }
        let Some(address) = self.lookup_function(&name, true)? else {
            return Err(Unsupported::Call { mode, name }.into());
        };
        self.transfer_call(address, args);
        Ok(())
    }
    fn current_this(&self) -> Option<RuntimeObject> {
        self.frames.iter().rev().find_map(|f| f.this_obj.clone())
    }
    fn lookup_function(&self, name: &str, fold: bool) -> Result<Option<u32>, Unsupported> {
        let functions = self.code.functions();
        if let Some(function) = functions.iter().rev().find(|f| f.name == name) {
            return Ok(Some(function.address));
        }
        if !fold {
            return Ok(None);
        }
        if !name.is_ascii() || !functions.iter().all(|f| f.name.is_ascii()) {
            return Err(Unsupported::FunctionLookupCase(name.into()));
        }
        Ok(functions
            .iter()
            .rev()
            .find(|f| f.name.eq_ignore_ascii_case(name))
            .map(|f| f.address))
    }
    fn transfer_call(&mut self, address: u32, args: Vec<Item>) {
        self.pending_return_ip = self.ip;
        self.ip = i64::from(address);
        self.pending_args = args;
    }
    fn enter(&mut self) -> Result<(), Error> {
        let name = self.string()?;
        let count = self.i32();
        if count == -1 {
            self.u8(); // source marker is unconstrained
            let relative = self.i32();
            let target = self.ip + i64::from(relative);
            if !self.code.image().is_instruction_boundary(target) {
                return Err(Error::InvalidExceptionTarget(target));
            }
            let Some(frame) = self.frames.last_mut() else {
                return Err(Error::TryScope);
            };
            if frame.block_locals.len() >= MAX_BLOCK_DEPTH {
                return Err(Error::TryScope);
            }
            frame.block_locals.push(frame.local_order.len());
            frame.exception_handlers.push(ExceptionHandler {
                target,
                depth: frame.block_locals.len(),
                locals: frame.local_order.len(),
                stack: self.stack.len(),
            });
            return Ok(());
        }
        let mut formals = Vec::with_capacity(count as usize);
        for _ in 0..count {
            let ty = self.u8();
            if ty == 0 {
                self.string()?;
            }
            formals.push((ty, self.string()?));
        }
        if name == "@CATCH" {
            if let Some(frame) = self.frames.last_mut() {
                if frame.pending_catch.is_some() {
                    if frame.block_locals.len() >= MAX_BLOCK_DEPTH
                        || frame.local_order.len() + formals.len() > MAX_LOCALS
                        || formals.len() != 2
                    {
                        return Err(Error::CatchInvalid);
                    }
                    let pending = frame.pending_catch.take().unwrap();
                    frame.block_locals.push(frame.local_order.len());
                    frame.add(
                        formals[0].1.clone(),
                        Item::Value(Value::Integer(i64::from(pending.code))),
                    );
                    frame.add(
                        formals[1].1.clone(),
                        Item::Value(Value::String(pending.message)),
                    );
                    return Ok(());
                }
            }
        }
        let inner = self.pending_return_ip < 0 && !self.frames.is_empty() && name.is_empty();
        if inner {
            let frame = self.frames.last_mut().unwrap();
            if frame.block_locals.len() >= MAX_BLOCK_DEPTH
                || frame.local_order.len() + formals.len() > MAX_LOCALS
            {
                return Err(Error::BlockLimit);
            }
            let locals = formals
                .into_iter()
                .map(|(ty, n)| Ok((n, Item::Value(default_value(ty)?))))
                .collect::<Result<Vec<_>, Error>>()?;
            frame.block_locals.push(frame.local_order.len());
            for (n, v) in locals {
                frame.add(n, v);
            }
        } else {
            if self.frames.len() >= MAX_CALL_DEPTH {
                return Err(Error::CallDepthLimit);
            }
            let this_obj = if !self.pending_args.is_empty()
                && formals.first().is_some_and(|(_, n)| n == "this")
            {
                match &self.pending_args[0] {
                    Item::Value(Value::RuntimeObject(object)) => Some(object.clone()),
                    Item::Value(Value::Null) => None,
                    _ => return Err(Unsupported::MemberFrame.into()),
                }
            } else {
                None
            };
            let mut frame = Frame {
                id: self.next_frame_id,
                name,
                return_ip: self.pending_return_ip,
                local_order: Vec::new(),
                block_locals: Vec::new(),
                this_obj,
                exception_handlers: Vec::new(),
                pending_catch: None,
                last_new_var_name: String::new(),
                last_new_stack_size: -1,
                values: Rc::new(RefCell::new(BTreeMap::new())),
            };
            for (i, (ty, n)) in formals.into_iter().enumerate() {
                let item = if let Some(arg) = self.pending_args.get(i) {
                    let value = self.resolve(arg)?;
                    if ty == 1 && n != "this" && !matches!(value, Value::RuntimeObject(_)) {
                        arg.clone()
                    } else {
                        Item::Value(value)
                    }
                } else {
                    Item::Value(default_value(ty)?)
                };
                frame.add(n, item);
            }
            self.pending_return_ip = -1;
            self.pending_args.clear();
            self.next_frame_id += 1;
            self.frames.push(frame);
        }
        Ok(())
    }
    fn throw_script(&mut self, code: u16, message: String) -> Result<(), Error> {
        let Some(index) = self
            .frames
            .iter()
            .rposition(|f| !f.exception_handlers.is_empty())
        else {
            return Err(Error::UnhandledException { code, message });
        };
        let handler = self.frames[index]
            .exception_handlers
            .last()
            .unwrap()
            .clone();
        if self.stack.len() < handler.stack {
            return Err(Error::ThrowCorruptStack);
        }
        self.frames.truncate(index + 1);
        self.stack.truncate(handler.stack);
        let frame = &mut self.frames[index];
        frame.exception_handlers.pop();
        frame.block_locals.truncate(handler.depth);
        while frame.local_order.len() > handler.locals {
            frame
                .values
                .borrow_mut()
                .remove(&frame.local_order.pop().unwrap());
        }
        frame.pending_catch = Some(PendingCatch { code, message });
        self.pending_return_ip = -1;
        self.pending_args.clear();
        self.ip = handler.target;
        Ok(())
    }
    fn target(&self, relative: i32, operation: &'static str) -> Result<i64, Error> {
        let target = self.ip + i64::from(relative);
        if !self.code.image().is_instruction_boundary(target) {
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

fn default_value(ty: u8) -> Result<Value, Unsupported> {
    Ok(match ty {
        0 | 1 => Value::Null,
        2 => Value::RuntimeArray(RuntimeArray::new(Vec::new())),
        3 => Value::RuntimeHash(RuntimeHash::new()),
        4 => Value::Integer(0),
        5 => Value::Real(0.0),
        6 => Value::String(String::new()),
        _ => return Err(Unsupported::CompoundFormal(ty)),
    })
}
fn materialize(value: &Value) -> Value {
    match value {
        Value::Array(values) => {
            Value::RuntimeArray(RuntimeArray::new(values.iter().map(materialize).collect()))
        }
        Value::Hash(fields) | Value::Group(fields) => {
            let hash = RuntimeHash::new();
            for entry in fields.entries() {
                hash.set(
                    HashKey::String(entry.name.clone()),
                    materialize(&entry.value),
                );
            }
            Value::RuntimeHash(hash)
        }
        Value::Object(instance) => {
            let object = RuntimeObject::new(&instance.class);
            for entry in instance.fields.entries() {
                object.set_named(entry.name.clone(), materialize(&entry.value));
            }
            Value::RuntimeObject(object)
        }
        other => other.clone(),
    }
}
fn qualified(value: &Value) -> Result<(), Unsupported> {
    if matches!(
        value,
        Value::RuntimeArray(_) | Value::RuntimeHash(_) | Value::RuntimeObject(_)
    ) {
        Ok(())
    } else {
        scalar(value)
    }
}
fn reaches_container(value: &Value, target: (u8, usize)) -> bool {
    let mut pending = vec![value.clone()];
    let mut visited = HashSet::new();
    while let Some(value) = pending.pop() {
        match value {
            Value::RuntimeArray(array) => {
                let id = (0, array.identity_key());
                if id == target {
                    return true;
                }
                if visited.insert(id) {
                    pending.extend(array.entries().iter().cloned());
                }
            }
            Value::RuntimeHash(hash) => {
                let id = (1, hash.identity_key());
                if id == target {
                    return true;
                }
                if visited.insert(id) {
                    pending.extend(hash.entries().iter().map(|(_, v)| v.clone()));
                }
            }
            Value::RuntimeObject(object) => {
                let id = (2, object.identity_key());
                if id == target {
                    return true;
                }
                if visited.insert(id) {
                    pending.extend(object.field_values().iter().map(|e| e.value.clone()));
                }
            }
            _ => {}
        }
    }
    false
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
        Value::RuntimeArray(a) => !a.entries().is_empty(),
        Value::RuntimeHash(h) => !h.entries().is_empty(),
        Value::RuntimeObject(_) => true,
        _ => unreachable!("qualified value"),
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
        Value::Null | Value::RuntimeArray(_) | Value::RuntimeHash(_) | Value::RuntimeObject(_) => {
            Ok(0)
        }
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
        Value::Null | Value::RuntimeArray(_) | Value::RuntimeHash(_) => Ok(0.0),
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
        Value::RuntimeArray(_) | Value::RuntimeHash(_) => {
            let mut out = String::new();
            compound_text(value, 0, &mut out)?;
            Ok(out)
        }
        _ => Err(Unsupported::CompoundValue),
    }
}
fn append_qualified(out: &mut String, text: &str) -> Result<(), Unsupported> {
    if out.len().saturating_add(text.len()) > MAX_COMPOUND_TEXT_BYTES {
        return Err(Unsupported::CompoundFormattingLimit);
    }
    out.push_str(text);
    Ok(())
}
fn quoted(text: &str, out: &mut String) -> Result<(), Unsupported> {
    append_qualified(out, "\"")?;
    for c in text.chars() {
        let escaped = match c {
            '\u{0007}' => "\\a",
            '\u{0008}' => "\\b",
            '\t' => "\\t",
            '\n' => "\\n",
            '\u{000b}' => "\\v",
            '\u{000c}' => "\\f",
            '\r' => "\\r",
            '\"' => "\\\"",
            '\'' => "\\'",
            '\\' => "\\\\",
            _ => {
                let mut bytes = [0; 4];
                append_qualified(out, c.encode_utf8(&mut bytes))?;
                continue;
            }
        };
        append_qualified(out, escaped)?;
    }
    append_qualified(out, "\"")
}
fn compound_text(value: &Value, depth: usize, out: &mut String) -> Result<(), Unsupported> {
    if depth > MAX_COMPOUND_DEPTH {
        return Err(Unsupported::CompoundFormattingLimit);
    }
    match value {
        Value::Null => append_qualified(out, "<null>"),
        Value::Integer(i) => append_qualified(out, &i.to_string()),
        Value::String(s) => quoted(s, out),
        Value::Real(_) => Err(Unsupported::RealStringFormat),
        Value::RuntimeArray(a) => {
            append_qualified(out, "[")?;
            for (i, v) in a.entries().iter().enumerate() {
                if i > 0 {
                    append_qualified(out, ", ")?;
                }
                compound_text(v, depth + 1, out)?;
            }
            append_qualified(out, "]")
        }
        Value::RuntimeHash(h) => {
            append_qualified(out, "{ ")?;
            for (i, (k, v)) in h.entries().iter().enumerate() {
                if i > 0 {
                    append_qualified(out, ", ")?;
                }
                match k {
                    HashKey::Integer(i) => append_qualified(out, &i.to_string())?,
                    HashKey::String(s) => quoted(s, out)?,
                }
                append_qualified(out, ": ")?;
                compound_text(v, depth + 1, out)?;
            }
            append_qualified(out, " }")
        }
        _ => Err(Unsupported::CompoundValue),
    }
}
fn structural_equal(
    a: &Value,
    b: &Value,
    depth: usize,
    remaining: &mut usize,
) -> Result<bool, Unsupported> {
    if depth > MAX_COMPOUND_DEPTH || *remaining == 0 {
        return Err(Unsupported::CompoundComparisonLimit);
    }
    *remaining -= 1;
    qualified(a)?;
    qualified(b)?;
    Ok(match (a, b) {
        (Value::Null, Value::Null) => true,
        (Value::Integer(a), Value::Integer(b)) => a == b,
        (Value::Real(a), Value::Real(b)) => a == b,
        (Value::String(a), Value::String(b)) => a == b,
        (Value::RuntimeObject(a), Value::RuntimeObject(b)) => a.same_owner(b),
        (Value::RuntimeArray(a), Value::RuntimeArray(b)) => {
            if a.same_owner(b) {
                return Ok(true);
            }
            let a = a.entries();
            let b = b.entries();
            if a.len() != b.len() {
                return Ok(false);
            }
            for (a, b) in a.iter().zip(b.iter()) {
                if !structural_equal(a, b, depth + 1, remaining)? {
                    return Ok(false);
                }
            }
            true
        }
        (Value::RuntimeHash(a), Value::RuntimeHash(b)) => {
            if a.same_owner(b) {
                return Ok(true);
            }
            let a = a.entries();
            if a.len() != b.entries().len() {
                return Ok(false);
            }
            for (k, v) in a.iter() {
                let Some(other) = b.get(k) else {
                    return Ok(false);
                };
                if !structural_equal(v, &other, depth + 1, remaining)? {
                    return Ok(false);
                }
            }
            true
        }
        _ => false, // source nested Variant equality is type-strict
    })
}
// Legacy array Add reports an ordinary error but returns a fresh empty
// array, which the caller pushes/stores before step observes last_error.
fn operation(op: u8, a: Value, b: Value, concat_limit: &mut bool) -> Result<Value, Unsupported> {
    qualified(&a)?;
    qualified(&b)?;
    if op == 0 {
        if let Value::RuntimeArray(left) = &a {
            let left = left.entries();
            let count = match &b {
                Value::RuntimeArray(right) => right.entries().len(),
                _ => 1,
            };
            if left.len().saturating_add(count) > MAX_DICTIONARY_ENTRIES {
                *concat_limit = true;
                return Ok(Value::RuntimeArray(RuntimeArray::new(Vec::new())));
            }
            let mut result = left.to_vec();
            match b {
                Value::RuntimeArray(right) => result.extend(right.entries().iter().cloned()),
                other => result.push(other),
            }
            return Ok(Value::RuntimeArray(RuntimeArray::new(result)));
        }
    }
    operate(op, a, b)
}
fn operate(op: u8, a: Value, b: Value) -> Result<Value, Unsupported> {
    qualified(&a)?;
    qualified(&b)?;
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
    qualified(&a)?;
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
    qualified(&a)?;
    qualified(&b)?;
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
                (Value::RuntimeObject(a), Value::RuntimeObject(b)) => a.same_owner(b),
                (Value::RuntimeArray(_), Value::RuntimeArray(_))
                | (Value::RuntimeHash(_), Value::RuntimeHash(_)) => {
                    let mut remaining = MAX_COMPARISON_PAIRS;
                    structural_equal(&a, &b, 0, &mut remaining)?
                }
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
