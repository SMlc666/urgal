// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Safe, RAII-managed Rust wrapper around the Layer-1 `UrgalVfsV1` C callback table.
//!
//! Enforces strict relative-path sanitization (rejecting `..`, absolute paths,
//! Windows drive prefixes, and embedded NUL bytes) and guarantees deterministic
//! handle closure and buffer ownership without memory leaks.

use core::ffi::{c_char, c_void};
use std::borrow::Borrow;
use std::ffi::CString;
use std::io::{self, Read, Seek, SeekFrom};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Arc;
use std::thread::{self, ThreadId};

use crate::abi::{
    URGAL_VFS_KIND_DIR, URGAL_VFS_KIND_FILE, URGAL_VFS_SEEK_CUR, URGAL_VFS_SEEK_END,
    URGAL_VFS_SEEK_SET, UrgalVfsFileHandle, UrgalVfsStat, UrgalVfsV1, validate_vfs_v1,
};

const MAX_VFS_READ_BYTES: usize = 256 * 1024 * 1024;
const STREAM_CHUNK_BYTES: usize = 64 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VfsKind {
    None,
    File,
    Dir,
}

impl VfsKind {
    pub fn from_raw(raw: u32) -> Self {
        match raw {
            URGAL_VFS_KIND_FILE => Self::File,
            URGAL_VFS_KIND_DIR => Self::Dir,
            _ => Self::None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VfsDirEntry {
    pub name: String,
    pub kind: VfsKind,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VfsError {
    InvalidPath(&'static str),
    InvalidAbi,
    Unsupported,
    WrongThread,
    Io(i32),
    TooLarge,
}

/// Validate a relative VFS path against traversal, absolute paths, drive letters, and NUL bytes.
fn sanitize_rel_path(path: &str, allow_root: bool) -> Result<CString, VfsError> {
    if path.as_bytes().contains(&0) {
        return Err(VfsError::InvalidPath("embedded NUL byte"));
    }
    if path.is_empty() {
        if allow_root {
            return CString::new("").map_err(|_| VfsError::InvalidPath("embedded NUL byte"));
        }
        return Err(VfsError::InvalidPath("empty path"));
    }
    if path.starts_with('/') || path.starts_with('\\') {
        return Err(VfsError::InvalidPath("absolute path not allowed"));
    }
    let bytes = path.as_bytes();
    if bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        return Err(VfsError::InvalidPath("drive-qualified path not allowed"));
    }
    let mut normalized = String::with_capacity(path.len());
    for part in path.split(['/', '\\']) {
        if part.is_empty() || part == "." {
            continue;
        }
        if part.contains(':') {
            return Err(VfsError::InvalidPath(
                "drive or stream separator not allowed",
            ));
        }
        if part == ".." {
            return Err(VfsError::InvalidPath("parent traversal '..' not allowed"));
        }
        if !normalized.is_empty() {
            normalized.push('/');
        }
        normalized.push_str(part);
    }
    if normalized.is_empty() && !allow_root {
        return Err(VfsError::InvalidPath("path resolved to empty"));
    }
    CString::new(normalized).map_err(|_| VfsError::InvalidPath("embedded NUL byte"))
}

/// Ownership includes the core's callback table. The opaque handle keeps this
/// reader !Send: only its owner thread may issue host callbacks or close it.
struct VfsReader<C: Borrow<UrgalVfsClient>> {
    client: C,
    handle: UrgalVfsFileHandle,
}

impl<C: Borrow<UrgalVfsClient>> VfsReader<C> {
    fn read_chunk(&self, buf: &mut [u8]) -> Result<usize, VfsError> {
        let client = self.client.borrow();
        client.check_owner()?;
        let read = client.table.file_read.ok_or(VfsError::InvalidAbi)?;
        let req = buf.len().min(STREAM_CHUNK_BYTES);
        if req == 0 {
            return Ok(0);
        }
        // SAFETY: This reader owns the open handle and buf holds req writable bytes.
        let count = unsafe { read(client.table.ctx, self.handle, buf.as_mut_ptr(), req) };
        if count < 0 {
            return Err(VfsError::Io(i32::try_from(count).unwrap_or(-5)));
        }
        usize::try_from(count)
            .ok()
            .filter(|&n| n <= req)
            .ok_or(VfsError::Io(-5))
    }
}

impl<C: Borrow<UrgalVfsClient>> Read for VfsReader<C> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.read_chunk(buf).map_err(vfs_err_to_io)
    }
}

impl<C: Borrow<UrgalVfsClient>> Seek for VfsReader<C> {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let client = self.client.borrow();
        client.check_owner().map_err(vfs_err_to_io)?;
        let seek = client
            .table
            .file_seek
            .ok_or(VfsError::InvalidAbi)
            .map_err(vfs_err_to_io)?;
        let (offset, origin) = match from {
            SeekFrom::Start(pos) => (
                i64::try_from(pos).map_err(|_| io::ErrorKind::InvalidInput)?,
                URGAL_VFS_SEEK_SET,
            ),
            SeekFrom::Current(pos) => (pos, URGAL_VFS_SEEK_CUR),
            SeekFrom::End(pos) => (pos, URGAL_VFS_SEEK_END),
        };
        // SAFETY: This reader owns the open handle for the lifetime of the call.
        let pos = unsafe { seek(client.table.ctx, self.handle, offset, origin) };
        u64::try_from(pos)
            .map_err(|_| vfs_err_to_io(VfsError::Io(i32::try_from(pos).unwrap_or(-5))))
    }
}

impl<C: Borrow<UrgalVfsClient>> Drop for VfsReader<C> {
    fn drop(&mut self) {
        let client = self.client.borrow();
        debug_assert_eq!(thread::current().id(), client.owner);
        if let Some(close) = client.table.file_close {
            // SAFETY: This reader solely owns the live handle from the same table.
            unsafe { close(client.table.ctx, self.handle) };
        }
    }
}

struct AllocCollector {
    buf: Vec<u8>,
    failed: bool,
    too_large: bool,
}

unsafe extern "C" fn rust_vfs_alloc_cb(
    user_data: *mut c_void,
    len: usize,
    out_ptr: *mut *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if user_data.is_null() || out_ptr.is_null() {
            return -1;
        }
        // SAFETY: `user_data` points to our stack-pinned `AllocCollector` for the call duration.
        let collector = unsafe { &mut *(user_data.cast::<AllocCollector>()) };
        if len > MAX_VFS_READ_BYTES {
            collector.failed = true;
            collector.too_large = true;
            return -12;
        }
        if len == 0 {
            collector.buf.clear();
            // SAFETY: `out_ptr` was checked non-null above.
            unsafe {
                *out_ptr = core::ptr::null_mut();
            }
            return 0;
        }
        collector.buf.clear();
        if collector.buf.try_reserve_exact(len).is_err() {
            collector.failed = true;
            return -12;
        }
        collector.buf.resize(len, 0);
        // SAFETY: `out_ptr` was checked non-null above; buffer remains valid for the callback.
        unsafe {
            *out_ptr = collector.buf.as_mut_ptr();
        }
        0
    }))
    .unwrap_or(-1)
}

struct DirCollector {
    entries: Vec<VfsDirEntry>,
    invalid: bool,
}

unsafe extern "C" fn rust_vfs_dir_entry_cb(
    user_data: *mut c_void,
    name_utf8: *const c_char,
    name_len: u32,
    kind: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if user_data.is_null() || name_utf8.is_null() {
            return 0;
        }
        // SAFETY: `user_data` points to our stack-pinned `DirCollector` during `read_dir`.
        let collector = unsafe { &mut *(user_data.cast::<DirCollector>()) };
        let len = name_len as usize;
        // SAFETY: Host guarantees `name_utf8` points to at least `name_len` readable bytes.
        let slice = unsafe { core::slice::from_raw_parts(name_utf8.cast::<u8>(), len) };
        let Ok(name) = core::str::from_utf8(slice) else {
            collector.invalid = true;
            return 1;
        };
        if name.is_empty()
            || name == "."
            || name == ".."
            || name.contains(['/', '\\', ':', '\0'])
            || matches!(VfsKind::from_raw(kind), VfsKind::None)
        {
            collector.invalid = true;
            return 1;
        }
        let name = name.to_owned();
        collector.entries.push(VfsDirEntry {
            name,
            kind: VfsKind::from_raw(kind),
        });
        0
    }))
    .unwrap_or(-1)
}

pub struct UrgalVfsClient {
    table: UrgalVfsV1,
    owner: ThreadId,
}

// SAFETY: The table is immutable and all host callbacks are admitted only
// on the creator thread (including streams, which cannot cross threads).
// A provider reference may be shared for game_fs, but its ctx never is used
// by foreign threads.
unsafe impl Send for UrgalVfsClient {}
unsafe impl Sync for UrgalVfsClient {}

impl UrgalVfsClient {
    /// Construct a validated VFS client from a raw `UrgalVfsV1` pointer.
    ///
    /// # Safety
    /// If `raw` is non-null, it must point to a valid `UrgalVfsV1` whose context
    /// pointer and function pointers outlive the returned `UrgalVfsClient`.
    pub unsafe fn from_raw(raw: *const UrgalVfsV1) -> Result<Self, VfsError> {
        if raw.is_null() {
            return Err(VfsError::InvalidAbi);
        }
        // SAFETY: Caller guarantees that the V1 size prefix is readable.
        let size = unsafe { core::ptr::addr_of!((*raw).struct_size).read() };
        if (size as usize) < core::mem::size_of::<UrgalVfsV1>() {
            return Err(VfsError::InvalidAbi);
        }
        // SAFETY: The prefix covers the full callback table.
        let table = unsafe { raw.read() };
        if !validate_vfs_v1(&table) {
            return Err(VfsError::InvalidAbi);
        }
        Ok(Self {
            table,
            owner: thread::current().id(),
        })
    }

    fn check_owner(&self) -> Result<(), VfsError> {
        if thread::current().id() != self.owner {
            return Err(VfsError::WrongThread);
        }
        Ok(())
    }

    fn open_handle(&self, rel: &CString) -> Result<UrgalVfsFileHandle, VfsError> {
        self.check_owner()?;
        let open = self.table.open_read.ok_or(VfsError::InvalidAbi)?;
        let mut handle = UrgalVfsFileHandle::default();
        // SAFETY: Both arguments are valid for the synchronous call.
        let status = unsafe { open(self.table.ctx, rel.as_ptr(), &mut handle) };
        if status != 0 {
            return Err(VfsError::Io(status));
        }
        if handle.opaque.is_null() {
            return Err(VfsError::Io(-5));
        }
        Ok(handle)
    }

    pub fn stat(&self, rel_path: &str) -> Result<UrgalVfsStat, VfsError> {
        self.check_owner()?;
        let c_path = sanitize_rel_path(rel_path, true)?;
        let stat_fn = self.table.stat.ok_or(VfsError::InvalidAbi)?;
        let mut out = UrgalVfsStat::default();
        // SAFETY: `c_path` is NUL-terminated and `out` is a valid writable `UrgalVfsStat`.
        let rc = unsafe { stat_fn(self.table.ctx, c_path.as_ptr(), &mut out) };
        if rc != 0 {
            return Err(VfsError::Io(rc));
        }
        Ok(out)
    }

    pub fn exists(&self, rel_path: &str) -> bool {
        match self.stat(rel_path) {
            Ok(st) => match VfsKind::from_raw(st.kind) {
                VfsKind::File | VfsKind::Dir => true,
                VfsKind::None => false,
            },
            Err(_) => false,
        }
    }

    pub fn file_exists(&self, rel_path: &str) -> bool {
        match self.stat(rel_path) {
            Ok(st) => match VfsKind::from_raw(st.kind) {
                VfsKind::File => true,
                VfsKind::Dir | VfsKind::None => false,
            },
            Err(_) => false,
        }
    }

    pub fn read_all(&self, rel_path: &str) -> Result<Vec<u8>, VfsError> {
        self.check_owner()?;
        let c_path = sanitize_rel_path(rel_path, false)?;

        if let Some(read_all_fn) = self.table.read_all {
            let mut collector = AllocCollector {
                buf: Vec::new(),
                failed: false,
                too_large: false,
            };
            // SAFETY: `collector` lives for the entire synchronous `read_all_fn` call.
            let rc = unsafe {
                read_all_fn(
                    self.table.ctx,
                    c_path.as_ptr(),
                    Some(rust_vfs_alloc_cb),
                    (&mut collector as *mut AllocCollector).cast::<c_void>(),
                )
            };
            if collector.too_large {
                return Err(VfsError::TooLarge);
            }
            if collector.failed {
                return Err(VfsError::Io(if rc != 0 { rc } else { -12 }));
            }
            if rc != 0 {
                return Err(VfsError::Io(rc));
            }
            return Ok(collector.buf);
        }

        let reader = VfsReader {
            client: self,
            handle: self.open_handle(&c_path)?,
        };
        let mut out = Vec::new();
        let mut chunk = vec![0u8; STREAM_CHUNK_BYTES];
        loop {
            let count = reader.read_chunk(&mut chunk)?;
            if count == 0 {
                break;
            }
            if out.len().saturating_add(count) > MAX_VFS_READ_BYTES {
                return Err(VfsError::TooLarge);
            }
            out.try_reserve(count).map_err(|_| VfsError::Io(-12))?;
            out.extend_from_slice(&chunk[..count]);
        }
        Ok(out)
    }

    fn open(self: &Arc<Self>, rel: &str) -> Result<VfsReader<Arc<Self>>, VfsError> {
        let c_path = sanitize_rel_path(rel, false)?;
        Ok(VfsReader {
            client: Arc::clone(self),
            handle: self.open_handle(&c_path)?,
        })
    }

    pub fn list_dir(&self, rel_path: &str) -> Result<Vec<VfsDirEntry>, VfsError> {
        self.check_owner()?;
        let c_path = sanitize_rel_path(rel_path, true)?;
        let read_dir_fn = self.table.read_dir.ok_or(VfsError::InvalidAbi)?;
        let mut collector = DirCollector {
            entries: Vec::new(),
            invalid: false,
        };
        // SAFETY: `collector` lives for the entire synchronous `read_dir_fn` call.
        let rc = unsafe {
            read_dir_fn(
                self.table.ctx,
                c_path.as_ptr(),
                Some(rust_vfs_dir_entry_cb),
                (&mut collector as *mut DirCollector).cast::<c_void>(),
            )
        };
        if rc != 0 {
            return Err(VfsError::Io(rc));
        }
        if collector.invalid {
            return Err(VfsError::Io(-5));
        }
        collector.entries.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(collector.entries)
    }

    pub fn archive_read_all(
        &self,
        archive_id: &str,
        inner_path: &str,
    ) -> Result<Vec<u8>, VfsError> {
        self.check_owner()?;
        let c_archive = sanitize_rel_path(archive_id, false)?;
        let c_inner = sanitize_rel_path(inner_path, false)?;
        let archive_fn = self.table.read_archive_entry.ok_or(VfsError::Unsupported)?;
        let mut collector = AllocCollector {
            buf: Vec::new(),
            failed: false,
            too_large: false,
        };
        // SAFETY: `collector` lives for the entire synchronous `archive_fn` call.
        let rc = unsafe {
            archive_fn(
                self.table.ctx,
                c_archive.as_ptr(),
                c_inner.as_ptr(),
                Some(rust_vfs_alloc_cb),
                (&mut collector as *mut AllocCollector).cast::<c_void>(),
            )
        };
        if collector.too_large {
            return Err(VfsError::TooLarge);
        }
        if collector.failed {
            return Err(VfsError::Io(if rc != 0 { rc } else { -12 }));
        }
        if rc != 0 {
            return Err(VfsError::Io(rc));
        }
        Ok(collector.buf)
    }

    pub fn write_all(&self, rel_path: &str, data: &[u8]) -> Result<(), VfsError> {
        self.check_owner()?;
        let c_path = sanitize_rel_path(rel_path, false)?;
        let write_fn = self.table.write_all.ok_or(VfsError::Unsupported)?;
        // SAFETY: `c_path` is NUL-terminated and `data` is readable for `data.len()` bytes.
        let rc = unsafe { write_fn(self.table.ctx, c_path.as_ptr(), data.as_ptr(), data.len()) };
        if rc != 0 {
            return Err(VfsError::Io(rc));
        }
        Ok(())
    }
}

fn vfs_err_to_io(error: VfsError) -> io::Error {
    use io::ErrorKind as Kind;
    match error {
        VfsError::InvalidPath(reason) => io::Error::new(Kind::InvalidInput, reason),
        VfsError::InvalidAbi => io::Error::new(Kind::InvalidInput, "invalid VFS ABI"),
        VfsError::Unsupported => io::Error::new(Kind::Unsupported, "VFS operation unsupported"),
        VfsError::WrongThread => {
            io::Error::new(Kind::PermissionDenied, "VFS callback off owner thread")
        }
        VfsError::TooLarge => io::Error::new(Kind::FileTooLarge, "VFS file too large"),
        VfsError::Io(code) => {
            let kind = match code {
                -2 => Kind::NotFound,
                -13 | -1 => Kind::PermissionDenied,
                -17 => Kind::AlreadyExists,
                -20 => Kind::NotADirectory,
                -21 => Kind::IsADirectory,
                -22 => Kind::InvalidInput,
                -28 => Kind::StorageFull,
                -30 => Kind::ReadOnlyFilesystem,
                _ => Kind::Other,
            };
            io::Error::new(kind, format!("VFS operation failed: {code}"))
        }
    }
}

/// Reserved relative namespace for the save capability supplied by the host.
pub(crate) const SAVE_NAMESPACE: &str = "@save";

fn is_save_relative(path: &str) -> bool {
    path == SAVE_NAMESPACE
        || path
            .strip_prefix(SAVE_NAMESPACE)
            .is_some_and(|p| p.starts_with('/'))
}

/// Bridges the host VFS (including Android documents)
/// directly into upstream `game_fs::GameFsProvider`.
pub struct UrgalGameFsAdapter {
    client: Arc<UrgalVfsClient>,
    virtual_root: String,
    writable: bool,
}

impl UrgalGameFsAdapter {
    pub fn new(client: Arc<UrgalVfsClient>, virtual_root: impl Into<String>) -> Self {
        let root = virtual_root.into().replace('\\', "/");
        let virtual_root = if root == "/" {
            root
        } else {
            root.trim_end_matches('/').to_owned()
        };
        Self {
            client,
            virtual_root,
            writable: false,
        }
    }

    pub(crate) fn with_writable_save(mut self, writable: bool) -> Self {
        self.writable = writable;
        self
    }

    fn to_rel_path(&self, path: &std::path::Path) -> io::Result<String> {
        let raw = path
            .to_str()
            .ok_or(io::ErrorKind::InvalidInput)?
            .replace('\\', "/");
        let trimmed = raw.trim_end_matches('/');
        if is_save_relative(trimmed) {
            if !self.writable {
                return Err(io::ErrorKind::PermissionDenied.into());
            }
            return sanitized_string(trimmed);
        }
        if trimmed == self.virtual_root
            || raw == self.virtual_root
            || raw.is_empty()
            || trimmed == "."
        {
            return Ok(String::new());
        }
        let within = if self.virtual_root == "/" {
            trimmed.strip_prefix('/')
        } else {
            trimmed
                .strip_prefix(&self.virtual_root)
                .and_then(|rest| rest.strip_prefix('/'))
        };
        let (source, rooted) = match within {
            Some(rel) => (rel, true),
            None if path.is_absolute() || trimmed.starts_with('/') || trimmed.contains(':') => {
                return Err(io::ErrorKind::PermissionDenied.into());
            }
            None => (trimmed, false),
        };
        let rel = sanitized_string(source)?;
        // Only a logical save-root path itself carries save authority. A
        // resource path beginning with the reserved name may not alias it.
        if is_save_relative(&rel) && (rooted || !is_save_relative(trimmed)) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(rel)
    }

    fn writable_path(&self, path: &std::path::Path) -> io::Result<String> {
        let rel = self.to_rel_path(path)?;
        if !self.writable || !is_save_relative(&rel) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(rel)
    }

    fn path_operation(
        &self,
        rel: &str,
        callback: Option<unsafe extern "C" fn(*mut c_void, *const c_char) -> i32>,
    ) -> io::Result<()> {
        self.client.check_owner().map_err(vfs_err_to_io)?;
        let op = callback.ok_or_else(|| vfs_err_to_io(VfsError::Unsupported))?;
        let path = sanitize_rel_path(rel, false).map_err(vfs_err_to_io)?;
        // SAFETY: The callback table belongs to this owner and path is NUL-terminated.
        let status = unsafe { op(self.client.table.ctx, path.as_ptr()) };
        if status != 0 {
            return Err(vfs_err_to_io(VfsError::Io(status)));
        }
        Ok(())
    }

    fn display_path(&self, rel: &str) -> std::path::PathBuf {
        if is_save_relative(rel) || self.virtual_root.is_empty() {
            return rel.into();
        }
        std::path::Path::new(&self.virtual_root).join(rel)
    }
}

fn sanitized_string(path: &str) -> io::Result<String> {
    sanitize_rel_path(path, true)
        .map_err(vfs_err_to_io)?
        .into_string()
        .map_err(|_| io::ErrorKind::InvalidInput.into())
}

impl game_fs::GameFsProvider for UrgalGameFsAdapter {
    fn read(&self, path: &std::path::Path) -> std::io::Result<Vec<u8>> {
        let rel = self.to_rel_path(path)?;
        self.client.read_all(&rel).map_err(vfs_err_to_io)
    }

    fn write(&self, path: &std::path::Path, bytes: &[u8]) -> std::io::Result<()> {
        let rel = self.writable_path(path)?;
        self.client.write_all(&rel, bytes).map_err(vfs_err_to_io)
    }

    fn create_dir_all(&self, path: &std::path::Path) -> io::Result<()> {
        self.path_operation(&self.writable_path(path)?, self.client.table.create_dir_all)
    }

    fn remove_file(&self, path: &std::path::Path) -> io::Result<()> {
        self.path_operation(&self.writable_path(path)?, self.client.table.remove_file)
    }

    fn remove_dir_all(&self, path: &std::path::Path) -> io::Result<()> {
        let rel = self.writable_path(path)?;
        if rel == SAVE_NAMESPACE {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        self.path_operation(&rel, self.client.table.remove_dir_all)
    }

    fn read_dir(&self, path: &std::path::Path) -> std::io::Result<game_fs::ReadDir> {
        let rel = self.to_rel_path(path)?;
        let entries = self.client.list_dir(&rel).map_err(vfs_err_to_io)?;
        let base = self.display_path(&rel);
        let out: Vec<std::io::Result<game_fs::DirEntry>> = entries
            .into_iter()
            .map(|e| {
                let child_path = base.join(&e.name);
                Ok(game_fs::DirEntry::new(
                    child_path,
                    e.name,
                    e.kind == VfsKind::Dir,
                ))
            })
            .collect();
        Ok(out.into_iter())
    }

    fn is_file(&self, path: &std::path::Path) -> bool {
        let Ok(rel) = self.to_rel_path(path) else {
            return false;
        };
        self.client.file_exists(&rel)
    }

    fn is_dir(&self, path: &std::path::Path) -> bool {
        let Ok(rel) = self.to_rel_path(path) else {
            return false;
        };
        matches!(
            self.client.stat(&rel).map(|st| VfsKind::from_raw(st.kind)),
            Ok(VfsKind::Dir)
        )
    }

    fn path_kind(&self, path: &std::path::Path) -> io::Result<Option<game_fs::PathKind>> {
        let rel = self.to_rel_path(path)?;
        match self.client.stat(&rel) {
            Ok(st) => match VfsKind::from_raw(st.kind) {
                VfsKind::File => Ok(Some(game_fs::PathKind::File)),
                VfsKind::Dir => Ok(Some(game_fs::PathKind::Directory)),
                VfsKind::None => Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "VFS successful stat did not report a file or directory",
                )),
            },
            Err(VfsError::Io(-2)) => Ok(None),
            Err(e) => Err(vfs_err_to_io(e)),
        }
    }

    fn file_len(&self, path: &std::path::Path) -> std::io::Result<u64> {
        let rel = self.to_rel_path(path)?;
        let st = self.client.stat(&rel).map_err(vfs_err_to_io)?;
        Ok(st.size_bytes)
    }

    fn open(&self, path: &std::path::Path) -> std::io::Result<Box<dyn game_fs::ReadSeek>> {
        let rel = self.to_rel_path(path)?;
        self.client
            .open(&rel)
            .map(|reader| Box::new(reader) as Box<dyn game_fs::ReadSeek>)
            .map_err(vfs_err_to_io)
    }

    fn canonicalize(&self, path: &std::path::Path) -> std::io::Result<std::path::PathBuf> {
        let rel = self.to_rel_path(path)?;
        Ok(self.display_path(&rel))
    }
}
