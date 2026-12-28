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
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::marker::PhantomData;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::rc::Rc;
use std::sync::Arc;
use std::thread::{self, ThreadId};

use crate::abi::{
    URGAL_VFS_KIND_DIR, URGAL_VFS_KIND_FILE, URGAL_VFS_OWNED_READ_UNSUPPORTED,
    URGAL_VFS_OWNED_READ_VERSION_1, URGAL_VFS_SAVE_WRITER_UNSUPPORTED,
    URGAL_VFS_SAVE_WRITER_VERSION_1, URGAL_VFS_SEEK_CUR, URGAL_VFS_SEEK_END, URGAL_VFS_SEEK_SET,
    UrgalVfsAcquireSaveWriterFn, UrgalVfsFileHandle, UrgalVfsOpenOwnedReadFn,
    UrgalVfsOwnedReadApiV1, UrgalVfsOwnedReadV1, UrgalVfsReleaseSaveWriterFn,
    UrgalVfsSaveWriterApiV1, UrgalVfsStat, UrgalVfsV1, validate_vfs_v1,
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
pub fn sanitize_rel_path(path: &str, allow_root: bool) -> Result<CString, VfsError> {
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
    limit: usize,
    overflow: bool,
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
        if collector.entries.len() >= collector.limit {
            collector.overflow = true;
            return 1;
        }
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

/// Owner-only exclusive writer token; released after the runtime and its
/// save store have dropped. Native resources can remain independently leased.
///
/// ```compile_fail
/// use urgal_core_host::vfs::SaveWriterLease;
/// fn requires_send<T: Send>() {}
/// requires_send::<SaveWriterLease>();
/// ```
pub struct SaveWriterLease {
    client: Arc<UrgalVfsClient>,
    token: u64,
    // Unlike read descriptors, releasing this token invokes the owner VFS.
    _owner_only: PhantomData<Rc<()>>,
}

impl Drop for SaveWriterLease {
    fn drop(&mut self) {
        if self.client.check_owner().is_ok()
            && let Some((_, release)) = self.client.save_writer
        {
            // A valid lease releases exactly its session-owned token.
            let _ = unsafe { release(self.client.table.ctx, self.token) };
        }
    }
}

pub struct UrgalVfsClient {
    table: UrgalVfsV1,
    owned_read: Option<UrgalVfsOpenOwnedReadFn>,
    save_writer: Option<(UrgalVfsAcquireSaveWriterFn, UrgalVfsReleaseSaveWriterFn)>,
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
    /// If `raw` is non-null, its version/size prefix must be readable. If the
    /// advertised size covers V1, it must be a valid callback table whose
    /// context and callbacks outlive this client. Any advertised supported
    /// extension must likewise be readable and honor its ABI, including
    /// transfer of a valid, exclusively owned OS read descriptor on success.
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
        let owned_read = if (size as usize) >= core::mem::size_of::<UrgalVfsOwnedReadApiV1>() {
            // SAFETY: The caller guarantees a readable extension when its size
            // covers the complete table. Unknown versions/reserved bits fail closed.
            let extension = unsafe { &*raw.cast::<UrgalVfsOwnedReadApiV1>() };
            if extension.owned_read_version == URGAL_VFS_OWNED_READ_VERSION_1
                && extension.owned_read_reserved == 0
            {
                extension.open_owned_read
            } else {
                None
            }
        } else {
            None
        };
        let save_writer = if (size as usize) >= core::mem::size_of::<UrgalVfsSaveWriterApiV1>() {
            // SAFETY: The advertised size covers the complete optional tail.
            let extension = unsafe { &*raw.cast::<UrgalVfsSaveWriterApiV1>() };
            if extension.save_writer_version == URGAL_VFS_SAVE_WRITER_VERSION_1
                && extension.save_writer_reserved == 0
            {
                extension
                    .acquire_save_writer
                    .zip(extension.release_save_writer)
            } else {
                None
            }
        } else {
            None
        };
        Ok(Self {
            table,
            owned_read,
            save_writer,
            owner: thread::current().id(),
        })
    }

    /// Acquire the existing host's exclusive explicit save root, not a path
    /// of the core's choosing. The valid owner must retain it until VM drop.
    pub fn acquire_save_writer(self: &Arc<Self>) -> Result<SaveWriterLease, VfsError> {
        self.check_owner()?;
        let (acquire, _) = self.save_writer.ok_or(VfsError::Unsupported)?;
        let mut token = 0;
        let status = unsafe { acquire(self.table.ctx, &mut token) };
        if status == URGAL_VFS_SAVE_WRITER_UNSUPPORTED {
            return Err(VfsError::Unsupported);
        }
        if status != 0 {
            return Err(VfsError::Io(status));
        }
        if token == 0 {
            return Err(VfsError::Io(-5));
        }
        Ok(SaveWriterLease {
            client: self.clone(),
            token,
            _owner_only: PhantomData,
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

    /// Open an owner-thread stream with automatic close. This lease cannot
    /// be moved to a foreign thread; a future detached read capability is a
    /// different ownership contract.
    ///
    /// ```compile_fail
    /// use std::sync::Arc;
    /// use urgal_core_host::vfs::UrgalVfsClient;
    /// fn require_send<T: Send>(_: T) {}
    /// fn cannot_send(client: Arc<UrgalVfsClient>) {
    ///     require_send(client.open("fixture").unwrap());
    /// }
    /// ```
    pub fn open(self: &Arc<Self>, rel: &str) -> Result<impl Read + Seek + 'static, VfsError> {
        let c_path = sanitize_rel_path(rel, false)?;
        Ok(VfsReader {
            client: Arc::clone(self),
            handle: self.open_handle(&c_path)?,
        })
    }

    /// Open a genuinely detached OS file, not a movable owner VFS token.
    /// The owner must acquire it; the returned standard File owns its native
    /// closing responsibility and can safely be read/dropped on another thread.
    /// Old V1 tables and providers without this capability return Unsupported.
    pub fn open_owned_read(&self, rel: &str) -> Result<OwnedVfsRead, VfsError> {
        self.check_owner()?;
        let path = sanitize_rel_path(rel, false)?;
        let open = self.owned_read.ok_or(VfsError::Unsupported)?;
        if is_save_relative(
            path.to_str()
                .map_err(|_| VfsError::InvalidPath("UTF-8 path"))?,
        ) {
            return Err(VfsError::Io(-13));
        }
        #[cfg(not(any(unix, windows)))]
        {
            let _ = (path, open);
            Err(VfsError::Unsupported)
        }
        #[cfg(any(unix, windows))]
        {
            let mut view = UrgalVfsOwnedReadV1 {
                struct_size: core::mem::size_of::<UrgalVfsOwnedReadV1>() as u32,
                ..Default::default()
            };
            // SAFETY: The callback belongs to this owner; success transfers one
            // native descriptor to the caller according to the advertised ABI.
            let status = unsafe { open(self.table.ctx, path.as_ptr(), &mut view) };
            if status == URGAL_VFS_OWNED_READ_UNSUPPORTED {
                return Err(VfsError::Unsupported);
            }
            if status != 0 {
                return Err(VfsError::Io(status));
            }
            #[cfg(unix)]
            let file = {
                use crate::abi::URGAL_VFS_NATIVE_HANDLE_POSIX_FD;
                use std::os::fd::FromRawFd;
                if view.handle_kind != URGAL_VFS_NATIVE_HANDLE_POSIX_FD
                    || view.native_handle > i32::MAX as usize
                {
                    return Err(VfsError::InvalidAbi);
                }
                // SAFETY: Successful POSIX descriptor transfer is unique.
                unsafe { File::from_raw_fd(view.native_handle as i32) }
            };
            #[cfg(windows)]
            let file = {
                use crate::abi::URGAL_VFS_NATIVE_HANDLE_WIN32;
                use std::os::windows::io::FromRawHandle;
                if view.handle_kind != URGAL_VFS_NATIVE_HANDLE_WIN32
                    || view.native_handle == 0
                    || view.native_handle == usize::MAX
                {
                    return Err(VfsError::InvalidAbi);
                }
                // SAFETY: Successful Win32 handle transfer is unique.
                unsafe { File::from_raw_handle(view.native_handle as *mut c_void) }
            };
            // From here any malformed length or file kind closes the native
            // handle through the standard File destructor before returning.
            if view.struct_size as usize != core::mem::size_of::<UrgalVfsOwnedReadV1>()
                || view.size_bytes > i64::MAX as u64
            {
                return Err(VfsError::InvalidAbi);
            }
            let metadata = file.metadata().map_err(|_| VfsError::Io(-5))?;
            if !metadata.is_file() || metadata.len() != view.size_bytes {
                return Err(VfsError::Io(-5));
            }
            Ok(OwnedVfsRead {
                file,
                length: view.size_bytes,
                position: 0,
            })
        }
    }

    pub fn list_dir(&self, rel_path: &str) -> Result<Vec<VfsDirEntry>, VfsError> {
        self.list_dir_bounded(rel_path, usize::MAX)
    }

    /// Refuse an incomplete directory enumeration, rather than returning a
    /// partial result when an engine's resource budget is exceeded.
    pub fn list_dir_bounded(
        &self,
        rel_path: &str,
        limit: usize,
    ) -> Result<Vec<VfsDirEntry>, VfsError> {
        self.check_owner()?;
        let c_path = sanitize_rel_path(rel_path, true)?;
        let read_dir_fn = self.table.read_dir.ok_or(VfsError::InvalidAbi)?;
        let mut collector = DirCollector {
            entries: Vec::new(),
            invalid: false,
            limit,
            overflow: false,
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
        if collector.overflow {
            return Err(VfsError::TooLarge);
        }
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

    fn path_operation(
        &self,
        rel: &str,
        callback: Option<unsafe extern "C" fn(*mut c_void, *const c_char) -> i32>,
    ) -> Result<(), VfsError> {
        self.check_owner()?;
        let op = callback.ok_or(VfsError::Unsupported)?;
        let path = sanitize_rel_path(rel, false)?;
        // SAFETY: The callback table belongs to this owner and the path is NUL-terminated.
        let status = unsafe { op(self.table.ctx, path.as_ptr()) };
        if status != 0 {
            return Err(VfsError::Io(status));
        }
        Ok(())
    }

    pub fn create_dir_all(&self, rel: &str) -> Result<(), VfsError> {
        self.path_operation(rel, self.table.create_dir_all)
    }

    pub fn remove_file(&self, rel: &str) -> Result<(), VfsError> {
        self.path_operation(rel, self.table.remove_file)
    }

    pub fn remove_dir_all(&self, rel: &str) -> Result<(), VfsError> {
        self.path_operation(rel, self.table.remove_dir_all)
    }
}

/// Independently owned, seekable native read descriptor. Unlike VfsReader
/// this contains no owner callback or host context. Its standard File is
/// already Send; no unsafe thread-trait implementation is needed.
pub struct OwnedVfsRead {
    file: File,
    length: u64,
    position: u64,
}

impl std::fmt::Debug for OwnedVfsRead {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("OwnedVfsRead")
            .field("length", &self.length)
            .field("position", &self.position)
            .finish_non_exhaustive()
    }
}

impl OwnedVfsRead {
    pub fn len(&self) -> u64 {
        self.length
    }

    pub fn is_empty(&self) -> bool {
        self.length == 0
    }
}

impl Read for OwnedVfsRead {
    fn read(&mut self, dst: &mut [u8]) -> io::Result<usize> {
        let remaining = self.length.saturating_sub(self.position);
        let count = (dst.len() as u64).min(remaining) as usize;
        if count == 0 {
            return Ok(0);
        }
        let read = self.file.read(&mut dst[..count])?;
        if read == 0 {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "native resource truncated",
            ));
        }
        self.position += read as u64;
        Ok(read)
    }
}

impl Seek for OwnedVfsRead {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let position = match from {
            SeekFrom::Start(position) => Some(position),
            SeekFrom::Current(offset) => self.position.checked_add_signed(offset),
            SeekFrom::End(offset) => self.length.checked_add_signed(offset),
        }
        .filter(|position| *position <= self.length)
        .ok_or(io::ErrorKind::InvalidInput)?;
        let actual = self.file.seek(SeekFrom::Start(position))?;
        if actual != position {
            return Err(io::Error::other(
                "native resource seek did not reach the requested position",
            ));
        }
        self.position = position;
        Ok(position)
    }
}

pub fn vfs_err_to_io(error: VfsError) -> io::Error {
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
pub const SAVE_NAMESPACE: &str = "@save";

pub fn is_save_relative(path: &str) -> bool {
    path == SAVE_NAMESPACE
        || path
            .strip_prefix(SAVE_NAMESPACE)
            .is_some_and(|p| p.starts_with('/'))
}
