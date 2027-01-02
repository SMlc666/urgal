//! CSX global/data descriptor decoding and pure initial storage values.
//! Source: csx_index.gd::_read_globals/_read_data/_read_object_desc and
//! csx_vm.gd::_init_storage/_instantiate_storage_object/create_object.
//! No authored constructors, host objects or executable VM dispatch.

use crate::container::{Function, Reader, utf16};
use std::{
    cell::{Ref, RefCell},
    collections::{BTreeMap, BTreeSet},
    fmt,
    rc::Rc,
};

const MAX_VARS: u32 = 100_000;
const MAX_NAME_UNITS: u32 = 65_536;
// Source has recursive parsing. Deep inputs outside this bounded native
// recursion domain are explicitly unqualified, not claimed legacy parity.
const MAX_DESCRIPTOR_DEPTH: usize = 256;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ParseError {
    GlobalCountMissing,
    GlobalCountLimit,
    DataCountMissing,
    DataCountLimit,
    StringLengthMissing,
    StringReferenceMissing,
    StringRange,
    OutsideQualifiedUtf16,
    DataLengthMissing,
    ObjectTypeMissing,
    ArrayLengthMissing,
    IntegerMissing,
    RealMissing,
    UnknownType(u32),
    OutsideQualifiedDepth,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Descriptor {
    Object(String),
    Reference,
    Array(Vec<Descriptor>),
    Hash,
    Integer(u32),
    Real(f64),
    String(String),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Named<T> {
    pub name: String,
    pub value: T,
}

#[derive(Debug, Clone, PartialEq)]
pub enum DataDescriptor {
    Value(Descriptor),
    Group(Vec<Named<Descriptor>>),
}

#[derive(Debug, Default, Clone, PartialEq)]
pub struct StorageDescriptors {
    globals: Vec<Named<Descriptor>>,
    data: Vec<Named<DataDescriptor>>,
}

impl StorageDescriptors {
    pub fn globals(&self) -> &[Named<Descriptor>] {
        &self.globals
    }
    pub fn data(&self) -> &[Named<DataDescriptor>] {
        &self.data
    }

    pub(crate) fn read_section(&mut self, section: &str, bytes: &[u8]) -> Result<(), ParseError> {
        use ParseError as E;
        let mut reader = Reader::new(bytes);
        match section {
            "global" => {
                let count = reader.u32().ok_or(E::GlobalCountMissing)?;
                if count > MAX_VARS {
                    return Err(E::GlobalCountLimit);
                }
                for _ in 0..count {
                    let name = string(&mut reader)?;
                    let value = descriptor(&mut reader, 0)?;
                    self.globals.push(Named { name, value });
                }
            }
            "data" => {
                let count = reader.u32().ok_or(E::DataCountMissing)?;
                if count > MAX_VARS {
                    return Err(E::DataCountLimit);
                }
                for _ in 0..count {
                    let name = string(&mut reader)?;
                    let len = reader.u32().ok_or(E::DataLengthMissing)?;
                    let value = if len & 0x8000_0000 == 0 {
                        let mut fields = Vec::new();
                        for _ in 0..len {
                            let name = string(&mut reader)?;
                            let value = descriptor(&mut reader, 0)?;
                            fields.push(Named { name, value });
                        }
                        DataDescriptor::Group(fields)
                    } else {
                        // Source treats any high-bit marker as a single value.
                        DataDescriptor::Value(descriptor(&mut reader, 0)?)
                    };
                    self.data.push(Named { name, value });
                }
            }
            _ => unreachable!("only storage sections selected"),
        }
        // CsxIndex seeks to section end and ignores remaining bytes.
        Ok(())
    }

    /// Pure initial values only. Host/constructor classes cannot be admitted
    /// until a native VM/host actually executes their construction semantics.
    pub fn initialize(&self, functions: &[Function]) -> Result<Storage, InitError> {
        let functions: BTreeSet<&str> = functions.iter().map(|f| f.name.as_str()).collect();
        let mut globals = Slots::default();
        let mut data = Slots::default();
        for var in &self.globals {
            let scope = InitScope::Global(var.name.clone());
            let value = instantiate(&var.value, &functions, &scope)?;
            globals.append(var.name.clone(), value);
        }
        for var in &self.data {
            let value = match &var.value {
                DataDescriptor::Value(desc) => {
                    instantiate(desc, &functions, &InitScope::Data(var.name.clone()))?
                }
                DataDescriptor::Group(fields) => {
                    let mut group = Fields::default();
                    for field in fields {
                        let scope = InitScope::Group {
                            name: var.name.clone(),
                            tag: field.name.clone(),
                        };
                        let value = instantiate(&field.value, &functions, &scope)?;
                        group.set(field.name.clone(), value);
                    }
                    Value::Group(group)
                }
            };
            data.append(var.name.clone(), value);
        }
        Ok(Storage { globals, data })
    }
}

fn string(r: &mut Reader<'_>) -> Result<String, ParseError> {
    use ParseError as E;
    let units = r.u32().ok_or(E::StringLengthMissing)?;
    if units >= 0x8000_0000 {
        let index = r.u32().ok_or(E::StringReferenceMissing)?;
        return Ok(format!("[conststr #{index}]"));
    }
    if units > MAX_NAME_UNITS {
        return Err(E::StringRange);
    }
    let bytes = r.take(units as usize * 2).ok_or(E::StringRange)?;
    utf16(bytes).map_err(|_| E::OutsideQualifiedUtf16)
}

fn descriptor(r: &mut Reader<'_>, depth: usize) -> Result<Descriptor, ParseError> {
    use ParseError as E;
    if depth >= MAX_DESCRIPTOR_DEPTH {
        return Err(E::OutsideQualifiedDepth);
    }
    let kind = r.u32().ok_or(E::ObjectTypeMissing)?;
    match kind {
        0 => Ok(Descriptor::Object(string(r)?)),
        1 => Ok(Descriptor::Reference),
        2 => {
            let count = r.u32().ok_or(E::ArrayLengthMissing)?;
            let mut items = Vec::new();
            for _ in 0..count {
                items.push(descriptor(r, depth + 1)?);
            }
            Ok(Descriptor::Array(items))
        }
        3 => Ok(Descriptor::Hash),
        4 => Ok(Descriptor::Integer(r.u32().ok_or(E::IntegerMissing)?)),
        5 => {
            let bytes = r.take(8).ok_or(E::RealMissing)?;
            Ok(Descriptor::Real(f64::from_le_bytes(
                bytes.try_into().expect("checked span"),
            )))
        }
        6 => Ok(Descriptor::String(string(r)?)),
        _ => Err(E::UnknownType(kind)),
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum InitScope {
    Global(String),
    Data(String),
    Group { name: String, tag: String },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UnsupportedClass {
    Host(String),
    Constructor(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InitError {
    pub scope: InitScope,
    pub class: UnsupportedClass,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Integer(i64),
    Real(f64),
    String(String),
    Array(Vec<Value>),
    /// Live VM-only array; descriptor admission never produces this variant.
    RuntimeArray(RuntimeArray),
    Hash(Fields),
    /// Live VM-only dictionary, distinct from immutable descriptors.
    RuntimeHash(RuntimeHash),
    Null,
    Object(Instance),
    /// Live constructor-free script object; descriptor admission never produces it.
    RuntimeObject(RuntimeObject),
    /// Live native host scene handle; unavailable to static descriptors.
    HostObject(crate::host_scene::HostObject),
    Group(Fields),
}

/// Runtime array identity is shared by assignment, call and references.
#[derive(Clone)]
pub struct RuntimeArray(Rc<RefCell<Vec<Value>>>);
impl RuntimeArray {
    pub(crate) fn new(values: Vec<Value>) -> Self {
        Self(Rc::new(RefCell::new(values)))
    }
    pub(crate) fn entries(&self) -> Ref<'_, [Value]> {
        Ref::map(self.0.borrow(), |v| v.as_slice())
    }
    pub fn snapshot(&self) -> Vec<Value> {
        self.entries().to_vec()
    }
    pub(crate) fn identity_key(&self) -> usize {
        Rc::as_ptr(&self.0) as usize
    }
    pub fn same_owner(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
    pub(crate) fn set(&self, index: usize, value: Value) {
        let mut entries = self.0.borrow_mut();
        if index >= entries.len() {
            entries.resize(index + 1, Value::Null);
        }
        entries[index] = value;
    }
    pub(crate) fn push(&self, value: Value) {
        self.0.borrow_mut().push(value);
    }
    pub(crate) fn pop(&self) -> Option<Value> {
        self.0.borrow_mut().pop()
    }
    pub(crate) fn insert(&self, index: usize, value: Value) {
        self.0.borrow_mut().insert(index, value);
    }
    pub(crate) fn remove_range(&self, start: usize, count: usize) {
        self.0.borrow_mut().drain(start..start + count);
    }
    pub(crate) fn swap(&self, i: usize, j: usize) {
        self.0.borrow_mut().swap(i, j);
    }
    pub(crate) fn clear(&self) {
        self.0.borrow_mut().clear();
    }
}
impl fmt::Debug for RuntimeArray {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("RuntimeArray")
            .field(&self.entries().len())
            .finish()
    }
}
impl PartialEq for RuntimeArray {
    fn eq(&self, other: &Self) -> bool {
        self.same_owner(other)
    }
}

/// Qualified Godot scalar dictionary keys. Raw real bits are retained
/// for ordered key receipts while lookup canonicalizes signed zero and NaNs.
#[derive(Debug, Clone)]
pub enum HashKey {
    Integer(i64),
    String(String),
    Real(u64),
    Null,
}
impl HashKey {
    fn rank(&self) -> u8 {
        match self {
            Self::Integer(_) => 0,
            Self::String(_) => 1,
            Self::Real(_) => 2,
            Self::Null => 3,
        }
    }
    fn canonical_real(bits: u64) -> u64 {
        if bits << 1 == 0 {
            0
        } else if bits & 0x7ff0_0000_0000_0000 == 0x7ff0_0000_0000_0000
            && bits & 0x000f_ffff_ffff_ffff != 0
        {
            0x7ff8_0000_0000_0000
        } else {
            bits
        }
    }
    pub fn value(&self) -> Value {
        match self {
            Self::Integer(i) => Value::Integer(*i),
            Self::String(s) => Value::String(s.clone()),
            Self::Real(bits) => Value::Real(f64::from_bits(*bits)),
            Self::Null => Value::Null,
        }
    }
}
impl PartialEq for HashKey {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == std::cmp::Ordering::Equal
    }
}
impl Eq for HashKey {}
impl PartialOrd for HashKey {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}
impl Ord for HashKey {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        match (self, other) {
            (Self::Integer(a), Self::Integer(b)) => a.cmp(b),
            (Self::String(a), Self::String(b)) => a.cmp(b),
            (Self::Real(a), Self::Real(b)) => {
                Self::canonical_real(*a).cmp(&Self::canonical_real(*b))
            }
            (Self::Null, Self::Null) => std::cmp::Ordering::Equal,
            _ => self.rank().cmp(&other.rank()),
        }
    }
}

#[derive(Default)]
struct HashEntries {
    entries: Vec<(HashKey, Value)>,
    index: BTreeMap<HashKey, usize>,
}
/// Shared VM dictionary identity, preserving source insertion order.
#[derive(Clone)]
pub struct RuntimeHash(Rc<RefCell<HashEntries>>);
impl RuntimeHash {
    pub(crate) fn new() -> Self {
        Self(Rc::new(RefCell::new(HashEntries::default())))
    }
    pub(crate) fn entries(&self) -> Ref<'_, [(HashKey, Value)]> {
        Ref::map(self.0.borrow(), |v| v.entries.as_slice())
    }
    pub fn snapshot(&self) -> Vec<(HashKey, Value)> {
        self.entries().to_vec()
    }
    pub(crate) fn identity_key(&self) -> usize {
        Rc::as_ptr(&self.0) as usize
    }
    pub fn same_owner(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
    pub(crate) fn get(&self, key: &HashKey) -> Option<Value> {
        let values = self.0.borrow();
        values.index.get(key).map(|i| values.entries[*i].1.clone())
    }
    pub(crate) fn set(&self, key: HashKey, value: Value) {
        let mut values = self.0.borrow_mut();
        if let Some(&i) = values.index.get(&key) {
            values.entries[i].1 = value;
        } else {
            let i = values.entries.len();
            values.index.insert(key.clone(), i);
            values.entries.push((key, value));
        }
    }
    pub(crate) fn remove(&self, key: &HashKey) {
        let mut values = self.0.borrow_mut();
        if let Some(i) = values.index.remove(key) {
            values.entries.remove(i);
            let HashEntries { entries, index } = &mut *values;
            for (offset, (key, _)) in entries[i..].iter().enumerate() {
                index.insert(key.clone(), i + offset);
            }
        }
    }
    pub(crate) fn clear(&self) {
        let mut values = self.0.borrow_mut();
        values.entries.clear();
        values.index.clear();
    }
}
impl fmt::Debug for RuntimeHash {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("RuntimeHash")
            .field(&self.entries().len())
            .finish()
    }
}
impl PartialEq for RuntimeHash {
    fn eq(&self, other: &Self) -> bool {
        self.same_owner(other)
    }
}

#[derive(Debug, Default, Clone, PartialEq)]
pub struct Fields {
    entries: Vec<Named<Value>>,
    index: BTreeMap<String, usize>,
}

impl Fields {
    pub(crate) fn set(&mut self, name: String, value: Value) {
        if let Some(&i) = self.index.get(&name) {
            self.entries[i].value = value;
        } else {
            self.index.insert(name.clone(), self.entries.len());
            self.entries.push(Named { name, value });
        }
    }
    pub fn entries(&self) -> &[Named<Value>] {
        &self.entries
    }
    pub fn get(&self, name: &str) -> Option<&Value> {
        self.index.get(name).map(|&i| &self.entries[i].value)
    }
}

#[derive(Default)]
struct ObjectEntries {
    fields: Fields,
    names: Vec<String>,
}
/// A pure script instance retains object identity and ordered field indices,
/// including placeholder names that do not have a dictionary value yet.
#[derive(Clone)]
pub struct RuntimeObject {
    class: Rc<str>,
    entries: Rc<RefCell<ObjectEntries>>,
}
impl RuntimeObject {
    pub(crate) fn new(class: &str) -> Self {
        Self {
            class: Rc::from(class),
            entries: Rc::new(RefCell::new(ObjectEntries::default())),
        }
    }
    pub fn class(&self) -> &str {
        &self.class
    }
    pub fn same_owner(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.entries, &other.entries)
    }
    pub(crate) fn identity_key(&self) -> usize {
        Rc::as_ptr(&self.entries) as usize
    }
    pub(crate) fn field_values(&self) -> Ref<'_, [Named<Value>]> {
        Ref::map(self.entries.borrow(), |v| v.fields.entries())
    }
    pub fn snapshot(&self) -> (Vec<String>, Vec<Named<Value>>) {
        let e = self.entries.borrow();
        (e.names.clone(), e.fields.entries().to_vec())
    }
    /// Inspect a named field without cloning a heap-owned scalar. Recursive
    /// pure operations can borrow shared DAG leaves before allocating results.
    pub(crate) fn with_named<R>(&self, name: &str, read: impl FnOnce(Option<&Value>) -> R) -> R {
        let entries = self.entries.borrow();
        read(entries.fields.get(name))
    }
    pub(crate) fn get(&self, key: &HashKey) -> Option<Value> {
        let e = self.entries.borrow();
        let n = match key {
            HashKey::Integer(i) => e.names.get(usize::try_from(*i).ok()?).map(String::as_str)?,
            HashKey::String(s) => s.as_str(),
            HashKey::Null => "<null>",
            HashKey::Real(_) => return None, // real-to-text instance keys unqualified
        };
        e.fields.get(n).cloned()
    }
    pub(crate) fn set_named(&self, name: String, value: Value) -> bool {
        let mut e = self.entries.borrow_mut();
        if e.fields.get(&name).is_none() {
            if e.fields.entries().len() >= 65_536 {
                return false;
            }
            e.names.push(name.clone());
        }
        e.fields.set(name, value);
        true
    }
    pub(crate) fn set_index(&self, index: i64, value: Value) -> bool {
        let Ok(index) = usize::try_from(index) else {
            return false;
        };
        if index >= 65_536 {
            return false;
        }
        let mut e = self.entries.borrow_mut();
        while e.names.len() <= index {
            let name = format!("__f_{}", e.names.len());
            e.names.push(name);
        }
        let name = e.names[index].clone();
        e.fields.set(name, value);
        true
    }
}
impl fmt::Debug for RuntimeObject {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("RuntimeObject")
            .field(&self.class)
            .field(&self.entries.borrow().names.len())
            .finish()
    }
}
impl PartialEq for RuntimeObject {
    fn eq(&self, other: &Self) -> bool {
        self.same_owner(other)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Instance {
    pub class: String,
    pub fields: Fields,
}

/// Indexed globals/data keep every original entry; exact names point to
/// the last entry. Lookup borrows that entry, never clones a separate value.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct Slots {
    entries: Vec<Named<Value>>,
    index: BTreeMap<String, usize>,
}
impl Slots {
    fn append(&mut self, name: String, value: Value) {
        self.index.insert(name.clone(), self.entries.len());
        self.entries.push(Named { name, value });
    }
    pub fn entries(&self) -> &[Named<Value>] {
        &self.entries
    }
    pub fn get(&self, name: &str) -> Option<&Value> {
        self.index.get(name).map(|&i| &self.entries[i].value)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Storage {
    pub globals: Slots,
    pub data: Slots,
}

fn instantiate(
    desc: &Descriptor,
    functions: &BTreeSet<&str>,
    scope: &InitScope,
) -> Result<Value, InitError> {
    Ok(match desc {
        Descriptor::Integer(value) => Value::Integer(i64::from(*value)),
        Descriptor::Real(value) => Value::Real(*value),
        Descriptor::String(value) => Value::String(value.clone()),
        Descriptor::Array(items) => Value::Array(
            items
                .iter()
                .map(|item| instantiate(item, functions, scope))
                .collect::<Result<_, _>>()?,
        ),
        Descriptor::Hash => Value::Hash(Fields::default()),
        Descriptor::Reference => Value::Null,
        Descriptor::Object(class) => object(class, functions, scope)?,
    })
}

fn instance(class: &str, fields: impl IntoIterator<Item = (&'static str, Value)>) -> Value {
    let mut object = Instance {
        class: class.to_owned(),
        fields: Fields::default(),
    };
    for (name, value) in fields {
        object.fields.set(name.to_owned(), value);
    }
    Value::Object(object)
}
fn zero_fields(class: &str, names: &[&'static str]) -> Value {
    instance(class, names.iter().map(|&name| (name, Value::Integer(0))))
}
fn point() -> Value {
    zero_fields("Point", &["x", "y"])
}

pub(crate) fn object(
    class: &str,
    functions: &BTreeSet<&str>,
    scope: &InitScope,
) -> Result<Value, InitError> {
    use Value::{Integer as I, Real as R};
    Ok(match class {
        "ResourceManager" | "Sprite" | "SuperSprite" | "MessageSprite" | "MovieSprite"
        | "Window" | "WndSpriteCmd" | "InputFilter" | "ToneFilter" | "Resource" | "File" => {
            return Err(InitError {
                scope: scope.clone(),
                class: UnsupportedClass::Host(class.to_owned()),
            });
        }
        "Time" => zero_fields(
            class,
            &[
                "nYear",
                "nMonth",
                "nDay",
                "nWeek",
                "nHour",
                "nMinute",
                "nSecond",
                "nMilliSecond",
                "nDayOfWeek",
            ],
        ),
        "Size" => zero_fields(class, &["w", "h"]),
        "Point" => point(),
        "Rect" => zero_fields(class, &["left", "top", "right", "bottom"]),
        "SpriteParam" => instance(
            class,
            [
                ("nFlags", I(0)),
                ("ptDstPos", point()),
                ("ptRevCenter", point()),
                ("rHorzUnit", R(1.0)),
                ("rVertUnit", R(1.0)),
                ("rRevAngle", R(0.0)),
                ("rCrossingAngle", R(90.0)),
                ("rgbDimColor", I(0)),
                ("rgbLightColor", I(0xffffff)),
                ("nTransparency", I(0)),
                ("rZOrder", R(0.0)),
                ("rgbColorParam1", I(0)),
                ("rZScale", R(0.0)),
            ],
        ),
        _ => {
            // Legacy create_object uses exact-case functions.has, not the
            // case-folded fallback used by ordinary get_function_address.
            let ctor = format!("{class}::{class}");
            if functions.contains(ctor.as_str()) {
                return Err(InitError {
                    scope: scope.clone(),
                    class: UnsupportedClass::Constructor(ctor),
                });
            }
            instance(class, [])
        }
    })
}
