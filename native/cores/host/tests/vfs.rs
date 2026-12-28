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
