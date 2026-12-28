// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use core::ffi::{c_char, c_void};
use std::ffi::CStr;
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use urgal_core_host::abi::*;
use urgal_core_host::vfs::*;

#[derive(Default)]
struct Fixture {
    callback_count: AtomicUsize,
    opens: AtomicUsize,
    closes: AtomicUsize,
}

impl Fixture {
    unsafe fn callback<'a>(ctx: *mut c_void) -> &'a Self {
        // SAFETY: Each test keeps Fixture alive for the entire table lifetime.
        let fixture = unsafe { &*ctx.cast::<Self>() };
        fixture.callback_count.fetch_add(1, Ordering::Relaxed);
        fixture
    }
}

unsafe extern "C" fn stat(ctx: *mut c_void, path: *const c_char, out: *mut UrgalVfsStat) -> i32 {
    unsafe { Fixture::callback(ctx) };
    let path = unsafe { CStr::from_ptr(path) }.to_bytes();
    if path != b"fixture" {
        return -2;
    }
    unsafe {
        out.write(UrgalVfsStat {
            kind: URGAL_VFS_KIND_FILE,
            flags: URGAL_VFS_FLAG_READONLY,
            size_bytes: 10,
            mtime_unix_ms: 0,
        })
    };
    0
}

unsafe extern "C" fn list(
    ctx: *mut c_void,
    _path: *const c_char,
    cb: Option<UrgalVfsDirEntryCb>,
    user: *mut c_void,
) -> i32 {
    unsafe { Fixture::callback(ctx) };
    let Some(cb) = cb else { return -22 };
    unsafe { cb(user, c"fixture".as_ptr(), 7, URGAL_VFS_KIND_FILE) };
    0
}

unsafe extern "C" fn open(
    ctx: *mut c_void,
    path: *const c_char,
    out: *mut UrgalVfsFileHandle,
) -> i32 {
    let state = unsafe { Fixture::callback(ctx) };
    if unsafe { CStr::from_ptr(path) }.to_bytes() != b"fixture" {
        return -2;
    }
    let stream = Box::new(Cursor::new(*b"0123456789"));
    state.opens.fetch_add(1, Ordering::Relaxed);
    unsafe {
        out.write(UrgalVfsFileHandle {
            opaque: Box::into_raw(stream).cast(),
        })
    };
    0
}

type FixtureReader = Cursor<[u8; 10]>;

unsafe extern "C" fn read(
    ctx: *mut c_void,
    file: UrgalVfsFileHandle,
    dst: *mut u8,
    len: usize,
) -> i64 {
    unsafe { Fixture::callback(ctx) };
    let stream = unsafe { &mut *file.opaque.cast::<FixtureReader>() };
    let bytes = unsafe { std::slice::from_raw_parts_mut(dst, len) };
    stream.read(bytes).map(|n| n as i64).unwrap_or(-5)
}

unsafe extern "C" fn seek(
    ctx: *mut c_void,
    file: UrgalVfsFileHandle,
    offset: i64,
    origin: u32,
) -> i64 {
    unsafe { Fixture::callback(ctx) };
    let stream = unsafe { &mut *file.opaque.cast::<FixtureReader>() };
    let from = match origin {
        URGAL_VFS_SEEK_SET if offset >= 0 => SeekFrom::Start(offset as u64),
        URGAL_VFS_SEEK_CUR => SeekFrom::Current(offset),
        URGAL_VFS_SEEK_END => SeekFrom::End(offset),
        _ => return -22,
    };
    stream.seek(from).map(|n| n as i64).unwrap_or(-22)
}

unsafe extern "C" fn close(ctx: *mut c_void, file: UrgalVfsFileHandle) {
    let state = unsafe { Fixture::callback(ctx) };
    state.closes.fetch_add(1, Ordering::Relaxed);
    drop(unsafe { Box::from_raw(file.opaque.cast::<FixtureReader>()) });
}

unsafe extern "C" fn write(
    ctx: *mut c_void,
    path: *const c_char,
    _src: *const u8,
    _len: usize,
) -> i32 {
    unsafe { Fixture::callback(ctx) };
    if unsafe { CStr::from_ptr(path) }.to_bytes() == b"@save/data" {
        0
    } else {
        -13
    }
}

unsafe extern "C" fn path_operation(ctx: *mut c_void, path: *const c_char) -> i32 {
    unsafe { Fixture::callback(ctx) };
    if unsafe { CStr::from_ptr(path) }
        .to_bytes()
        .starts_with(b"@save/")
    {
        0
    } else {
        -13
    }
}

fn table(state: &Fixture) -> UrgalVfsV1 {
    UrgalVfsV1 {
        abi_version: URGAL_VFS_ABI_VERSION_1,
        struct_size: core::mem::size_of::<UrgalVfsV1>() as u32,
        ctx: core::ptr::from_ref(state).cast_mut().cast(),
        stat: Some(stat),
        read_dir: Some(list),
        open_read: Some(open),
        file_read: Some(read),
        file_seek: Some(seek),
        file_close: Some(close),
        read_all: None,
        read_archive_entry: None,
        write_all: Some(write),
        create_dir_all: Some(path_operation),
        remove_file: Some(path_operation),
        remove_dir_all: Some(path_operation),
        canonicalize: None,
    }
}

#[test]
fn exact_stream_lifecycle_and_owner_write_routes() {
    let state = Fixture::default();
    let api = table(&state);
    // SAFETY: Fixture and the callback table outlive this client and its leases.
    let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&api) }.unwrap());
    assert_eq!(client.stat("fixture").unwrap().size_bytes, 10);
    assert_eq!(
        client.list_dir("").unwrap(),
        vec![VfsDirEntry {
            name: "fixture".into(),
            kind: VfsKind::File
        }]
    );
    assert_eq!(client.list_dir_bounded("", 0), Err(VfsError::TooLarge));
    assert_eq!(client.list_dir_bounded("", 1).unwrap().len(), 1);
    {
        let mut reader = client.open("fixture").unwrap();
        let mut bytes = [0u8; 3];
        reader.read_exact(&mut bytes).unwrap();
        assert_eq!(&bytes, b"012");
        assert_eq!(reader.seek(SeekFrom::End(-3)).unwrap(), 7);
        reader.read_exact(&mut bytes).unwrap();
        assert_eq!(&bytes, b"789");
        assert_eq!(state.opens.load(Ordering::Relaxed), 1);
        assert_eq!(state.closes.load(Ordering::Relaxed), 0);
    }
    assert_eq!(state.closes.load(Ordering::Relaxed), 1);
    assert_eq!(client.read_all("fixture").unwrap(), b"0123456789");
    assert_eq!(state.opens.load(Ordering::Relaxed), 2);
    assert_eq!(state.closes.load(Ordering::Relaxed), 2);
    client.write_all("@save/data", b"state").unwrap();
    client.create_dir_all("@save/sub").unwrap();
    client.remove_file("@save/data").unwrap();
    client.remove_dir_all("@save/sub").unwrap();
    assert_eq!(client.write_all("fixture", b"bad"), Err(VfsError::Io(-13)));
}

#[test]
fn foreign_threads_cannot_enter_callbacks_or_create_a_handle() {
    let state = Fixture::default();
    let api = table(&state);
    let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&api) }.unwrap());
    std::thread::scope(|scope| {
        scope.spawn(|| {
            assert_eq!(client.stat("fixture"), Err(VfsError::WrongThread));
            assert_eq!(client.list_dir(""), Err(VfsError::WrongThread));
            assert!(matches!(client.open("fixture"), Err(VfsError::WrongThread)));
            assert_eq!(client.read_all("fixture"), Err(VfsError::WrongThread));
            assert_eq!(
                client.archive_read_all("fixture", "item"),
                Err(VfsError::WrongThread)
            );
            assert_eq!(
                client.write_all("@save/data", b"bad"),
                Err(VfsError::WrongThread)
            );
            assert_eq!(
                client.create_dir_all("@save/sub"),
                Err(VfsError::WrongThread)
            );
            assert_eq!(client.remove_file("@save/data"), Err(VfsError::WrongThread));
            assert_eq!(
                client.remove_dir_all("@save/sub"),
                Err(VfsError::WrongThread)
            );
        });
    });
    assert_eq!(state.callback_count.load(Ordering::Relaxed), 0);
    assert_eq!(state.opens.load(Ordering::Relaxed), 0);
    assert_eq!(state.closes.load(Ordering::Relaxed), 0);
    // The same owner capability still works, not invalidated by a refusal.
    assert_eq!(client.read_all("fixture").unwrap(), b"0123456789");
    assert_eq!(state.opens.load(Ordering::Relaxed), 1);
    assert_eq!(state.closes.load(Ordering::Relaxed), 1);
}

#[test]
fn bad_abi_and_invalid_paths_fail_before_any_provider_call() {
    let state = Fixture::default();
    let api = table(&state);
    #[repr(C)]
    struct Prefix {
        abi_version: u32,
        struct_size: u32,
    }
    let short = Prefix {
        abi_version: 1,
        struct_size: 8,
    };
    assert!(matches!(
        unsafe { UrgalVfsClient::from_raw(core::ptr::from_ref(&short).cast()) },
        Err(VfsError::InvalidAbi)
    ));
    assert!(matches!(
        unsafe { UrgalVfsClient::from_raw(core::ptr::null()) },
        Err(VfsError::InvalidAbi)
    ));
    let mut missing = api;
    missing.file_close = None;
    assert!(matches!(
        unsafe { UrgalVfsClient::from_raw(&missing) },
        Err(VfsError::InvalidAbi)
    ));
    let mut wrong = api;
    wrong.abi_version = 2;
    assert!(!validate_vfs_v1(&wrong));
    let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&api) }.unwrap());
    for path in [
        "../fixture",
        "x/../fixture",
        "/fixture",
        "C:/fixture",
        "a:b",
        "x\0y",
        "",
    ] {
        assert!(matches!(client.open(path), Err(VfsError::InvalidPath(_))));
        assert!(matches!(
            client.write_all(path, b"x"),
            Err(VfsError::InvalidPath(_))
        ));
    }
    assert_eq!(state.callback_count.load(Ordering::Relaxed), 0);
    assert_eq!(
        sanitize_rel_path("./a\\b", false).unwrap().as_bytes(),
        b"a/b"
    );
    assert!(is_save_relative("@save/data"));
    assert!(!is_save_relative("@save-other/data"));
}

#[cfg(any(unix, windows))]
mod native_owned {
    use super::*;
    use std::fs::{self, File};
    use std::path::PathBuf;

    struct NativeFixture {
        path: PathBuf,
        calls: AtomicUsize,
    }

    impl NativeFixture {
        fn new() -> Self {
            static SEQUENCE: AtomicUsize = AtomicUsize::new(0);
            let path = std::env::temp_dir().join(format!(
                "urgal-owned-read-{}-{}",
                std::process::id(),
                SEQUENCE.fetch_add(1, Ordering::Relaxed)
            ));
            // A generated open-new fixture, never a real resource file.
            let mut file = fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&path)
                .unwrap();
            use std::io::Write;
            file.write_all(b"0123456789").unwrap();
            Self {
                path,
                calls: AtomicUsize::new(0),
            }
        }
    }

    impl Drop for NativeFixture {
        fn drop(&mut self) {
            fs::remove_file(&self.path).unwrap();
        }
    }

    unsafe extern "C" fn native_open(
        ctx: *mut c_void,
        rel: *const c_char,
        out: *mut UrgalVfsOwnedReadV1,
    ) -> i32 {
        let fixture = unsafe { &*ctx.cast::<NativeFixture>() };
        fixture.calls.fetch_add(1, Ordering::Relaxed);
        let rel = unsafe { CStr::from_ptr(rel) }.to_bytes();
        if rel == b"virtual" {
            return URGAL_VFS_OWNED_READ_UNSUPPORTED;
        }
        if rel != b"fixture" && rel != b"wrong-size" {
            return -2;
        }
        let Ok(file) = File::open(&fixture.path) else {
            return -5;
        };
        #[cfg(unix)]
        let (handle_kind, native_handle) = {
            use std::os::fd::IntoRawFd;
            (
                URGAL_VFS_NATIVE_HANDLE_POSIX_FD,
                file.into_raw_fd() as usize,
            )
        };
        #[cfg(windows)]
        let (handle_kind, native_handle) = {
            use std::os::windows::io::IntoRawHandle;
            (
                URGAL_VFS_NATIVE_HANDLE_WIN32,
                file.into_raw_handle() as usize,
            )
        };
        unsafe {
            out.write(UrgalVfsOwnedReadV1 {
                struct_size: core::mem::size_of::<UrgalVfsOwnedReadV1>() as u32,
                handle_kind,
                size_bytes: if rel == b"wrong-size" { 11 } else { 10 },
                native_handle,
            })
        };
        0
    }

    // This VFS table advertises a valid old prefix and only exercises its new
    // descriptor callback. Prefix callbacks are unused and must not be invoked.
    fn extended(ordinary: &Fixture, native: &NativeFixture) -> UrgalVfsOwnedReadApiV1 {
        let mut base = table(ordinary);
        base.struct_size = core::mem::size_of::<UrgalVfsOwnedReadApiV1>() as u32;
        base.ctx = core::ptr::from_ref(native).cast_mut().cast();
        // Replace all mandatory callbacks: the context is NativeFixture,
        // never the unrelated ordinary Fixture used by other unit tests.
        base.stat = Some(refuse_stat);
        base.read_dir = Some(refuse_dir);
        base.open_read = Some(refuse_open);
        base.file_read = Some(refuse_read);
        base.file_seek = Some(refuse_seek);
        base.file_close = Some(refuse_close);
        base.write_all = None;
        base.create_dir_all = None;
        base.remove_file = None;
        base.remove_dir_all = None;
        UrgalVfsOwnedReadApiV1 {
            base,
            owned_read_version: URGAL_VFS_OWNED_READ_VERSION_1,
            owned_read_reserved: 0,
            open_owned_read: Some(native_open),
        }
    }

    unsafe extern "C" fn refuse_stat(
        _: *mut c_void,
        _: *const c_char,
        _: *mut UrgalVfsStat,
    ) -> i32 {
        -13
    }
    unsafe extern "C" fn refuse_dir(
        _: *mut c_void,
        _: *const c_char,
        _: Option<UrgalVfsDirEntryCb>,
        _: *mut c_void,
    ) -> i32 {
        -13
    }
    unsafe extern "C" fn refuse_open(
        _: *mut c_void,
        _: *const c_char,
        _: *mut UrgalVfsFileHandle,
    ) -> i32 {
        -13
    }
    unsafe extern "C" fn refuse_read(
        _: *mut c_void,
        _: UrgalVfsFileHandle,
        _: *mut u8,
        _: usize,
    ) -> i64 {
        -13
    }
    unsafe extern "C" fn refuse_seek(_: *mut c_void, _: UrgalVfsFileHandle, _: i64, _: u32) -> i64 {
        -13
    }
    unsafe extern "C" fn refuse_close(_: *mut c_void, _: UrgalVfsFileHandle) {}

    #[test]
    fn native_descriptor_outlives_owner_and_reads_on_worker() {
        fn require_send<T: Send>(_: &T) {}
        let fixture = NativeFixture::new();
        let ordinary = Fixture::default();
        let mut stream = {
            let table = extended(&ordinary, &fixture);
            let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&table.base) }.unwrap());
            std::thread::scope(|scope| {
                scope.spawn(|| {
                    assert!(matches!(
                        client.open_owned_read("fixture"),
                        Err(VfsError::WrongThread)
                    ))
                });
            });
            assert_eq!(fixture.calls.load(Ordering::Relaxed), 0);
            assert!(matches!(
                client.open_owned_read("@save/data"),
                Err(VfsError::Io(-13))
            ));
            assert!(matches!(
                client.open_owned_read("virtual"),
                Err(VfsError::Unsupported)
            ));
            assert!(matches!(
                client.open_owned_read("wrong-size"),
                Err(VfsError::Io(-5))
            ));
            let valid = client.open_owned_read("fixture").unwrap();
            // No retained callback table is needed once a native file transfers.
            require_send(&valid);
            valid
        };
        assert_eq!(fixture.calls.load(Ordering::Relaxed), 3);
        std::thread::spawn(move || {
            assert_eq!(stream.len(), 10);
            assert!(!stream.is_empty());
            let mut bytes = [0; 3];
            stream.read_exact(&mut bytes).unwrap();
            assert_eq!(&bytes, b"012");
            assert_eq!(stream.seek(SeekFrom::End(-3)).unwrap(), 7);
            assert!(stream.seek(SeekFrom::Start(11)).is_err());
            stream.read_exact(&mut bytes).unwrap();
            assert_eq!(&bytes, b"789");
            assert_eq!(stream.read(&mut bytes).unwrap(), 0);
            assert!(stream.seek(SeekFrom::Current(-11)).is_err());
            stream.seek(SeekFrom::Start(0)).unwrap();
            let mut all = Vec::new();
            stream.read_to_end(&mut all).unwrap();
            assert_eq!(all, b"0123456789");
            // Standard File closes here on the foreign worker, without VFS.
        })
        .join()
        .unwrap();
        assert_eq!(fixture.calls.load(Ordering::Relaxed), 3);
    }

    #[test]
    fn old_short_unknown_and_reserved_extension_tables_do_not_offer_owned_reads() {
        let ordinary = Fixture::default();
        let old = table(&ordinary);
        let client = unsafe { UrgalVfsClient::from_raw(&old) }.unwrap();
        assert!(matches!(
            client.open_owned_read("fixture"),
            Err(VfsError::Unsupported)
        ));
        let native = NativeFixture::new();
        let mut api = extended(&ordinary, &native);
        api.base.struct_size = core::mem::size_of::<UrgalVfsOwnedReadApiV1>() as u32 - 1;
        let short = unsafe { UrgalVfsClient::from_raw(&api.base) }.unwrap();
        assert!(matches!(
            short.open_owned_read("fixture"),
            Err(VfsError::Unsupported)
        ));
        api.base.struct_size += 1;
        api.owned_read_version = 2;
        let unknown = unsafe { UrgalVfsClient::from_raw(&api.base) }.unwrap();
        assert!(matches!(
            unknown.open_owned_read("fixture"),
            Err(VfsError::Unsupported)
        ));
        api.owned_read_version = URGAL_VFS_OWNED_READ_VERSION_1;
        api.owned_read_reserved = 1;
        let reserved = unsafe { UrgalVfsClient::from_raw(&api.base) }.unwrap();
        assert!(matches!(
            reserved.open_owned_read("fixture"),
            Err(VfsError::Unsupported)
        ));
        assert_eq!(native.calls.load(Ordering::Relaxed), 0);
    }
}

#[derive(Default)]
struct WriterFixture {
    active: AtomicUsize,
    acquired: AtomicUsize,
    released: AtomicUsize,
}

unsafe extern "C" fn acquire_writer(ctx: *mut c_void, out: *mut u64) -> i32 {
    let state = unsafe { &*ctx.cast::<WriterFixture>() };
    let sequence = state.acquired.fetch_add(1, Ordering::Relaxed) + 1;
    if state
        .active
        .compare_exchange(0, sequence, Ordering::Relaxed, Ordering::Relaxed)
        .is_err()
    {
        return URGAL_VFS_SAVE_WRITER_BUSY;
    }
    unsafe { out.write(sequence as u64) };
    0
}

unsafe extern "C" fn release_writer(ctx: *mut c_void, token: u64) -> i32 {
    let state = unsafe { &*ctx.cast::<WriterFixture>() };
    if state
        .active
        .compare_exchange(token as usize, 0, Ordering::Relaxed, Ordering::Relaxed)
        .is_err()
    {
        return -22;
    }
    state.released.fetch_add(1, Ordering::Relaxed);
    0
}

#[test]
fn save_writer_owner_prefix_and_raii_release() {
    let ordinary = Fixture::default();
    let fixture = WriterFixture::default();
    let old = table(&ordinary);
    let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&old) }.unwrap());
    assert!(matches!(
        client.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    let mut api = UrgalVfsSaveWriterApiV1 {
        owned_read: UrgalVfsOwnedReadApiV1 {
            base: old,
            owned_read_version: URGAL_VFS_OWNED_READ_VERSION_1,
            owned_read_reserved: 0,
            open_owned_read: None,
        },
        save_writer_version: URGAL_VFS_SAVE_WRITER_VERSION_1,
        save_writer_reserved: 0,
        acquire_save_writer: Some(acquire_writer),
        release_save_writer: Some(release_writer),
    };
    api.owned_read.base.ctx = core::ptr::from_ref(&fixture).cast_mut().cast();
    api.owned_read.base.struct_size = core::mem::size_of::<UrgalVfsOwnedReadApiV1>() as u32;
    let old = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    assert!(matches!(
        old.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    api.owned_read.base.struct_size = core::mem::size_of::<UrgalVfsSaveWriterApiV1>() as u32 - 1;
    let short = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    assert!(matches!(
        short.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    api.owned_read.base.struct_size += 1;
    api.save_writer_reserved = 1;
    let reserved = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    assert!(matches!(
        reserved.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    api.save_writer_reserved = 0;
    api.save_writer_version = 2;
    let unknown = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    assert!(matches!(
        unknown.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    api.save_writer_version = URGAL_VFS_SAVE_WRITER_VERSION_1;
    api.release_save_writer = None;
    let half = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    assert!(matches!(
        half.acquire_save_writer(),
        Err(VfsError::Unsupported)
    ));
    api.release_save_writer = Some(release_writer);
    let client = Arc::new(unsafe { UrgalVfsClient::from_raw(&api.owned_read.base) }.unwrap());
    std::thread::scope(|scope| {
        scope.spawn(|| {
            assert!(matches!(
                client.acquire_save_writer(),
                Err(VfsError::WrongThread)
            ))
        });
    });
    assert_eq!(fixture.acquired.load(Ordering::Relaxed), 0);
    {
        let _lease = client.acquire_save_writer().unwrap();
        assert_eq!(fixture.active.load(Ordering::Relaxed), 1);
        assert!(matches!(
            client.acquire_save_writer(),
            Err(VfsError::Io(URGAL_VFS_SAVE_WRITER_BUSY))
        ));
    }
    assert_eq!(fixture.active.load(Ordering::Relaxed), 0);
    assert_eq!(fixture.released.load(Ordering::Relaxed), 1);
    drop(client.acquire_save_writer().unwrap());
    assert_eq!(fixture.released.load(Ordering::Relaxed), 2);
}
