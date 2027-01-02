// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Strict `#[repr(C)]` FFI definitions matching `native/include/urgal_vfs_api.h`
//! and `native/include/urgal_core_api.h` byte-for-byte.

use core::ffi::{c_char, c_void};
use core::mem::size_of;

// ---------------------------------------------------------------------------
// Layer 1 — Urgal Universal VFS C ABI (`urgal_vfs_api.h`)
// ---------------------------------------------------------------------------

pub const URGAL_VFS_ABI_VERSION_1: u32 = 1;

pub const URGAL_VFS_FLAG_READONLY: u32 = 1 << 0;
pub const URGAL_VFS_FLAG_FROM_OVERLAY_PATCH: u32 = 1 << 1;

pub const URGAL_VFS_KIND_NONE: u32 = 0;
pub const URGAL_VFS_KIND_FILE: u32 = 1;
pub const URGAL_VFS_KIND_DIR: u32 = 2;

pub const URGAL_VFS_SEEK_SET: u32 = 0;
pub const URGAL_VFS_SEEK_CUR: u32 = 1;
pub const URGAL_VFS_SEEK_END: u32 = 2;

#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct UrgalVfsStat {
    pub kind: u32,
    pub flags: u32,
    pub size_bytes: u64,
    pub mtime_unix_ms: i64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalVfsFileHandle {
    pub opaque: *mut c_void,
}

impl Default for UrgalVfsFileHandle {
    fn default() -> Self {
        Self {
            opaque: core::ptr::null_mut(),
        }
    }
}

pub type UrgalVfsDirEntryCb = unsafe extern "C" fn(
    user_data: *mut c_void,
    name_utf8: *const c_char,
    name_len: u32,
    kind: u32,
) -> i32;

pub type UrgalVfsAllocCb =
    unsafe extern "C" fn(user_data: *mut c_void, len: usize, out_ptr: *mut *mut u8) -> i32;

pub type UrgalVfsStatFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    out_stat: *mut UrgalVfsStat,
) -> i32;

pub type UrgalVfsReadDirFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    cb: Option<UrgalVfsDirEntryCb>,
    cb_user_data: *mut c_void,
) -> i32;

pub type UrgalVfsOpenReadFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    out_handle: *mut UrgalVfsFileHandle,
) -> i32;

pub type UrgalVfsFileReadFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    handle: UrgalVfsFileHandle,
    dst: *mut u8,
    len: usize,
) -> i64;

pub type UrgalVfsFileSeekFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    handle: UrgalVfsFileHandle,
    offset: i64,
    origin: u32,
) -> i64;

pub type UrgalVfsFileCloseFn = unsafe extern "C" fn(ctx: *mut c_void, handle: UrgalVfsFileHandle);

pub type UrgalVfsReadAllFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    alloc_cb: Option<UrgalVfsAllocCb>,
    cb_user_data: *mut c_void,
) -> i32;

pub type UrgalVfsReadArchiveEntryFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    archive_id_utf8: *const c_char,
    inner_path_utf8: *const c_char,
    alloc_cb: Option<UrgalVfsAllocCb>,
    cb_user_data: *mut c_void,
) -> i32;

pub type UrgalVfsWriteAllFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    data: *const u8,
    len: usize,
) -> i32;

pub type UrgalVfsCreateDirAllFn =
    unsafe extern "C" fn(ctx: *mut c_void, path_utf8: *const c_char) -> i32;

pub type UrgalVfsRemoveFileFn =
    unsafe extern "C" fn(ctx: *mut c_void, path_utf8: *const c_char) -> i32;

pub type UrgalVfsRemoveDirAllFn =
    unsafe extern "C" fn(ctx: *mut c_void, path_utf8: *const c_char) -> i32;

pub type UrgalVfsCanonicalizeFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    out_buf: *mut c_char,
    out_cap: usize,
    out_len: *mut usize,
) -> i32;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalVfsV1 {
    pub abi_version: u32,
    pub struct_size: u32,
    pub ctx: *mut c_void,
    pub stat: Option<UrgalVfsStatFn>,
    pub read_dir: Option<UrgalVfsReadDirFn>,
    pub open_read: Option<UrgalVfsOpenReadFn>,
    pub file_read: Option<UrgalVfsFileReadFn>,
    pub file_seek: Option<UrgalVfsFileSeekFn>,
    pub file_close: Option<UrgalVfsFileCloseFn>,
    pub read_all: Option<UrgalVfsReadAllFn>,
    pub read_archive_entry: Option<UrgalVfsReadArchiveEntryFn>,
    pub write_all: Option<UrgalVfsWriteAllFn>,
    pub create_dir_all: Option<UrgalVfsCreateDirAllFn>,
    pub remove_file: Option<UrgalVfsRemoveFileFn>,
    pub remove_dir_all: Option<UrgalVfsRemoveDirAllFn>,
    pub canonicalize: Option<UrgalVfsCanonicalizeFn>,
}

// Optional owner-issued native descriptor extension. V1 stays an unchanged
// prefix, so older cores/hosts can continue using the same ABI.
pub const URGAL_VFS_OWNED_READ_VERSION_1: u32 = 1;
pub const URGAL_VFS_NATIVE_HANDLE_NONE: u32 = 0;
pub const URGAL_VFS_NATIVE_HANDLE_POSIX_FD: u32 = 1;
pub const URGAL_VFS_NATIVE_HANDLE_WIN32: u32 = 2;
pub const URGAL_VFS_OWNED_READ_UNSUPPORTED: i32 = -95;

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct UrgalVfsOwnedReadV1 {
    pub struct_size: u32,
    pub handle_kind: u32,
    pub size_bytes: u64,
    pub native_handle: usize,
}

pub type UrgalVfsOpenOwnedReadFn = unsafe extern "C" fn(
    ctx: *mut c_void,
    path_utf8: *const c_char,
    out_file: *mut UrgalVfsOwnedReadV1,
) -> i32;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalVfsOwnedReadApiV1 {
    pub base: UrgalVfsV1,
    pub owned_read_version: u32,
    pub owned_read_reserved: u32,
    pub open_owned_read: Option<UrgalVfsOpenOwnedReadFn>,
}

pub const URGAL_VFS_SAVE_WRITER_VERSION_1: u32 = 1;
pub const URGAL_VFS_SAVE_WRITER_BUSY: i32 = -16;
pub const URGAL_VFS_SAVE_WRITER_UNSUPPORTED: i32 = -95;
pub type UrgalVfsAcquireSaveWriterFn = unsafe extern "C" fn(*mut c_void, *mut u64) -> i32;
pub type UrgalVfsReleaseSaveWriterFn = unsafe extern "C" fn(*mut c_void, u64) -> i32;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalVfsSaveWriterApiV1 {
    pub owned_read: UrgalVfsOwnedReadApiV1,
    pub save_writer_version: u32,
    pub save_writer_reserved: u32,
    pub acquire_save_writer: Option<UrgalVfsAcquireSaveWriterFn>,
    pub release_save_writer: Option<UrgalVfsReleaseSaveWriterFn>,
}

pub fn validate_vfs_v1(api: &UrgalVfsV1) -> bool {
    if api.abi_version != URGAL_VFS_ABI_VERSION_1 {
        return false;
    }
    if (api.struct_size as usize) < size_of::<UrgalVfsV1>() {
        return false;
    }
    api.stat.is_some()
        && api.read_dir.is_some()
        && api.open_read.is_some()
        && api.file_read.is_some()
        && api.file_seek.is_some()
        && api.file_close.is_some()
}

// ---------------------------------------------------------------------------
// Layer 2 — Urgal Dynamic Core C ABI (`urgal_core_api.h`)
// ---------------------------------------------------------------------------

pub const URGAL_CORE_ABI_VERSION_1: u32 = 1;

pub const URGAL_CORE_OK: i32 = 0;
pub const URGAL_CORE_ERR_INVALID_ARG: i32 = -1;
pub const URGAL_CORE_ERR_UNSUPPORTED: i32 = -2;
pub const URGAL_CORE_ERR_NOT_FOUND: i32 = -3;
pub const URGAL_CORE_ERR_IO: i32 = -4;
pub const URGAL_CORE_ERR_OUT_OF_MEM: i32 = -5;
pub const URGAL_CORE_ERR_ABI_MISMATCH: i32 = -6;
pub const URGAL_CORE_ERR_INTERNAL: i32 = -7;

pub const URGAL_ENGINE_UNKNOWN: u32 = 0;
pub const URGAL_ENGINE_SIGLUS: u32 = 1;
pub const URGAL_ENGINE_ENTIS_GLS: u32 = 2;
pub const URGAL_ENGINE_KOGADO_HY: u32 = 3;
pub const URGAL_ENGINE_ETHORNELL: u32 = 4;
pub const URGAL_ENGINE_MOCK: u32 = 1000;

pub const URGAL_NLS_SHIFT_JIS: u32 = 0;
pub const URGAL_NLS_GBK: u32 = 1;
pub const URGAL_NLS_BIG5: u32 = 2;
pub const URGAL_NLS_EUC_KR: u32 = 3;
pub const URGAL_NLS_UTF8: u32 = 4;
pub const URGAL_NLS_WINDOWS_1252: u32 = 5;

pub const URGAL_RENDER_MODE_CPU_FRAMEBUFFER: u32 = 0;
pub const URGAL_RENDER_MODE_RENDER_IR: u32 = 1;
pub const URGAL_RENDER_MODE_HYBRID: u32 = 2;

pub const fn urgal_render_mode_bit(mode: u32) -> u32 {
    1u32 << mode
}

pub const URGAL_RENDER_MODE_KNOWN_MASK: u32 =
    urgal_render_mode_bit(URGAL_RENDER_MODE_CPU_FRAMEBUFFER)
        | urgal_render_mode_bit(URGAL_RENDER_MODE_RENDER_IR)
        | urgal_render_mode_bit(URGAL_RENDER_MODE_HYBRID);

pub const URGAL_PIXEL_FORMAT_RGBA8888: u32 = 0;
pub const URGAL_PIXEL_FORMAT_BGRA8888: u32 = 1;
pub const URGAL_PIXEL_FORMAT_RGB888: u32 = 2;
pub const URGAL_PIXEL_FORMAT_R8: u32 = 3;

pub const URGAL_LOG_TRACE: u32 = 0;
pub const URGAL_LOG_DEBUG: u32 = 1;
pub const URGAL_LOG_INFO: u32 = 2;
pub const URGAL_LOG_WARN: u32 = 3;
pub const URGAL_LOG_ERROR: u32 = 4;

pub const URGAL_POINTER_MOVE: u32 = 0;
pub const URGAL_POINTER_DOWN: u32 = 1;
pub const URGAL_POINTER_UP: u32 = 2;
pub const URGAL_POINTER_WHEEL: u32 = 3;

pub const URGAL_MOUSE_BUTTON_NONE: u32 = 0;
pub const URGAL_MOUSE_BUTTON_LEFT: u32 = 1;
pub const URGAL_MOUSE_BUTTON_RIGHT: u32 = 2;
pub const URGAL_MOUSE_BUTTON_MIDDLE: u32 = 3;

pub const URGAL_KEY_UP: u32 = 0;
pub const URGAL_KEY_DOWN: u32 = 1;
pub const URGAL_KEY_REPEAT: u32 = 2;

pub const URGAL_INPUT_MOD_SHIFT: u32 = 1 << 0;
pub const URGAL_INPUT_MOD_CTRL: u32 = 1 << 1;
pub const URGAL_INPUT_MOD_ALT: u32 = 1 << 2;
pub const URGAL_INPUT_MOD_META: u32 = 1 << 3;

pub const URGAL_STEP_FLAG_FRAME_DIRTY: u32 = 1 << 0;
pub const URGAL_STEP_FLAG_IR_DIRTY: u32 = 1 << 1;
pub const URGAL_STEP_FLAG_AUDIO_ACTIVE: u32 = 1 << 2;
pub const URGAL_STEP_FLAG_QUIT_REQUESTED: u32 = 1 << 3;
/// The available CPU frame omits at least one visible E-mote draw.
pub const URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE: u32 = 1 << 4;
pub const URGAL_STEP_FLAG_HOST_INTERACTION_PENDING: u32 = 1 << 6;

#[repr(C)]
pub struct UrgalCoreInstance {
    _private: [u8; 0],
}

pub type UrgalHostLogFn = unsafe extern "C" fn(
    user_data: *mut c_void,
    level: u32,
    msg_utf8: *const c_char,
    msg_len: usize,
);

pub type UrgalHostSetWindowTitleFn =
    unsafe extern "C" fn(user_data: *mut c_void, title_utf8: *const c_char, title_len: usize);

pub type UrgalHostRequestQuitFn = unsafe extern "C" fn(user_data: *mut c_void, exit_code: i32);

pub type UrgalHostMonotonicTimeUsFn = unsafe extern "C" fn(user_data: *mut c_void) -> u64;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalHostCallbacksV1 {
    pub struct_size: u32,
    pub reserved: u32,
    pub user_data: *mut c_void,
    pub log: Option<UrgalHostLogFn>,
    pub set_window_title: Option<UrgalHostSetWindowTitleFn>,
    pub request_quit: Option<UrgalHostRequestQuitFn>,
    pub monotonic_time_us: Option<UrgalHostMonotonicTimeUsFn>,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalCreateDescV1 {
    pub struct_size: u32,
    pub engine_kind: u32,
    pub nls: u32,
    pub render_mode: u32,
    pub viewport_width: u32,
    pub viewport_height: u32,
    pub audio_sample_rate: u32,
    pub audio_channels: u32,
    pub game_root_utf8: *const c_char,
    pub save_root_utf8: *const c_char,
    pub vfs: *const UrgalVfsV1,
    pub host_callbacks: *const UrgalHostCallbacksV1,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct UrgalStepResultV1 {
    pub struct_size: u32,
    pub flags: u32,
    pub frame_index: u64,
    pub next_poll_hint_ms: u32,
    pub exit_code: i32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalFramebufferViewV1 {
    pub struct_size: u32,
    pub width: u32,
    pub height: u32,
    pub stride_bytes: u32,
    pub pixel_format: u32,
    pub reserved: u32,
    pub generation: u64,
    pub pixels: *const u8,
    pub byte_len: usize,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalTextureViewV1 {
    pub struct_size: u32,
    pub texture_id: u32,
    pub width: u32,
    pub height: u32,
    pub stride_bytes: u32,
    pub pixel_format: u32,
    pub generation: u64,
    pub pixels: *const u8,
    pub byte_len: usize,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalRenderIrViewV1 {
    pub struct_size: u32,
    pub ir_version: u32,
    pub command_count: u32,
    pub texture_count: u32,
    pub generation: u64,
    pub command_bytes: *const u8,
    pub command_byte_len: usize,
    pub textures: *const UrgalTextureViewV1,
}

pub const URGAL_RENDER_IR_PROVENANCE_VERSION_1: u32 = 1;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalTextureProvenanceV1 {
    pub texture_id: u32,
    pub reserved: u32,
    pub immutable_token: u64,
    pub content_fnv1a: u64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct UrgalRenderIrWithProvenanceV1 {
    pub base: UrgalRenderIrViewV1,
    pub provenance_version: u32,
    pub provenance_count: u32,
    pub provenance_generation: u64,
    pub provenance: *const UrgalTextureProvenanceV1,
}

pub type UrgalCoreCreateFn = unsafe extern "C" fn(
    desc: *const UrgalCreateDescV1,
    out_instance: *mut *mut UrgalCoreInstance,
) -> i32;

pub type UrgalCoreDestroyFn = unsafe extern "C" fn(instance: *mut UrgalCoreInstance);

pub type UrgalCoreStepFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    dt_us: u64,
    out_result: *mut UrgalStepResultV1,
) -> i32;

pub type UrgalCoreAcquireFramebufferFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalFramebufferViewV1,
) -> i32;

pub type UrgalCoreReleaseFramebufferFn =
    unsafe extern "C" fn(instance: *mut UrgalCoreInstance, view: *const UrgalFramebufferViewV1);

pub type UrgalCoreAcquireRenderIrFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    out_view: *mut UrgalRenderIrViewV1,
) -> i32;

pub type UrgalCoreReleaseRenderIrFn =
    unsafe extern "C" fn(instance: *mut UrgalCoreInstance, view: *const UrgalRenderIrViewV1);

pub type UrgalCoreAcquireTextureFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    texture_id: u32,
    out_view: *mut UrgalTextureViewV1,
) -> i32;

pub type UrgalCoreAudioPullF32Fn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    out_interleaved_pcm: *mut f32,
    frame_count: u32,
    channels: u32,
) -> i32;

pub type UrgalCoreOnPointerFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    x: f32,
    y: f32,
    button: u32,
    wheel_delta_x: f32,
    wheel_delta_y: f32,
    modifiers: u32,
) -> i32;

pub type UrgalCoreOnKeyFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    keycode: u32,
    scancode: u32,
    unicode_cp: u32,
    modifiers: u32,
) -> i32;

pub type UrgalCoreOnResizeFn =
    unsafe extern "C" fn(instance: *mut UrgalCoreInstance, width: u32, height: u32) -> i32;

pub type UrgalCoreLastErrorFn =
    unsafe extern "C" fn(instance: *mut UrgalCoreInstance) -> *const c_char;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalCoreApiV1 {
    pub abi_version: u32,
    pub struct_size: u32,
    pub engine_kind: u32,
    pub supported_render_modes: u32,
    pub core_name_utf8: *const c_char,
    pub core_version_utf8: *const c_char,
    pub create: Option<UrgalCoreCreateFn>,
    pub destroy: Option<UrgalCoreDestroyFn>,
    pub step: Option<UrgalCoreStepFn>,
    pub acquire_framebuffer: Option<UrgalCoreAcquireFramebufferFn>,
    pub release_framebuffer: Option<UrgalCoreReleaseFramebufferFn>,
    pub acquire_render_ir: Option<UrgalCoreAcquireRenderIrFn>,
    pub release_render_ir: Option<UrgalCoreReleaseRenderIrFn>,
    pub acquire_texture: Option<UrgalCoreAcquireTextureFn>,
    pub audio_pull_f32: Option<UrgalCoreAudioPullF32Fn>,
    pub on_pointer: Option<UrgalCoreOnPointerFn>,
    pub on_key: Option<UrgalCoreOnKeyFn>,
    pub on_resize: Option<UrgalCoreOnResizeFn>,
    pub last_error: Option<UrgalCoreLastErrorFn>,
}

pub const URGAL_HOST_INTERACTION_VERSION_1: u32 = 1;
pub const URGAL_HOST_INTERACTION_NONE: u32 = 0;
pub const URGAL_HOST_INTERACTION_ACK: u32 = 1;
pub const URGAL_HOST_INTERACTION_YES_NO: u32 = 2;
pub const URGAL_HOST_INTERACTION_OK_CANCEL: u32 = 3;
pub const URGAL_HOST_INTERACTION_TEXT_MAX: usize = 64 * 1024;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalHostInteractionViewV1 {
    pub struct_size: u32,
    pub kind: u32,
    pub default_first: u32,
    pub reserved: u32,
    pub request_id: u64,
    pub generation: u64,
    pub text_utf8: *const c_char,
    pub text_len: usize,
    pub caption_utf8: *const c_char,
    pub caption_len: usize,
}
#[repr(C)]
pub struct UrgalHostInteractionApiV1 {
    pub abi_version: u32,
    pub struct_size: u32,
    pub enable: Option<unsafe extern "C" fn(*mut UrgalCoreInstance) -> i32>,
    pub peek: Option<
        unsafe extern "C" fn(*mut UrgalCoreInstance, *mut UrgalHostInteractionViewV1) -> i32,
    >,
    pub respond: Option<unsafe extern "C" fn(*mut UrgalCoreInstance, u64, u64, i32) -> i32>,
}
pub const URGAL_HOST_BITMAP_WORK_VERSION_1: u32 = 1;
pub const URGAL_HOST_BITMAP_WORK_RETAINED: u32 = 1;
pub const URGAL_HOST_BITMAP_WORK_DRAW: u32 = 2;
#[repr(C)]
pub struct UrgalHostBitmapWorkRequestV1 {
    pub struct_size: u32,
    pub kind: u32,
    pub request_id: u64,
    pub frame_index: u64,
    pub width: u32,
    pub height: u32,
    pub draw_plan: *const UrgalRenderIrViewV1,
    pub output_rgba8: *mut u8,
    pub output_len: usize,
}
#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalHostBitmapWorkCallbacksV1 {
    pub struct_size: u32,
    pub reserved: u32,
    pub user_data: *mut c_void,
    pub execute:
        Option<unsafe extern "C" fn(*mut c_void, *const UrgalHostBitmapWorkRequestV1) -> i32>,
}
#[repr(C)]
pub struct UrgalHostBitmapWorkApiV1 {
    pub abi_version: u32,
    pub struct_size: u32,
    pub enable: Option<
        unsafe extern "C" fn(*mut UrgalCoreInstance, *const UrgalHostBitmapWorkCallbacksV1) -> i32,
    >,
}

// SAFETY: `UrgalCoreApiV1` holds only immutable static C strings and function pointers.
unsafe impl Sync for UrgalCoreApiV1 {}

/// Validate the common V1 prefix without inspecting any engine-specific tail.
///
/// # Safety
/// A non-null core name pointer must refer to at least one readable byte for
/// this call. The caller owns the lifetime of the advertised API table.
pub unsafe fn validate_core_api_v1(api: &UrgalCoreApiV1) -> bool {
    if api.abi_version != URGAL_CORE_ABI_VERSION_1 {
        return false;
    }
    if (api.struct_size as usize) < size_of::<UrgalCoreApiV1>() {
        return false;
    }
    if api.core_name_utf8.is_null() {
        return false;
    }
    // SAFETY: The caller guarantees the non-null name pointer is readable.
    if unsafe { *api.core_name_utf8 } == 0 {
        return false;
    }
    if api.create.is_none() || api.destroy.is_none() || api.step.is_none() {
        return false;
    }
    if api.supported_render_modes == 0 {
        return false;
    }
    if (api.supported_render_modes & !URGAL_RENDER_MODE_KNOWN_MASK) != 0 {
        return false;
    }
    let needs_fb = (api.supported_render_modes
        & (urgal_render_mode_bit(URGAL_RENDER_MODE_CPU_FRAMEBUFFER)
            | urgal_render_mode_bit(URGAL_RENDER_MODE_HYBRID)))
        != 0;
    if needs_fb && (api.acquire_framebuffer.is_none() || api.release_framebuffer.is_none()) {
        return false;
    }
    let needs_ir = (api.supported_render_modes
        & (urgal_render_mode_bit(URGAL_RENDER_MODE_RENDER_IR)
            | urgal_render_mode_bit(URGAL_RENDER_MODE_HYBRID)))
        != 0;
    !(needs_ir
        && (api.acquire_render_ir.is_none()
            || api.release_render_ir.is_none()
            || api.acquire_texture.is_none()))
}

#[cfg(all(test, target_pointer_width = "64"))]
mod tests {
    use super::*;
    use core::mem::{align_of, offset_of};

    #[test]
    fn v1_64bit_layout_matches_public_c_header() {
        macro_rules! layout {
            ($ty:ty, $size:literal, $field:ident, $offset:literal) => {{
                assert_eq!(size_of::<$ty>(), $size);
                assert_eq!(align_of::<$ty>(), 8);
                assert_eq!(offset_of!($ty, $field), $offset);
            }};
        }
        layout!(UrgalVfsStat, 24, size_bytes, 8);
        layout!(UrgalVfsV1, 120, canonicalize, 112);
        layout!(UrgalVfsOwnedReadV1, 24, native_handle, 16);
        layout!(UrgalVfsOwnedReadApiV1, 136, open_owned_read, 128);
        assert_eq!(offset_of!(UrgalVfsOwnedReadApiV1, base), 0);
        layout!(UrgalVfsSaveWriterApiV1, 160, acquire_save_writer, 144);
        assert_eq!(offset_of!(UrgalVfsSaveWriterApiV1, owned_read), 0);
        assert_eq!(
            offset_of!(UrgalVfsSaveWriterApiV1, release_save_writer),
            152
        );
        layout!(UrgalHostCallbacksV1, 48, monotonic_time_us, 40);
        layout!(UrgalCreateDescV1, 64, vfs, 48);
        layout!(UrgalStepResultV1, 24, frame_index, 8);
        layout!(UrgalFramebufferViewV1, 48, pixels, 32);
        layout!(UrgalTextureViewV1, 48, pixels, 32);
        layout!(UrgalRenderIrViewV1, 48, textures, 40);
        layout!(UrgalTextureProvenanceV1, 24, immutable_token, 8);
        layout!(UrgalRenderIrWithProvenanceV1, 72, provenance, 64);
        layout!(UrgalCoreApiV1, 136, last_error, 128);
        layout!(UrgalHostInteractionViewV1, 64, text_utf8, 32);
        layout!(UrgalHostInteractionApiV1, 32, respond, 24);
    }
}
