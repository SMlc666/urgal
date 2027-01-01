//! Host-free pure CSX execution: qualified scalar, script frame and typed array/hash/object reference families.
//! Source: csx_vm.gd::step, _apply_operate/_apply_unary/_apply_compare,
//! _to_int/_to_float/is_truthy, scalar store and resolve_value. No host,
//! host-specific compound mutation or asynchronous state is synthesized.

use crate::{
    container::{CodeAdmission, ProgramAdmission, ProgramError, admit_descriptors, utf16},
    host_scene::{HostObject, HostScene, SceneError},
    storage::{
        self, DataDescriptor, Descriptor, Fields, HashKey, InitScope, Named, RuntimeArray,
        RuntimeHash, RuntimeObject, StorageDescriptors, UnsupportedClass, Value,
    },
};

use std::{
    borrow::Cow,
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
    Ref {
        lane: Lane,
        name: String,
    },
    LocalRef(LocalRef),
    ArrayRef {
        owner: RuntimeArray,
        index: i64,
        key: HashKey,
    },
    HashRef {
        owner: RuntimeHash,
        key: HashKey,
    },
    ObjectRef {
        owner: RuntimeObject,
        key: HashKey,
    },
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
    New { mode: u8, kind: u8 },
    CompoundFormal(u8),
    LocalReferenceChain,
    ArrayKey,
    MethodIndex,
    MethodEquality,
    MethodHashKey,
    StringMethodBounds,
    StringMethodLimit,
    UsageMatcherLimit,
    GeometryArgument,
    ObjectNumericDepth,
    VectorOperationLimit,
    ArrayCycle,
    HashCycle,
    ObjectCycle,
    ObjectClass(String),
    HostScene(SceneError),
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
    ArrayMethodLimit,
    StringMethodWriteLimit(String),
    IntegerMethodWriteLimit(String),
    IntegerShiftArguments(String),
    IntegerBitRange {
        method: String,
        bit: i64,
    },
    StringFunctionMissing(String),
    NullMemberMissing(String),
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

/// The authored UpdateWindow calls request presentation work on the host.
/// This receipt is a request only: it is not proof of a presented frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RedrawRequest {
    pub revision: i64,
}

/// Explicit native window-update capability. The caller owns the actual
/// presentation callback and must not claim a frame was drawn merely
/// because a request arrived. Shutdown suppresses further requests.
pub struct WindowUpdates {
    revision: i64,
    shutdown: bool,
    on_redraw: Box<dyn FnMut(RedrawRequest)>,
}
impl WindowUpdates {
    pub fn new(on_redraw: impl FnMut(RedrawRequest) + 'static) -> Self {
        Self {
            revision: 0,
            shutdown: false,
            on_redraw: Box::new(on_redraw),
        }
    }
    pub fn revision(&self) -> i64 {
        self.revision
    }
    pub fn is_shutdown(&self) -> bool {
        self.shutdown
    }
    /// Retire redraw ingress. This does not simulate other host teardown.
    pub fn shutdown(&mut self) {
        self.shutdown = true;
    }
    fn update(&mut self) {
        if !self.shutdown {
            self.revision = self.revision.wrapping_add(1);
            (self.on_redraw)(RedrawRequest {
                revision: self.revision,
            });
        }
    }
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
    window_updates: Option<WindowUpdates>,
    host_scene: Option<HostScene>,
}

impl<'a> PureVm<'a> {
    /// Starts a frame-free, host-free instruction entry from immutable
    /// preadmitted storage; no prologue or constructor is automatically
    /// dispatched. Use load_pure for actual fresh authored initialization.
    pub fn new(program: ProgramAdmission<'a>, ip: i64) -> Self {
        Self::new_with_optional_window_updates(program, ip, None)
    }
    pub fn new_with_window_updates(
        program: ProgramAdmission<'a>,
        ip: i64,
        updates: WindowUpdates,
    ) -> Self {
        Self::new_with_optional_window_updates(program, ip, Some(updates))
    }
    fn new_with_optional_window_updates(
        program: ProgramAdmission<'a>,
        ip: i64,
        updates: Option<WindowUpdates>,
    ) -> Self {
        let mut vm = Self::empty(program.code, ip);
        vm.window_updates = updates;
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
            window_updates: None,
            host_scene: None,
        }
    }

    /// Fresh source load: validate the full image/descriptors first, then
    /// construct globals in physical order, then data (group fields in order).
    /// A constructor sees only already-committed indexed slots; named
    /// dictionary effects may precede a later slot's authored insertion.
    pub fn load_pure(source: &'a [u8]) -> Result<PureLoad<'a>, ProgramError> {
        Self::load_with_capabilities(source, None, None)
    }
    /// Fresh source load with the caller-provided redraw capability available
    /// before authored storage constructors execute.
    pub fn load_with_window_updates(
        source: &'a [u8],
        updates: WindowUpdates,
    ) -> Result<PureLoad<'a>, ProgramError> {
        Self::load_with_capabilities(source, Some(updates), None)
    }
    /// Fresh native hosted load. Only the explicit qualified retained scene
    /// methods are admitted, not a general host service fallback.
    pub fn load_with_host_scene(
        source: &'a [u8],
        scene: HostScene,
        updates: Option<WindowUpdates>,
    ) -> Result<PureLoad<'a>, ProgramError> {
        Self::load_with_capabilities(source, updates, Some(scene))
    }
    fn load_with_capabilities(
        source: &'a [u8],
        updates: Option<WindowUpdates>,
        scene: Option<HostScene>,
    ) -> Result<PureLoad<'a>, ProgramError> {
        let (code, descriptors) = admit_descriptors(source)?;
        let mut vm = Self::empty(code, 0);
        vm.window_updates = updates;
        vm.host_scene = scene;
        match vm.initialize_storage(&descriptors) {
            Ok(()) => Ok(PureLoad::Ready(vm)),
            Err(error) => {
                vm.initialization_failed = true;
                Ok(PureLoad::Failed { vm, error })
            }
        }
    }

    pub fn window_updates(&self) -> Option<&WindowUpdates> {
        self.window_updates.as_ref()
    }
    pub fn window_updates_mut(&mut self) -> Option<&mut WindowUpdates> {
        self.window_updates.as_mut()
    }

    pub fn host_scene(&self) -> Option<&HostScene> {
        self.host_scene.as_ref()
    }

    fn qualify_value(&self, value: &Value) -> Result<(), Unsupported> {
        qualified(value)?;
        if let Value::HostObject(object) = value
            && !self
                .host_scene
                .as_ref()
                .is_some_and(|scene| scene.owns(object))
        {
            return Err(Unsupported::HostScene(SceneError::ForeignOwner));
        }
        Ok(())
    }

    fn qualify_external(&self, values: &[Value]) -> Result<(), Unsupported> {
        // A public entry in either a hosted or host-free VM must reject
        // nested host handles that are not owned by that exact scene.
        let mut pending = Vec::new();
        let enqueue = |pending: &mut Vec<Value>, v: &Value| -> Result<(), Unsupported> {
            self.qualify_value(v)?;
            // Clone only cheap Rc handles, never clone a scalar string or
            // materialize a shared DAG merely to check host ownership.
            if matches!(
                v,
                Value::RuntimeArray(_) | Value::RuntimeHash(_) | Value::RuntimeObject(_)
            ) {
                pending.push(v.clone());
            }
            Ok(())
        };
        let mut visited = HashSet::new();
        let mut remaining = 1_048_576usize;
        let charge = |remaining: &mut usize, n: usize| -> Result<(), Unsupported> {
            *remaining = remaining
                .checked_sub(n)
                .ok_or(Unsupported::HostScene(SceneError::Limit))?;
            Ok(())
        };
        charge(&mut remaining, values.len())?;
        for value in values {
            enqueue(&mut pending, value)?;
        }
        while let Some(v) = pending.pop() {
            match v {
                Value::RuntimeArray(a) if visited.insert((0, a.identity_key())) => {
                    charge(&mut remaining, a.entries().len())?;
                    for v in a.entries().iter() {
                        enqueue(&mut pending, v)?;
                    }
                }
                Value::RuntimeHash(h) if visited.insert((1, h.identity_key())) => {
                    charge(&mut remaining, h.entries().len())?;
                    for (_, v) in h.entries().iter() {
                        enqueue(&mut pending, v)?;
                    }
                }
                Value::RuntimeObject(o) if visited.insert((2, o.identity_key())) => {
                    charge(&mut remaining, o.field_values().len())?;
                    for f in o.field_values().iter() {
                        enqueue(&mut pending, &f.value)?;
                    }
                }
                _ => {}
            }
        }
        Ok(())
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
        self.qualify_external(&args)?;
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
    /// retirement of the caller continuation. Executed unsupported
    /// continuations stop the qualified VM; refused lookup preflight does
    /// not execute code. Ordinary source errors remain observable.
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
        // Public preflight is complete before run_sync installs its
        // temporary continuation. Internal constructors use direct checks.
        self.sync_limits(args.len(), budget)?;
        self.qualify_external(&args)
            .map_err(|e| SyncFailure::preflight(e.into()))?;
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
                        self.qualify_value(v)?;
                        Ok(v.clone())
                    }
                    Some(_) => Err(Unsupported::LocalReferenceChain),
                };
            }
            Item::NullRef(_) => return Ok(Value::Null),
            Item::ObjectRef { owner, key } => {
                let value = owner.get(key).unwrap_or(Value::Null);
                self.qualify_value(&value)?;
                return Ok(value);
            }
            Item::HashRef { owner, key } => {
                let value = owner.get(key).unwrap_or(Value::Null);
                self.qualify_value(&value)?;
                return Ok(value);
            }
            Item::ArrayRef { owner, index, .. } => {
                let elements = owner.entries();
                let v = usize::try_from(*index)
                    .ok()
                    .and_then(|i| elements.get(i))
                    .unwrap_or(&Value::Null);
                self.qualify_value(v)?;
                return Ok(v.clone());
            }
        };
        self.qualify_value(value)?;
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
                    1..=3 => HashKey::Null,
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
                let key = scalar_key(&key)?;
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
                } else if matches!(kind, 1..=3) {
                    "<null>".into()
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
                        2 | 3 => HashKey::Null,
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
                    1..=3 => "<null>".into(),
                    _ => return Err(Unsupported::Load { mode, kind }.into()),
                };
                self.stack.push(Item::Ref { lane, name });
            }
            _ => return Err(Unsupported::Load { mode, kind }.into()),
        }
        Ok(())
    }
    fn create_pure_object(&mut self, class: &str) -> Result<Value, Error> {
        if let Some(scene) = self.host_scene.as_mut()
            && let Some(object) = scene.create(class).map_err(Unsupported::HostScene)?
        {
            return Ok(Value::HostObject(object));
        }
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
    fn sync_limits(&self, argc: usize, budget: u64) -> Result<(), SyncFailure> {
        if argc > MAX_CALL_ARGUMENTS {
            return Err(SyncFailure::preflight(Error::SyncArguments));
        }
        if !(1..=MAX_SYNC_STEPS).contains(&budget) {
            return Err(SyncFailure::preflight(Error::SyncBudget));
        }
        if self.sync_scopes.len() >= MAX_SYNC_NESTED_DEPTH {
            return Err(SyncFailure::preflight(Error::SyncDepthLimit));
        }
        Ok(())
    }
    fn run_sync(
        &mut self,
        address: u32,
        args: Vec<Value>,
        budget: u64,
    ) -> Result<SyncResult, SyncFailure> {
        self.sync_limits(args.len(), budget)?;
        for arg in &args {
            self.qualify_value(arg)
                .map_err(|e| SyncFailure::preflight(e.into()))?;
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
            if let Some(owner) = self.current_this()
                && !owner.set_named(name, value)
            {
                return Err(Error::ObjectFieldLimit);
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
            Item::ArrayRef { owner, index, .. } => {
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
                    HashKey::Null => {
                        owner.set_named("<null>".into(), value.clone());
                    }
                    HashKey::Real(_) => return Err(Unsupported::ElementKey.into()),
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
                | Value::RuntimeObject(_)
                | Value::HostObject(_),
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
    // Builtin MakeUpper/MakeLower perform CsxRef.set_value directly rather
    // than store's declaration-latch/operand coercion. Scalar replacement
    // cannot introduce a compound ownership cycle.
    fn write_scalar_reference(
        &mut self,
        reference: &Item,
        value: Value,
    ) -> Result<bool, Unsupported> {
        debug_assert!(matches!(
            value,
            Value::Null | Value::Integer(_) | Value::Real(_) | Value::String(_)
        ));
        Ok(match reference {
            Item::Value(_) => true,
            Item::Ref { lane, name } => {
                let names = match lane {
                    Lane::Global => &mut self.globals,
                    Lane::Data => &mut self.data,
                };
                if names.get(name).is_none() && names.entries().len() >= MAX_DICTIONARY_ENTRIES {
                    false
                } else {
                    names.set(name.clone(), value);
                    true
                }
            }
            Item::LocalRef(reference) => {
                let mut locals = reference.values.borrow_mut();
                if matches!(locals.get(&reference.name),Some(item) if !matches!(item,Item::Value(_)))
                {
                    return Err(Unsupported::LocalReferenceChain);
                }
                if !locals.contains_key(&reference.name) && locals.len() >= MAX_DICTIONARY_ENTRIES {
                    false
                } else {
                    locals.insert(reference.name.clone(), Item::Value(value));
                    true
                }
            }
            Item::ArrayRef { owner, index, .. } => {
                if let Some(i) = usize::try_from(*index)
                    .ok()
                    .filter(|i| *i < owner.entries().len() || *i < MAX_DICTIONARY_ENTRIES)
                {
                    owner.set(i, value);
                    true
                } else {
                    false
                }
            }
            Item::HashRef { owner, key } => {
                if owner.get(key).is_none() && owner.entries().len() >= MAX_DICTIONARY_ENTRIES {
                    false
                } else {
                    owner.set(key.clone(), value);
                    true
                }
            }
            Item::ObjectRef { owner, key } => match key {
                HashKey::Integer(i) => owner.set_index(*i, value),
                HashKey::String(name) => {
                    owner.set_named(name.clone(), value);
                    true
                }
                HashKey::Null => {
                    owner.set_named("<null>".into(), value);
                    true
                }
                HashKey::Real(_) => return Err(Unsupported::ElementKey),
            },
            Item::NullRef(_) => false,
        })
    }
    fn element(&mut self, owner: Value, key: HashKey) -> Result<(), Error> {
        match owner {
            Value::RuntimeArray(owner) => {
                // Source CsxRef retains the authored key, while array
                // access uses direct int(key). Qualified conversion is pure.
                let index = match &key {
                    HashKey::Integer(i) => *i,
                    HashKey::String(s) => decimal(s)?,
                    HashKey::Real(bits) => to_int(&Value::Real(f64::from_bits(*bits)))?,
                    HashKey::Null => return Err(Unsupported::ArrayKey.into()),
                };
                self.stack.push(Item::ArrayRef { owner, index, key });
            }
            Value::RuntimeHash(owner) => self.stack.push(Item::HashRef { owner, key }),
            Value::RuntimeObject(owner) => {
                if matches!(key, HashKey::Real(_)) {
                    return Err(Unsupported::ElementKey.into());
                }
                self.stack.push(Item::ObjectRef { owner, key });
            }
            Value::Null => self.stack.push(Item::NullRef(key)),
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
                    Value::HostObject(object) => object.class(),
                    _ => return Err(Unsupported::CompoundValue.into()),
                };
                self.push(Value::String(ty.into()));
                return Ok(());
            }
            if matches!(name.as_str(), "hitret" | "GetCursorPos" | "GetRectangle") {
                return Err(Unsupported::Call { mode, name }.into());
            }
            match &resolved[0] {
                Value::Null => {
                    let value = null_member(&name, &resolved[1..])?;
                    // Source null-string fallback does not write the raw
                    // reference, even for MakeUpper or MakeLower.
                    self.push(value);
                    return Ok(());
                }
                Value::String(receiver) => {
                    if name == "Call" {
                        let address = self
                            .lookup_function(receiver, true)?
                            .ok_or_else(|| Error::StringFunctionMissing(receiver.clone()))?;
                        // Unlike ordinary script calls, String.Call transfers
                        // resolved values, not the raw argument references.
                        self.transfer_call(
                            address,
                            resolved[1..].iter().cloned().map(Item::Value).collect(),
                        );
                        return Ok(());
                    }
                    let value = string_method(receiver, &name, &resolved[1..])?;
                    if matches!(name.as_str(), "MakeUpper" | "MakeLower")
                        && !self.write_scalar_reference(&args[0], value.clone())?
                    {
                        return Err(Error::StringMethodWriteLimit(name));
                    }
                    self.push(value);
                    return Ok(());
                }
                Value::Integer(receiver) => {
                    let (value, writes) = integer_method(*receiver, &name, &resolved[1..])?;
                    if writes && !self.write_scalar_reference(&args[0], value.clone())? {
                        return Err(Error::IntegerMethodWriteLimit(name));
                    }
                    self.push(value);
                    return Ok(());
                }
                Value::Real(receiver) => {
                    let value = real_method(*receiver, &name, &resolved[1..])?;
                    self.push(value);
                    return Ok(());
                }
                Value::RuntimeArray(array) => {
                    let value = array_method(array, &name, &resolved[1..])?;
                    self.push(value);
                    return Ok(());
                }
                Value::RuntimeHash(hash) => {
                    let value = hash_method(hash, &name, &resolved[1..])?;
                    self.push(value);
                    return Ok(());
                }
                _ => {}
            }
            if let Value::HostObject(receiver) = &resolved[0] {
                let value = self.host_member(receiver, &name, &resolved[1..])?;
                self.push(value);
                return Ok(());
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
        if mode == 5
            && let Some(receiver) = self.current_this()
        {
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
        if let Some(address) = self.lookup_function(&name, true)? {
            self.transfer_call(address, args);
            return Ok(());
        }
        // Only the explicit pure host-dispatch source branches are admitted.
        // Authored script functions retain precedence over these builtins.
        let value = match name.as_str() {
            "IsHitRect" => hit_rect(&resolved)?,
            // The tracked source currently does not initialize RNG state.
            "InitRandom" => Value::Integer(0),
            "UpdateWindow" | "Window::UpdateWindow" => {
                let Some(updates) = &mut self.window_updates else {
                    return Err(Unsupported::Call { mode, name }.into());
                };
                updates.update();
                Value::Integer(0)
            }
            _ => return Err(Unsupported::Call { mode, name }.into()),
        };
        self.push(value);
        Ok(())
    }
    fn host_member(
        &mut self,
        receiver: &HostObject,
        method: &str,
        args: &[Value],
    ) -> Result<Value, Error> {
        let zero = Value::Integer(0);
        let unsupported = || Unsupported::Call {
            mode: 2,
            name: method.into(),
        };
        // The receiver/argument resolution has already verified direct
        // host identities belong to this session.
        match receiver {
            HostObject::Sprite(sprite) => match method {
                "CreateSprite" => {
                    // The decoded source currently ignores format, but
                    // the legacy dispatch consumes its numeric conversion.
                    let _format = args.first().map(to_int).transpose()?.unwrap_or(0);
                    let w = args.get(1).map(to_int).transpose()?.unwrap_or(0);
                    let h = args.get(2).map(to_int).transpose()?.unwrap_or(0);
                    Ok(Value::Integer(
                        sprite.create_blank(w, h).map_err(Unsupported::HostScene)?,
                    ))
                }
                "FillRect" => {
                    let color = args.get(1).map(to_int).transpose()?.unwrap_or(0);
                    let trans = args.get(2).map(to_int).transpose()?.unwrap_or(0);
                    let _flags = args.get(3).map(to_int).transpose()?.unwrap_or(0);
                    if !sprite.has_bitmap() {
                        return Ok(zero);
                    }
                    let rect = match args.first() {
                        None | Some(Value::Null) => None,
                        Some(Value::RuntimeObject(object)) => {
                            let mut bounds = [0; 4];
                            for (i, field) in ["left", "top", "right", "bottom"].iter().enumerate()
                            {
                                bounds[i] = object
                                    .with_named(field, |v| to_int(v.unwrap_or(&Value::Null)))?;
                            }
                            Some(bounds)
                        }
                        _ => return Err(unsupported().into()),
                    };
                    sprite
                        .fill_bitmap(rect, color, trans)
                        .map_err(Unsupported::HostScene)?;
                    Ok(zero)
                }
                "SetBackColor" => {
                    let rgb = args.first().map(to_int).transpose()?.unwrap_or(0);
                    let enabled = args.get(1).is_some_and(truthy);
                    sprite.set_back_color(rgb, enabled);
                    Ok(zero)
                }
                "MovePosition" | "SetPos" | "SetPosition" => {
                    if args.len() >= 2 {
                        sprite
                            .move_position(to_int(&args[0])?, to_int(&args[1])?)
                            .map_err(Unsupported::HostScene)?;
                    }
                    Ok(zero)
                }
                "SetVisible" => {
                    if let Some(value) = args.first() {
                        sprite.set_visible(to_int(value)?);
                    }
                    Ok(zero)
                }
                "IsVisible" => Ok(boolean(sprite.visible())),
                "SetTransparency" => {
                    if let Some(value) = args.first() {
                        // No form/button item IDs are admitted yet. Empty
                        // paths (including only separators) designate self;
                        // all nonempty path components are missing.
                        let path = args
                            .get(1)
                            .map(method_text)
                            .transpose()?
                            .unwrap_or_default();
                        if path.split('\\').all(str::is_empty) {
                            sprite.set_transparency(to_int(value)?);
                        }
                    }
                    Ok(zero)
                }
                "GetTransparency" => Ok(Value::Integer(sprite.transparency())),
                "AddSprite" => {
                    if args.len() >= 2 {
                        let z = to_int(&args[0])?;
                        if let Value::HostObject(HostObject::Sprite(child)) = &args[1] {
                            sprite.add(z, child).map_err(Unsupported::HostScene)?;
                        }
                    }
                    Ok(zero)
                }
                "DetachSprite" => {
                    if let Some(Value::HostObject(HostObject::Sprite(child))) = args.first() {
                        sprite.detach(child);
                    }
                    Ok(zero)
                }
                "DetachAllSprite" => {
                    sprite.detach_all();
                    Ok(zero)
                }
                _ => Err(unsupported().into()),
            },
            HostObject::Window(window) => match method {
                "CreateDisplay" => {
                    let _mode = args.first().map(to_int).transpose()?.unwrap_or(0);
                    let _depth = args.get(1).map(to_int).transpose()?.unwrap_or(0);
                    let w = args.get(2).map(to_int).transpose()?.unwrap_or(800);
                    let h = args.get(3).map(to_int).transpose()?.unwrap_or(600);
                    Ok(Value::Integer(
                        window
                            .set_extent(w, h, false)
                            .map_err(Unsupported::HostScene)?,
                    ))
                }
                "ChangeDisplaySize" => {
                    let w = args.first().map(to_int).transpose()?.unwrap_or(800);
                    let h = args.get(1).map(to_int).transpose()?.unwrap_or(600);
                    Ok(Value::Integer(
                        window
                            .set_extent(w, h, true)
                            .map_err(Unsupported::HostScene)?,
                    ))
                }

                "AddSprite" => {
                    if args.len() >= 2 {
                        let z = to_int(&args[0])?;
                        if let Value::HostObject(HostObject::Sprite(child)) = &args[1] {
                            window.add(z, child);
                        }
                    }
                    Ok(zero)
                }
                "DetachSprite" => {
                    if let Some(Value::HostObject(HostObject::Sprite(child))) = args.first() {
                        window.detach(child);
                    }
                    Ok(zero)
                }
                "DetachAllSprite" => {
                    window.detach_all();
                    Ok(zero)
                }
                "UpdateWindow" | "Refresh" => {
                    if !self
                        .window_updates
                        .as_ref()
                        .is_some_and(WindowUpdates::is_shutdown)
                    {
                        self.host_scene
                            .as_mut()
                            .ok_or_else(unsupported)?
                            .redraw(window);
                    }
                    Ok(zero)
                }
                _ => Err(unsupported().into()),
            },
        }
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
        // Godot builds a lowercase dictionary in authored table order.
        // Its simple Unicode mapping is shared with String.MakeLower;
        // no normalization or multi-codepoint case folding is performed.
        Ok(functions
            .iter()
            .rev()
            .find(|f| {
                f.name
                    .chars()
                    .map(|c| simple_case(c, false))
                    .eq(name.chars().map(|c| simple_case(c, false)))
            })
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
        if name == "@CATCH"
            && let Some(frame) = self.frames.last_mut()
            && frame.pending_catch.is_some()
        {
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
                    if ty == 1
                        && n != "this"
                        && !matches!(value, Value::RuntimeObject(_) | Value::HostObject(_))
                    {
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
        Value::RuntimeArray(_)
            | Value::RuntimeHash(_)
            | Value::RuntimeObject(_)
            | Value::HostObject(_)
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
        Value::RuntimeObject(_) | Value::HostObject(_) => true,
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
        Value::Null
        | Value::RuntimeArray(_)
        | Value::RuntimeHash(_)
        | Value::RuntimeObject(_)
        | Value::HostObject(_) => Ok(0),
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
    to_float_depth(value, 0)
}
fn to_float_depth(value: &Value, depth: usize) -> Result<f64, Unsupported> {
    if depth > MAX_COMPOUND_DEPTH {
        return Err(Unsupported::ObjectNumericDepth);
    }
    match value {
        Value::Null | Value::RuntimeArray(_) | Value::RuntimeHash(_) | Value::HostObject(_) => {
            Ok(0.0)
        }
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
        Value::RuntimeObject(object) => {
            // Source fields.has("x") has priority even if its value is null.
            // Borrow recursively rather than cloning heap-owned scalar leaves.
            object.with_named("x", |x| {
                if let Some(x) = x {
                    to_float_depth(x, depth + 1)
                } else {
                    object.with_named("value", |v| {
                        if let Some(v) = v {
                            to_float_depth(v, depth + 1)
                        } else {
                            Ok(0.0)
                        }
                    })
                }
            })
        }
        _ => Err(Unsupported::CompoundValue),
    }
}
// Source uses Godot Variant str(real), not Rust Display. Qualify only
// exact dyadic finite values n/256 within ±2^20 (≤15 decimal digits),
// and source-observed nonfinite strings. No rounding approximation for
// arbitrary f64. Normalize signed zero only for textual representation.
fn real_text(value: f64) -> Result<String, Unsupported> {
    if value.is_nan() {
        return Ok("nan".into());
    }
    if value.is_infinite() {
        return Ok(if value.is_sign_negative() {
            "-inf"
        } else {
            "inf"
        }
        .into());
    }
    let scaled = value * 256.0;
    if value.abs() > 1_048_576.0 || scaled.fract() != 0.0 {
        return Err(Unsupported::RealStringFormat);
    }
    let n = scaled as i64;
    let mag = n.unsigned_abs();
    let whole = mag / 256;
    let fraction = format!("{:08}", (mag % 256) * 390_625);
    let fraction = fraction.trim_end_matches('0');
    let sign = if n < 0 { "-" } else { "" };
    Ok(format!(
        "{sign}{whole}.{}",
        if fraction.is_empty() { "0" } else { fraction }
    ))
}

fn text(value: &Value) -> Result<String, Unsupported> {
    match value {
        Value::Null => Ok(String::new()),
        Value::String(v) => Ok(v.clone()),
        Value::Integer(v) => Ok(v.to_string()),
        Value::Real(v) => real_text(*v),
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
        Value::Real(v) => append_qualified(out, &real_text(*v)?),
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
                    HashKey::Null => append_qualified(out, "<null>")?,
                    HashKey::Real(bits) => {
                        append_qualified(out, &real_text(f64::from_bits(*bits))?)?
                    }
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
        (Value::HostObject(a), Value::HostObject(b)) => a == b,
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
// Builtin receiver methods use Godot's direct int(Variant) conversion,
// not CSX _to_int (which deliberately defaults null/compound to zero).
fn scalar_key(value: &Value) -> Result<HashKey, Unsupported> {
    Ok(match value {
        Value::Integer(i) => HashKey::Integer(*i),
        Value::String(s) => HashKey::String(s.clone()),
        Value::Real(v) => HashKey::Real(v.to_bits()),
        Value::Null => HashKey::Null,
        _ => return Err(Unsupported::ElementKey),
    })
}
fn method_index(value: &Value) -> Result<i64, Unsupported> {
    match value {
        Value::Integer(_) | Value::Real(_) | Value::String(_) => to_int(value),
        _ => Err(Unsupported::MethodIndex),
    }
}
fn method_arg_index(args: &[Value], index: usize, default: i64) -> Result<i64, Unsupported> {
    args.get(index).map(method_index).unwrap_or(Ok(default))
}
fn direct_variant_equality(
    a: &Value,
    b: &Value,
    remaining: &mut usize,
) -> Result<bool, Unsupported> {
    match (a, b) {
        (Value::Integer(x), Value::Real(y)) | (Value::Real(y), Value::Integer(x)) => {
            *remaining = remaining
                .checked_sub(1)
                .ok_or(Unsupported::CompoundComparisonLimit)?;
            Ok(*x as f64 == *y)
        }
        (Value::Null, _) | (_, Value::Null) => {
            *remaining = remaining
                .checked_sub(1)
                .ok_or(Unsupported::CompoundComparisonLimit)?;
            Ok(matches!(a, Value::Null) && matches!(b, Value::Null))
        }
        // Both source variants are RefCounted TYPE_OBJECT. A native host
        // handle and an authored script instance cannot be the same owner.
        (Value::HostObject(_), Value::RuntimeObject(_))
        | (Value::RuntimeObject(_), Value::HostObject(_)) => {
            *remaining = remaining
                .checked_sub(1)
                .ok_or(Unsupported::CompoundComparisonLimit)?;
            Ok(false)
        }
        (Value::Integer(_), Value::Integer(_))
        | (Value::Real(_), Value::Real(_))
        | (Value::String(_), Value::String(_))
        | (Value::RuntimeArray(_), Value::RuntimeArray(_))
        | (Value::RuntimeHash(_), Value::RuntimeHash(_))
        | (Value::RuntimeObject(_), Value::RuntimeObject(_))
        | (Value::HostObject(_), Value::HostObject(_)) => structural_equal(a, b, 0, remaining),
        // Godot's direct Variant operator rejects mismatched nonnumeric,
        // non-null types instead of using CSX compare's coercions.
        _ => Err(Unsupported::MethodEquality),
    }
}
// Source Godot String is indexed by Unicode scalar/codepoint, not UTF-8
// bytes or grapheme clusters. Its uppercase/lowercase mapping is simple
// one-codepoint, not Rust's full Unicode expansion. Exhaustive comparison
// against Godot 4.8 and pinned Rust 1.101 established these only overrides.
fn simple_case(c: char, upper: bool) -> char {
    let cp = c as u32;
    if upper {
        let override_cp = match cp {
            0x1f80..=0x1f87 | 0x1f90..=0x1f97 | 0x1fa0..=0x1fa7 => Some(cp + 8),
            0x1fb3 => Some(0x1fbc),
            0x1fc3 => Some(0x1fcc),
            0x1ff3 => Some(0x1ffc),
            _ => None,
        };
        if let Some(cp) = override_cp {
            return char::from_u32(cp).expect("case scalar");
        }
        let mut mapped = c.to_uppercase();
        let first = mapped.next().expect("nonempty mapping");
        if mapped.next().is_none() { first } else { c }
    } else {
        if c == '\u{0130}' {
            return 'i';
        }
        let mut mapped = c.to_lowercase();
        let first = mapped.next().expect("nonempty mapping");
        if mapped.next().is_none() { first } else { c }
    }
}
fn method_text(value: &Value) -> Result<String, Unsupported> {
    // Bare Godot str(null) is <null>; CSX concatenation text(null) is empty.
    if matches!(value, Value::Null) {
        Ok("<null>".into())
    } else {
        text(value)
    }
}
fn string_index(args: &[Value], index: usize, default: i64) -> Result<i32, Unsupported> {
    let value = method_arg_index(args, index, default)?;
    // Source String methods narrow to signed 32-bit; extreme values can
    // overflow internal arithmetic. Preserve ordinary indices up to the
    // qualified text-size bound and explicitly refuse the rest.
    if value.unsigned_abs() > MAX_COMPOUND_TEXT_BYTES as u64 {
        return Err(Unsupported::StringMethodBounds);
    }
    Ok(value as i32)
}
// Exact supported csx_usage_matcher.gd grammar: an anchored prefix,
// escaped/quoted literal codepoints, greedy ASCII digit captures and lazy
// dot-star. Use an ordered bounded matcher rather than exposing arbitrary
// regular expressions or assuming other native ECSString grammar.
const MAX_USAGE_TOKENS: usize = 256;
const MAX_USAGE_CHARS: usize = 65_536;
const MAX_USAGE_WORK: usize = 100_000;
#[derive(Clone, Copy)]
enum UsageToken {
    Literal(char),
    Digits,
    Wildcard,
}
fn usage_tokens(usage: &str) -> Result<Option<Vec<UsageToken>>, Unsupported> {
    if usage.len() > 4096 {
        return Err(Unsupported::UsageMatcherLimit);
    }
    let usage: Vec<char> = usage.chars().collect();
    let mut cursor = 0;
    let mut tokens = Vec::new();
    const DIGITS: [char; 8] = ['(', '<', '0', '-', '9', '>', '*', ')'];
    while cursor < usage.len() {
        if usage[cursor..].starts_with(&DIGITS) {
            tokens.push(UsageToken::Digits);
            cursor += DIGITS.len();
        } else if usage[cursor..].starts_with(&['%', 's']) {
            tokens.push(UsageToken::Wildcard);
            cursor += 2;
        } else if usage[cursor] == '\\' {
            cursor += 1;
            if cursor >= usage.len() {
                return Ok(None);
            }
            tokens.push(UsageToken::Literal(usage[cursor]));
            cursor += 1;
        } else if usage[cursor] == '&' {
            let mut end = cursor + 1;
            let mut literal = Vec::new();
            let mut closed = false;
            while end < usage.len() {
                let mut letter = usage[end];
                end += 1;
                if letter == '&' {
                    closed = true;
                    break;
                }
                if letter == '\\' {
                    if end >= usage.len() {
                        break;
                    }
                    letter = usage[end];
                    end += 1;
                }
                literal.push(UsageToken::Literal(letter));
            }
            if closed {
                tokens.extend(literal);
                cursor = end;
            } else {
                tokens.push(UsageToken::Literal('&'));
                cursor += 1;
            }
        } else {
            tokens.push(UsageToken::Literal(usage[cursor]));
            cursor += 1;
        }
        if tokens.len() > MAX_USAGE_TOKENS {
            return Err(Unsupported::UsageMatcherLimit);
        }
    }
    Ok(Some(tokens))
}
fn use_match_work(work: &mut usize) -> Result<(), Unsupported> {
    *work = work.checked_sub(1).ok_or(Unsupported::UsageMatcherLimit)?;
    Ok(())
}
fn match_usage_from(
    tokens: &[UsageToken],
    input: &[char],
    position: usize,
    captures: &mut Vec<(usize, usize)>,
    work: &mut usize,
) -> Result<bool, Unsupported> {
    use_match_work(work)?;
    let Some((token, suffix)) = tokens.split_first() else {
        return Ok(true);
    };
    match token {
        UsageToken::Literal(c) => {
            if input.get(position) == Some(c) {
                match_usage_from(suffix, input, position + 1, captures, work)
            } else {
                Ok(false)
            }
        }
        UsageToken::Digits => {
            let mut end = position;
            while input.get(end).is_some_and(|c| c.is_ascii_digit()) {
                use_match_work(work)?;
                end += 1;
            }
            // PCRE [0-9]* tries the longest available capture first.
            for candidate in (position..=end).rev() {
                captures.push((position, candidate));
                if match_usage_from(suffix, input, candidate, captures, work)? {
                    return Ok(true);
                }
                captures.pop();
            }
            Ok(false)
        }
        UsageToken::Wildcard => {
            // PCRE . excludes LF by default; others (CR, NEL, U+2028)
            // are ordinary codepoints under this exact Godot profile.
            let mut end = position;
            loop {
                if match_usage_from(suffix, input, end, captures, work)? {
                    return Ok(true);
                }
                if input.get(end).is_none_or(|c| *c == '\n') {
                    return Ok(false);
                }
                use_match_work(work)?;
                end += 1;
            }
        }
    }
}
fn match_usage(input: &str, usage: &str) -> Result<Option<Vec<String>>, Unsupported> {
    let Some(tokens) = usage_tokens(usage)? else {
        return Ok(None);
    };
    let input: Vec<char> = input.chars().collect();
    if input.len() > MAX_USAGE_CHARS {
        return Err(Unsupported::UsageMatcherLimit);
    }
    let mut captures = Vec::new();
    let mut work = MAX_USAGE_WORK;
    if match_usage_from(&tokens, &input, 0, &mut captures, &mut work)? {
        Ok(Some(
            captures
                .into_iter()
                .map(|(start, end)| input[start..end].iter().collect())
                .collect(),
        ))
    } else {
        Ok(None)
    }
}

fn string_method(receiver: &str, method: &str, args: &[Value]) -> Result<Value, Error> {
    if receiver.len() > MAX_COMPOUND_TEXT_BYTES {
        return Err(Unsupported::StringMethodLimit.into());
    }
    let result = match method {
        "IsMatchUsage" => {
            let usage = args
                .first()
                .map(method_text)
                .transpose()?
                .unwrap_or_default();
            let captures = match_usage(receiver, &usage)?;
            if let Some(captures) = captures {
                if let Some(Value::RuntimeArray(output)) = args.get(1) {
                    output.clear();
                    for capture in captures {
                        output.push(Value::String(capture));
                    }
                }
                Value::String(String::new())
            } else {
                Value::String("!".into())
            }
        }
        "MakeUpper" | "MakeLower" => Value::String(
            receiver
                .chars()
                .map(|c| simple_case(c, method == "MakeUpper"))
                .collect(),
        ),
        "GetLength" => Value::Integer(receiver.chars().count() as i64),
        "Find" => {
            let sub = args
                .first()
                .map(method_text)
                .transpose()?
                .unwrap_or_default();
            let position = if sub.is_empty() {
                None
            } else {
                receiver.find(&sub)
            };
            Value::Integer(position.map_or(-1, |byte| receiver[..byte].chars().count() as i64))
        }
        "Replace" => {
            let target = args
                .first()
                .map(method_text)
                .transpose()?
                .unwrap_or_default();
            let replacement = args
                .get(1)
                .map(method_text)
                .transpose()?
                .unwrap_or_default();
            if target.is_empty() {
                Value::String(receiver.into())
            } else {
                let count = receiver.matches(&target).count();
                let bytes = receiver
                    .len()
                    .checked_sub(count * target.len())
                    .and_then(|v| v.checked_add(count.checked_mul(replacement.len())?))
                    .ok_or(Unsupported::StringMethodLimit)?;
                if bytes > MAX_COMPOUND_TEXT_BYTES {
                    return Err(Unsupported::StringMethodLimit.into());
                }
                Value::String(receiver.replace(&target, &replacement))
            }
        }
        "Middle" => {
            let start = string_index(args, 0, 0)?;
            let count = string_index(args, 1, -1)?;
            let length = receiver.chars().count() as i32;
            let text = if start < 0 || start >= length || count < -1 {
                String::new()
            } else {
                if count >= 0 && start.checked_add(count).is_none() {
                    return Err(Unsupported::StringMethodBounds.into());
                }
                let n = if count < 0 {
                    length - start
                } else {
                    count.min(length - start)
                };
                receiver
                    .chars()
                    .skip(start as usize)
                    .take(n as usize)
                    .collect()
            };
            Value::String(text)
        }
        "Left" | "Right" => {
            let count = string_index(args, 0, 0)?;
            let length = receiver.chars().count() as i32;
            let count = if count < 0 {
                (length + count).max(0)
            } else {
                count.min(length)
            };
            let skip = if method == "Left" { 0 } else { length - count };
            Value::String(
                receiver
                    .chars()
                    .skip(skip as usize)
                    .take(count as usize)
                    .collect(),
            )
        }
        "Char" => {
            let idx = string_index(args, 0, 0)?;
            Value::Integer(
                usize::try_from(idx)
                    .ok()
                    .and_then(|i| receiver.chars().nth(i))
                    .map_or(0, |c| i64::from(c as u32)),
            )
        }
        _ => Value::Integer(0), // exact authored default
    };
    if matches!(&result,Value::String(s) if s.len()>MAX_COMPOUND_TEXT_BYTES) {
        return Err(Unsupported::StringMethodLimit.into());
    }
    Ok(result)
}

// Null has an explicit source primitive fallback; do not synthesize the
// special media/window/resource dummy paths or external file existence.
fn null_member(method: &str, args: &[Value]) -> Result<Value, Error> {
    Ok(match method {
        "IsEmpty" => Value::Integer(-1),
        "GetLength" | "Char" | "Clear" => Value::Integer(0),
        "Find" => Value::Integer(-1),
        "Middle" | "Left" | "Right" | "Replace" | "MakeUpper" | "MakeLower" | "Trim" => {
            string_method("", method, args)?
        }
        "IsExisting" | "GetInfo" | "GetImageInfo" | "Release" | "Stop" | "IsActivation"
        | "IsVisible" | "IsPlaying" => {
            return Err(Unsupported::Call {
                mode: 2,
                name: method.into(),
            }
            .into());
        }
        _ => return Err(Error::NullMemberMissing(method.into())),
    })
}
fn geometry_float(value: &Value) -> Result<f64, Unsupported> {
    match value {
        Value::Integer(_) | Value::Real(_) | Value::String(_) => to_float(value),
        // IsHitRect uses direct Godot float(Variant), not CSX _to_float's
        // null/compound default. Invalid Godot direct casts are unqualified.
        _ => Err(Unsupported::GeometryArgument),
    }
}
fn hit_rect(args: &[Value]) -> Result<Value, Unsupported> {
    if args.len() < 3 || matches!(args[0], Value::Null) {
        return Ok(Value::Integer(0));
    }
    let Value::RuntimeObject(rect) = &args[0] else {
        return Err(Unsupported::GeometryArgument);
    };
    let field = |name: &str| {
        geometry_float(
            &rect
                .get(&HashKey::String(name.into()))
                .unwrap_or(Value::Null),
        )
    };
    let left = field("left")?;
    let top = field("top")?;
    let right = field("right")?;
    let bottom = field("bottom")?;
    let x = geometry_float(&args[1])?;
    // Preserve source short-circuit ordering (y is not cast unless x hits).
    if !(x >= left && x < right) {
        return Ok(Value::Integer(0));
    }
    let y = geometry_float(&args[2])?;
    Ok(boolean(y >= top && y < bottom))
}

// Source integer methods deliberately differ from opcode shifts. ShiftLeft/
// Right operate on signed dwords with x86 5-bit count masking; Rotate methods
// preserve the actual legacy signed 64-bit expression (no invented u32 rotate).
fn integer_method(value: i64, method: &str, args: &[Value]) -> Result<(Value, bool), Error> {
    let bit_arg = || args.first().map(to_int).unwrap_or(Ok(0));
    let (result, write) = match method {
        "ShiftLeft" | "ShiftRight" => {
            if args.len() != 1 {
                return Err(Error::IntegerShiftArguments(method.into()));
            }
            let count = (to_int(&args[0])? & 31) as u32;
            let value = value as i32;
            let shifted = if method == "ShiftLeft" {
                value.wrapping_shl(count)
            } else {
                value >> count
            };
            (Value::Integer(i64::from(shifted)), true)
        }
        "TestBit" => {
            let bit = bit_arg()?;
            (
                boolean((0..64).contains(&bit) && ((value >> bit) & 1) != 0),
                false,
            )
        }
        "SetBit" | "ResetBit" => {
            let bit = bit_arg()?;
            if !(0..64).contains(&bit) {
                return Err(Error::IntegerBitRange {
                    method: method.into(),
                    bit,
                });
            }
            let mask = 1_i64.wrapping_shl(bit as u32);
            (
                Value::Integer(if method == "SetBit" {
                    value | mask
                } else {
                    value & !mask
                }),
                true,
            )
        }
        "Abs" => (Value::Integer(value.wrapping_abs()), false),
        "Char" => {
            // Godot String.chr narrows to a codepoint-sized u32. Zero and
            // invalid scalar values yield U+FFFD (no incidental engine log).
            let c = char::from_u32(value as u32)
                .filter(|c| *c != '\0')
                .unwrap_or('\u{fffd}');
            (Value::String(c.to_string()), false)
        }
        "Format" => (Value::String(value.to_string()), false),
        "RotateLeft" | "RotateRight" => {
            let bit = (bit_arg()? & 31) as u32;
            let result = if method == "RotateLeft" {
                value.wrapping_shl(bit) | (value >> (32 - bit))
            } else {
                (value >> bit) | value.wrapping_shl(32 - bit)
            };
            (Value::Integer(result), true)
        }
        _ => (Value::Integer(0), false), // exact source default
    };
    Ok((result, write))
}
fn real_method(value: f64, method: &str, args: &[Value]) -> Result<Value, Unsupported> {
    Ok(match method {
        // The tracked CI source oracle is Godot 4.7 absf: clear
        // sign even on raw NaN while preserving signaling/payload bits.
        // Godot 4.8 absf preserves negative NaN sign; not our core profile.
        "Abs" => Value::Real(f64::from_bits(value.to_bits() & 0x7fff_ffff_ffff_ffff)),
        "Sqrt" => Value::Real(if value >= 0.0 { value.sqrt() } else { 0.0 }),
        "Sin" => Value::Real(value.sin()),
        "Cos" => Value::Real(value.cos()),
        "Tan" => Value::Real(value.tan()),
        // Godot Math::asin/acos clamp their inputs, unlike direct libm.
        "ASin" => Value::Real(value.clamp(-1.0, 1.0).asin()),
        "ACos" => Value::Real(value.clamp(-1.0, 1.0).acos()),
        "ATan" => Value::Real(value.atan()),
        "Round" | "Floor" => {
            let rounded = if method == "Round" {
                value.round()
            } else {
                value.floor()
            };
            // Out-of-range float-to-integer source conversion differs by
            // platform. Stay in the source-proven signed i64 domain.
            Value::Integer(to_int(&Value::Real(rounded))?)
        }
        "Log" => Value::Real(if value > 0.0 { value.ln() } else { 0.0 }),
        "Power" => Value::Real(value.powf(args.first().map(to_float).unwrap_or(Ok(1.0))?)),
        "Pi" => Value::Real(std::f64::consts::PI),
        _ => Value::Real(0.0), // exact source default, distinct from integer
    })
}

fn array_method(array: &RuntimeArray, method: &str, args: &[Value]) -> Result<Value, Error> {
    let len = array.entries().len();
    let bound = |index: i64| usize::try_from(index).ok().filter(|i| *i < len);
    let clamp = |index: i64| index.clamp(0, len as i64) as usize;
    let result = match method {
        "IsButtonChecked" => {
            return Err(Unsupported::Call {
                mode: 2,
                name: method.into(),
            }
            .into());
        }
        "GetLength" => Value::Integer(len as i64),
        "IsEmpty" => boolean(if let Some(arg) = args.first() {
            let idx = method_index(arg)?;
            bound(idx).is_none_or(|i| matches!(array.entries()[i], Value::Null))
        } else {
            len == 0
        }),
        "Find" => {
            let target = args.first().unwrap_or(&Value::Null);
            let start = clamp(method_arg_index(args, 1, 0)?);
            let mut remaining = MAX_COMPARISON_PAIRS;
            let mut result = -1;
            for (idx, item) in array.entries().iter().enumerate().skip(start) {
                if direct_variant_equality(item, target, &mut remaining)? {
                    result = idx as i64;
                    break;
                }
            }
            Value::Integer(result)
        }
        "Push" => {
            if let Some(value) = args.first() {
                if len >= MAX_DICTIONARY_ENTRIES {
                    return Err(Error::ArrayMethodLimit);
                }
                if reaches_container(value, (0, array.identity_key())) {
                    return Err(Unsupported::ArrayCycle.into());
                }
                array.push(value.clone());
            }
            Value::Integer(0)
        }
        "Pop" => array.pop().unwrap_or(Value::Null),
        "Insert" => {
            if args.len() >= 2 {
                if len >= MAX_DICTIONARY_ENTRIES {
                    return Err(Error::ArrayMethodLimit);
                }
                let idx = clamp(method_index(&args[0])?);
                if reaches_container(&args[1], (0, array.identity_key())) {
                    return Err(Unsupported::ArrayCycle.into());
                }
                array.insert(idx, args[1].clone());
            }
            Value::Integer(0)
        }
        "Remove" | "RemoveAll" => {
            if args.is_empty() {
                array.clear();
            } else if let Some(idx) = bound(method_index(&args[0])?) {
                let count = if args.len() == 1 {
                    1
                } else {
                    let count = method_index(&args[1])?;
                    if count < 0 {
                        len - idx
                    } else {
                        count.min((len - idx) as i64) as usize
                    }
                };
                array.remove_range(idx, count);
            }
            Value::Integer(0)
        }
        "Swap" => {
            if args.len() >= 2 {
                let i = bound(method_index(&args[0])?);
                let j = bound(method_index(&args[1])?);
                if let (Some(i), Some(j)) = (i, j) {
                    array.swap(i, j);
                }
            }
            Value::Integer(0)
        }
        "Clear" => {
            array.clear();
            Value::Integer(0)
        }
        // Exact authored fallback in _dispatch_array_method.
        _ => Value::Integer(0),
    };
    Ok(result)
}
fn hash_method(hash: &RuntimeHash, method: &str, args: &[Value]) -> Result<Value, Error> {
    Ok(match method {
        "GetLength" => Value::Integer(hash.entries().len() as i64),
        "GetTagName" => {
            let idx = method_arg_index(args, 0, -1)?;
            let entries = hash.entries();
            Value::String(
                match usize::try_from(idx).ok().and_then(|i| entries.get(i)) {
                    Some((HashKey::Integer(i), _)) => i.to_string(),
                    Some((HashKey::String(s), _)) => s.clone(),
                    Some((HashKey::Null, _)) => "<null>".into(),
                    Some((HashKey::Real(bits), _)) => real_text(f64::from_bits(*bits))?,
                    None => String::new(),
                },
            )
        }
        "IsEmpty" => boolean(hash.entries().is_empty()),
        "Remove" => {
            if let Some(arg) = args.first() {
                let key = scalar_key(arg).map_err(|_| Unsupported::MethodHashKey)?;
                hash.remove(&key);
            }
            Value::Integer(0)
        }
        "RemoveAll" | "Clear" => {
            hash.clear();
            Value::Integer(0)
        }
        // Exact authored _dispatch_hash_method fallback.
        _ => Value::Integer(0),
    })
}

// One cumulative vector expression budget, including new shallow collection
// element slots and cloned heap text, not merely recursive operation nodes.
const MAX_VECTOR_RESULT_BYTES: usize = 64 * 1024 * 1024;
const MAX_VECTOR_RESULT_ELEMENTS: usize = 1_048_576;
struct VectorBudget {
    nodes: usize,
    bytes: usize,
    elements: usize,
}
impl VectorBudget {
    fn new() -> Self {
        Self {
            nodes: 65_536,
            bytes: MAX_VECTOR_RESULT_BYTES,
            elements: MAX_VECTOR_RESULT_ELEMENTS,
        }
    }
    fn node(&mut self, depth: usize) -> Result<(), Unsupported> {
        if depth > MAX_COMPOUND_DEPTH {
            return Err(Unsupported::VectorOperationLimit);
        }
        self.nodes = self
            .nodes
            .checked_sub(1)
            .ok_or(Unsupported::VectorOperationLimit)?;
        Ok(())
    }
    fn allocate(&mut self, bytes: usize, elements: usize) -> Result<(), Unsupported> {
        self.bytes = self
            .bytes
            .checked_sub(bytes)
            .ok_or(Unsupported::VectorOperationLimit)?;
        self.elements = self
            .elements
            .checked_sub(elements)
            .ok_or(Unsupported::VectorOperationLimit)?;
        Ok(())
    }
    fn clone_leaf(&mut self, value: &Value) -> Result<(), Unsupported> {
        // Runtime containers are shared Rc owners, not recursively cloned.
        if let Value::String(s) = value {
            self.allocate(s.len(), 0)?;
        }
        Ok(())
    }
    fn text_concat(&mut self, a: &Value, b: &Value) -> Result<(), Unsupported> {
        let upper = |v: &Value| -> Result<usize, Unsupported> {
            Ok(match v {
                Value::Null => 0,
                Value::String(s) => s.len(),
                Value::Integer(_) => 32,
                Value::RuntimeArray(_) | Value::RuntimeHash(_) => MAX_COMPOUND_TEXT_BYTES,
                Value::Real(_) => 32,
                _ => return Err(Unsupported::CompoundValue),
            })
        };
        // Reserve conservatively for the two formatting temporaries and
        // result buffer growth before invoking any allocating text path.
        let bytes = upper(a)?
            .checked_add(upper(b)?)
            .and_then(|n| n.checked_mul(6))
            .ok_or(Unsupported::VectorOperationLimit)?;
        self.allocate(bytes, 0)
    }
}
// Legacy array Add reports an ordinary error but returns a fresh empty
// array, which the caller pushes/stores before step observes last_error.
fn array_add(
    left: &RuntimeArray,
    b: Cow<'_, Value>,
    concat_limit: &mut bool,
    mut budget: Option<&mut VectorBudget>,
) -> Result<Value, Unsupported> {
    let left = left.entries();
    let right_count = match b.as_ref() {
        Value::RuntimeArray(right) => right.entries().len(),
        _ => 1,
    };
    let count = left.len().saturating_add(right_count);
    // Source cap is checked first. Even a failed array leaf yields the
    // ordinary empty-result/error, not an invented allocation refusal.
    if count > MAX_DICTIONARY_ENTRIES {
        *concat_limit = true;
        if let Some(budget) = budget {
            budget.allocate(64, 0)?;
        }
        return Ok(Value::RuntimeArray(RuntimeArray::new(Vec::new())));
    }
    if let Some(budget) = budget.as_mut() {
        let bytes = count
            .checked_mul(std::mem::size_of::<Value>())
            .and_then(|n| n.checked_add(64))
            .ok_or(Unsupported::VectorOperationLimit)?;
        budget.allocate(bytes, count)?;
        for value in left.iter() {
            budget.clone_leaf(value)?;
        }
        if let Value::RuntimeArray(right) = b.as_ref() {
            for value in right.entries().iter() {
                budget.clone_leaf(value)?;
            }
        } else if let Cow::Borrowed(value) = &b {
            budget.clone_leaf(value)?;
        }
    }
    let mut result = Vec::with_capacity(count);
    result.extend(left.iter().cloned());
    if let Value::RuntimeArray(right) = b.as_ref() {
        result.extend(right.entries().iter().cloned());
    } else {
        result.push(b.into_owned());
    }
    Ok(Value::RuntimeArray(RuntimeArray::new(result)))
}
fn operation(op: u8, a: Value, b: Value, concat_limit: &mut bool) -> Result<Value, Unsupported> {
    qualified(&a)?;
    qualified(&b)?;
    if matches!(op, 0..=3) && matches!(&a,Value::RuntimeObject(o) if o.class()=="Vector2D") {
        return operation_depth(op, &a, &b, concat_limit, 0, &mut VectorBudget::new());
    }
    if op == 0
        && let Value::RuntimeArray(left) = &a
    {
        return array_add(left, Cow::Owned(b), concat_limit, None);
    }
    operate(op, &a, &b)
}
fn operation_depth(
    op: u8,
    a: &Value,
    b: &Value,
    concat_limit: &mut bool,
    depth: usize,
    budget: &mut VectorBudget,
) -> Result<Value, Unsupported> {
    budget.node(depth)?;
    qualified(a)?;
    qualified(b)?;
    if matches!(op, 0..=3)
        && let Value::RuntimeObject(left) = a
        && left.class() == "Vector2D"
    {
        // Budget the fresh instance and two named fields before allocating.
        budget.allocate(2048 + 2 * std::mem::size_of::<Value>(), 2)?;
        let result = RuntimeObject::new("Vector2D");
        for field in ["x", "y"] {
            let value = left.with_named(field, |lhs| {
                let lhs = lhs.unwrap_or(&Value::Null);
                if let Value::RuntimeObject(right) = b
                    && right.class() == "Vector2D"
                {
                    return right.with_named(field, |rhs| {
                        operation_depth(
                            op,
                            lhs,
                            rhs.unwrap_or(&Value::Null),
                            concat_limit,
                            depth + 1,
                            budget,
                        )
                    });
                }
                operation_depth(op, lhs, b, concat_limit, depth + 1, budget)
            })?;
            result.set_named(field.into(), value);
        }
        return Ok(Value::RuntimeObject(result));
    }
    if op == 0 {
        if let Value::RuntimeArray(left) = a {
            return array_add(left, Cow::Borrowed(b), concat_limit, Some(budget));
        }
        if matches!(a, Value::String(_)) || matches!(b, Value::String(_)) {
            budget.text_concat(a, b)?;
        }
    }
    operate(op, a, b)
}
fn operate(op: u8, a: &Value, b: &Value) -> Result<Value, Unsupported> {
    qualified(a)?;
    qualified(b)?;
    use Value::{Integer as I, Real as R};
    Ok(match op {
        0 if matches!(a, Value::String(_)) || matches!(b, Value::String(_)) => {
            Value::String(text(a)? + &text(b)?)
        }
        0..=3 => {
            if let (I(x), I(y)) = (a, b) {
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
                if op == 3 {
                    // The source converts the denominator first and does
                    // not convert the numerator when it is zero.
                    let y = to_float(b)?;
                    R(if y == 0.0 { 0.0 } else { to_float(a)? / y })
                } else {
                    let x = to_float(a)?;
                    let y = to_float(b)?;
                    R(match op {
                        0 => x + y,
                        1 => x - y,
                        2 => x * y,
                        _ => unreachable!(),
                    })
                }
            }
        }
        4 => {
            let x = to_int(a)?;
            let y = to_int(b)?;
            I(if y == 0 {
                0
            } else {
                x.checked_rem(y)
                    .ok_or(Unsupported::SignedDivisionOverflow)?
            })
        }
        5 => I(to_int(a)? & to_int(b)?),
        6 => I(to_int(a)? | to_int(b)?),
        7 => I(to_int(a)? ^ to_int(b)?),
        8 => boolean(truthy(a) && truthy(b)),
        9 => boolean(truthy(a) || truthy(b)),
        10 | 11 => {
            let x = to_int(a)?;
            let y = to_int(b)?;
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
                (Value::HostObject(a), Value::HostObject(b)) => a == b,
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
