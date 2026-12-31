// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! `urgal_siglus_core`: Standalone MPL-2.0 headless Rust `cdylib` dynamic engine core
//! for Urgal (Siglus / RealLive / AVG32).
//!
//! All `extern "C"` entrypoints are wrapped in `std::panic::catch_unwind` so a Rust
//! panic never unwinds across the C ABI boundary.

#![deny(unsafe_op_in_unsafe_fn)]

pub mod abi;
mod cpu_emote;
pub mod engine_host;
#[cfg(any(test, feature = "test-fixtures"))]
pub mod fixture;
pub mod render_backend;
mod render_texture;
#[cfg(any(test, feature = "test-fixtures"))]
pub mod synthetic_psb;
pub mod vfs_bridge;

use core::ffi::c_char;
use core::mem::size_of;
use std::cell::RefCell;
use std::ffi::CString;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::MutexGuard;
use urgal_core_host::instance::{OwnerInstance, check_struct};
use urgal_core_host::render::TextureProvenanceMemo;

use siglus_scene_vm::audio::pull_backend::PullAudioOutput;

use crate::abi::{
    URGAL_CORE_ABI_VERSION_1, URGAL_CORE_ERR_INTERNAL, URGAL_CORE_ERR_INVALID_ARG,
    URGAL_CORE_ERR_NOT_FOUND, URGAL_CORE_INPUT_OBSERVATION_VERSION_1, URGAL_CORE_OK,
    URGAL_CORE_SELBTN_OBSERVATION_VERSION_1, URGAL_ENGINE_SIGLUS, URGAL_RENDER_MODE_KNOWN_MASK,
    UrgalCoreApiV1, UrgalCoreInputObservationApiV1, UrgalCoreInstance,
    UrgalCoreSelbtnObservationApiV1, UrgalCreateDescV1, UrgalFramebufferViewV1,
    UrgalInputObservationV1, UrgalRenderIrViewV1, UrgalSelbtnObservationV1, UrgalStepResultV1,
    UrgalTextureViewV1,
};
use crate::engine_host::{EngineHost, FramebufferLease, InputEvent, RenderIrLease};

const CORE_NAME_CSTR: &[u8] = b"urgal_siglus_core\0";
const CORE_VERSION_CSTR: &[u8] = b"0.1.0\0";
const EMPTY_ERROR_CSTR: &[u8] = b"\0";

static SIGLUS_CORE_API_V1: abi::UrgalCoreMwndObservationApiV1 =
    abi::UrgalCoreMwndObservationApiV1 {
        group: abi::UrgalCoreGroupObservationApiV1 {
            selbtn: UrgalCoreSelbtnObservationApiV1 {
                input: UrgalCoreInputObservationApiV1 {
                    base: UrgalCoreApiV1 {
                        abi_version: URGAL_CORE_ABI_VERSION_1,
                        struct_size: size_of::<abi::UrgalCoreMwndObservationApiV1>() as u32,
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
                    },
                    observation_version: URGAL_CORE_INPUT_OBSERVATION_VERSION_1,
                    observation_reserved: 0,
                    observe_input: Some(siglus_observe_input),
                },
                selbtn_version: URGAL_CORE_SELBTN_OBSERVATION_VERSION_1,
                selbtn_reserved: 0,
                observe_selbtn: Some(siglus_observe_selbtn),
            },
            group_version: abi::URGAL_CORE_GROUP_OBSERVATION_VERSION_1,
            group_reserved: 0,
            observe_group: Some(siglus_observe_group),
        },
        mwnd_version: abi::URGAL_CORE_MWND_OBSERVATION_VERSION_1,
        mwnd_reserved: 0,
        observe_mwnd: Some(siglus_observe_mwnd),
    };

pub fn core_api_v1() -> &'static UrgalCoreApiV1 {
    &SIGLUS_CORE_API_V1.group.selbtn.input.base
}

type CoreInstance = OwnerInstance<OwnerState, AudioOutput>;

struct AudioOutput {
    channels: u32,
    output: Option<PullAudioOutput>,
}

// The only field shared by a foreign thread must satisfy the same trait
// bounds Rust would require if the callback were not an extern "C" call.
const _: fn() = || {
    fn require_send_sync<T: Send + Sync>() {}
    require_send_sync::<AudioOutput>();
};

struct OwnerState {
    host: EngineHost,
    framebuffer: Option<FramebufferLease>,
    ir: Option<RenderIrLease>,
    texture_provenance: TextureProvenanceMemo,
    lease_generation: u64,
}

impl OwnerState {
    fn next_lease(&mut self) -> Result<u64, i32> {
        self.lease_generation = self
            .lease_generation
            .checked_add(1)
            .ok_or(URGAL_CORE_ERR_INTERNAL)?;
        Ok(self.lease_generation)
    }
}

thread_local! {
    static ERROR_SNAPSHOT: RefCell<CString> = RefCell::new(CString::default());
}

unsafe fn owner_state<'a>(
    instance: *mut UrgalCoreInstance,
    cleanup: bool,
) -> Result<MutexGuard<'a, OwnerState>, i32> {
    unsafe { CoreInstance::owner_state(instance, cleanup) }
}

unsafe fn owner_call(
    instance: *mut UrgalCoreInstance,
    f: impl FnOnce(&mut OwnerState) -> Result<(), i32>,
) -> i32 {
    unsafe { CoreInstance::owner_call(instance, f) }
}

unsafe extern "C" fn siglus_create(
    desc: *const UrgalCreateDescV1,
    out_instance: *mut *mut UrgalCoreInstance,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_instance.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        // SAFETY: The caller provides a writable out pointer and readable size prefix.
        unsafe { out_instance.write(core::ptr::null_mut()) };
        if let Err(code) = unsafe { check_struct(desc) } {
            return code;
        }
        // SAFETY: `struct_size` covers the full `UrgalCreateDescV1`.
        let desc_ref = unsafe { &*desc };
        // SAFETY: Host guarantees callback tables outlive the returned instance.
        match unsafe { EngineHost::create(desc_ref) } {
            Ok(host) => {
                let audio = AudioOutput {
                    channels: if desc_ref.audio_channels == 0 {
                        2
                    } else {
                        desc_ref.audio_channels
                    },
                    output: host.audio_output(),
                };
                let raw = CoreInstance::into_raw(
                    OwnerState {
                        host,
                        framebuffer: None,
                        ir: None,
                        texture_provenance: TextureProvenanceMemo::default(),
                        lease_generation: 0,
                    },
                    audio,
                );
                unsafe { out_instance.write(raw) };
                URGAL_CORE_OK
            }
            Err(code) => code,
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_destroy(instance: *mut UrgalCoreInstance) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Caller must stop/drain audio calls and release leases before
        // destroying on the creator thread.
        let Ok(mut state) = (unsafe { owner_state(instance, true) }) else {
            return;
        };
        if state.framebuffer.is_some() || state.ir.is_some() {
            return;
        }
        let _ = catch_unwind(AssertUnwindSafe(|| state.host.shutdown()));
        drop(state);
        // SAFETY: No owner call, audio pull or lease can outlive the allocation.
        unsafe { CoreInstance::drop_instance(instance) };
    }));
}

unsafe extern "C" fn siglus_step(
    instance: *mut UrgalCoreInstance,
    dt_us: u64,
    out_result: *mut UrgalStepResultV1,
) -> i32 {
    // SAFETY: Caller owns the instance and output; only the size field is read.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_result)?;
            out_result.write(state.host.step(dt_us)?);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_observe_input(
    instance: *mut UrgalCoreInstance,
    out_observation: *mut UrgalInputObservationV1,
) -> i32 {
    // SAFETY: Caller owns the instance and output; only the size field is read.
    unsafe {
        owner_call(instance, |state| {
            if out_observation.is_null() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let size = out_observation.cast::<u32>().read() as usize;
            let prefix = abi::URGAL_INPUT_OBSERVATION_V1_PREFIX_SIZE;
            if size == prefix {
                // Old V1 caller owns only the original prefix; never write the
                // optional activity tail beyond the caller's allocation.
                let mut row = state.host.observe_input()?;
                row.struct_size = prefix as u32;
                core::ptr::copy_nonoverlapping(
                    (&row as *const UrgalInputObservationV1).cast::<u8>(),
                    out_observation.cast::<u8>(),
                    prefix,
                );
            } else {
                check_struct(out_observation)?;
                out_observation.write(state.host.observe_input()?);
            }
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_observe_selbtn(
    instance: *mut UrgalCoreInstance,
    out_observation: *mut UrgalSelbtnObservationV1,
) -> i32 {
    // Same owner, reentry, checked size and error contract as the first tail.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_observation)?;
            out_observation.write(state.host.observe_selbtn()?);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_observe_group(
    instance: *mut UrgalCoreInstance,
    include_choices: u32,
    out_observation: *mut abi::UrgalGroupObservationV1,
) -> i32 {
    // Same owning thread, checked size and immutable ABI prefix as SELBTN.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_observation)?;
            if include_choices > 1 {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            out_observation.write(state.host.observe_group(include_choices != 0)?);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_acquire_framebuffer(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalFramebufferViewV1,
) -> i32 {
    // SAFETY: Caller owns the instance and output; only the size field is read.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_view)?;
            if state.framebuffer.is_some() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let generation = state.next_lease()?;
            let lease = state.host.framebuffer_lease(generation);
            out_view.write(lease.view);
            state.framebuffer = Some(lease);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_release_framebuffer(
    instance: *mut UrgalCoreInstance,
    view: *const UrgalFramebufferViewV1,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Caller provides the descriptor returned by acquire on this instance.
        let Ok(mut state) = (unsafe { owner_state(instance, true) }) else {
            return;
        };
        if unsafe { check_struct(view) }.is_ok() {
            let view = unsafe { view.read() };
            if state.framebuffer.as_ref().is_some_and(|lease| {
                lease.view.generation == view.generation && lease.view.pixels == view.pixels
            }) {
                state.framebuffer = None;
            }
        }
    }));
}

unsafe extern "C" fn siglus_acquire_render_ir(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalRenderIrViewV1,
) -> i32 {
    // SAFETY: Caller owns the instance and output; only the size field is read.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_view)?;
            if state.ir.is_some() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let generation = state.next_lease()?;
            let mut lease = state.host.render_ir_lease(generation)?;
            lease.write_view(out_view, &mut state.texture_provenance);
            state.ir = Some(lease);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_release_render_ir(
    instance: *mut UrgalCoreInstance,
    view: *const UrgalRenderIrViewV1,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Caller provides the descriptor returned by acquire on this instance.
        let Ok(mut state) = (unsafe { owner_state(instance, true) }) else {
            return;
        };
        if unsafe { check_struct(view) }.is_ok() {
            let view = unsafe { view.read() };
            if state
                .ir
                .as_ref()
                .is_some_and(|lease| lease.matches_view(&view))
            {
                state.ir = None;
            }
        }
    }));
}

unsafe extern "C" fn siglus_acquire_texture(
    instance: *mut UrgalCoreInstance,
    texture_id: u32,
    out_view: *mut UrgalTextureViewV1,
) -> i32 {
    // SAFETY: Caller owns the instance and output; only the size field is read.
    unsafe {
        owner_call(instance, |state| {
            check_struct(out_view)?;
            let ir = state.ir.as_ref().ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
            let tex = ir.texture(texture_id).ok_or(URGAL_CORE_ERR_NOT_FOUND)?;
            out_view.write(*tex);
            Ok(())
        })
    }
}

unsafe extern "C" fn siglus_audio_pull_f32(
    instance: *mut UrgalCoreInstance,
    out_interleaved_pcm: *mut f32,
    frame_count: u32,
    channels: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if instance.is_null() || out_interleaved_pcm.is_null() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        let Ok(audio) = (unsafe { CoreInstance::audio_ref(instance) }) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        let Ok(frames) = i32::try_from(frame_count) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        if channels != audio.channels {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        let Some(total_samples) = (frame_count as usize).checked_mul(channels as usize) else {
            return URGAL_CORE_ERR_INVALID_ARG;
        };
        if total_samples > (isize::MAX as usize) / size_of::<f32>() {
            return URGAL_CORE_ERR_INVALID_ARG;
        }
        if frames == 0 {
            return 0;
        }
        // SAFETY: Caller guarantees writable storage for exactly this format.
        let out = unsafe { core::slice::from_raw_parts_mut(out_interleaved_pcm, total_samples) };
        if let Some(output) = &audio.output {
            let rendered = output.pull_f32(out, channels);
            i32::try_from(rendered).unwrap_or(URGAL_CORE_ERR_INTERNAL)
        } else {
            // RealLive/AVG32 explicitly do not offer native mixer output yet.
            out.fill(0.0);
            frames
        }
    }))
    .unwrap_or(URGAL_CORE_ERR_INTERNAL)
}

unsafe extern "C" fn siglus_observe_mwnd(
    instance: *mut UrgalCoreInstance,
    include_choices: u32,
    out: *mut abi::UrgalMwndObservationV1,
) -> i32 {
    // SAFETY: Existing owner and bounded output ABI contract.
    unsafe {
        owner_call(instance, |state| {
            if include_choices > 1 {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            check_struct(out)?;
            out.write(state.host.observe_mwnd(include_choices != 0)?);
            Ok(())
        })
    }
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
    // SAFETY: Caller keeps the instance alive.
    unsafe {
        owner_call(instance, |state| {
            state.host.push_input(InputEvent::Pointer {
                kind,
                x,
                y,
                button,
                wheel_delta_x,
                wheel_delta_y,
                modifiers,
            })
        })
    }
}

unsafe extern "C" fn siglus_on_key(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    keycode: u32,
    scancode: u32,
    unicode_cp: u32,
    modifiers: u32,
) -> i32 {
    // SAFETY: Caller keeps the instance alive.
    unsafe {
        owner_call(instance, |state| {
            state.host.push_input(InputEvent::Key {
                kind,
                keycode,
                scancode,
                unicode_cp,
                modifiers,
            })
        })
    }
}

unsafe extern "C" fn siglus_on_resize(
    instance: *mut UrgalCoreInstance,
    width: u32,
    height: u32,
) -> i32 {
    // SAFETY: Caller keeps the instance alive.
    unsafe {
        owner_call(instance, |state| {
            state.host.push_input(InputEvent::Resize { width, height })
        })
    }
}

unsafe extern "C" fn siglus_last_error(instance: *mut UrgalCoreInstance) -> *const c_char {
    let empty = EMPTY_ERROR_CSTR.as_ptr().cast::<c_char>();
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: The caller keeps the instance alive. The returned pointer
        // owns a copy on this thread, independent of later step or destruction.
        let Ok(state) = (unsafe { owner_state(instance, true) }) else {
            return empty;
        };
        ERROR_SNAPSHOT.with(|snapshot| {
            let Ok(mut snapshot) = snapshot.try_borrow_mut() else {
                return empty;
            };
            *snapshot = state.host.last_error().to_owned();
            snapshot.as_ptr()
        })
    }))
    .unwrap_or(empty)
}

#[cfg(test)]
mod tests {
    use core::ffi::{CStr, c_char, c_void};
    use core::mem::size_of;
    use std::collections::BTreeMap;
    use std::ffi::CString;
    use std::fs;
    use std::io::{Read, Seek, SeekFrom};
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
        URGAL_VFS_ABI_VERSION_1, URGAL_VFS_FLAG_READONLY, URGAL_VFS_KIND_DIR, URGAL_VFS_KIND_FILE,
        UrgalCoreInstance, UrgalCreateDescV1, UrgalFramebufferViewV1, UrgalRenderIrViewV1,
        UrgalStepResultV1, UrgalVfsAllocCb, UrgalVfsDirEntryCb, UrgalVfsFileHandle, UrgalVfsStat,
        UrgalVfsV1, urgal_core_get_api, validate_core_api_v1, validate_vfs_v1,
    };
    use crate::engine_host::EngineHost;
    use crate::fixture::{
        write_avg32_fixture, write_siglus_audio_fixture, write_siglus_fixture,
        write_synthetic_reallive_fixture, write_uk2_fixture,
    };
    use crate::render_backend::{translate_flat_rgba_frame, translate_siglus_render_frame};
    use crate::vfs_bridge::{UrgalGameFsAdapter, UrgalVfsClient, VfsError, VfsKind};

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

    #[derive(Default)]
    struct MockVfsStore {
        stat_fault: std::cell::Cell<Option<(&'static str, i32)>>,
        stat_calls: std::cell::Cell<usize>,
        list_calls: std::cell::Cell<usize>,
        files: BTreeMap<String, Vec<u8>>,
        archives: BTreeMap<(String, String), Vec<u8>>,
        open_handles: usize,
        streamed_bytes: usize,
        read_paths: Vec<String>,
        mkdir_paths: Vec<String>,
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
        // SAFETY: Test context, path and output remain valid for the call.
        let store = unsafe { &*ctx.cast::<MockVfsStore>() };
        let path = unsafe { CStr::from_ptr(path_utf8) }.to_string_lossy();
        store.stat_calls.set(store.stat_calls.get() + 1);
        if let Some((target, status)) = store.stat_fault.get()
            && target == path
        {
            return status;
        }
        let exact = store.files.get(path.as_ref());
        let directory = path.is_empty()
            || store
                .files
                .keys()
                .any(|name| name.starts_with(&format!("{path}/")));
        if exact.is_none() && !directory {
            return -2;
        }
        unsafe {
            *out_stat = UrgalVfsStat {
                kind: if exact.is_some() {
                    URGAL_VFS_KIND_FILE
                } else {
                    URGAL_VFS_KIND_DIR
                },
                flags: URGAL_VFS_FLAG_READONLY,
                size_bytes: exact.map_or(0, |bytes| bytes.len() as u64),
                mtime_unix_ms: 0,
            }
        };
        0
    }

    unsafe extern "C" fn mock_read_dir(
        ctx: *mut c_void,
        path_utf8: *const c_char,
        cb: Option<UrgalVfsDirEntryCb>,
        cb_user_data: *mut c_void,
    ) -> i32 {
        let Some(callback) = cb else { return -22 };
        // SAFETY: Test callback context and path remain valid during the call.
        let store = unsafe { &*ctx.cast::<MockVfsStore>() };
        let path = unsafe { CStr::from_ptr(path_utf8) }.to_string_lossy();
        store.list_calls.set(store.list_calls.get() + 1);
        let prefix = if path.is_empty() {
            String::new()
        } else {
            format!("{path}/")
        };
        let mut children = BTreeMap::new();
        for name in store.files.keys() {
            if let Some(child) = name.strip_prefix(&prefix) {
                let (name, kind) = match child.split_once('/') {
                    Some((directory, _)) => (directory, URGAL_VFS_KIND_DIR),
                    None => (child, URGAL_VFS_KIND_FILE),
                };
                children.insert(name, kind);
            }
        }
        for (name, kind) in children {
            // SAFETY: Test callback receives a valid UTF-8 name for the call.
            if unsafe {
                callback(
                    cb_user_data,
                    name.as_ptr().cast::<c_char>(),
                    name.len() as u32,
                    kind,
                )
            } != 0
            {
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
        store.read_paths.push(path.into_owned());
        // SAFETY: `out_handle` is valid.
        unsafe {
            *out_handle = UrgalVfsFileHandle {
                opaque: Box::into_raw(state).cast::<c_void>(),
            };
        }
        0
    }

    unsafe extern "C" fn mock_file_read(
        ctx: *mut c_void,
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
            unsafe { &mut *ctx.cast::<MockVfsStore>() }.streamed_bytes += to_copy;
        }
        to_copy as i64
    }

    unsafe extern "C" fn mock_file_seek(
        _ctx: *mut c_void,
        handle: UrgalVfsFileHandle,
        offset: i64,
        origin: u32,
    ) -> i64 {
        // SAFETY: `handle.opaque` was created in `mock_open_read`.
        let state = unsafe { &mut *(handle.opaque.cast::<MockHandleState>()) };
        let base = match origin {
            crate::abi::URGAL_VFS_SEEK_SET => 0,
            crate::abi::URGAL_VFS_SEEK_CUR => state.pos as i64,
            crate::abi::URGAL_VFS_SEEK_END => state.data.len() as i64,
            _ => return -22,
        };
        let Some(pos) = base
            .checked_add(offset)
            .filter(|&p| p >= 0 && p <= state.data.len() as i64)
        else {
            return -22;
        };
        state.pos = pos as usize;
        pos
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

    unsafe extern "C" fn mock_write(
        ctx: *mut c_void,
        path: *const c_char,
        data: *const u8,
        len: usize,
    ) -> i32 {
        // SAFETY: Test store, path and data are valid for this call.
        let store = unsafe { &mut *ctx.cast::<MockVfsStore>() };
        let path = unsafe { CStr::from_ptr(path) }
            .to_string_lossy()
            .into_owned();
        let bytes = unsafe { core::slice::from_raw_parts(data, len) };
        store.files.insert(path, bytes.to_vec());
        0
    }

    unsafe extern "C" fn mock_mkdir(ctx: *mut c_void, path: *const c_char) -> i32 {
        // SAFETY: Test store and path are valid for this call.
        let store = unsafe { &mut *ctx.cast::<MockVfsStore>() };
        store.mkdir_paths.push(
            unsafe { CStr::from_ptr(path) }
                .to_string_lossy()
                .into_owned(),
        );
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
            write_all: Some(mock_write),
            create_dir_all: Some(mock_mkdir),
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
        // SAFETY: The API table and its name are static for this core.
        assert!(unsafe { validate_core_api_v1(api) });
        assert_eq!(api.engine_kind, URGAL_ENGINE_SIGLUS);

        // SAFETY: Unsupported ABI version must return null.
        assert!(unsafe { urgal_core_get_api(999) }.is_null());
    }

    #[test]
    fn real_group_owner_requires_live_hit_held_slot_and_delayed_int() {
        use crate::abi::{
            URGAL_GROUP_SCOPE_HALTED, URGAL_GROUP_SCOPE_HELD, URGAL_GROUP_SCOPE_OFFERS,
            URGAL_GROUP_SCOPE_UNADMITTED_WAIT, URGAL_GROUP_SCOPE_UNOBSERVED,
            URGAL_MOUSE_BUTTON_LEFT, URGAL_POINTER_DOWN, URGAL_POINTER_MOVE, URGAL_POINTER_UP,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
        };
        use crate::engine_host::InputEvent;

        let make_host = |dir: &std::path::Path| {
            let root = CString::new(dir.to_str().unwrap()).unwrap();
            let mut desc = make_create_desc(root.as_ptr());
            desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
            unsafe { EngineHost::create(&desc) }.expect("ordinary generated VM boot")
        };
        let press = |host: &mut EngineHost, kind, x| {
            host.push_input(InputEvent::Pointer {
                kind,
                x,
                y: 40.0,
                button: URGAL_MOUSE_BUTTON_LEFT,
                wheel_delta_x: 0.0,
                wheel_delta_y: 0.0,
                modifiers: 0,
            })
            .unwrap();
        };
        for (case, down, up, expected) in [
            ("7", 60.0, 60.0, Some(7)),
            ("43", 180.0, 180.0, Some(43)),
            ("cross", 60.0, 180.0, None),
            ("interrupted", 60.0, 60.0, None),
        ] {
            let game = TempDir::new(case);
            crate::fixture::write_siglus_group_startup_fixture(&game.0, false, false).unwrap();
            let mut host = make_host(&game.0);
            let step = host.step(16_000).unwrap();
            let unadmitted = host.observe_group(false).unwrap();
            assert_eq!(unadmitted.scope, URGAL_GROUP_SCOPE_UNADMITTED_WAIT);
            let input = host.observe_input().unwrap();
            assert_eq!(
                input.runtime_activity,
                crate::abi::URGAL_INPUT_ACTIVITY_GROUP_WAIT
            );
            assert_eq!(input.scope, crate::abi::URGAL_INPUT_SCOPE_UNOBSERVED);
            assert_eq!(unadmitted.choice_count, 0);
            let initial = host.observe_group(true).unwrap();
            assert_eq!(unadmitted.wait_sequence, initial.wait_sequence);
            assert_eq!(initial.scope, URGAL_GROUP_SCOPE_OFFERS);
            assert_eq!(initial.frame_index, step.frame_index);
            assert_eq!(initial.choice_count, 2);
            assert_eq!(
                [initial.choices[0].number, initial.choices[1].number],
                [7, 43]
            );
            assert_eq!(host.observe_input().unwrap().scope, 0);
            assert_eq!(host.observe_selbtn().unwrap().scope, 0);

            press(&mut host, URGAL_POINTER_MOVE, down);
            assert!(
                host.observe_group(true).is_err(),
                "pending move cannot be a fresh sample"
            );
            host.step(16_000).unwrap();
            let visible = host.observe_group(true).unwrap();
            assert_eq!(
                (visible.hovered_valid, visible.hovered_number),
                (1, if down < 100.0 { 7 } else { 43 })
            );
            press(&mut host, URGAL_POINTER_DOWN, down);
            host.step(16_000).unwrap();
            let held = host.observe_group(true).unwrap();
            assert_eq!(
                (held.scope, held.wait_sequence, held.held_number),
                (
                    URGAL_GROUP_SCOPE_HELD,
                    initial.wait_sequence,
                    visible.hovered_number
                )
            );
            press(&mut host, URGAL_POINTER_MOVE, up);
            press(&mut host, URGAL_POINTER_UP, up);
            if case == "interrupted" {
                // This raw normal release still drives gameplay, but later
                // input makes it ineligible to attest the immediate pump.
                press(&mut host, URGAL_POINTER_MOVE, up);
            }
            host.step(16_000).unwrap();
            let release = host.observe_group(true).unwrap();
            if let Some(number) = expected {
                assert_eq!(
                    (release.delivered_sequence, release.consumed_sequence),
                    (initial.wait_sequence, initial.wait_sequence)
                );
                assert_eq!(
                    (release.delivered_number, release.consumed_number),
                    (number, number)
                );
                let hard = host.observe_input().unwrap();
                assert_eq!((hard.scope, hard.offers), (1, u32::from(number == 7)));
                host.step(16_000).unwrap();
                assert_eq!(host.observe_group(true).unwrap().consumed_sequence, 0);
            } else {
                assert_eq!(
                    (release.delivered_sequence, release.consumed_sequence),
                    (0, 0)
                );
                assert_eq!(
                    release.scope,
                    if case == "cross" {
                        URGAL_GROUP_SCOPE_OFFERS
                    } else {
                        URGAL_GROUP_SCOPE_UNOBSERVED
                    }
                );
            }
        }

        let game = TempDir::new("group_overlap");
        crate::fixture::write_siglus_group_startup_fixture(&game.0, false, true).unwrap();
        let mut host = make_host(&game.0);
        host.step(16_000).unwrap();
        let overlap = host.observe_group(true).unwrap();
        assert_eq!(overlap.scope, URGAL_GROUP_SCOPE_OFFERS);
        assert!(
            overlap.choice_count < 2,
            "two distinct choices cannot own the same top hit"
        );

        let game = TempDir::new("group_halted");
        write_siglus_fixture(&game.0, 320, 240).unwrap();
        let mut host = make_host(&game.0);
        let step = host.step(16_000).unwrap();
        assert_ne!(step.flags & URGAL_STEP_FLAG_FRAME_DIRTY, 0);
        // The startup handoff first presents the menu restart; its ordinary
        // EOF runs on the next step and only then is the VM actually halted.
        assert_eq!(
            host.observe_group(false).unwrap().scope,
            URGAL_GROUP_SCOPE_UNOBSERVED
        );
        host.step(16_000).unwrap();
        let halted = host.observe_group(false).unwrap();
        assert_eq!(
            host.observe_input().unwrap().runtime_activity,
            crate::abi::URGAL_INPUT_ACTIVITY_HALTED
        );
        assert_eq!(
            (halted.scope, halted.wait_sequence, halted.choice_count),
            (URGAL_GROUP_SCOPE_HALTED, 0, 0)
        );
    }

    #[test]
    fn authored_src_clip_keeps_visible_pixels_and_native_group_hits_aligned() {
        use crate::abi::{
            URGAL_GROUP_SCOPE_OFFERS, URGAL_MOUSE_BUTTON_LEFT, URGAL_POINTER_DOWN,
            URGAL_POINTER_MOVE, URGAL_POINTER_UP, URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
        };
        use crate::engine_host::InputEvent;
        let game = TempDir::new("ordinary-clipped-group");
        crate::fixture::write_siglus_clipped_group_startup_fixture(&game.0).unwrap();
        let root = CString::new(game.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        let step = host.step(16_000).unwrap();
        let initial = host.observe_group(true).unwrap();
        assert_eq!(initial.scope, URGAL_GROUP_SCOPE_OFFERS);
        assert_eq!(initial.choice_count, 2);
        let fb = host.framebuffer_lease(step.frame_index);
        assert_eq!((fb.view.width, fb.view.height), (320, 240));
        let cpu = unsafe { core::slice::from_raw_parts(fb.view.pixels, fb.view.byte_len) }.to_vec();
        drop(fb);
        let ir = host.render_ir_lease(step.frame_index).unwrap();
        let bytes =
            unsafe { core::slice::from_raw_parts(ir.view.command_bytes, ir.view.command_byte_len) };
        let text = std::str::from_utf8(bytes).unwrap();
        assert!(
            text.contains("\"src_clip\":{\"bottom\":40,\"left\":0,\"right\":40,\"top\":0}"),
            "actual native clip absent"
        );
        drop(ir);
        let expected: Vec<u8> = (0..240)
            .flat_map(|y| {
                (0..320).flat_map(move |x| {
                    if (20..60).contains(&y) && ((20..60).contains(&x) || (140..220).contains(&x)) {
                        [200, 170, 30, 255]
                    } else {
                        [0, 0, 0, 255]
                    }
                })
            })
            .collect();
        #[cfg(feature = "wgpu-oracle")]
        {
            // Borrow upstream's real embedded renderer on an offscreen Vulkan
            // attachment, same ordinary authored VM state as the CPU frame.
            let instance = wgpu::Instance::new(
                wgpu::InstanceDescriptor::new_without_display_handle().with_env(),
            );
            let adapter = pollster::block_on(
                instance.request_adapter(&wgpu::RequestAdapterOptions::default()),
            )
            .expect("native WGPU adapter");
            let info = adapter.get_info();
            println!(
                "AUTHORED_SRC_CLIP_WGPU_ADAPTER={:?} {}",
                info.backend, info.name
            );
            let (device, queue) =
                pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
                    .unwrap();
            let format = wgpu::TextureFormat::Rgba8Unorm;
            let target = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("ordinary clipped group target"),
                size: wgpu::Extent3d {
                    width: 320,
                    height: 240,
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT
                    | wgpu::TextureUsages::TEXTURE_BINDING,
                view_formats: &[],
            });
            let view = target.create_view(&Default::default());
            let mut renderer = siglus_scene_vm::render::Renderer::for_host(
                &instance, &adapter, &device, &queue, &view, format, 320, 240,
            )
            .unwrap();
            renderer.resize_with_logical_viewport(320, 240, 1.0, 320, 240, 0, 0, 320, 240);
            let gpu = host.siglus_test_capture_wgpu(&mut renderer);
            assert_eq!((gpu.width, gpu.height), (320, 240));
            assert_eq!(gpu.rgba.len(), expected.len());
            let gpu_diffs = gpu
                .rgba
                .as_chunks::<4>()
                .0
                .iter()
                .zip(expected.as_chunks::<4>().0)
                .filter(|(a, b)| a != b)
                .count();
            assert_eq!(
                gpu_diffs, 0,
                "independent actual WGPU clip geometry differs at {gpu_diffs} pixels"
            );
            println!("AUTHORED_SRC_CLIP_WGPU=PASS ALL_76800_PIXELS");
        }
        let press = |host: &mut EngineHost, kind, x| {
            host.push_input(InputEvent::Pointer {
                kind,
                x,
                y: 40.0,
                button: URGAL_MOUSE_BUTTON_LEFT,
                wheel_delta_x: 0.0,
                wheel_delta_y: 0.0,
                modifiers: 0,
            })
            .unwrap();
        };
        press(&mut host, URGAL_POINTER_MOVE, 80.0);
        host.step(16_000).unwrap();
        let outside = host.observe_group(true).unwrap();
        assert_eq!(outside.hovered_valid, 0, "clipped-out pixel must not hit");
        press(&mut host, URGAL_POINTER_DOWN, 80.0);
        press(&mut host, URGAL_POINTER_UP, 80.0);
        host.step(16_000).unwrap();
        let outside_release = host.observe_group(true).unwrap();
        assert_eq!(
            (
                outside_release.wait_sequence,
                outside_release.delivered_sequence,
                outside_release.consumed_sequence
            ),
            (initial.wait_sequence, 0, 0)
        );
        press(&mut host, URGAL_POINTER_MOVE, 40.0);
        host.step(16_000).unwrap();
        let inside = host.observe_group(true).unwrap();
        assert_eq!((inside.hovered_valid, inside.hovered_number), (1, 7));
        press(&mut host, URGAL_POINTER_DOWN, 40.0);
        host.step(16_000).unwrap();
        press(&mut host, URGAL_POINTER_UP, 40.0);
        host.step(16_000).unwrap();
        let accepted = host.observe_group(true).unwrap();
        assert_eq!(
            (
                accepted.delivered_sequence,
                accepted.consumed_sequence,
                accepted.delivered_number,
                accepted.consumed_number
            ),
            (initial.wait_sequence, initial.wait_sequence, 7, 7)
        );
        println!("AUTHORED_SRC_CLIP_INPUT=PASS OUTSIDE_REFUSED_INSIDE_REAL_7");
        assert_eq!(cpu.len(), expected.len());
        let diffs = cpu
            .as_chunks::<4>()
            .0
            .iter()
            .zip(expected.as_chunks::<4>().0)
            .filter(|(a, b)| a != b)
            .count();
        assert_eq!(
            diffs, 0,
            "ordinary CPU clip geometry differs at {diffs} pixels"
        );
    }

    #[test]
    fn vfs_bridge_security_and_raii() {
        let mut store = MockVfsStore {
            files: BTreeMap::from([("Scene.pck".to_string(), b"SIGLUS_PCK".to_vec())]),
            archives: BTreeMap::from([(
                ("Scene.pck".to_string(), "boot.ss".to_string()),
                b"SCENE_DATA".to_vec(),
            )]),
            ..Default::default()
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
    fn scoped_vfs_streams_and_routes_save_operations() {
        use game_fs::GameFsProvider as _;
        let mut store = MockVfsStore {
            files: BTreeMap::from([("asset.bin".into(), b"0123456789".to_vec())]),
            ..Default::default()
        };
        let table = make_mock_vfs(&mut store);
        let client = std::sync::Arc::new(unsafe { UrgalVfsClient::from_raw(&table) }.unwrap());
        let root = std::path::Path::new("content://test.example/tree/fixtures");
        let adapter =
            UrgalGameFsAdapter::new(client, root.to_str().unwrap()).with_writable_save(true);
        {
            let mut reader = adapter.open(&root.join("asset.bin")).unwrap();
            assert_eq!(store.open_handles, 1);
            assert_eq!(store.streamed_bytes, 0);
            let mut prefix = [0u8; 3];
            reader.read_exact(&mut prefix).unwrap();
            assert_eq!(&prefix, b"012");
            assert_eq!(store.streamed_bytes, 3);
            assert_eq!(reader.seek(SeekFrom::End(-2)).unwrap(), 8);
            reader.read_exact(&mut prefix[..2]).unwrap();
            assert_eq!(&prefix[..2], b"89");
        }
        assert_eq!(store.open_handles, 0);
        assert_eq!(store.streamed_bytes, 5);
        let save_root = std::path::Path::new("@save");
        adapter.create_dir_all(save_root).unwrap();
        adapter
            .write(&save_root.join("data"), b"profile state")
            .unwrap();
        assert_eq!(
            adapter.read(&save_root.join("data")).unwrap(),
            b"profile state"
        );
        assert_eq!(store.mkdir_paths, ["@save"]);
        assert!(
            adapter
                .write(&root.join("asset.bin"), b"not allowed")
                .is_err()
        );
        assert_eq!(&store.files["asset.bin"], b"0123456789");
    }

    #[test]
    fn scoped_vfs_retries_case_fold_after_metadata_permission_denied() {
        let mut store = MockVfsStore {
            files: BTreeMap::from([("Art/Still.png".into(), b"generated bytes".to_vec())]),
            ..Default::default()
        };
        let table = make_mock_vfs(&mut store);
        let client = std::sync::Arc::new(unsafe { UrgalVfsClient::from_raw(&table) }.unwrap());
        let adapter = std::sync::Arc::new(UrgalGameFsAdapter::new(client, "/urgal_vfs"));
        let root = std::path::Path::new("/urgal_vfs");
        let query = root.join("art/still.PNG");
        // An exact case-mismatch is absent, but deciding the folded spelling
        // needs access to the root. Keep the same scoped provider on recovery.
        store.stat_fault.set(Some(("", -13)));
        let denied = game_fs::with_provider(adapter.clone(), || {
            game_fs::resolve_scoped_case_insensitive_file(&query)
        });
        assert_eq!(store.list_calls.get(), 0);
        let before_recovery = store.stat_calls.get();
        store.stat_fault.set(None);
        let opened = game_fs::with_provider(adapter, || {
            game_fs::resolve_scoped_case_insensitive_file(&query)
        });
        assert!(
            matches!(&denied, Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied),
            "permission failure was {denied:?}; same-provider recovery was {opened:?}, stat calls {} -> {}",
            before_recovery,
            store.stat_calls.get()
        );
        assert_eq!(opened.unwrap(), Some(root.join("Art/Still.png")));
        assert!(store.stat_calls.get() > before_recovery);
    }

    #[test]
    fn scoped_vfs_does_not_replace_leaf_io_error_with_listing() {
        let mut store = MockVfsStore {
            files: BTreeMap::from([("Art/Still.png".into(), b"generated bytes".to_vec())]),
            ..Default::default()
        };
        let table = make_mock_vfs(&mut store);
        let client = std::sync::Arc::new(unsafe { UrgalVfsClient::from_raw(&table) }.unwrap());
        let adapter = std::sync::Arc::new(UrgalGameFsAdapter::new(client, "/urgal_vfs"));
        let exact = std::path::Path::new("/urgal_vfs/Art/Still.png");
        // A listing that still contains the name is not proof of a healthy
        // metadata lookup; this host's EIO must remain distinct from ENOENT.
        store.stat_fault.set(Some(("Art/Still.png", -5)));
        let failed = game_fs::with_provider(adapter.clone(), || {
            game_fs::resolve_scoped_case_insensitive_file(exact)
        });
        let before_recovery = store.stat_calls.get();
        store.stat_fault.set(None);
        let opened = game_fs::with_provider(adapter, || {
            game_fs::resolve_scoped_case_insensitive_file(exact)
        });
        let err = failed.expect_err("EIO was replaced by a successful directory listing");
        assert_eq!(err.kind(), std::io::ErrorKind::Other);
        assert!(err.to_string().ends_with(": -5"));
        assert_eq!(opened.unwrap(), Some(exact.to_path_buf()));
        assert!(store.stat_calls.get() > before_recovery);
        assert_eq!(store.list_calls.get(), 0);
    }

    #[test]
    fn scoped_vfs_caches_only_healthy_resolution_and_true_absence() {
        let mut store = MockVfsStore {
            files: BTreeMap::from([("Art/Still.png".into(), b"generated bytes".to_vec())]),
            ..Default::default()
        };
        let table = make_mock_vfs(&mut store);
        let client = std::sync::Arc::new(unsafe { UrgalVfsClient::from_raw(&table) }.unwrap());
        let uri = "content://test.example/tree/fixtures";
        let adapter = std::sync::Arc::new(UrgalGameFsAdapter::new(client, uri));
        let root = std::path::Path::new(uri);
        let exact = root.join("Art/Still.png");
        let folded = root.join("ART/still.PNG");
        let absent = root.join("Art/Absent.png");
        for (query, answer) in [
            (&exact, Some(exact.clone())),
            (&folded, Some(exact.clone())),
            (&absent, None),
        ] {
            assert_eq!(
                game_fs::with_provider(adapter.clone(), || {
                    game_fs::resolve_scoped_case_insensitive_file(query)
                })
                .unwrap(),
                answer
            );
            let calls = (store.stat_calls.get(), store.list_calls.get());
            assert_eq!(
                game_fs::with_provider(adapter.clone(), || {
                    game_fs::resolve_scoped_case_insensitive_file(query)
                })
                .unwrap(),
                answer
            );
            assert_eq!((store.stat_calls.get(), store.list_calls.get()), calls);
        }
    }

    #[cfg(feature = "configured-only-resources")]
    #[test]
    fn configured_only_normal_loader_accepts_generated_explicit_data_and_refuses_missing() {
        use crate::fixture::{Code, gameexe_with_size, literals, scene_chunk, scene_pack};
        use siglus_assets::angou::xor_cycle_in_place;
        use siglus_scene_vm::runtime::forms::codes;

        // Test-only artificial material; no outside files, real titles or EXE.
        let dummy = [0x5a; 16];
        let wrong = [0xa5; 16];
        let config = |material: [u8; 16]| {
            format!(
                "key = [{}]\n",
                material
                    .iter()
                    .map(u8::to_string)
                    .collect::<Vec<_>>()
                    .join(", ")
            )
            .into_bytes()
        };
        let plain =
            b"#SCREEN_SIZE=160,120\r\n#START_SCENE=\"start\",0\r\n#MENU_SCENE=\"start\",0\r\n"
                .to_vec();
        let native = gameexe_with_size(160, 120, "start");
        let mut declared = native.clone();
        declared[4..8].copy_from_slice(&1_i32.to_le_bytes());
        xor_cycle_in_place(&mut declared[8..], &dummy);

        let mut code = Code::default();
        code.line(1)
            .command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
        let scene = scene_chunk(&code.eof(), &[]);
        let ordinary_pack = scene_pack(&[("start", scene.clone())]);
        let mut compressed = literals(&scene);
        xor_cycle_in_place(&mut compressed, &dummy);
        xor_cycle_in_place(&mut compressed, &siglus_assets::keys::SCENE_KEY);
        let mut declared_pack = scene_pack(&[("start", compressed)]);
        declared_pack[21 * 4..22 * 4].copy_from_slice(&1_i32.to_le_bytes());
        declared_pack[22 * 4..23 * 4].copy_from_slice(&132_i32.to_le_bytes());

        for (name, game, scene, cfg, ok) in [
            ("plain", &plain, &ordinary_pack, None, true),
            ("unkeyed", &native, &ordinary_pack, None, true),
            (
                "explicit",
                &declared,
                &declared_pack,
                Some(config(dummy)),
                true,
            ),
            ("missing-game", &declared, &ordinary_pack, None, false),
            ("missing-scene", &native, &declared_pack, None, false),
            (
                "wrong-game",
                &declared,
                &ordinary_pack,
                Some(config(wrong)),
                false,
            ),
            (
                "wrong-scene",
                &native,
                &declared_pack,
                Some(config(wrong)),
                false,
            ),
            (
                "malformed",
                &native,
                &ordinary_pack,
                Some(b"key = [0]\n".to_vec()),
                false,
            ),
        ] {
            let mut store = MockVfsStore::default();
            store.files.insert("Gameexe.dat".into(), game.clone());
            store.files.insert("Scene.pck".into(), scene.clone());
            if let Some(bytes) = &cfg {
                store.files.insert("key.toml".into(), bytes.clone());
            }
            let table = make_mock_vfs(&mut store);
            let virtual_root =
                CString::new(format!("content://example.test/tree/configured-{name}")).unwrap();
            let mut desc = make_create_desc(virtual_root.as_ptr());
            desc.vfs = &table;
            let messages = std::sync::Mutex::new(Vec::<String>::new());
            unsafe extern "C" fn generated_log(
                ctx: *mut c_void,
                _level: u32,
                message: *const c_char,
                len: usize,
            ) {
                // SAFETY: The fixture's log sink and message live for the callback.
                let bytes = unsafe { core::slice::from_raw_parts(message.cast::<u8>(), len) };
                let messages = unsafe { &*ctx.cast::<std::sync::Mutex<Vec<String>>>() };
                if let Ok(mut messages) = messages.lock() {
                    messages.push(String::from_utf8_lossy(bytes).into_owned());
                }
            }
            let callbacks = crate::abi::UrgalHostCallbacksV1 {
                struct_size: size_of::<crate::abi::UrgalHostCallbacksV1>() as u32,
                reserved: 0,
                user_data: (&messages as *const std::sync::Mutex<Vec<String>>)
                    .cast_mut()
                    .cast(),
                log: Some(generated_log),
                set_window_title: None,
                request_quit: None,
                monotonic_time_us: None,
            };
            desc.host_callbacks = &callbacks;
            let api = super::core_api_v1();
            // SAFETY: All input buffers and callbacks outlive the instance.
            unsafe {
                let mut inst = core::ptr::null_mut();
                let result = (api.create.unwrap())(&desc, &mut inst);
                assert_eq!(
                    result == URGAL_CORE_OK,
                    ok,
                    "configured-only {name}: {result}"
                );
                if ok {
                    assert!(!inst.is_null());
                    let mut step = UrgalStepResultV1 {
                        struct_size: size_of::<UrgalStepResultV1>() as u32,
                        ..Default::default()
                    };
                    assert_eq!(
                        (api.step.unwrap())(inst, 16_000, &mut step),
                        URGAL_CORE_OK,
                        "{name}"
                    );
                    (api.destroy.unwrap())(inst);
                } else {
                    assert_eq!(result, crate::abi::URGAL_CORE_ERR_IO);
                    assert!(
                        inst.is_null(),
                        "refused fixture must not return an instance"
                    );
                }
            }
            if !ok {
                let expected = match name {
                    "missing-game" => "Gameexe.dat requires explicit resource configuration",
                    "missing-scene" => "Scene.pck requires valid explicit resource configuration",
                    "wrong-game" => "gameexe header decode failed",
                    "wrong-scene" => "scene_pck: lzss unpack",
                    "malformed" => "invalid or unreadable explicit resource configuration",
                    _ => unreachable!(),
                };
                let messages = messages.lock().unwrap();
                assert!(
                    messages.iter().any(|m| m.contains(expected)),
                    "{name}: {messages:?}"
                );
            }
            assert_eq!(
                store.files.get("key.toml"),
                cfg.as_ref(),
                "{name}: no generated configuration"
            );
            assert!(
                store
                    .read_paths
                    .iter()
                    .all(|path| !path.to_ascii_lowercase().ends_with(".exe"))
            );
            assert_eq!(store.open_handles, 0);
        }
    }

    #[test]
    fn supported_engines_boot_and_step_from_vfs_without_native_game_files() {
        fn collect(root: &std::path::Path, dir: &std::path::Path, store: &mut MockVfsStore) {
            for entry in fs::read_dir(dir).unwrap() {
                let entry = entry.unwrap();
                let path = entry.path();
                if entry.file_type().unwrap().is_dir() {
                    collect(root, &path, store);
                } else {
                    let rel = path
                        .strip_prefix(root)
                        .unwrap()
                        .to_string_lossy()
                        .replace('\\', "/");
                    store.files.insert(rel, fs::read(path).unwrap());
                }
            }
        }

        for kind in [EngineKind::Siglus, EngineKind::RealLive, EngineKind::Avg32] {
            let assets = TempDir::new(kind.name());
            match kind {
                EngineKind::Siglus => write_siglus_audio_fixture(&assets.0).unwrap(),
                EngineKind::RealLive => write_synthetic_reallive_fixture(&assets.0).unwrap(),
                EngineKind::Avg32 => write_avg32_fixture(&assets.0).unwrap(),
                EngineKind::Uk2 | EngineKind::Unknown => unreachable!(),
            }
            let mut store = MockVfsStore::default();
            collect(&assets.0, &assets.0, &mut store);
            drop(assets);
            let table = make_mock_vfs(&mut store);
            let virtual_root =
                CString::new(format!("content://example.test/tree/{}", kind.name())).unwrap();
            let trusted_save = CString::new("unused-by-in-memory-vfs").unwrap();
            let mut desc = make_create_desc(virtual_root.as_ptr());
            desc.save_root_utf8 = trusted_save.as_ptr();
            desc.vfs = &table;
            let api = super::core_api_v1();
            // SAFETY: All input buffers, callbacks and context outlive inst.
            unsafe {
                let mut inst = core::ptr::null_mut();
                assert_eq!(
                    (api.create.unwrap())(&desc, &mut inst),
                    URGAL_CORE_OK,
                    "boot {kind:?}"
                );
                assert!(
                    !store.read_paths.is_empty(),
                    "{kind:?}: no provider reads at boot"
                );
                let mut step = UrgalStepResultV1 {
                    struct_size: size_of::<UrgalStepResultV1>() as u32,
                    ..Default::default()
                };
                assert_eq!(
                    (api.step.unwrap())(inst, 16_000, &mut step),
                    URGAL_CORE_OK,
                    "step {kind:?}"
                );
                let mut pcm = [0.0; 512];
                assert_eq!(
                    (api.audio_pull_f32.unwrap())(inst, pcm.as_mut_ptr(), 256, 2),
                    256
                );
                if kind == EngineKind::Siglus {
                    assert!(
                        store
                            .read_paths
                            .iter()
                            .any(|path| path.ends_with("urgal-test-tone.wav"))
                    );
                    assert!(pcm.iter().any(|&sample| sample.abs() > 0.05));
                } else {
                    assert_eq!(step.flags & crate::abi::URGAL_STEP_FLAG_AUDIO_ACTIVE, 0);
                    assert!(pcm.iter().all(|&sample| sample == 0.0));
                }
                (api.destroy.unwrap())(inst);
            }
            assert_eq!(store.open_handles, 0);
            if kind == EngineKind::Avg32 {
                assert!(
                    store.files.contains_key("@save/SAVE.INI"),
                    "AVG32 shutdown save did not reach @save"
                );
                assert!(!store.files.contains_key("SAVE.INI"));
            }
        }
    }

    #[test]
    fn render_leases_and_error_outlive_steps_until_released() {
        let assets = TempDir::new("view-lease");
        write_synthetic_reallive_fixture(&assets.0).unwrap();
        let root = CString::new(assets.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: Only the owner calls the live ABI and every lease is released.
        unsafe {
            let api = super::core_api_v1();
            let mut inst = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            let mut step = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..Default::default()
            };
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
            let mut ir = UrgalRenderIrViewV1 {
                struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
                ir_version: 0,
                command_count: 0,
                texture_count: 0,
                generation: 0,
                command_bytes: core::ptr::null(),
                command_byte_len: 0,
                textures: core::ptr::null(),
            };
            let mut tex = crate::abi::UrgalTextureViewV1 {
                struct_size: size_of::<crate::abi::UrgalTextureViewV1>() as u32,
                texture_id: 0,
                width: 0,
                height: 0,
                stride_bytes: 0,
                pixel_format: 0,
                generation: 0,
                pixels: core::ptr::null(),
                byte_len: 0,
            };
            assert_eq!(
                (api.acquire_texture.unwrap())(inst, 1, &mut tex),
                URGAL_CORE_ERR_INVALID_ARG
            );
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.acquire_texture.unwrap())(inst, 1, &mut tex),
                URGAL_CORE_OK
            );
            assert_eq!(tex.generation, ir.generation);
            let framebuffer = core::slice::from_raw_parts(fb.pixels, fb.byte_len).to_vec();
            let commands =
                core::slice::from_raw_parts(ir.command_bytes, ir.command_byte_len).to_vec();
            assert_eq!(
                (api.on_resize.unwrap())(inst, 0, 240),
                URGAL_CORE_ERR_INVALID_ARG
            );
            let diagnostic = (api.last_error.unwrap())(inst);
            assert_eq!(
                CStr::from_ptr(diagnostic).to_bytes(),
                b"invalid viewport dimensions"
            );
            assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
            assert_eq!(
                (api.on_resize.unwrap())(inst, 320, 0),
                URGAL_CORE_ERR_INVALID_ARG
            );
            assert_eq!(
                CStr::from_ptr(diagnostic).to_bytes(),
                b"invalid viewport dimensions"
            );
            assert_eq!(
                core::slice::from_raw_parts(fb.pixels, fb.byte_len),
                &framebuffer
            );
            assert_eq!(
                core::slice::from_raw_parts(tex.pixels, tex.byte_len),
                &framebuffer
            );
            assert_eq!(
                core::slice::from_raw_parts(ir.command_bytes, ir.command_byte_len),
                &commands
            );

            let mut fresh_fb = fb;
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fresh_fb),
                URGAL_CORE_ERR_INVALID_ARG
            );
            (api.release_framebuffer.unwrap())(inst, &fb);
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut fresh_fb),
                URGAL_CORE_OK
            );
            assert_ne!(fresh_fb.generation, fb.generation);
            (api.release_framebuffer.unwrap())(inst, &fresh_fb);

            let mut fresh_ir = ir;
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut fresh_ir),
                URGAL_CORE_ERR_INVALID_ARG
            );
            (api.release_render_ir.unwrap())(inst, &ir);
            assert_eq!(
                (api.acquire_texture.unwrap())(inst, 1, &mut tex),
                URGAL_CORE_ERR_INVALID_ARG
            );
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut fresh_ir),
                URGAL_CORE_OK
            );
            assert_ne!(fresh_ir.generation, ir.generation);
            (api.release_render_ir.unwrap())(inst, &fresh_ir);
            (api.destroy.unwrap())(inst);
            assert_eq!(
                CStr::from_ptr(diagnostic).to_bytes(),
                b"invalid viewport dimensions"
            );
        }
    }

    #[test]
    fn avg32_press_is_held_and_click_commits_only_once_on_release() {
        let assets = TempDir::new("avg32-mouse");
        write_avg32_fixture(&assets.0).unwrap();
        let mut engine = avg32::Avg32Engine::open(
            &assets.0,
            avg32::EngineOptions {
                audio: false,
                virtual_clock: true,
                persist: false,
                nls: avg32::Nls::default(),
            },
        )
        .unwrap();
        engine.mouse_move(24, 35);
        engine.mouse_release_if_pressed(false);
        assert_eq!(engine.system_mut().mouse.state(0), (24, 35, -1));
        engine.mouse_down(false);
        assert!(engine.system().mouse.pressed(false));
        assert_eq!(engine.system_mut().mouse.state(0), (24, 35, -1));
        engine.mouse_release_if_pressed(false);
        assert!(!engine.system().mouse.pressed(false));
        assert_eq!(engine.system_mut().mouse.state(0), (24, 35, 0));
        engine.advance_clock(201);
        engine.mouse_release_if_pressed(false);
        assert_eq!(engine.system_mut().mouse.state(201), (24, 35, -1));
    }

    // The real file-backed VM and actual mixer advance independently. These
    // controls deliberately move script time beyond its fade deadline before
    // draining PCM, and compare whole generated overlap blocks to SE alone.
    #[test]
    fn authored_audio_mixer_work_preserves_fades_and_ready_silence() {
        use crate::abi::{
            URGAL_INPUT_SCOPE_HARD_DECIDE, URGAL_KEY_DOWN, URGAL_KEY_UP,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER, URGAL_STEP_FLAG_AUDIO_ACTIVE,
        };
        use crate::engine_host::InputEvent;
        let make_host = |mode: &str| {
            let dir = TempDir::new(mode);
            crate::fixture::write_siglus_audio_transition_fixture(&dir.0, mode).unwrap();
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let mut desc = make_create_desc(root.as_ptr());
            desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
            desc.viewport_width = 160;
            desc.viewport_height = 120;
            let host = unsafe { EngineHost::create(&desc) }.unwrap();
            (dir, host)
        };
        let active = |step: UrgalStepResultV1| step.flags & URGAL_STEP_FLAG_AUDIO_ACTIVE != 0;
        let pull = |host: &EngineHost, frames: usize| {
            let mut pcm = vec![0.0; frames * 2];
            assert_eq!(host.audio_output().unwrap().pull_f32(&mut pcm, 2), frames);
            pcm
        };
        let peak = |pcm: &[f32]| pcm.iter().fold(0.0_f32, |p, &v| p.max(v.abs()));
        let advance = |host: &mut EngineHost| {
            let first = host.observe_input().unwrap();
            assert_eq!(first.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
            for kind in [URGAL_KEY_DOWN, URGAL_KEY_UP] {
                host.push_input(InputEvent::Key {
                    kind,
                    keycode: 13,
                    scancode: 0,
                    unicode_cp: 0,
                    modifiers: 0,
                })
                .unwrap();
            }
            let step = host.step(16_000).unwrap();
            let next = host.observe_input().unwrap();
            assert_eq!(next.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
            assert!(next.wait_sequence > first.wait_sequence);
            step
        };
        let drain_fade = |host: &mut EngineHost| {
            // Script timing alone must not discard the actual remaining tail.
            assert!(active(host.step(600_000).unwrap()));
            assert!(peak(&pull(host, 4_800)) > 0.025);
            pull(host, 30_000);
            assert_eq!(peak(&pull(host, 1024)), 0.0);
            assert!(!active(host.step(16_000).unwrap()));
        };

        let (_se_root, mut se) = make_host("se-fade");
        assert!(active(se.step(16_000).unwrap()));
        let reference = pull(&se, 960);
        assert!(peak(&reference) > 0.1);
        pull(&se, 9_600);
        assert!(active(advance(&mut se)));
        drain_fade(&mut se);
        for mode in ["ready-overlap", "bgm-ready-overlap"] {
            let (_root, mut overlap) = make_host(mode);
            assert!(active(overlap.step(16_000).unwrap()));
            // Allow the async decoder to become ready while no PCM is pulled.
            std::thread::sleep(std::time::Duration::from_millis(50));
            let pcm = pull(&overlap, reference.len() / 2);
            assert_eq!(
                pcm, reference,
                "{mode}: READY leaked into another playing owner"
            );
        }
        for mode in ["pcm-ready", "bgm-ready"] {
            let (_root, mut ready) = make_host(mode);
            assert!(
                active(ready.step(16_000).unwrap()),
                "{mode}: pending READY pause"
            );
            std::thread::sleep(std::time::Duration::from_millis(50));
            assert_eq!(
                peak(&pull(&ready, 960)),
                0.0,
                "{mode}: READY leaked before resume"
            );
            assert!(
                !active(ready.step(16_000).unwrap()),
                "{mode}: established READY should not pump"
            );
            let play_tone = |host: &mut EngineHost| {
                assert!(active(advance(host)));
                let mut heard = false;
                for _ in 0..10 {
                    std::thread::sleep(std::time::Duration::from_millis(5));
                    heard |= peak(&pull(host, 1024)) > 0.1;
                    if heard {
                        break;
                    }
                }
                assert!(heard, "{mode}: explicit RESUME never became audible");
            };
            play_tone(&mut ready);
            assert!(active(advance(&mut ready)), "{mode}: PAUSE lost mixer work");
            drain_fade(&mut ready);
            play_tone(&mut ready);
            assert!(active(advance(&mut ready)), "{mode}: STOP lost mixer work");
            drain_fade(&mut ready);
            let output = ready.audio_output().unwrap();
            drop(ready);
            let mut pcm = [1.0; 256];
            assert_eq!(output.pull_f32(&mut pcm, 2), 128);
            assert!(pcm.iter().all(|&v| v == 0.0));
        }
        for mode in ["pcm-ready", "bgm-ready"] {
            let (_root, mut mixer_ahead) = make_host(mode);
            assert!(active(mixer_ahead.step(16_000).unwrap()));
            std::thread::sleep(std::time::Duration::from_millis(50));
            assert_eq!(peak(&pull(&mixer_ahead, 960)), 0.0);
            assert!(active(advance(&mut mixer_ahead)));
            for _ in 0..10 {
                std::thread::sleep(std::time::Duration::from_millis(5));
                if peak(&pull(&mixer_ahead, 1024)) > 0.1 {
                    break;
                }
            }
            assert!(active(advance(&mut mixer_ahead)));
            assert!(peak(&pull(&mixer_ahead, 4_800)) > 0.025);
            pull(&mixer_ahead, 30_000);
            assert_eq!(peak(&pull(&mixer_ahead, 1024)), 0.0);
            // The actual mixer pause completes long before this independent
            // VM clock reaches the authored 500 ms script fade deadline.
            assert!(
                !active(mixer_ahead.step(16_000).unwrap()),
                "{mode}: silent completed pause falsely kept work active"
            );
            assert!(!active(mixer_ahead.step(600_000).unwrap()));
        }
        let (_root, mut silent) = make_host("silent");
        assert!(!active(silent.step(16_000).unwrap()));
        assert!(!active(advance(&mut silent)));
        assert_eq!(peak(&pull(&silent, 1024)), 0.0);
    }

    #[test]
    fn authored_siglus_audio_isolated_from_silent_instance_and_owner_step() {
        let audible = TempDir::new("authored-audio");
        write_siglus_audio_fixture(&audible.0).expect("authored Siglus cue");
        let silent = TempDir::new("silent-audio");
        write_siglus_fixture(&silent.0, 320, 240).expect("silent Siglus scene");
        let audible_root = CString::new(audible.0.to_str().unwrap()).unwrap();
        let silent_root = CString::new(silent.0.to_str().unwrap()).unwrap();
        let a = make_create_desc(audible_root.as_ptr());
        let b = make_create_desc(silent_root.as_ptr());
        // SAFETY: Both owned fixtures and descriptors outlive the two instances.
        unsafe {
            let api = super::core_api_v1();
            let (mut audible, mut silent) = (core::ptr::null_mut(), core::ptr::null_mut());
            assert_eq!((api.create.unwrap())(&a, &mut audible), URGAL_CORE_OK);
            assert_eq!((api.create.unwrap())(&b, &mut silent), URGAL_CORE_OK);
            let new_step = || UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..Default::default()
            };
            let mut step = new_step();
            let pull = api.audio_pull_f32.unwrap();
            let mut pcm = [0.0; 512];
            assert_eq!(pull(audible, pcm.as_mut_ptr(), 256, 2), 256);
            assert!(pcm.iter().all(|&v| v == 0.0));

            // A regular key before step is not itself a sound command.
            assert_eq!(
                (api.on_key.unwrap())(silent, crate::abi::URGAL_KEY_DOWN, 65, 30, 65, 0),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.step.unwrap())(silent, 16_000, &mut step),
                URGAL_CORE_OK
            );
            assert_eq!(step.flags & crate::abi::URGAL_STEP_FLAG_AUDIO_ACTIVE, 0);
            assert_eq!(pull(silent, pcm.as_mut_ptr(), 256, 2), 256);
            assert!(pcm.iter().all(|&v| v == 0.0));

            assert_eq!(
                (api.step.unwrap())(audible, 16_000, &mut step),
                URGAL_CORE_OK
            );
            assert_ne!(step.flags & crate::abi::URGAL_STEP_FLAG_AUDIO_ACTIVE, 0);
            let addr = audible.expose_provenance();
            std::thread::scope(|scope| {
                let worker = scope.spawn(move || {
                    let ptr = core::ptr::with_exposed_provenance_mut(addr);
                    let mut wrong_thread_step = new_step();
                    assert_eq!(
                        (api.step.unwrap())(ptr, 16_000, &mut wrong_thread_step),
                        URGAL_CORE_ERR_INVALID_ARG
                    );
                    let mut block = [0.0; 512];
                    assert_eq!(pull(ptr, block.as_mut_ptr(), 256, 2), 256);
                    assert!(block.iter().all(|&v| v.is_finite() && v.abs() <= 1.0));
                    assert!(block.iter().any(|&v| v.abs() > 0.05));
                });
                for _ in 0..3 {
                    assert_eq!(
                        (api.step.unwrap())(audible, 1_000, &mut step),
                        URGAL_CORE_OK
                    );
                }
                worker.join().unwrap();
            });
            assert_eq!(
                pull(audible, pcm.as_mut_ptr(), (i32::MAX as u32) + 1, 2),
                URGAL_CORE_ERR_INVALID_ARG
            );
            (api.destroy.unwrap())(audible);
            (api.destroy.unwrap())(silent);
        }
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
    fn emote_vm_releases_current_materials_without_invalidating_a_prior_native_lease() {
        let dir = TempDir::new("siglus-emote-real-vm");
        crate::fixture::write_siglus_emote_fixture(&dir.0).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: root remains live for the complete host lifetime.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        host.step(16_000).unwrap();
        let held = host.render_ir_lease(101).unwrap();
        // SAFETY: held owns its command bytes, descriptors and pixel allocations.
        let plan = unsafe {
            core::slice::from_raw_parts(held.view.command_bytes, held.view.command_byte_len)
        };
        let plan = std::str::from_utf8(plan).unwrap();
        assert!(plan.contains("emote_sprite"), "{plan}");
        let expected: std::collections::HashSet<_> = plan
            .split('"')
            .filter(|key| key.starts_with("img_"))
            .collect();
        let mut actual = std::collections::HashSet::new();
        for texture in &held.textures {
            // SAFETY: all pixels belong to the retained IR lease.
            let rgba = unsafe { core::slice::from_raw_parts(texture.pixels, texture.byte_len) };
            assert_eq!(rgba.len(), (texture.width * texture.height * 4) as usize);
            actual.insert(format!(
                "img_{:016x}",
                crate::render_backend::hash_rgba_image(texture.width, texture.height, rgba)
            ));
        }
        assert!(
            !actual.is_empty(),
            "CREATE_EMOTE reached its pass without any leased material"
        );
        assert_eq!(
            actual
                .iter()
                .map(String::as_str)
                .collect::<std::collections::HashSet<_>>(),
            expected
        );
        for _ in 0..7 {
            host.step(16_000).unwrap();
        }
        let gone = host.render_ir_lease(102).unwrap();
        assert!(
            gone.textures.is_empty(),
            "FREE retained a historical E-mote resource"
        );
        drop(host);
        for texture in &held.textures {
            // SAFETY: the independent old lease still owns these pixels after FREE/destruction.
            let rgba = unsafe { core::slice::from_raw_parts(texture.pixels, texture.byte_len) };
            assert!(actual.contains(&format!(
                "img_{:016x}",
                crate::render_backend::hash_rgba_image(texture.width, texture.height, rgba)
            )));
        }
    }

    #[test]
    fn siglus_ir_only_defers_cpu_framebuffer_until_v1_acquire() {
        use crate::abi::*;
        let dir = TempDir::new("siglus-ordinary-lazy-cpu");
        crate::fixture::write_siglus_explore_fixture(&dir.0, false, true).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = URGAL_RENDER_MODE_RENDER_IR;
        let api = crate::core_api_v1();
        let new_step = || UrgalStepResultV1 {
            struct_size: size_of::<UrgalStepResultV1>() as u32,
            ..Default::default()
        };
        let new_ir = || UrgalRenderIrViewV1 {
            struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
            ir_version: 0,
            command_count: 0,
            texture_count: 0,
            generation: 0,
            command_bytes: core::ptr::null(),
            command_byte_len: 0,
            textures: core::ptr::null(),
        };
        let new_fb = || UrgalFramebufferViewV1 {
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
        // SAFETY: all descriptors and generated fixture paths remain live;
        // pixel/IR backing is read only under an outstanding ABI lease.
        unsafe {
            let (mut ir_only, mut eager) = (core::ptr::null_mut(), core::ptr::null_mut());
            assert_eq!((api.create.unwrap())(&desc, &mut ir_only), URGAL_CORE_OK);
            desc.render_mode = URGAL_RENDER_MODE_HYBRID;
            assert_eq!((api.create.unwrap())(&desc, &mut eager), URGAL_CORE_OK);
            let resident = |instance| {
                crate::owner_state(instance, false)
                    .unwrap()
                    .host
                    .resident_cpu_framebuffer_bytes()
            };
            let mut ir = new_ir();
            let mut eager_ir = new_ir();
            let mut fb = new_fb();
            let mut eager_fb = new_fb();
            let mut s = new_step();
            let mut e = new_step();
            let snapshot_ir = |view: &UrgalRenderIrViewV1| {
                let commands =
                    core::slice::from_raw_parts(view.command_bytes, view.command_byte_len).to_vec();
                let textures = if view.texture_count == 0 {
                    Vec::new()
                } else {
                    core::slice::from_raw_parts(view.textures, view.texture_count as usize)
                        .iter()
                        .map(|t| {
                            (
                                t.texture_id,
                                t.width,
                                t.height,
                                core::slice::from_raw_parts(t.pixels, t.byte_len).to_vec(),
                            )
                        })
                        .collect::<Vec<_>>()
                };
                (commands, textures)
            };
            let mut old_ir = None;
            for frame in 1..=3 {
                assert_eq!((api.step.unwrap())(ir_only, 16_000, &mut s), URGAL_CORE_OK);
                assert_eq!((api.step.unwrap())(eager, 16_000, &mut e), URGAL_CORE_OK);
                assert_eq!((s.frame_index, e.frame_index), (frame, frame));
                assert_eq!(
                    s.flags & (URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY),
                    URGAL_STEP_FLAG_IR_DIRTY
                );
                assert_eq!(
                    (api.acquire_render_ir.unwrap())(ir_only, &mut ir),
                    URGAL_CORE_OK
                );
                assert_eq!(
                    (api.acquire_render_ir.unwrap())(eager, &mut eager_ir),
                    URGAL_CORE_OK
                );
                assert_eq!(snapshot_ir(&ir), snapshot_ir(&eager_ir));
                assert!(ir.texture_count > 0, "actual authored rectangle");
                assert_eq!(
                    resident(ir_only),
                    0,
                    "IR-only frame {frame} should not composite a CPU framebuffer"
                );
                assert_eq!(resident(eager), 160 * 120 * 4);
                if frame == 3 {
                    old_ir = Some(snapshot_ir(&ir));
                    // Keep the unrelated old IR texture lease alive while
                    // acquiring CPU and advancing the actual VM.
                } else {
                    (api.release_render_ir.unwrap())(ir_only, &ir);
                }
                (api.release_render_ir.unwrap())(eager, &eager_ir);
            }
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(ir_only, &mut fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(eager, &mut eager_fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (fb.width, fb.height, fb.byte_len),
                (160, 120, 160 * 120 * 4)
            );
            let old = core::slice::from_raw_parts(fb.pixels, fb.byte_len).to_vec();
            assert_eq!(
                old,
                core::slice::from_raw_parts(eager_fb.pixels, eager_fb.byte_len)
            );
            assert_eq!(&old[..4], &[224, 32, 64, 255]);
            assert_eq!(resident(ir_only), fb.byte_len);
            (api.release_framebuffer.unwrap())(ir_only, &fb);
            let mut same = new_fb();
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(ir_only, &mut same),
                URGAL_CORE_OK
            );
            assert_eq!(
                same.pixels, fb.pixels,
                "same captured frame is materialized exactly once"
            );
            assert_ne!(
                same.generation, fb.generation,
                "ABI leases retain distinct ids"
            );
            (api.release_framebuffer.unwrap())(eager, &eager_fb);
            for instance in [ir_only, eager] {
                assert_eq!(
                    (api.on_key.unwrap())(instance, URGAL_KEY_DOWN, 13, 28, 13, 0),
                    URGAL_CORE_OK
                );
                assert_eq!((api.step.unwrap())(instance, 16_000, &mut s), URGAL_CORE_OK);
                assert_eq!(
                    (api.on_key.unwrap())(instance, URGAL_KEY_UP, 13, 28, 13, 0),
                    URGAL_CORE_OK
                );
                assert_eq!((api.step.unwrap())(instance, 16_000, &mut s), URGAL_CORE_OK);
            }
            assert_eq!(
                resident(ir_only),
                0,
                "next frame remains lazy despite an independent old framebuffer lease"
            );
            assert_eq!(core::slice::from_raw_parts(same.pixels, same.byte_len), old);
            assert_eq!(
                snapshot_ir(&ir),
                old_ir.unwrap(),
                "old native texture/IR leases remain independent"
            );
            let mut duplicate = new_fb();
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(ir_only, &mut duplicate),
                URGAL_CORE_ERR_INVALID_ARG
            );
            (api.release_render_ir.unwrap())(ir_only, &ir);
            (api.release_framebuffer.unwrap())(ir_only, &same);
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(ir_only, &mut fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(eager, &mut eager_fb),
                URGAL_CORE_OK
            );
            let new = core::slice::from_raw_parts(fb.pixels, fb.byte_len);
            assert_eq!(
                new,
                core::slice::from_raw_parts(eager_fb.pixels, eager_fb.byte_len)
            );
            assert_eq!(&new[..4], &[48, 208, 96, 255]);
            let old_green = new.to_vec();
            (api.release_framebuffer.unwrap())(eager, &eager_fb);
            for instance in [ir_only, eager] {
                assert_eq!((api.on_resize.unwrap())(instance, 1281, 721), URGAL_CORE_OK);
                assert_eq!((api.step.unwrap())(instance, 16_000, &mut s), URGAL_CORE_OK);
            }
            assert_eq!(resident(ir_only), 0);
            assert_eq!((fb.width, fb.height), (160, 120));
            assert_eq!(
                core::slice::from_raw_parts(fb.pixels, fb.byte_len),
                old_green
            );
            (api.release_framebuffer.unwrap())(ir_only, &fb);
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(ir_only, &mut fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(eager, &mut eager_fb),
                URGAL_CORE_OK
            );
            assert_eq!(
                (fb.width, fb.height, fb.byte_len),
                (1281, 721, 1281 * 721 * 4)
            );
            assert_eq!(
                core::slice::from_raw_parts(fb.pixels, fb.byte_len),
                core::slice::from_raw_parts(eager_fb.pixels, eager_fb.byte_len)
            );
            (api.release_framebuffer.unwrap())(ir_only, &fb);
            (api.release_framebuffer.unwrap())(eager, &eager_fb);
            (api.destroy.unwrap())(ir_only);
            (api.destroy.unwrap())(eager);
        }
    }

    #[test]
    fn siglus_ir_only_global_wipes_defer_and_flat_engines_stay_eager() {
        use crate::abi::*;
        use crate::engine_host::InputEvent;
        let dir = TempDir::new("siglus-lazy-wipe-control");
        crate::fixture::write_siglus_explore_transition(&dir.0, 96).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = URGAL_RENDER_MODE_RENDER_IR;
        let mut ir_only = unsafe { EngineHost::create(&desc) }.unwrap();
        desc.render_mode = URGAL_RENDER_MODE_HYBRID;
        let mut eager = unsafe { EngineHost::create(&desc) }.unwrap();
        ir_only.step(16_000).unwrap();
        eager.step(16_000).unwrap();
        assert_eq!(ir_only.resident_cpu_framebuffer_bytes(), 0);
        for host in [&mut ir_only, &mut eager] {
            host.push_input(InputEvent::Key {
                kind: URGAL_KEY_DOWN,
                keycode: 13,
                scancode: 28,
                unicode_cp: 13,
                modifiers: 0,
            })
            .unwrap();
            host.step(16_000).unwrap();
            host.push_input(InputEvent::Key {
                kind: URGAL_KEY_UP,
                keycode: 13,
                scancode: 28,
                unicode_cp: 13,
                modifiers: 0,
            })
            .unwrap();
        }
        let mut saw_wipe = false;
        let mut returned_to_ordinary = false;
        let mut held = None;
        let mut seed_pair = None;
        // Each real WipeState owns a different monotonically issued seed;
        // basic WIPE0 ignores that visual seed. Compare all other raw IR
        // bytes and require the actual owner's seed stays fixed through it.
        fn basic_seed(raw: &[u8]) -> (&str, Option<u32>, &str) {
            let text = std::str::from_utf8(raw).unwrap();
            if let Some((prefix, rest)) = text.split_once("\"random_seed\":") {
                let (digits, suffix) = rest.split_once(',').expect("basic WIPE seed field");
                assert!(
                    suffix.starts_with("\"wipe_type\":0}") && !suffix.contains("\"random_seed\":")
                );
                (prefix, Some(digits.parse::<u32>().unwrap()), suffix)
            } else {
                (text, None, "")
            }
        }
        for frame in 1..=14 {
            ir_only.step(16_000).unwrap();
            eager.step(16_000).unwrap();
            let ir = ir_only.render_ir_lease(frame).unwrap();
            let eager_ir = eager.render_ir_lease(frame).unwrap();
            let command = unsafe {
                core::slice::from_raw_parts(ir.view.command_bytes, ir.view.command_byte_len)
            };
            let eager_command = unsafe {
                core::slice::from_raw_parts(
                    eager_ir.view.command_bytes,
                    eager_ir.view.command_byte_len,
                )
            };
            let (prefix, seed, suffix) = basic_seed(command);
            let (eager_prefix, eager_seed, eager_suffix) = basic_seed(eager_command);
            assert_eq!((prefix, suffix), (eager_prefix, eager_suffix));
            if let (Some(seed), Some(eager_seed)) = (seed, eager_seed) {
                assert_ne!(
                    seed, eager_seed,
                    "each independently created WIPE owns its seed"
                );
                assert_eq!(
                    *seed_pair.get_or_insert((seed, eager_seed)),
                    (seed, eager_seed)
                );
            } else {
                assert_eq!(seed, eager_seed);
            }
            assert_eq!(ir.textures.len(), eager_ir.textures.len());
            for (a, b) in ir.textures.iter().zip(eager_ir.textures.iter()) {
                assert_eq!(
                    (a.texture_id, a.width, a.height, a.stride_bytes, a.byte_len),
                    (b.texture_id, b.width, b.height, b.stride_bytes, b.byte_len)
                );
                assert_eq!(
                    unsafe { core::slice::from_raw_parts(a.pixels, a.byte_len) },
                    unsafe { core::slice::from_raw_parts(b.pixels, b.byte_len) }
                );
            }
            let wiping = std::str::from_utf8(command)
                .unwrap()
                .contains("wipe_composite");
            assert_eq!(
                ir_only.resident_cpu_framebuffer_bytes(),
                0,
                "IR-only frame {frame} must not execute CPU composition before an explicit lease"
            );
            if wiping {
                saw_wipe = true;
            } else {
                returned_to_ordinary |= saw_wipe;
            }
            let a = ir_only.framebuffer_lease(frame);
            let b = eager.framebuffer_lease(frame);
            assert_eq!(
                (a.view.width, a.view.height, a.view.byte_len),
                (b.view.width, b.view.height, b.view.byte_len)
            );
            let pixels = unsafe { core::slice::from_raw_parts(a.view.pixels, a.view.byte_len) };
            assert_eq!(pixels, unsafe {
                core::slice::from_raw_parts(b.view.pixels, b.view.byte_len)
            });
            assert_eq!(ir_only.resident_cpu_framebuffer_bytes(), a.view.byte_len);
            let again = ir_only.framebuffer_lease(frame + 100);
            assert_eq!(
                a.view.pixels, again.view.pixels,
                "same frame materialized once"
            );
            if wiping && held.is_none() {
                held = Some((a, pixels.to_vec(), ir, command.to_vec()));
            }
        }
        let (old_fb, old_pixels, old_ir, old_commands) = held.expect("live authored wipe lease");
        drop(ir_only);
        assert_eq!(
            unsafe { core::slice::from_raw_parts(old_fb.view.pixels, old_fb.view.byte_len) },
            old_pixels
        );
        assert_eq!(
            unsafe {
                core::slice::from_raw_parts(old_ir.view.command_bytes, old_ir.view.command_byte_len)
            },
            old_commands
        );
        assert!(
            saw_wipe && returned_to_ordinary,
            "real authored WIPE and closed ordinary successor"
        );

        for (engine, write) in [
            (
                EngineKind::RealLive,
                write_synthetic_reallive_fixture as fn(&std::path::Path) -> std::io::Result<()>,
            ),
            (EngineKind::Avg32, write_avg32_fixture),
        ] {
            let flat = TempDir::new("flat-ir-eager-control");
            write(&flat.0).unwrap();
            let root = CString::new(flat.0.to_str().unwrap()).unwrap();
            let mut desc = make_create_desc(root.as_ptr());
            desc.render_mode = URGAL_RENDER_MODE_RENDER_IR;
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            assert_eq!(host.detected_engine(), engine);
            host.step(16_000).unwrap();
            let ir = host.render_ir_lease(1).unwrap();
            assert_eq!(ir.textures.len(), 1);
            let fb = host.framebuffer_lease(2);
            let tex = ir.textures[0];
            assert_eq!(host.resident_cpu_framebuffer_bytes(), tex.byte_len);
            assert!(tex.byte_len > 0);
            assert_eq!(tex.pixels, fb.view.pixels);
            let old = unsafe { core::slice::from_raw_parts(tex.pixels, tex.byte_len) }.to_vec();
            drop(fb);
            host.step(16_000).unwrap();
            drop(host);
            assert_eq!(
                unsafe { core::slice::from_raw_parts(tex.pixels, tex.byte_len) },
                old,
                "flat-engine IR still independently owns its eager framebuffer"
            );
        }
    }

    #[test]
    fn emote_vm_renders_supported_cpu_frames_and_marks_hit_readback_omitted() {
        use crate::abi::{
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER, URGAL_RENDER_MODE_RENDER_IR,
            URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE,
        };
        for unsupported in [false, true] {
            let dir = TempDir::new("siglus-emote-frame-status");
            if unsupported {
                crate::fixture::write_siglus_emote_hit_fixture(&dir.0).unwrap();
            } else {
                crate::fixture::write_siglus_emote_fixture(&dir.0).unwrap();
            }
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            for (mode, render_flags) in [
                (
                    URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
                    URGAL_STEP_FLAG_FRAME_DIRTY,
                ),
                (URGAL_RENDER_MODE_RENDER_IR, URGAL_STEP_FLAG_IR_DIRTY),
                (
                    URGAL_RENDER_MODE_HYBRID,
                    URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
                ),
            ] {
                let mut desc = make_create_desc(root.as_ptr());
                desc.render_mode = mode;
                // SAFETY: root remains live while the generated VM is driven on this thread.
                let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
                let mut saw_draw = false;
                let mut saw_free = false;
                for frame in 1..=8 {
                    let step = host.step(16_000).unwrap();
                    assert_eq!(step.frame_index, frame);
                    assert_eq!(
                        step.flags & (URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY),
                        render_flags
                    );
                    let ir = host.render_ir_lease(step.frame_index).unwrap();
                    // SAFETY: the lease owns these command bytes until the end of the iteration.
                    let commands = unsafe {
                        core::slice::from_raw_parts(ir.view.command_bytes, ir.view.command_byte_len)
                    };
                    let has_emote = std::str::from_utf8(commands)
                        .unwrap()
                        .contains("emote_sprite");
                    // The host-scoped clock keeps the VM's wait isolated.
                    // Test actual commands in both phases; exact time isolation
                    // is also covered through the C ABI in native_clock_isolation.
                    if has_emote {
                        assert!(!saw_free, "the freed object must not return");
                        saw_draw = true;
                    } else if saw_draw {
                        saw_free = true;
                    }
                    assert_eq!(ir.textures.len(), if has_emote { 2 } else { 0 });
                    let fb = host.framebuffer_lease(step.frame_index);
                    assert_eq!(
                        (fb.view.width, fb.view.height, fb.view.byte_len),
                        (64, 48, 64 * 48 * 4)
                    );
                    // SAFETY: the lease owns these RGBA bytes.
                    let rgba =
                        unsafe { core::slice::from_raw_parts(fb.view.pixels, fb.view.byte_len) };
                    let reports_cpu = (render_flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0;
                    let ink = rgba
                        .as_chunks::<4>()
                        .0
                        .iter()
                        .filter(|&&p| p != [0, 0, 0, 255])
                        .count();
                    assert_eq!(
                        ink,
                        if has_emote && reports_cpu && !unsupported {
                            256
                        } else {
                            0
                        },
                        "mode {mode}, frame {frame}, hit_readback={unsupported}"
                    );
                    assert_eq!(
                        step.flags & URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE != 0,
                        has_emote && reports_cpu && unsupported,
                        "mode {mode}, frame {frame}, hit_readback={unsupported}"
                    );
                }
                assert!(
                    saw_draw && saw_free,
                    "CREATE and FREE must both reach a frame"
                );
            }
        }
    }

    #[test]
    fn authored_emote_pixels_stay_owned_by_the_native_framebuffer_lease_after_free() {
        let dir = TempDir::new("siglus-emote-c-abi-lease");
        crate::fixture::write_siglus_emote_fixture(&dir.0).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = crate::abi::URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        let api = crate::core_api_v1();
        // SAFETY: descriptors are initialized, all pointers stay on the
        // owner thread, and framebuffer bytes are read only during leases.
        unsafe {
            let mut inst = core::ptr::null_mut();
            assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            let mut step = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..Default::default()
            };
            let mut lease = UrgalFramebufferViewV1 {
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
            assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
            assert_eq!(
                step.flags & crate::abi::URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE,
                0
            );
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut lease),
                URGAL_CORE_OK
            );
            assert_eq!(
                (lease.width, lease.height, lease.stride_bytes),
                (64, 48, 256)
            );
            let drawn = core::slice::from_raw_parts(lease.pixels, lease.byte_len).to_vec();
            assert_eq!(
                drawn
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .filter(|&&p| p != [0, 0, 0, 255])
                    .count(),
                256
            );
            for _ in 0..7 {
                assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
                assert_eq!(
                    core::slice::from_raw_parts(lease.pixels, lease.byte_len),
                    drawn
                );
            }
            let mut next = lease;
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut next),
                URGAL_CORE_ERR_INVALID_ARG
            );
            (api.release_framebuffer.unwrap())(inst, &lease);
            assert_eq!(
                (api.acquire_framebuffer.unwrap())(inst, &mut next),
                URGAL_CORE_OK
            );
            assert_ne!(lease.generation, next.generation);
            assert!(
                core::slice::from_raw_parts(next.pixels, next.byte_len)
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .all(|&p| p == [0, 0, 0, 255])
            );
            (api.release_framebuffer.unwrap())(inst, &next);
            (api.destroy.unwrap())(inst);
        }
    }

    #[test]
    fn generated_g00_images_reach_native_resource_lookup_and_album_reuse() {
        let dir = TempDir::new("siglus-g00-lookup");
        let g00 = dir.0.join("g00");
        fs::create_dir(&g00).expect("create generated image directory");
        let file = |kind: u8, raw: &[u8]| {
            let mut bytes = vec![kind, 2, 0, 1, 0];
            if kind == 2 {
                bytes.extend_from_slice(&1u32.to_le_bytes()); // one outer cut
                bytes.extend_from_slice(&[0; 24]); // outer cut record
            }
            bytes.extend_from_slice(&crate::fixture::literals(raw));
            bytes
        };
        let palette = [2, 0, 3, 8, 15, 25, 63, 70, 111, 163, 0, 1];
        fs::write(g00.join("palette.g00"), file(1, &palette)).expect("write palette fixture");

        let mut cut = [0u8; 0x74 + 0x5c]; // cut + one chip header
        cut[2..4].copy_from_slice(&1u16.to_le_bytes());
        for (at, value) in [(12, 2u32), (16, 1), (20, 1), (28, 4), (32, 3)] {
            cut[at..at + 4].copy_from_slice(&value.to_le_bytes());
        }
        cut[0x74 + 6..0x74 + 8].copy_from_slice(&2u16.to_le_bytes());
        cut[0x74 + 8..0x74 + 10].copy_from_slice(&1u16.to_le_bytes());
        let mut directory = vec![1u8, 0, 0, 0, 12, 0, 0, 0];
        directory.extend_from_slice(&(cut.len() as u32 + 8).to_le_bytes());
        directory.extend_from_slice(&cut);
        directory.extend_from_slice(&[9, 31, 95, 0, 12, 2, 5, 153]);
        fs::write(g00.join("directory.g00"), file(2, &directory)).expect("write cut fixture");

        let mut images = ImageManager::new(dir.0.clone());
        for (name, rgba, original, center) in [
            ("palette", [15, 8, 3, 25, 111, 70, 63, 163], (2, 1), (0, 0)),
            ("directory", [95, 31, 9, 0, 5, 2, 12, 153], (4, 3), (1, 0)),
        ] {
            let handle = images.load_g00(name, 0).expect("ordinary resource lookup");
            let image = images.get(&handle).expect("native decoded image");
            assert_eq!(image.rgba, rgba);
            assert_eq!((image.width, image.height), (2, 1));
            assert_eq!((image.center_x, image.center_y), center);
            assert_eq!(images.original_size(&handle), Some(original));
            let key = handle.key();
            drop(handle);
            assert_eq!(images.load_g00(name, 0).unwrap().key(), key);
        }
    }

    #[test]
    fn generated_g00_bg_path_hits_refresh_recent_album() {
        let dir = TempDir::new("siglus-g00-path-recency");
        let bg = dir.0.join("bg");
        let g00 = dir.0.join("g00");
        fs::create_dir(&bg).expect("create generated BG directory");
        fs::create_dir(&g00).expect("create generated G00 directory");
        // Type 0, 1x1, one literal BGR pixel.
        let pixel = [0, 1, 0, 1, 0, 12, 0, 0, 0, 4, 0, 0, 0, 1, 10, 20, 30];
        fs::write(bg.join("backdrop.g00"), pixel).expect("write generated backdrop");
        for i in 0..64 {
            fs::write(g00.join(format!("filler{i}.g00")), pixel).expect("write generated filler");
        }

        for refresh in [false, true] {
            let mut images = ImageManager::new(dir.0.clone());
            let first = images.load_bg("backdrop").expect("load ordinary BG");
            let key = first.key();
            for i in 0..63 {
                images
                    .load_g00(&format!("filler{i}"), 0)
                    .expect("load filler");
            }
            if refresh {
                assert_eq!(images.load_bg("backdrop").unwrap(), first);
            }
            images
                .load_g00("filler63", 0)
                .expect("press existing album limit");
            drop(first);
            images.organize();

            assert_eq!(images.image_handle(key).is_some(), refresh);
            let reloaded = images.load_bg("backdrop").expect("revisit ordinary BG");
            assert_eq!(reloaded.key() == key, refresh);
            assert_eq!(images.get(&reloaded).unwrap().rgba, [30, 20, 10, 255]);
        }
    }

    #[test]
    fn generated_koe_revisit_stays_cached_beyond_first_voice_window() {
        let dir = TempDir::new("siglus-koe-revisit");
        let path = dir.0.join("koe/0001");
        fs::create_dir_all(&path).expect("create generated voice directory");
        let wav = crate::fixture::encode_sine_wav_pcm16(48_000, 1, 410.0, 0.2, 4800);
        for no in 100_000..=100_024 {
            fs::write(path.join(format!("z{no:09}.wav")), &wav).expect("write generated voice");
        }

        let mut koe = siglus_scene_vm::audio::KoeEngine::new(dir.0.clone());
        let mut mixer = siglus_scene_vm::audio::AudioHub::new();
        let mut first = [0.0f32; 1536];
        let mut stopped = [0.0f32; 1536];
        for no in 100_000..=100_024 {
            koe.play_koe_no(&mut mixer, no, "")
                .expect("play generated voice");
            koe.tick(&mut mixer);
            assert_eq!(koe.current_koe_no(), no);
            assert_eq!(mixer.pull_pcm_f32(&mut first, 2), 768);
            koe.stop(None).expect("stop generated voice");
            for _ in 0..2 {
                assert_eq!(mixer.pull_pcm_f32(&mut stopped, 2), 768);
            }
        }
        assert!(first.iter().any(|s| s.abs() > 0.01));
        assert!(stopped.iter().all(|s| s.abs() < 0.000001));

        // Own temporary fixture: make a new decode impossible. A cache hit
        // must still start the current voice from its original samples.
        fs::remove_file(path.join("z000100024.wav")).expect("remove generated backing file");
        koe.play_koe_no(&mut mixer, 100_024, "")
            .expect("revisit recent voice");
        koe.tick(&mut mixer);
        assert_eq!(koe.current_koe_no(), 100_024);
        let mut replay = [0.0f32; 1536];
        assert_eq!(mixer.pull_pcm_f32(&mut replay, 2), 768);
        assert_eq!(first, replay);
    }

    #[test]
    fn siglus_script_font_switch_changes_new_rendered_glyphs() {
        let capture = |faces: &[i32]| {
            let dir = TempDir::new("siglus-font-switch");
            crate::fixture::write_siglus_font_switch_fixture(&dir.0, faces).unwrap();
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let mut desc = make_create_desc(root.as_ptr());
            desc.render_mode = crate::abi::URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
            // SAFETY: The project path is NUL-terminated. The host stays on this test thread.
            let mut host =
                unsafe { EngineHost::create(&desc) }.expect("start generated font scene");
            let presented = |host: &mut EngineHost| {
                let step = host.step(16_000).expect("render authored font scene");
                assert_ne!(step.flags & URGAL_STEP_FLAG_FRAME_DIRTY, 0);
                let lease = host.framebuffer_lease(step.frame_index);
                let view = lease.view;
                assert_eq!(
                    (view.width, view.height, view.stride_bytes),
                    (320, 240, 320 * 4)
                );
                assert_eq!(view.pixel_format, URGAL_PIXEL_FORMAT_RGBA8888);
                assert_eq!(view.byte_len, 320 * 240 * 4);
                assert!(!view.pixels.is_null());
                // SAFETY: The lease retains the complete native output until copied.
                let pixels = unsafe { core::slice::from_raw_parts(view.pixels, view.byte_len) };
                assert!(
                    pixels
                        .as_chunks::<4>()
                        .0
                        .iter()
                        .any(|p| p[..3] != [0, 0, 0])
                );
                pixels.to_vec()
            };
            let first = presented(&mut host);
            assert!(
                presented(&mut host) == first,
                "forced key-wait holds without input"
            );
            let mut frames = vec![first];
            let enter = |kind| crate::engine_host::InputEvent::Key {
                kind,
                keycode: 0x0d,
                scancode: 0,
                unicode_cp: 0,
                modifiers: 0,
            };
            for _ in 1..faces.len() {
                host.push_input(enter(crate::abi::URGAL_KEY_DOWN)).unwrap();
                host.step(16_000).expect("normal Enter press");
                host.push_input(enter(crate::abi::URGAL_KEY_UP)).unwrap();
                frames.push(presented(&mut host));
            }
            frames
        };

        let cold_left = capture(&[0]).pop().unwrap();
        let cold_right = capture(&[1]).pop().unwrap();
        assert!(
            cold_left != cold_right,
            "both generated font shapes must be visible and distinct"
        );

        let switched = capture(&[0, 1, 2, 0]);
        assert_eq!(switched.len(), 4);
        for (i, expected) in [&cold_left, &cold_right, &cold_right, &cold_left]
            .into_iter()
            .enumerate()
        {
            assert!(
                &switched[i] == expected,
                "new glyphs did not match the selected face at step {i}"
            );
        }
    }

    #[test]
    fn siglus_normal_start_promotes_authored_menu() {
        use crate::fixture::write_siglus_boot_fixture;
        let config = b"#SCREEN_SIZE=320,240\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"title\",0\n";
        for start_wait in [false, true] {
            let dir = TempDir::new("normal-start-menu");
            write_siglus_boot_fixture(&dir.0, "entry", "title", Some(config), start_wait).unwrap();
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let desc = make_create_desc(root.as_ptr());
            // SAFETY: `desc` borrows the live NUL-terminated fixture path.
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            assert_eq!(host.siglus_test_position(), (Some("entry"), -1, false));
            host.step(16_000).unwrap();
            let first = if start_wait {
                (Some("entry"), 1, false)
            } else {
                (Some("title"), -1, false)
            };
            assert_eq!(
                host.siglus_test_position(),
                first,
                "menu script cannot run before its restart frame"
            );
            for _ in 0..3 {
                host.step(16_000).unwrap();
            }
            let expected = if start_wait {
                (Some("entry"), 1, false)
            } else {
                (Some("title"), 7, false)
            };
            assert_eq!(
                host.siglus_test_position(),
                expected,
                "start_wait={start_wait}"
            );
            if start_wait {
                use crate::abi::{
                    URGAL_INPUT_OFFER_ENTER, URGAL_INPUT_SCOPE_HARD_DECIDE,
                    URGAL_INPUT_SCOPE_UNOBSERVED, URGAL_KEY_DOWN, URGAL_KEY_UP,
                };
                use crate::engine_host::InputEvent;
                let offered = host.observe_input().unwrap();
                assert_eq!(offered.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
                let enter = |kind| InputEvent::Key {
                    kind,
                    keycode: 0x0d,
                    scancode: 0,
                    unicode_cp: 0,
                    modifiers: 0,
                };
                host.push_input(enter(URGAL_KEY_DOWN)).unwrap();
                host.step(16_000).unwrap();
                assert_eq!(host.observe_input().unwrap().consumed, 0);
                host.push_input(enter(URGAL_KEY_UP)).unwrap();
                host.step(16_000).unwrap();
                let consumed = host.observe_input().unwrap();
                assert_eq!(
                    (
                        consumed.scope,
                        consumed.consumed,
                        consumed.consumed_wait_sequence
                    ),
                    (
                        URGAL_INPUT_SCOPE_UNOBSERVED,
                        URGAL_INPUT_OFFER_ENTER,
                        offered.wait_sequence
                    )
                );
                assert_eq!(host.siglus_test_position(), (Some("title"), -1, false));
                host.step(16_000).unwrap();
                let successor = host.observe_input().unwrap();
                assert_eq!(successor.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
                assert!(successor.wait_sequence > offered.wait_sequence);
                assert_eq!(successor.consumed, 0);
                assert_eq!(host.siglus_test_position(), (Some("title"), 7, false));
            }
        }
    }

    #[test]
    fn siglus_ordinary_pending_input_keeps_ordered_release_and_motion_paths() {
        use crate::abi::*;
        use crate::engine_host::InputEvent;
        let dir = TempDir::new("ordinary-input-burst");
        crate::fixture::write_siglus_observe_inputs_fixture(&dir.0, false).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.viewport_width = 160;
        desc.viewport_height = 120;
        desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        let key = |kind, keycode| InputEvent::Key {
            kind,
            keycode,
            scancode: 0,
            unicode_cp: 0,
            modifiers: 0,
        };
        let pointer = |kind, x| InputEvent::Pointer {
            kind,
            x,
            y: 60.0,
            button: URGAL_MOUSE_BUTTON_LEFT,
            wheel_delta_x: 0.0,
            wheel_delta_y: 0.0,
            modifiers: 0,
        };
        for is_pointer in [false, true] {
            for moves in [0, 255, 256, 320, 4096] {
                let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
                host.step(16_000).unwrap();
                let before = host.observe_input().unwrap();
                assert_eq!(before.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
                assert_eq!(
                    before.offers,
                    URGAL_INPUT_OFFER_ENTER | URGAL_INPUT_OFFER_PRIMARY_POINTER
                );
                host.push_input(if is_pointer {
                    pointer(URGAL_POINTER_DOWN, 80.0)
                } else {
                    key(URGAL_KEY_DOWN, 0x0d)
                })
                .unwrap();
                host.step(16_000).unwrap();
                let held = host.observe_input().unwrap();
                assert_eq!(
                    (held.wait_sequence, held.consumed),
                    (before.wait_sequence, 0)
                );
                host.push_input(if is_pointer {
                    pointer(URGAL_POINTER_UP, 80.0)
                } else {
                    key(URGAL_KEY_UP, 0x0d)
                })
                .unwrap();
                for i in 0..moves {
                    // Interleave another ordinary physical key and actual
                    // cursor motion; neither may replace the earlier release.
                    if i == 16 {
                        host.push_input(key(URGAL_KEY_DOWN, 0x41)).unwrap();
                    }
                    if i == 32 {
                        host.push_input(key(URGAL_KEY_UP, 0x41)).unwrap();
                    }
                    host.push_input(pointer(URGAL_POINTER_MOVE, 80.0 + (i % 2) as f32))
                        .unwrap();
                }
                assert!(matches!(
                    host.observe_input(),
                    Err(URGAL_CORE_ERR_NOT_FOUND)
                ));
                let step = host.step(16_000).unwrap();
                assert_eq!(step.frame_index, held.frame_index + 1);
                let after = host.observe_input().unwrap();
                assert!(after.wait_sequence > before.wait_sequence);
                assert_eq!(after.consumed_wait_sequence, before.wait_sequence);
                assert_eq!(
                    after.consumed,
                    if is_pointer {
                        URGAL_INPUT_OFFER_PRIMARY_POINTER
                    } else {
                        URGAL_INPUT_OFFER_ENTER
                    }
                );
                host.step(16_000).unwrap();
                assert_eq!(host.observe_input().unwrap().consumed, 0);
                host.shutdown();
            }
        }
        // A real excursion outside the mapped viewport invalidates the
        // held pointer receipt even if it returns and gameplay advances.
        // Dropping/coalescing the first move would fabricate a receipt.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        host.step(16_000).unwrap();
        let before = host.observe_input().unwrap();
        host.push_input(pointer(URGAL_POINTER_DOWN, 80.0)).unwrap();
        host.step(16_000).unwrap();
        host.push_input(pointer(URGAL_POINTER_MOVE, -0.25)).unwrap();
        for _ in 0..320 {
            host.push_input(pointer(URGAL_POINTER_MOVE, 80.0)).unwrap();
        }
        host.push_input(pointer(URGAL_POINTER_UP, 80.0)).unwrap();
        host.step(16_000).unwrap();
        let after = host.observe_input().unwrap();
        assert!(after.wait_sequence > before.wait_sequence);
        assert_eq!((after.consumed, after.consumed_wait_sequence), (0, 0));
        host.shutdown();
    }

    #[test]
    fn siglus_ordinary_pending_input_budget_refuses_entire_batch_before_step() {
        use crate::abi::*;
        use crate::engine_host::{InputEvent, MAX_INPUT_QUEUE_EVENTS};
        let dir = TempDir::new("ordinary-input-budget");
        crate::fixture::write_siglus_observe_inputs_fixture(&dir.0, false).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.viewport_width = 160;
        desc.viewport_height = 120;
        desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        let key = |kind| InputEvent::Key {
            kind,
            keycode: 0x0d,
            scancode: 0,
            unicode_cp: 0,
            modifiers: 0,
        };
        let movement = InputEvent::Pointer {
            kind: URGAL_POINTER_MOVE,
            x: 80.0,
            y: 60.0,
            button: 0,
            wheel_delta_x: 0.0,
            wheel_delta_y: 0.0,
            modifiers: 0,
        };
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        host.step(16_000).unwrap();
        let before = host.observe_input().unwrap();
        assert_eq!(before.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
        let (_, line, halted) = host.siglus_test_position();
        host.push_input(key(URGAL_KEY_DOWN)).unwrap();
        host.push_input(key(URGAL_KEY_UP)).unwrap();
        for _ in 2..MAX_INPUT_QUEUE_EVENTS {
            host.push_input(movement).unwrap();
        }
        assert!(matches!(
            host.push_input(movement),
            Err(URGAL_CORE_ERR_OUT_OF_MEM)
        ));
        assert!(matches!(
            host.push_input(key(URGAL_KEY_UP)),
            Err(URGAL_CORE_ERR_OUT_OF_MEM)
        ));
        assert!(matches!(
            host.observe_input(),
            Err(URGAL_CORE_ERR_NOT_FOUND)
        ));
        assert!(matches!(
            host.observe_selbtn(),
            Err(URGAL_CORE_ERR_NOT_FOUND)
        ));
        assert!(matches!(
            host.observe_group(false),
            Err(URGAL_CORE_ERR_NOT_FOUND)
        ));
        assert!(matches!(
            host.observe_mwnd(false),
            Err(URGAL_CORE_ERR_NOT_FOUND)
        ));
        for _ in 0..2 {
            assert!(matches!(host.step(16_000), Err(URGAL_CORE_ERR_OUT_OF_MEM)));
        }
        let (_, after_line, after_halted) = host.siglus_test_position();
        assert_eq!((after_line, after_halted), (line, halted));
        assert!(
            host.last_error()
                .to_str()
                .unwrap()
                .contains("input queue resource budget exhausted")
        );
        host.shutdown();
        drop(host);
        let mut fresh = unsafe { EngineHost::create(&desc) }.unwrap();
        fresh.step(16_000).unwrap();
        let wait = fresh.observe_input().unwrap();
        assert_eq!(wait.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
        fresh.push_input(key(URGAL_KEY_DOWN)).unwrap();
        fresh.push_input(key(URGAL_KEY_UP)).unwrap();
        fresh.step(16_000).unwrap();
        assert_eq!(
            fresh.observe_input().unwrap().consumed_wait_sequence,
            wait.wait_sequence
        );
        fresh.shutdown();
    }

    #[test]
    fn siglus_ordinary_empty_reveal_waits_complete_in_the_same_script_pump() {
        use crate::abi::{
            URGAL_INPUT_SCOPE_HARD_DECIDE, URGAL_INPUT_SCOPE_UNOBSERVED,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
        };
        use crate::fixture::write_siglus_empty_reveal_pump_fixture;
        let dir = TempDir::new("ordinary-empty-reveal-pump");
        write_siglus_empty_reveal_pump_fixture(&dir.0).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        let first = host
            .step(16_000)
            .unwrap_or_else(|e| panic!("generated VM step {e}: {:?}", host.last_error()));
        assert_eq!(
            host.siglus_test_position(),
            (Some("entry"), 5, false),
            "four already-completed reveal waits must not each consume a frame"
        );
        assert_eq!(
            host.observe_input().unwrap().scope,
            URGAL_INPUT_SCOPE_UNOBSERVED
        );
        let view = host.framebuffer_lease(first.frame_index).view;
        let pixels = unsafe { core::slice::from_raw_parts(view.pixels, view.byte_len) };
        let pos = 16 * view.stride_bytes as usize + 16 * 4;
        assert_eq!(&pixels[pos..pos + 3], &[20, 160, 240]);
        host.step(16_000).unwrap();
        assert_eq!(host.siglus_test_position(), (Some("entry"), 6, false));
        assert_eq!(
            host.observe_input().unwrap().scope,
            URGAL_INPUT_SCOPE_HARD_DECIDE
        );
    }

    #[test]
    fn siglus_real_mwnd_choice_keeps_distinct_native_slot_and_release() {
        use crate::abi::*;
        use crate::engine_host::InputEvent;
        let dir = TempDir::new("ordinary-mwnd-choice");
        crate::fixture::write_siglus_mwnd_choice_fixture(&dir.0, false).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        for slot in [0, 2] {
            let mut desc = make_create_desc(root.as_ptr());
            desc.viewport_width = 800;
            desc.viewport_height = 600;
            desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            let mut initial = None;
            for _ in 0..90 {
                host.step(16_000).unwrap();
                let row = host.observe_mwnd(true).unwrap();
                if row.scope == URGAL_MWND_SCOPE_OFFERS && row.choice_count == 2 {
                    initial = Some(row);
                    break;
                }
            }
            let row = initial.unwrap_or_else(|| {
                let last = host.observe_mwnd(true).unwrap();
                panic!("generated real normal MWND choices: position={:?}, scope={} generation={} count={} activity={}",
                    host.siglus_test_position(),last.scope,last.wait_sequence,last.choice_count,host.observe_input().unwrap().runtime_activity);
            });
            assert_eq!(
                host.observe_mwnd(false).unwrap().scope,
                URGAL_MWND_SCOPE_UNADMITTED_WAIT
            );
            assert_eq!(
                row.choices[..2].iter().map(|c| c.slot).collect::<Vec<_>>(),
                [0, 2]
            );
            let choice = *row.choices[..2].iter().find(|c| c.slot == slot).unwrap();
            let send = |host: &mut EngineHost, kind, point: UrgalMwndChoiceV1| {
                host.push_input(InputEvent::Pointer {
                    kind,
                    x: point.x as f32,
                    y: point.y as f32,
                    button: URGAL_MOUSE_BUTTON_LEFT,
                    wheel_delta_x: 0.0,
                    wheel_delta_y: 0.0,
                    modifiers: 0,
                })
                .unwrap();
                assert!(host.observe_mwnd(true).is_err());
                host.step(16_000).unwrap();
            };
            let other = *row.choices[..2].iter().find(|c| c.slot != slot).unwrap();
            // A real down on one MWND row cannot produce a different
            // row's native result or borrowed receipt after motion/release.
            send(&mut host, URGAL_POINTER_MOVE, choice);
            send(&mut host, URGAL_POINTER_DOWN, choice);
            send(&mut host, URGAL_POINTER_MOVE, other);
            send(&mut host, URGAL_POINTER_UP, other);
            let refused = host.observe_mwnd(true).unwrap();
            assert_eq!(
                (refused.delivered_sequence, refused.consumed_sequence),
                (0, 0)
            );
            assert_eq!(refused.wait_sequence, row.wait_sequence);
            send(&mut host, URGAL_POINTER_MOVE, choice);
            let offered = host.observe_mwnd(true).unwrap();
            assert_eq!((offered.hovered_valid, offered.hovered_slot), (1, slot));
            send(&mut host, URGAL_POINTER_DOWN, choice);
            let held = host.observe_mwnd(true).unwrap();
            assert_eq!(
                (held.scope, held.wait_sequence, held.held_slot),
                (URGAL_MWND_SCOPE_HELD, row.wait_sequence, slot)
            );
            send(&mut host, URGAL_POINTER_UP, choice);
            let release = host.observe_mwnd(true).unwrap();
            assert_eq!(
                (release.delivered_sequence, release.delivered_slot),
                (row.wait_sequence, slot)
            );
            assert_eq!(
                (release.consumed_sequence, release.consumed_slot),
                (row.wait_sequence, slot)
            );
            for _ in 0..90 {
                if host.observe_input().unwrap().scope == URGAL_INPUT_SCOPE_HARD_DECIDE {
                    break;
                }
                host.step(16_000).unwrap();
            }
            let input = host.observe_input().unwrap();
            assert_eq!(input.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
            assert_eq!(
                input.offers & URGAL_INPUT_OFFER_ENTER,
                if slot == 0 { 1 } else { 0 }
            );
            host.step(16_000).unwrap();
            let retired = host.observe_mwnd(true).unwrap();
            assert_eq!(
                (retired.delivered_sequence, retired.consumed_sequence),
                (0, 0)
            );
        }
    }

    #[test]
    fn siglus_ordinary_returnmenu_fades_persists_and_restarts_authored_menu() {
        use crate::abi::{
            URGAL_INPUT_SCOPE_HARD_DECIDE, URGAL_INPUT_SCOPE_UNOBSERVED,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
        };
        use crate::fixture::write_siglus_returnmenu_layer_fixture;
        for (with_save, layer) in [(false, 0), (true, 0), (false, -3), (true, 3)] {
            let dir = TempDir::new("ordinary-returnmenu");
            let save = TempDir::new("ordinary-returnmenu-save");
            write_siglus_returnmenu_layer_fixture(&dir.0, false, layer).unwrap();
            let source = [
                fs::read(dir.0.join("Scene.pck")).unwrap(),
                fs::read(dir.0.join("Gameexe.ini")).unwrap(),
            ];
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let save_root = CString::new(save.0.to_str().unwrap()).unwrap();
            let mut desc = make_create_desc(root.as_ptr());
            if with_save {
                desc.save_root_utf8 = save_root.as_ptr();
            }
            desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
            // SAFETY: Both paths live throughout the owner-thread host lifetime.
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            let pixel = |host: &EngineHost, frame| {
                let lease = host.framebuffer_lease(frame);
                let view = lease.view;
                assert_eq!((view.width, view.height), (160, 120));
                // SAFETY: This point is inside the retained complete 160x120 framebuffer.
                let pixels = unsafe { core::slice::from_raw_parts(view.pixels, view.byte_len) };
                let pos = 16 * view.stride_bytes as usize + 16 * 4;
                [pixels[pos], pixels[pos + 1], pixels[pos + 2]]
            };
            let first = host.step(16_000).unwrap();
            assert_eq!(host.siglus_test_position(), (Some("entry"), 1, false));
            let red = pixel(&host, first.frame_index);
            assert_eq!(red, [224, 32, 64]);
            assert_eq!(
                host.siglus_test_pending_return(),
                None,
                "host must consume the exact authored RETURNMENU request"
            );
            assert_eq!(
                host.siglus_test_wipe(),
                None,
                "old scene is presented before game-end wipe starts"
            );
            let input = host.observe_input().unwrap();
            assert_eq!(input.scope, URGAL_INPUT_SCOPE_UNOBSERVED);
            assert_eq!(
                input.runtime_activity,
                crate::abi::URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION
            );
            assert_eq!(save.0.join("global.sav").exists(), with_save);
            assert_eq!(save.0.join("config.sav").exists(), with_save);
            let mut progress = Vec::new();
            let mut wipe_pixels = Vec::new();
            let mut restarted = false;
            let mut ready = false;
            for _ in 0..14 {
                let step = host.step(16_000).unwrap();
                let pos = host.siglus_test_position();
                assert_ne!(
                    pos,
                    (Some("entry"), 2, false),
                    "host skipped the authored procedure boundary"
                );
                assert_eq!(host.siglus_test_pending_return(), None);
                if let Some((ty, duration, amount)) = host.siglus_test_wipe() {
                    assert_eq!((ty, duration), (0, 96));
                    progress.push(amount);
                    wipe_pixels.push(pixel(&host, step.frame_index));
                    assert_eq!(pos, (Some("entry"), 1, false));
                    let input = host.observe_input().unwrap();
                    assert_eq!(input.scope, URGAL_INPUT_SCOPE_UNOBSERVED);
                    assert_eq!(
                        input.runtime_activity,
                        crate::abi::URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION
                    );
                }
                if pos == (Some("title"), -1, false) {
                    restarted = true;
                    assert_eq!(
                        host.observe_input().unwrap().scope,
                        URGAL_INPUT_SCOPE_UNOBSERVED
                    );
                }
                if pos == (Some("title"), 7, false) {
                    assert!(
                        restarted,
                        "normal return must present a restart frame before menu script"
                    );
                    assert_eq!(pixel(&host, step.frame_index), [64, 32, 224]);
                    let input = host.observe_input().unwrap();
                    assert_eq!(input.scope, URGAL_INPUT_SCOPE_HARD_DECIDE);
                    assert_eq!(
                        input.runtime_activity,
                        crate::abi::URGAL_INPUT_ACTIVITY_KEY_WAIT
                    );
                    ready = true;
                    break;
                }
            }
            assert!(progress.len() >= 3 && progress.windows(2).all(|w| w[0] <= w[1]));
            assert!(progress.windows(2).any(|w| w[0] < w[1]));
            assert!(
                wipe_pixels.windows(2).any(|w| w[0] != w[1]),
                "actual submitted pixels did not fade on authored layer {layer}"
            );
            assert!(restarted && ready);
            assert!(
                !dir.0.join("savedata").exists(),
                "game directory must stay unchanged"
            );
            assert_eq!(
                source,
                [
                    fs::read(dir.0.join("Scene.pck")).unwrap(),
                    fs::read(dir.0.join("Gameexe.ini")).unwrap()
                ]
            );
        }
    }

    #[test]
    fn siglus_ordinary_target_restart_warning_is_not_a_menu_return() {
        use crate::fixture::write_siglus_returnmenu_fixture;
        use siglus_scene_vm::runtime::globals::SyscomPendingProcKind;
        let dir = TempDir::new("ordinary-target-warning");
        write_siglus_returnmenu_fixture(&dir.0, true).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: Generated fixture path is NUL-terminated and stays alive.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        for _ in 0..4 {
            host.step(16_000).unwrap();
            assert_eq!(host.siglus_test_position(), (Some("entry"), 1, false));
            assert_eq!(
                host.siglus_test_pending_return(),
                Some((SyscomPendingProcKind::RestartScene, true))
            );
            assert_eq!(host.siglus_test_wipe(), None);
            let input = host.observe_input().unwrap();
            assert_eq!(input.scope, crate::abi::URGAL_INPUT_SCOPE_UNOBSERVED);
            assert_eq!(
                input.runtime_activity,
                crate::abi::URGAL_INPUT_ACTIVITY_HOST_RESTART_SCENE
            );
        }
        assert!(!dir.0.join("savedata").exists());
    }

    #[test]
    fn siglus_native_frame_boundary_progress_has_no_fake_input_scope() {
        use crate::abi::{URGAL_INPUT_ACTIVITY_FRAME_WAIT, URGAL_INPUT_SCOPE_UNOBSERVED};
        use crate::fixture::write_siglus_activity_progress_fixture;
        let dir = TempDir::new("ordinary-native-progress");
        write_siglus_activity_progress_fixture(&dir.0).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: Generated fixture path remains alive on the owner thread.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        let mut previous = 0;
        for _ in 0..5 {
            let step = host.step(16_000).unwrap();
            let input = host.observe_input().unwrap();
            assert_eq!(input.frame_index, step.frame_index);
            assert_eq!(input.scope, URGAL_INPUT_SCOPE_UNOBSERVED);
            assert_eq!(input.runtime_activity, URGAL_INPUT_ACTIVITY_FRAME_WAIT);
            assert_eq!(input.offers, 0);
            assert!(input.proc_generation > previous);
            previous = input.proc_generation;
            assert!(!host.siglus_test_position().2);
        }
    }

    #[test]
    fn siglus_native_timed_wait_survives_unverified_cpu_visuals() {
        use crate::abi::{
            URGAL_INPUT_ACTIVITY_TIME_WAIT, URGAL_INPUT_SCOPE_UNOBSERVED,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER, URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE,
        };
        let dir = TempDir::new("ordinary-native-omitted-activity");
        crate::fixture::write_siglus_activity_omitted_wait_fixture(&dir.0).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        // SAFETY: Generated fixture path is live on the owner thread.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        for _ in 0..3 {
            let step = host.step(16_000).unwrap();
            assert_ne!(step.flags & URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE, 0);
            let input = host.observe_input().unwrap();
            assert_eq!(input.frame_index, step.frame_index);
            assert_eq!(input.runtime_activity, URGAL_INPUT_ACTIVITY_TIME_WAIT);
            assert_eq!(input.scope, URGAL_INPUT_SCOPE_UNOBSERVED);
            assert_eq!(input.offers, 0);
        }
    }

    #[test]
    fn siglus_returnmenu_vfs_sidecar_stays_inside_each_owned_save_root() {
        use crate::abi::URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        use crate::fixture::write_siglus_returnmenu_fixture;
        let dir = TempDir::new("generated-vfs-returnmenu-sidecar");
        write_siglus_returnmenu_fixture(&dir.0, false).unwrap();
        let generated = BTreeMap::from([
            (
                "Scene.pck".to_owned(),
                fs::read(dir.0.join("Scene.pck")).unwrap(),
            ),
            (
                "Gameexe.ini".to_owned(),
                fs::read(dir.0.join("Gameexe.ini")).unwrap(),
            ),
        ]);
        let mut a = MockVfsStore {
            files: generated.clone(),
            ..Default::default()
        };
        let mut b = MockVfsStore {
            files: generated.clone(),
            ..Default::default()
        };
        let mut no_save = MockVfsStore {
            files: generated,
            ..Default::default()
        };
        let a_table = make_mock_vfs(&mut a);
        let b_table = make_mock_vfs(&mut b);
        let no_save_table = make_mock_vfs(&mut no_save);
        let a_game = CString::new("content://example.test/generated/a").unwrap();
        let b_game = CString::new("content://example.test/generated/b").unwrap();
        let no_save_game = CString::new("content://example.test/generated/no-save").unwrap();
        let a_save = CString::new("generated-owned-a-save").unwrap();
        let b_save = CString::new("generated-owned-b-save").unwrap();
        let mut a_desc = make_create_desc(a_game.as_ptr());
        a_desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        a_desc.save_root_utf8 = a_save.as_ptr();
        a_desc.vfs = &a_table;
        let mut b_desc = make_create_desc(b_game.as_ptr());
        b_desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        b_desc.save_root_utf8 = b_save.as_ptr();
        b_desc.vfs = &b_table;
        let mut no_desc = make_create_desc(no_save_game.as_ptr());
        no_desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        no_desc.save_root_utf8 = core::ptr::null();
        no_desc.vfs = &no_save_table;
        // SAFETY: Each generated VFS store and callback table outlives its own
        // host; all VM operations stay on the creator thread.
        let mut a_host = unsafe { EngineHost::create(&a_desc) }.unwrap();
        let mut b_host = unsafe { EngineHost::create(&b_desc) }.unwrap();
        let mut no_host = unsafe { EngineHost::create(&no_desc) }.unwrap();
        const SIDECAR: &str = "@save/twitter_state.dat";
        a_host.step(16_000).unwrap();
        assert!(
            a.files.contains_key("@save/global.sav"),
            "normal RETURNMENU did not save"
        );
        assert!(
            a.files.contains_key(SIDECAR),
            "sidecar escaped the normal VFS save root"
        );
        assert!(!b.files.contains_key(SIDECAR) && !no_save.files.contains_key(SIDECAR));
        for _ in 0..14 {
            a_host.step(16_000).unwrap();
            no_host.step(16_000).unwrap();
        }
        assert_eq!(a_host.siglus_test_position(), (Some("title"), 7, false));
        assert_eq!(no_host.siglus_test_position(), (Some("title"), 7, false));
        assert!(!no_save.files.keys().any(|p| p.starts_with("@save")));
        b_host.step(16_000).unwrap();
        assert!(b.files.contains_key("@save/global.sav") && b.files.contains_key(SIDECAR));
        a_host.shutdown();
        drop(a_host);
        let reads_before = a
            .read_paths
            .iter()
            .filter(|p| p.as_str() == SIDECAR)
            .count();
        let mut reopened = unsafe { EngineHost::create(&a_desc) }.unwrap();
        // Observe the actual provider read; do not inspect or log sidecar bytes.
        assert_eq!(
            a.read_paths
                .iter()
                .filter(|p| p.as_str() == SIDECAR)
                .count(),
            reads_before + 1
        );
        assert!(!b.read_paths.iter().any(|p| p == SIDECAR));
        assert!(!no_save.read_paths.iter().any(|p| p == SIDECAR));
        reopened.shutdown();
        b_host.shutdown();
        no_host.shutdown();
    }

    #[test]
    fn siglus_normal_returnmenu_keeps_existing_owned_global_and_config_save() {
        use crate::fixture::write_siglus_returnmenu_fixture;
        use siglus_scene_vm::original_save::with_host_save_dir;
        use siglus_scene_vm::runtime::{
            CommandContext,
            forms::{codes, syscom},
        };
        let dir = TempDir::new("ordinary-existing-save-game");
        let save = TempDir::new("ordinary-existing-save-root");
        write_siglus_returnmenu_fixture(&dir.0, false).unwrap();
        // Only generated data, using the same upstream normal save writer.
        let mut seeded = CommandContext::new(dir.0.clone());
        seeded
            .globals
            .int_lists
            .get_mut(&(codes::ELM_GLOBAL_G as u32))
            .unwrap()[7] = 123;
        let mut cfg = syscom::config_state_for_save(&seeded);
        cfg.message_speed = 31;
        cfg.sound_user_volume[0] = 87;
        syscom::apply_config_dialog_state(&mut seeded, cfg);
        with_host_save_dir(&save.0, || syscom::write_global_save(&seeded));
        assert!(save.0.join("global.sav").is_file());
        assert!(save.0.join("config.sav").is_file());
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let save_root = CString::new(save.0.to_str().unwrap()).unwrap();
        let mut desc = make_create_desc(root.as_ptr());
        desc.save_root_utf8 = save_root.as_ptr();
        // SAFETY: Both fixture paths are NUL-terminated and remain live.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        assert_eq!(
            host.siglus_test_save_markers(),
            (123, 31, 87),
            "ordinary startup must load the existing owned save before any local restart"
        );
        for _ in 0..12 {
            host.step(16_000).unwrap();
        }
        assert_eq!(host.siglus_test_position(), (Some("title"), 7, false));
        assert_eq!(host.siglus_test_save_markers(), (123, 31, 87));
        let mut reopened = CommandContext::new(dir.0.clone());
        with_host_save_dir(&save.0, || syscom::load_global_save(&mut reopened)).unwrap();
        let cfg = syscom::config_state_for_save(&reopened);
        assert_eq!(
            reopened.globals.int_lists[&(codes::ELM_GLOBAL_G as u32)][7],
            123
        );
        assert_eq!((cfg.message_speed, cfg.sound_user_volume[0]), (31, 87));
        assert!(!dir.0.join("savedata").exists());
    }

    #[test]
    fn siglus_normal_start_respects_authored_menu_label() {
        use crate::fixture::write_siglus_boot_fixture;
        let config = b"#SCREEN_SIZE=320,240\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"title\",1\n";
        let dir = TempDir::new("normal-menu-label");
        write_siglus_boot_fixture(&dir.0, "entry", "title", Some(config), false).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: `desc` borrows the live NUL-terminated fixture path.
        let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
        host.step(16_000).unwrap();
        assert_eq!(host.siglus_test_position(), (Some("title"), -1, false));
        host.step(16_000).unwrap();
        assert_eq!(host.siglus_test_position(), (Some("title"), 9, false));
    }

    #[test]
    fn siglus_normal_start_refuses_absent_authored_target() {
        use crate::fixture::write_siglus_boot_fixture;
        let config = b"#SCREEN_SIZE=320,240\n#START_SCENE=\"absent\",0\n#MENU_SCENE=\"title\",0\n";
        let dir = TempDir::new("normal-start-absent");
        write_siglus_boot_fixture(&dir.0, "entry", "title", Some(config), true).unwrap();
        let root = CString::new(dir.0.to_str().unwrap()).unwrap();
        let desc = make_create_desc(root.as_ptr());
        // SAFETY: `desc` borrows the live NUL-terminated fixture path.
        let opened = unsafe { EngineHost::create(&desc) };
        assert!(
            opened.is_err(),
            "unmatched authored START_SCENE silently entered index zero"
        );
    }

    #[test]
    fn siglus_normal_absent_menu_refuses_only_at_real_start_completion() {
        use crate::fixture::write_siglus_boot_fixture;
        let config = b"#SCREEN_SIZE=320,240\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"absent\",0\n";
        for start_wait in [false, true] {
            let dir = TempDir::new("normal-menu-absent");
            write_siglus_boot_fixture(&dir.0, "entry", "other", Some(config), start_wait).unwrap();
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let desc = make_create_desc(root.as_ptr());
            // SAFETY: `desc` borrows the live NUL-terminated fixture path.
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            if start_wait {
                assert!(
                    host.step(16_000).is_ok(),
                    "live start must not require menu yet"
                );
                assert_eq!(host.siglus_test_position(), (Some("entry"), 1, false));
            } else {
                assert_eq!(
                    host.step(16_000).unwrap_err(),
                    crate::abi::URGAL_CORE_ERR_INTERNAL
                );
                assert!(
                    host.last_error()
                        .to_string_lossy()
                        .contains("scene not found: absent")
                );
            }
        }
    }

    #[cfg(not(feature = "configured-only-resources"))]
    #[test]
    fn siglus_normal_missing_or_unreadable_config_uses_named_defaults() {
        use crate::fixture::write_siglus_boot_fixture;
        for config in [None, Some(&b"\xff"[..])] {
            let dir = TempDir::new("normal-defaults");
            write_siglus_boot_fixture(&dir.0, "_start", "_menu", config, false).unwrap();
            let root = CString::new(dir.0.to_str().unwrap()).unwrap();
            let desc = make_create_desc(root.as_ptr());
            // SAFETY: `desc` borrows the live NUL-terminated fixture path.
            let mut host = unsafe { EngineHost::create(&desc) }.unwrap();
            for _ in 0..4 {
                host.step(16_000).unwrap();
            }
            assert_eq!(host.siglus_test_position(), (Some("_menu"), 7, false));
        }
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
    fn uk2_and_empty_dirs_fail_closed() {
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

            assert_eq!(
                (api.create.unwrap())(&uk2_desc, &mut inst),
                URGAL_CORE_ERR_UNSUPPORTED
            );
            assert!(inst.is_null());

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
    fn saf_virtual_vfs_detects_and_refuses_uk2() {
        // Pure in-memory Android SAF URI with ZERO files on local OS disk.
        let mut mes = Vec::with_capacity(24);
        mes.extend_from_slice(b"<< UK2 TEXT Ver1.00 >>\0");
        mes.push(0x00);
        let mut store = MockVfsStore {
            files: BTreeMap::new(),
            archives: BTreeMap::new(),
            ..Default::default()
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
            assert_eq!(
                (api.create.unwrap())(&desc, &mut inst),
                URGAL_CORE_ERR_UNSUPPORTED
            );
            assert!(inst.is_null());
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
