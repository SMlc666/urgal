// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! `urgal_siglus_core`: Standalone MPL-2.0 headless Rust `cdylib` dynamic engine core
//! for Urgal (Siglus / RealLive / AVG32 / UK2).
//!
//! All `extern "C"` entrypoints are wrapped in `std::panic::catch_unwind` so a Rust
//! panic never unwinds across the C ABI boundary.

#![deny(unsafe_op_in_unsafe_fn)]

pub mod abi;
pub mod audio_pull;
pub mod engine_host;
pub mod fixture;
pub mod render_backend;
pub mod synthetic_psb;
pub mod vfs_bridge;

use core::ffi::c_char;
use core::mem::size_of;
use std::panic::{AssertUnwindSafe, catch_unwind};

use crate::abi::{
    URGAL_CORE_ABI_VERSION_1, URGAL_CORE_ERR_ABI_MISMATCH, URGAL_CORE_ERR_INTERNAL,
    URGAL_CORE_ERR_INVALID_ARG, URGAL_CORE_OK, URGAL_ENGINE_SIGLUS, URGAL_RENDER_MODE_KNOWN_MASK,
    UrgalCoreApiV1, UrgalCoreInstance, UrgalCreateDescV1, UrgalFramebufferViewV1,
    UrgalRenderIrViewV1, UrgalStepResultV1, UrgalTextureViewV1,
};
use crate::engine_host::{EngineHost, InputEvent};

const CORE_NAME_CSTR: &[u8] = b"urgal_siglus_core\0";
const CORE_VERSION_CSTR: &[u8] = b"0.1.0\0";
const EMPTY_ERROR_CSTR: &[u8] = b"\0";

static SIGLUS_CORE_API_V1: UrgalCoreApiV1 = UrgalCoreApiV1 {
    abi_version: URGAL_CORE_ABI_VERSION_1,
    struct_size: size_of::<UrgalCoreApiV1>() as u32,
    engine_kind: URGAL_ENGINE_SIGLUS,
    supported_render_modes: URGAL_RENDER_MODE_KNOWN_MASK,
    core_name_utf8: CORE_NAME_CSTR.as_ptr().cast::<c_char>(),
    core_version_utf8: CORE_VERSION_CSTR.as_ptr().cast::<c_char>(),
    create: Some(siglus_create),
    destroy: Some(siglus_destroy),
    step: Some(siglus_step),
    acquire_framebuffer: Some(siglus_acquire_framebuffer),
    release_framebuffer: Some(siglus_release_framebuffer),
    acquire_render_ir: Some(siglus_acquire_render_ir),
    release_render_ir: Some(siglus_release_render_ir),
    acquire_texture: Some(siglus_acquire_texture),
    audio_pull_f32: Some(siglus_audio_pull_f32),
    on_pointer: Some(siglus_on_pointer),
    on_key: Some(siglus_on_key),
    on_resize: Some(siglus_on_resize),
    last_error: Some(siglus_last_error),
};

pub fn core_api_v1() -> &'static UrgalCoreApiV1 {
    &SIGLUS_CORE_API_V1
}

unsafe fn cast_instance<'a>(instance: *mut UrgalCoreInstance) -> Option<&'a EngineHost> {
    if instance.is_null() {
        return None;
    }
    // SAFETY: Caller guarantees `instance` came from `siglus_create` and is valid for shared read.
    Some(unsafe { &*(instance.cast::<EngineHost>()) })
}

unsafe fn cast_instance_mut<'a>(instance: *mut UrgalCoreInstance) -> Option<&'a mut EngineHost> {
    if instance.is_null() {
        return None;
    }
    // SAFETY: Caller guarantees `instance` came from `siglus_create` with exclusive access.
    Some(unsafe { &mut *(instance.cast::<EngineHost>()) })
}

unsafe extern "C" fn siglus_create(
    desc: *const UrgalCreateDescV1,
    out_instance: *mut *mut UrgalCoreInstance,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if desc.is_null() || out_instance.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `desc` was checked non-null; read only the leading `struct_size` field first.
        let struct_size = unsafe { core::ptr::addr_of!((*desc).struct_size).read() };
        if (struct_size as usize) < size_of::<UrgalCreateDescV1>() {
            return URGAL_CORE_ERR_ABI_MISMATCH;
        }
        // SAFETY: `struct_size` covers the full `UrgalCreateDescV1`.
        let desc_ref = unsafe { &*desc };
        // SAFETY: Host guarantees callback tables outlive the returned instance.
        match unsafe { EngineHost::create(desc_ref) } {
            Ok(host) => {
                let boxed = Box::new(host);
                // SAFETY: `out_instance` was checked non-null.
                unsafe {
                    *out_instance = Box::into_raw(boxed).cast::<UrgalCoreInstance>();
                }
                URGAL_CORE_OK
            }
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_destroy(instance: *mut UrgalCoreInstance) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if instance.is_null() {
            return;
        }
        // SAFETY: `instance` was allocated by `Box::into_raw` in `siglus_create`.
        let mut boxed = unsafe { Box::from_raw(instance.cast::<EngineHost>()) };
        boxed.shutdown();
    }));
}

unsafe extern "C" fn siglus_step(
    instance: *mut UrgalCoreInstance,
    dt_us: u64,
    out_result: *mut UrgalStepResultV1,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_result.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `out_result` was checked non-null; read leading `struct_size` first.
        let struct_size = unsafe { core::ptr::addr_of!((*out_result).struct_size).read() };
        if (struct_size as usize) < size_of::<UrgalStepResultV1>() {
            return URGAL_CORE_ERR_ABI_MISMATCH;
        }
        // SAFETY: `struct_size` covers the full `UrgalStepResultV1`.
        let out_ref = unsafe { &mut *out_result };
        // SAFETY: `instance` is owned by the host until `siglus_destroy`.
        let Some(host) = (unsafe { cast_instance_mut(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        match host.step(dt_us) {
            Ok(res) => {
                *out_ref = res;
                URGAL_CORE_OK
            }
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_acquire_framebuffer(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalFramebufferViewV1,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_view.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        // SAFETY: `out_view` was checked non-null.
        let out_ref = unsafe { &mut *out_view };
        match host.fill_framebuffer_view(out_ref) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_release_framebuffer(
    _instance: *mut UrgalCoreInstance,
    _view: *const UrgalFramebufferViewV1,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {}));
}

unsafe extern "C" fn siglus_acquire_render_ir(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalRenderIrViewV1,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_view.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        // SAFETY: `out_view` was checked non-null.
        let out_ref = unsafe { &mut *out_view };
        match host.fill_render_ir_view(out_ref) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_release_render_ir(
    _instance: *mut UrgalCoreInstance,
    _view: *const UrgalRenderIrViewV1,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {}));
}

unsafe extern "C" fn siglus_acquire_texture(
    instance: *mut UrgalCoreInstance,
    texture_id: u32,
    out_view: *mut UrgalTextureViewV1,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_view.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        // SAFETY: `out_view` was checked non-null.
        let out_ref = unsafe { &mut *out_view };
        match host.fill_texture_view(texture_id, out_ref) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_audio_pull_f32(
    instance: *mut UrgalCoreInstance,
    out_interleaved_pcm: *mut f32,
    frame_count: u32,
    channels: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_interleaved_pcm.is_null() || channels == 0 {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        if frame_count == 0 {
            return 0;
        }
        let Some(total_samples) = (frame_count as usize).checked_mul(channels as usize) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        if i32::try_from(frame_count).is_err() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        // SAFETY: Caller guarantees `out_interleaved_pcm` has capacity `frame_count * channels`.
        let slice = unsafe { core::slice::from_raw_parts_mut(out_interleaved_pcm, total_samples) };
        match host.audio_pull_f32(slice, frame_count, channels) {
            Ok(written) => written,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_on_pointer(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    x: f32,
    y: f32,
    button: u32,
    wheel_delta_x: f32,
    wheel_delta_y: f32,
    modifiers: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance_mut(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        match host.push_input(InputEvent::Pointer {
            kind,
            x,
            y,
            button,
            wheel_delta_x,
            wheel_delta_y,
            modifiers,
        }) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_on_key(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    keycode: u32,
    scancode: u32,
    unicode_cp: u32,
    modifiers: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance_mut(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        match host.push_input(InputEvent::Key {
            kind,
            keycode,
            scancode,
            unicode_cp,
            modifiers,
        }) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_on_resize(
    instance: *mut UrgalCoreInstance,
    width: u32,
    height: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `instance` is valid for the duration of the call.
        let Some(host) = (unsafe { cast_instance_mut(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        match host.push_input(InputEvent::Resize { width, height }) {
            Ok(()) => URGAL_CORE_OK,
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_last_error(instance: *mut UrgalCoreInstance) -> *const c_char {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `instance` is valid for the duration of the call (or null).
        let Some(host) = (unsafe { cast_instance(instance) }) else {
            return EMPTY_ERROR_CSTR.as_ptr().cast::<c_char>();
        };
        host.last_error_ptr()
    }))
    .unwrap_or(EMPTY_ERROR_CSTR.as_ptr().cast::<c_char>())
}

#[cfg(test)]
mod tests {
    use core::ffi::{CStr, c_char, c_void};
    use core::mem::size_of;
    use std::collections::BTreeMap;
    use std::ffi::CString;
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    use engine_detect::EngineKind;
    use siglus_scene_vm::image_manager::ImageManager;
    use siglus_scene_vm::layer::{
        RenderFrame, RenderSprite, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode, WipeRenderPlan,
    };

    use crate::abi::{
        URGAL_CORE_ABI_VERSION_1, URGAL_CORE_ERR_INVALID_ARG, URGAL_CORE_ERR_UNSUPPORTED,
        URGAL_CORE_OK, URGAL_ENGINE_SIGLUS, URGAL_NLS_SHIFT_JIS, URGAL_PIXEL_FORMAT_RGBA8888,
        URGAL_RENDER_MODE_HYBRID, URGAL_STEP_FLAG_FRAME_DIRTY, URGAL_STEP_FLAG_IR_DIRTY,
        URGAL_VFS_ABI_VERSION_1, URGAL_VFS_FLAG_READONLY, URGAL_VFS_KIND_FILE, UrgalCoreInstance,
        UrgalCreateDescV1, UrgalFramebufferViewV1, UrgalRenderIrViewV1, UrgalStepResultV1,
        UrgalVfsAllocCb, UrgalVfsDirEntryCb, UrgalVfsFileHandle, UrgalVfsStat, UrgalVfsV1,
        urgal_core_get_api, validate_core_api_v1, validate_vfs_v1,
    };
    use crate::audio_pull::AudioPullBackend;
    use crate::engine_host::EngineHost;
    use crate::fixture::{
        write_avg32_fixture, write_siglus_fixture, write_synthetic_reallive_fixture,
        write_uk2_fixture,
    };
    use crate::render_backend::{translate_flat_rgba_frame, translate_siglus_render_frame};
    use crate::vfs_bridge::{UrgalVfsClient, VfsError, VfsKind};

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(tag: &str) -> Self {
            static COUNTER: AtomicU64 = AtomicU64::new(0);
            let dir = std::env::temp_dir().join(format!(
                "urgal-siglus-test-{tag}-{}-{}",
                std::process::id(),
                COUNTER.fetch_add(1, Ordering::Relaxed)
            ));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).expect("create temp test dir");
            Self(dir)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    struct MockVfsStore {
        files: BTreeMap<String, Vec<u8>>,
        archives: BTreeMap<(String, String), Vec<u8>>,
        open_handles: usize,
    }

    struct MockHandleState {
        data: Vec<u8>,
        pos: usize,
    }

    unsafe extern "C" fn mock_stat(
        ctx: *mut c_void,
        path_utf8: *const c_char,
        out_stat: *mut UrgalVfsStat,
    ) -> i32 {
        // SAFETY: Test fixture pointers are valid.
        let store = unsafe { &*(ctx.cast::<MockVfsStore>()) };
        // SAFETY: Test path is NUL-terminated UTF-8.
        let path = unsafe { CStr::from_ptr(path_utf8) }.to_string_lossy();
        if let Some(bytes) = store.files.get(path.as_ref()) {
            // SAFETY: `out_stat` is valid.
            unsafe {
                *out_stat = UrgalVfsStat {
                    kind: URGAL_VFS_KIND_FILE,
                    flags: URGAL_VFS_FLAG_READONLY,
                    size_bytes: bytes.len() as u64,
                    mtime_unix_ms: 0,
                };
            }
            return 0;
        }
        -2
    }

    unsafe extern "C" fn mock_read_dir(
        ctx: *mut c_void,
        _path_utf8: *const c_char,
        cb: Option<UrgalVfsDirEntryCb>,
        cb_user_data: *mut c_void,
    ) -> i32 {
        let Some(callback) = cb else {
            return -22;
        };
        // SAFETY: Test fixture pointer is valid.
        let store = unsafe { &*(ctx.cast::<MockVfsStore>()) };
        for name in store.files.keys() {
            // SAFETY: Test callback is valid.
            let stop = unsafe {
                callback(
                    cb_user_data,
                    name.as_ptr().cast::<c_char>(),
                    name.len() as u32,
                    URGAL_VFS_KIND_FILE,
                )
            };
            if stop != 0 {
                break;
            }
        }
        0
    }

    unsafe extern "C" fn mock_open_read(
        ctx: *mut c_void,
        path_utf8: *const c_char,
        out_handle: *mut UrgalVfsFileHandle,
    ) -> i32 {
        // SAFETY: Test fixture pointer is valid.
        let store = unsafe { &mut *(ctx.cast::<MockVfsStore>()) };
        // SAFETY: Test path is NUL-terminated.
        let path = unsafe { CStr::from_ptr(path_utf8) }.to_string_lossy();
        let Some(bytes) = store.files.get(path.as_ref()) else {
            return -2;
        };
        let state = Box::new(MockHandleState {
            data: bytes.clone(),
            pos: 0,
        });
        store.open_handles += 1;
        // SAFETY: `out_handle` is valid.
        unsafe {
            *out_handle = UrgalVfsFileHandle {
                opaque: Box::into_raw(state).cast::<c_void>(),
            };
        }
        0
    }

    unsafe extern "C" fn mock_file_read(
        _ctx: *mut c_void,
        handle: UrgalVfsFileHandle,
        dst: *mut u8,
        len: usize,
    ) -> i64 {
        // SAFETY: `handle.opaque` was created in `mock_open_read`.
        let state = unsafe { &mut *(handle.opaque.cast::<MockHandleState>()) };
        let remain = state.data.len().saturating_sub(state.pos);
        let to_copy = remain.min(len);
        if to_copy > 0 {
            // SAFETY: `dst` has at least `len` writable bytes.
            unsafe {
                core::ptr::copy_nonoverlapping(state.data.as_ptr().add(state.pos), dst, to_copy);
            }
            state.pos += to_copy;
        }
        to_copy as i64
    }

    unsafe extern "C" fn mock_file_seek(
        _ctx: *mut c_void,
        handle: UrgalVfsFileHandle,
        offset: i64,
        _origin: u32,
    ) -> i64 {
        // SAFETY: `handle.opaque` was created in `mock_open_read`.
        let state = unsafe { &mut *(handle.opaque.cast::<MockHandleState>()) };
        let new_pos = usize::try_from(offset).unwrap_or(0).min(state.data.len());
        state.pos = new_pos;
        new_pos as i64
    }

    unsafe extern "C" fn mock_file_close(ctx: *mut c_void, handle: UrgalVfsFileHandle) {
        // SAFETY: Test fixture pointer is valid.
        let store = unsafe { &mut *(ctx.cast::<MockVfsStore>()) };
        if !handle.opaque.is_null() {
            // SAFETY: `handle.opaque` was created by `Box::into_raw`.
            let _ = unsafe { Box::from_raw(handle.opaque.cast::<MockHandleState>()) };
            store.open_handles = store.open_handles.saturating_sub(1);
        }
    }

    unsafe extern "C" fn mock_read_archive_entry(
        ctx: *mut c_void,
        archive_id_utf8: *const c_char,
        inner_path_utf8: *const c_char,
        alloc_cb: Option<UrgalVfsAllocCb>,
        cb_user_data: *mut c_void,
    ) -> i32 {
        let Some(alloc) = alloc_cb else {
            return -22;
        };
        // SAFETY: Test pointers are valid.
        let store = unsafe { &*(ctx.cast::<MockVfsStore>()) };
        // SAFETY: Test strings are NUL-terminated.
        let archive = unsafe { CStr::from_ptr(archive_id_utf8) }
            .to_string_lossy()
            .into_owned();
        // SAFETY: Test strings are NUL-terminated.
        let inner = unsafe { CStr::from_ptr(inner_path_utf8) }
            .to_string_lossy()
            .into_owned();
        let Some(bytes) = store.archives.get(&(archive, inner)) else {
            return -2;
        };
        let mut out_ptr: *mut u8 = core::ptr::null_mut();
        // SAFETY: `alloc` is valid.
        let rc = unsafe { alloc(cb_user_data, bytes.len(), &mut out_ptr) };
        if rc != 0 {
            return rc;
        }
        if !bytes.is_empty() && !out_ptr.is_null() {
            // SAFETY: `out_ptr` has `bytes.len()` writable bytes.
            unsafe {
                core::ptr::copy_nonoverlapping(bytes.as_ptr(), out_ptr, bytes.len());
            }
        }
        0
    }

    fn make_mock_vfs(store: &mut MockVfsStore) -> UrgalVfsV1 {
        UrgalVfsV1 {
            abi_version: URGAL_VFS_ABI_VERSION_1,
            struct_size: size_of::<UrgalVfsV1>() as u32,
            ctx: (store as *mut MockVfsStore).cast::<c_void>(),
            stat: Some(mock_stat),
            read_dir: Some(mock_read_dir),
            open_read: Some(mock_open_read),
            file_read: Some(mock_file_read),
            file_seek: Some(mock_file_seek),
            file_close: Some(mock_file_close),
            read_all: None,
            read_archive_entry: Some(mock_read_archive_entry),
            write_all: None,
            create_dir_all: None,
            remove_file: None,
            remove_dir_all: None,
            canonicalize: None,
        }
    }

    fn make_create_desc(game_root: *const c_char) -> UrgalCreateDescV1 {
        UrgalCreateDescV1 {
            struct_size: size_of::<UrgalCreateDescV1>() as u32,
            engine_kind: URGAL_ENGINE_SIGLUS,
            nls: URGAL_NLS_SHIFT_JIS,
            render_mode: URGAL_RENDER_MODE_HYBRID,
            viewport_width: 320,
            viewport_height: 240,
            audio_sample_rate: 48_000,
            audio_channels: 2,
            game_root_utf8: game_root,
            save_root_utf8: core::ptr::null(),
            vfs: core::ptr::null(),
            host_callbacks: core::ptr::null(),
        }
    }

    #[test]
    fn abi_export_and_validation() {
        // SAFETY: FFI query function is safe for any u32 version argument.
        let api_ptr = unsafe { urgal_core_get_api(URGAL_CORE_ABI_VERSION_1) };
        assert!(!api_ptr.is_null());
        // SAFETY: Returned static table pointer is valid.
        let api = unsafe { &*api_ptr };
        assert!(validate_core_api_v1(api));
        assert_eq!(api.engine_kind, URGAL_ENGINE_SIGLUS);

        // SAFETY: Unsupported ABI version must return null.
        assert!(unsafe { urgal_core_get_api(999) }.is_null());
    }

    #[test]
    fn vfs_bridge_security_and_raii() {
        let mut store = MockVfsStore {
            files: BTreeMap::from([("Scene.pck".to_string(), b"SIGLUS_PCK".to_vec())]),
            archives: BTreeMap::from([(
                ("Scene.pck".to_string(), "boot.ss".to_string()),
                b"SCENE_DATA".to_vec(),
            )]),
            open_handles: 0,
        };
        let vfs_table = make_mock_vfs(&mut store);
        assert!(validate_vfs_v1(&vfs_table));

        // SAFETY: `vfs_table` and `store` outlive `client`.
        let client = unsafe { UrgalVfsClient::from_raw(&vfs_table) }.expect("valid VFS");
        assert!(client.exists("Scene.pck"));
        assert!(!client.exists("missing.dat"));

        let data = client.read_all("Scene.pck").expect("streaming read_all");
        assert_eq!(data, b"SIGLUS_PCK");

        let entries = client.list_dir("").expect("list_dir");
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].name, "Scene.pck");
        assert_eq!(entries[0].kind, VfsKind::File);

        assert!(client.archive_exists("Scene.pck", "boot.ss"));
        let entry = client
            .archive_read_all("Scene.pck", "boot.ss")
            .expect("archive_read_all");
        assert_eq!(entry, b"SCENE_DATA");

        assert!(matches!(
            client.read_all("../secret.txt"),
            Err(VfsError::InvalidPath(_))
        ));
        assert!(matches!(
            client.read_all("/etc/passwd"),
            Err(VfsError::InvalidPath(_))
        ));
        assert!(matches!(
            client.read_all("foo\0bar"),
            Err(VfsError::InvalidPath(_))
        ));

        let _ = client;
        assert_eq!(
            store.open_handles, 0,
            "RAII VfsFileGuard must close handles"
        );
    }

    #[test]
    fn audio_pull_isolated_and_safe() {
        let a = AudioPullBackend::new(48_000, 2);
        let b = AudioPullBackend::new(48_000, 2);
        a.trigger_tone(440.0, 0.5, 128);

        let mut buf_a = vec![0.0f32; 256];
        let mut buf_b = vec![0.0f32; 256];
        let frames_a = a.pull_interleaved_f32(&mut buf_a, 128, 2).expect("pull a");
        let frames_b = b.pull_interleaved_f32(&mut buf_b, 128, 2).expect("pull b");
        assert_eq!(frames_a, 128);
        assert_eq!(frames_b, 128);
        assert!(buf_a.iter().any(|&s| s.abs() > 0.01));
        assert!(buf_b.iter().all(|&s| s == 0.0));

        let mut tiny = [0.0f32; 4];
        assert_eq!(
            a.pull_interleaved_f32(&mut tiny, (i32::MAX as u32) + 1, 2),
            Err(URGAL_CORE_ERR_INVALID_ARG)
        );
    }

    #[test]
    fn render_backend_translates_real_siglus_frame_and_wipe() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let red_handle = images.solid_rgba((200, 40, 20, 255));
        let blue_handle = images.solid_rgba((20, 60, 220, 128));

        let sp_bg = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(red_handle),
            blend: SpriteBlend::Normal,
            ..Sprite::default()
        };
        let sp_fg = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            size_mode: SpriteSizeMode::Explicit {
                width: 8,
                height: 8,
            },
            x: 4,
            y: 4,
            image_id: Some(blue_handle),
            blend: SpriteBlend::Add,
            ..Sprite::default()
        };

        let frame = RenderFrame {
            sprites: vec![
                RenderSprite::with_sorter(None, None, 0, 0, sp_bg.clone()),
                RenderSprite::with_sorter(None, None, 1, 1, sp_fg),
            ],
            wipe: None,
        };

        let out = translate_siglus_render_frame(&frame, &images, 32, 24, 1)
            .expect("translate siglus frame");
        assert_eq!(out.command_count, 2);
        assert_eq!(out.framebuffer_rgba.len(), 32 * 24 * 4);
        assert_eq!(out.referenced_images.len(), 2);
        let json = std::str::from_utf8(&out.ir_json).expect("valid utf8 json");
        assert!(json.contains("\"schema_version\":1"));
        assert!(json.contains("\"logical_size\":[32,24]"));
        assert!(json.contains("\"blend\":\"Add\""));
        assert_eq!(out.framebuffer_rgba[0], 200);
        assert_eq!(out.framebuffer_rgba[1], 40);
        let idx_fg = (4 * 32 + 4) * 4;
        assert!(out.framebuffer_rgba[idx_fg + 2] > 20);

        let wipe_frame = RenderFrame {
            sprites: Vec::new(),
            wipe: Some(WipeRenderPlan {
                under: Vec::new(),
                current: vec![RenderSprite::with_sorter(None, None, 0, 0, sp_bg)],
                next: Vec::new(),
                over: Vec::new(),
                wipe_type: 0,
                option: Vec::new(),
                progress: 0.5,
                mask_image_id: None,
                random_seed: 7,
            }),
        };
        let wipe_out = translate_siglus_render_frame(&wipe_frame, &images, 16, 16, 2)
            .expect("translate wipe frame");
        let wipe_json = std::str::from_utf8(&wipe_out.ir_json).expect("valid utf8");
        assert!(wipe_json.contains("\"name\":\"wipe_composite\""));

        let mut bad_frame = frame;
        bad_frame.sprites[0].sprite.rotate = f32::NAN;
        assert!(translate_siglus_render_frame(&bad_frame, &images, 32, 24, 3).is_err());

        let flat_rgba = vec![128u8; 16 * 16 * 4];
        let (flat_ir, flat_cmds) =
            translate_flat_rgba_frame("avg32", 16, 16, &flat_rgba, 1).expect("flat ir");
        assert_eq!(flat_cmds, 1);
        assert!(
            std::str::from_utf8(&flat_ir)
                .unwrap()
                .contains("\"schema_version\":1")
        );
    }

    #[test]
    fn siglus_compiled_fixture_c_abi_lifecycle() {
        let dir = TempDir::new("siglus-compiled");
        write_siglus_fixture(&dir.0, 320, 240).expect("write compiled siglus fixture");
        let root_cstr = CString::new(dir.0.to_str().expect("utf8 path")).expect("cstr");
        let desc = make_create_desc(root_cstr.as_ptr());

        // SAFETY: `desc` has a valid NUL-terminated game root.
        let host = unsafe { EngineHost::create(&desc) }.expect("open real compiled siglus");
        assert_eq!(host.detected_engine(), EngineKind::Siglus);
        drop(host);

        // SAFETY: FFI table and pointers are valid within this test scope.
        unsafe {
            let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            let mut inst: *mut UrgalCoreInstance = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());

            for expected_frame in 1..=3u64 {
                let mut step_res = UrgalStepResultV1 {
                    struct_size: size_of::<UrgalStepResultV1>() as u32,
                    ..UrgalStepResultV1::default()
                };
                assert_eq!(
                    (api.step.unwrap())(inst, 16_000, &mut step_res),
                    URGAL_CORE_OK
                );
                assert_eq!(step_res.frame_index, expected_frame);
                assert_ne!(step_res.flags & URGAL_STEP_FLAG_FRAME_DIRTY, 0);
                assert_ne!(step_res.flags & URGAL_STEP_FLAG_IR_DIRTY, 0);
            }

            let mut fb_view = UrgalFramebufferViewV1 {
                struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
                width: 0,
                height: 0,
                stride_bytes: 0,
                pixel_format: 0,
                reserved: 0,
                generation: 0,
                pixels: core::ptr::null(),
                byte_len: 0,
            };
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fb_view),
                URGAL_CORE_OK
            );
            assert_eq!(fb_view.width, 320);
            assert_eq!(fb_view.height, 240);
            assert_eq!(fb_view.pixel_format, URGAL_PIXEL_FORMAT_RGBA8888);
            assert_eq!(fb_view.byte_len, 320 * 240 * 4);
            assert!(!fb_view.pixels.is_null());
            (api.release_framebuffer.unwrap())(inst, &fb_view);

            let mut ir_view = UrgalRenderIrViewV1 {
                struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
                ir_version: 0,
                command_count: 0,
                texture_count: 0,
                generation: 0,
                command_bytes: core::ptr::null(),
                command_byte_len: 0,
                textures: core::ptr::null(),
            };
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir_view),
                URGAL_CORE_OK
            );
            assert_eq!(ir_view.ir_version, 1);
            assert!(!ir_view.command_bytes.is_null());
            let ir_bytes =
                core::slice::from_raw_parts(ir_view.command_bytes, ir_view.command_byte_len);
            let ir_str = std::str::from_utf8(ir_bytes).expect("utf8 ir");
            assert!(ir_str.contains("\"schema_version\":1"));
            assert!(ir_str.contains("\"logical_size\":[320,240]"));
            assert!(ir_str.contains("\"passes\":["));
            (api.release_render_ir.unwrap())(inst, &ir_view);

            (api.destroy.unwrap())(inst);
        }
    }

    #[test]
    fn avg32_synthetic_fixture_c_abi_lifecycle() {
        let dir = TempDir::new("avg32-synthetic");
        write_avg32_fixture(&dir.0).expect("write avg32 fixture");
        let root_cstr = CString::new(dir.0.to_str().expect("utf8 path")).expect("cstr");
        let desc = make_create_desc(root_cstr.as_ptr());

        // SAFETY: `desc` has a valid NUL-terminated game root.
        let host = unsafe { EngineHost::create(&desc) }.expect("open real avg32 engine");
        assert_eq!(host.detected_engine(), EngineKind::Avg32);
        drop(host);

        // SAFETY: FFI table and pointers are valid within this test scope.
        unsafe {
            let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            let mut inst: *mut UrgalCoreInstance = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());

            let mut step_res = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..UrgalStepResultV1::default()
            };
            assert_eq!(
                (api.step.unwrap())(inst, 16_000, &mut step_res),
                URGAL_CORE_OK
            );
            assert_eq!(step_res.frame_index, 1);

            let mut fb_view = UrgalFramebufferViewV1 {
                struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
                width: 0,
                height: 0,
                stride_bytes: 0,
                pixel_format: 0,
                reserved: 0,
                generation: 0,
                pixels: core::ptr::null(),
                byte_len: 0,
            };
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fb_view),
                URGAL_CORE_OK
            );
            assert_eq!(fb_view.width, 640);
            assert_eq!(fb_view.height, 480);
            assert_eq!(fb_view.byte_len, 640 * 480 * 4);
            (api.release_framebuffer.unwrap())(inst, &fb_view);

            let mut ir_view = UrgalRenderIrViewV1 {
                struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
                ir_version: 0,
                command_count: 0,
                texture_count: 0,
                generation: 0,
                command_bytes: core::ptr::null(),
                command_byte_len: 0,
                textures: core::ptr::null(),
            };
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir_view),
                URGAL_CORE_OK
            );
            assert_eq!(ir_view.command_count, 1);
            let ir_bytes =
                core::slice::from_raw_parts(ir_view.command_bytes, ir_view.command_byte_len);
            let ir_str = std::str::from_utf8(ir_bytes).expect("utf8 ir");
            assert!(ir_str.contains("\"logical_size\":[640,480]"));
            (api.release_render_ir.unwrap())(inst, &ir_view);

            (api.destroy.unwrap())(inst);
        }
    }

    #[test]
    fn uk2_boots_and_empty_dirs_fail_closed() {
        let uk2_dir = TempDir::new("uk2-boot");
        write_uk2_fixture(&uk2_dir.0).expect("write uk2 fixture");
        let uk2_cstr = CString::new(uk2_dir.0.to_str().expect("utf8 path")).expect("cstr");
        let uk2_desc = make_create_desc(uk2_cstr.as_ptr());

        let empty_dir = TempDir::new("empty-fail-closed");
        let empty_cstr = CString::new(empty_dir.0.to_str().expect("utf8 path")).expect("cstr");
        let empty_desc = make_create_desc(empty_cstr.as_ptr());

        let null_desc = make_create_desc(core::ptr::null());

        // SAFETY: FFI table and pointers are valid within this test scope.
        unsafe {
            let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            let mut inst: *mut UrgalCoreInstance = core::ptr::null_mut();

            assert_eq!((api.create.unwrap())(&uk2_desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());
            let mut step = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..UrgalStepResultV1::default()
            };
            assert_eq!((api.step.unwrap())(inst, 16_667, &mut step), URGAL_CORE_OK);
            assert_eq!(step.frame_index, 1);
            let mut fb = UrgalFramebufferViewV1 {
                struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
                width: 0,
                height: 0,
                stride_bytes: 0,
                pixel_format: 0,
                reserved: 0,
                generation: 0,
                pixels: core::ptr::null(),
                byte_len: 0,
            };
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fb),
                URGAL_CORE_OK
            );
            assert_eq!(fb.width, 640);
            assert_eq!(fb.height, 400);
            (api.destroy.unwrap())(inst);
            inst = core::ptr::null_mut();

            assert_eq!(
                (api.create.unwrap())(&empty_desc, &mut inst),
                URGAL_CORE_ERR_UNSUPPORTED
            );
            assert!(inst.is_null());

            assert_eq!(
                (api.create.unwrap())(&null_desc, &mut inst),
                URGAL_CORE_ERR_INVALID_ARG
            );
            assert!(inst.is_null());
        }
    }

    #[test]
    fn saf_virtual_vfs_injects_into_upstream_game_fs_and_uk2() {
        // Pure in-memory Android SAF URI with ZERO files on local OS disk.
        let mut mes = Vec::with_capacity(24);
        mes.extend_from_slice(b"<< UK2 TEXT Ver1.00 >>\0");
        mes.push(0x00);
        let mut store = MockVfsStore {
            files: BTreeMap::new(),
            archives: BTreeMap::new(),
            open_handles: 0,
        };
        store.files.insert(
            "UK2.CFG".to_owned(),
            b"MIDI_EXT=MMD\nFM_EXT=MMM\nLIB=OFF\nSTART=start.mes1\n".to_vec(),
        );
        store.files.insert("START.MES".to_owned(), mes);
        let vfs_table = make_mock_vfs(&mut store);

        let saf_uri = CString::new(
            "content://com.android.externalstorage.documents/tree/primary%3AGames%2Fuk2_saf_demo",
        )
        .expect("cstr");
        let mut desc = make_create_desc(saf_uri.as_ptr());
        desc.vfs = &vfs_table as *const UrgalVfsV1;

        // SAFETY: `desc` and `vfs_table` remain valid for the duration of this test.
        unsafe {
            let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            let mut inst: *mut UrgalCoreInstance = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());
            let mut step = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..UrgalStepResultV1::default()
            };
            assert_eq!((api.step.unwrap())(inst, 16_667, &mut step), URGAL_CORE_OK);
            assert_eq!(step.frame_index, 1);
            (api.destroy.unwrap())(inst);
        }
    }

    #[test]
    fn reallive_synthetic_fixture_c_abi_lifecycle() {
        let dir = TempDir::new("reallive-lifecycle");
        write_synthetic_reallive_fixture(&dir.0).expect("write reallive fixture");
        let dir_cstr = CString::new(dir.0.to_str().expect("utf8 path")).expect("cstr");
        let desc = make_create_desc(dir_cstr.as_ptr());

        // SAFETY: `desc` has a valid NUL-terminated game root.
        let host = unsafe { EngineHost::create(&desc) }.expect("open real reallive engine");
        assert_eq!(host.detected_engine(), EngineKind::RealLive);
        drop(host);

        // SAFETY: FFI table and pointers are valid within this test scope.
        unsafe {
            let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            let mut inst: *mut UrgalCoreInstance = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());

            let mut step_res = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..UrgalStepResultV1::default()
            };
            assert_eq!(
                (api.step.unwrap())(inst, 16_000, &mut step_res),
                URGAL_CORE_OK
            );
            assert_eq!(step_res.frame_index, 1);

            let mut fb_view = UrgalFramebufferViewV1 {
                struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
                width: 0,
                height: 0,
                stride_bytes: 0,
                pixel_format: 0,
                reserved: 0,
                generation: 0,
                pixels: core::ptr::null(),
                byte_len: 0,
            };
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fb_view),
                URGAL_CORE_OK
            );
            assert_eq!(fb_view.width, 640);
            assert_eq!(fb_view.height, 480);
            assert_eq!(fb_view.byte_len, 640 * 480 * 4);
            (api.release_framebuffer.unwrap())(inst, &fb_view);

            let mut ir_view = UrgalRenderIrViewV1 {
                struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
                ir_version: 0,
                command_count: 0,
                texture_count: 0,
                generation: 0,
                command_bytes: core::ptr::null(),
                command_byte_len: 0,
                textures: core::ptr::null(),
            };
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir_view),
                URGAL_CORE_OK
            );
            let ir_bytes =
                core::slice::from_raw_parts(ir_view.command_bytes, ir_view.command_byte_len);
            let ir_str = core::str::from_utf8(ir_bytes).expect("valid utf8");
            assert!(ir_str.contains("\"schema_version\":1"));
            assert!(ir_str.contains("\"logical_size\":[640,480]"));
            (api.release_render_ir.unwrap())(inst, &ir_view);

            (api.destroy.unwrap())(inst);
        }
    }
}
