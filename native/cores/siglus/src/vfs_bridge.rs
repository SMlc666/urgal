// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Safe, RAII-managed Rust wrapper around the Layer-1 `UrgalVfsV1` C callback table.
//!
//! Enforces strict relative-path sanitization (rejecting `..`, absolute paths,
//! Windows drive prefixes, and embedded NUL bytes) and guarantees deterministic
//! handle closure and buffer ownership without memory leaks.

use core::ffi::{c_char, c_void};
use std::ffi::CString;
use std::panic::{AssertUnwindSafe, catch_unwind};

use crate::abi::{
    URGAL_VFS_KIND_DIR, URGAL_VFS_KIND_FILE, UrgalVfsFileHandle, UrgalVfsStat, UrgalVfsV1,
    validate_vfs_v1,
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

struct VfsFileGuard<'a> {
    vfs: &'a UrgalVfsV1,
    handle: UrgalVfsFileHandle,
}

impl Drop for VfsFileGuard<'_> {
    fn drop(&mut self) {
        if let Some(close_fn) = self.vfs.file_close {
            // SAFETY: `handle` was obtained from `open_read` on the same `vfs` table.
            unsafe {
                close_fn(self.vfs.ctx, self.handle);
            }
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
        let name = String::from_utf8_lossy(slice).into_owned();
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
}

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
        // SAFETY: Caller guarantees `raw` is valid to read.
        let table = unsafe { *raw };
        if !validate_vfs_v1(&table) {
            return Err(VfsError::InvalidAbi);
        }
        Ok(Self { table })
    }

    pub fn stat(&self, rel_path: &str) -> Result<UrgalVfsStat, VfsError> {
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

        // Streaming fallback using open_read + file_read + RAII VfsFileGuard (auto file_close).
        let open_fn = self.table.open_read.ok_or(VfsError::InvalidAbi)?;
        let read_fn = self.table.file_read.ok_or(VfsError::InvalidAbi)?;
        let mut handle = UrgalVfsFileHandle::default();
        // SAFETY: `c_path` is NUL-terminated and `handle` is writable.
        let rc = unsafe { open_fn(self.table.ctx, c_path.as_ptr(), &mut handle) };
        if rc != 0 {
            return Err(VfsError::Io(rc));
        }
        let guard = VfsFileGuard {
            vfs: &self.table,
            handle,
        };

        let mut out = Vec::new();
        let mut chunk = vec![0u8; STREAM_CHUNK_BYTES];
        loop {
            // SAFETY: `guard.handle` is open and `chunk` is a valid writable buffer.
            let n = unsafe {
                read_fn(
                    self.table.ctx,
                    guard.handle,
                    chunk.as_mut_ptr(),
                    chunk.len(),
                )
            };
            if n < 0 {
                let err_code = i32::try_from(n).unwrap_or(-1);
                return Err(VfsError::Io(err_code));
            }
            if n == 0 {
                break;
            }
            let read_len = usize::try_from(n).map_err(|_| VfsError::TooLarge)?;
            if read_len > chunk.len() {
                return Err(VfsError::Io(-1));
            }
            if out.len().saturating_add(read_len) > MAX_VFS_READ_BYTES {
                return Err(VfsError::TooLarge);
            }
            out.extend_from_slice(&chunk[..read_len]);
        }
        Ok(out)
    }

    pub fn list_dir(&self, rel_path: &str) -> Result<Vec<VfsDirEntry>, VfsError> {
        let c_path = sanitize_rel_path(rel_path, true)?;
        let read_dir_fn = self.table.read_dir.ok_or(VfsError::InvalidAbi)?;
        let mut collector = DirCollector {
            entries: Vec::new(),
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
        collector.entries.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(collector.entries)
    }

    pub fn archive_exists(&self, archive_id: &str, inner_path: &str) -> bool {
        self.archive_read_all(archive_id, inner_path).is_ok()
    }

    pub fn archive_read_all(
        &self,
        archive_id: &str,
        inner_path: &str,
    ) -> Result<Vec<u8>, VfsError> {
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
