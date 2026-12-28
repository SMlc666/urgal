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

// SAFETY: `UrgalCoreApiV1` holds only immutable static C strings and function pointers.
unsafe impl Sync for UrgalCoreApiV1 {}

pub const URGAL_CORE_INPUT_OBSERVATION_VERSION_1: u32 = 1;
pub const URGAL_INPUT_SCOPE_UNOBSERVED: u32 = 0;
pub const URGAL_INPUT_SCOPE_HARD_DECIDE: u32 = 1;
pub const URGAL_INPUT_SCOPE_MESSAGE_KEY: u32 = 2;
pub const URGAL_INPUT_OFFER_ENTER: u32 = 1;
pub const URGAL_INPUT_OFFER_PRIMARY_POINTER: u32 = 2;

// Optional V1 tail: current positive native activity, never an action offer.
// Unknown/legacy/mixed facts cannot be treated as an input scope or equality.
pub const URGAL_INPUT_ACTIVITY_UNKNOWN: u32 = 0;
pub const URGAL_INPUT_ACTIVITY_HALTED: u32 = 1;
pub const URGAL_INPUT_ACTIVITY_HOST_RETURN_MENU: u32 = 2;
pub const URGAL_INPUT_ACTIVITY_HOST_RESTART_SCENE: u32 = 3;
pub const URGAL_INPUT_ACTIVITY_HOST_END_GAME: u32 = 4;
pub const URGAL_INPUT_ACTIVITY_HOST_PENDING_OTHER: u32 = 5;
pub const URGAL_INPUT_ACTIVITY_MODAL: u32 = 6;
pub const URGAL_INPUT_ACTIVITY_MESSAGE_REVEAL: u32 = 7;
pub const URGAL_INPUT_ACTIVITY_MESSAGE_KEY: u32 = 8;
pub const URGAL_INPUT_ACTIVITY_KEY_WAIT: u32 = 9;
pub const URGAL_INPUT_ACTIVITY_MWND_ANIMATION: u32 = 10;
pub const URGAL_INPUT_ACTIVITY_TIME_WAIT: u32 = 11;
pub const URGAL_INPUT_ACTIVITY_FRAME_WAIT: u32 = 12;
pub const URGAL_INPUT_ACTIVITY_AUDIO_WAIT: u32 = 13;
pub const URGAL_INPUT_ACTIVITY_EVENT_WAIT: u32 = 14;
pub const URGAL_INPUT_ACTIVITY_MOVIE_WAIT: u32 = 15;
pub const URGAL_INPUT_ACTIVITY_QUAKE_WAIT: u32 = 16;
pub const URGAL_INPUT_ACTIVITY_WIPE_WAIT: u32 = 17;
pub const URGAL_INPUT_ACTIVITY_OTHER_CONTINUOUS: u32 = 18;
pub const URGAL_INPUT_ACTIVITY_OTHER_POLL: u32 = 19;
pub const URGAL_INPUT_ACTIVITY_GROUP_WAIT: u32 = 20;
pub const URGAL_INPUT_ACTIVITY_PENDING_RETURN: u32 = 21;
pub const URGAL_INPUT_ACTIVITY_MIXED: u32 = 22;
pub const URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION: u32 = 23;
pub const URGAL_INPUT_ACTIVITY_MAX: u32 = URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UrgalInputObservationV1 {
    pub struct_size: u32,
    pub scope: u32,
    pub offers: u32,
    pub consumed: u32,
    pub frame_index: u64,
    pub wait_sequence: u64,
    pub consumed_wait_sequence: u64,
    pub runtime_activity: u32,
    pub runtime_reserved: u32,
    // Native process generation is instance-local and never a portable scene ID.
    pub proc_generation: u64,
}

pub const URGAL_INPUT_OBSERVATION_V1_PREFIX_SIZE: usize =
    core::mem::offset_of!(UrgalInputObservationV1, runtime_activity);

pub type UrgalCoreObserveInputFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    observation: *mut UrgalInputObservationV1,
) -> i32;

#[repr(C)]
pub struct UrgalCoreInputObservationApiV1 {
    pub base: UrgalCoreApiV1,
    pub observation_version: u32,
    pub observation_reserved: u32,
    pub observe_input: Option<UrgalCoreObserveInputFn>,
}

pub const URGAL_CORE_SELBTN_OBSERVATION_VERSION_1: u32 = 1;
pub const URGAL_SELBTN_SCOPE_UNOBSERVED: u32 = 0;
pub const URGAL_SELBTN_SCOPE_OFFERS: u32 = 1;
pub const URGAL_SELBTN_SCOPE_HELD: u32 = 2;
pub const URGAL_SELBTN_MAX_CHOICES: usize = 128;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct UrgalSelbtnChoiceV1 {
    pub slot: u32,
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

#[repr(C)]
pub struct UrgalSelbtnObservationV1 {
    pub struct_size: u32,
    pub scope: u32,
    pub choice_count: u32,
    pub held_slot: u32,
    pub frame_index: u64,
    pub wait_sequence: u64,
    pub delivered_sequence: u64,
    pub consumed_sequence: u64,
    pub delivered_slot: u32,
    pub consumed_slot: u32,
    pub choices: [UrgalSelbtnChoiceV1; URGAL_SELBTN_MAX_CHOICES],
}

pub type UrgalCoreObserveSelbtnFn = unsafe extern "C" fn(
    instance: *mut UrgalCoreInstance,
    observation: *mut UrgalSelbtnObservationV1,
) -> i32;

#[repr(C)]
pub struct UrgalCoreSelbtnObservationApiV1 {
    pub input: UrgalCoreInputObservationApiV1,
    pub selbtn_version: u32,
    pub selbtn_reserved: u32,
    pub observe_selbtn: Option<UrgalCoreObserveSelbtnFn>,
}

pub const URGAL_CORE_GROUP_OBSERVATION_VERSION_1: u32 = 1;
pub const URGAL_GROUP_SCOPE_UNOBSERVED: u32 = 0;
pub const URGAL_GROUP_SCOPE_OFFERS: u32 = 1;
pub const URGAL_GROUP_SCOPE_HELD: u32 = 2;
pub const URGAL_GROUP_SCOPE_HALTED: u32 = 3;
pub const URGAL_GROUP_SCOPE_UNADMITTED_WAIT: u32 = 4;
pub const URGAL_GROUP_MAX_CHOICES: usize = siglus_scene_vm::runtime::MAX_GROUP_CHOICES;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct UrgalGroupChoiceV1 {
    pub number: i32,
    pub x: i32,
    pub y: i32,
}

#[repr(C)]
pub struct UrgalGroupObservationV1 {
    pub struct_size: u32,
    pub scope: u32,
    pub choice_count: u32,
    pub hovered_valid: u32,
    pub frame_index: u64,
    pub wait_sequence: u64,
    pub delivered_sequence: u64,
    pub consumed_sequence: u64,
    pub hovered_number: i32,
    pub held_number: i32,
    pub delivered_number: i32,
    pub consumed_number: i32,
    pub choices: [UrgalGroupChoiceV1; URGAL_GROUP_MAX_CHOICES],
}

#[repr(C)]
pub struct UrgalCoreGroupObservationApiV1 {
    pub selbtn: UrgalCoreSelbtnObservationApiV1,
    pub group_version: u32,
    pub group_reserved: u32,
    pub observe_group: Option<
        unsafe extern "C" fn(*mut UrgalCoreInstance, u32, *mut UrgalGroupObservationV1) -> i32,
    >,
}

pub const URGAL_CORE_MWND_OBSERVATION_VERSION_1: u32 = 1;
pub const URGAL_MWND_SCOPE_UNOBSERVED: u32 = 0;
pub const URGAL_MWND_SCOPE_OFFERS: u32 = 1;
pub const URGAL_MWND_SCOPE_HELD: u32 = 2;
pub const URGAL_MWND_SCOPE_UNADMITTED_WAIT: u32 = 3;
pub const URGAL_MWND_MAX_CHOICES: usize = 128;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct UrgalMwndChoiceV1 {
    pub slot: u32,
    pub x: i32,
    pub y: i32,
}

#[repr(C)]
pub struct UrgalMwndObservationV1 {
    pub struct_size: u32,
    pub scope: u32,
    pub choice_count: u32,
    pub hovered_valid: u32,
    pub frame_index: u64,
    pub wait_sequence: u64,
    pub delivered_sequence: u64,
    pub consumed_sequence: u64,
    pub hovered_slot: u32,
    pub held_slot: u32,
    pub delivered_slot: u32,
    pub consumed_slot: u32,
    pub choices: [UrgalMwndChoiceV1; URGAL_MWND_MAX_CHOICES],
}

#[repr(C)]
pub struct UrgalCoreMwndObservationApiV1 {
    pub group: UrgalCoreGroupObservationApiV1,
    pub mwnd_version: u32,
    pub mwnd_reserved: u32,
    pub observe_mwnd: Option<
        unsafe extern "C" fn(*mut UrgalCoreInstance, u32, *mut UrgalMwndObservationV1) -> i32,
    >,
}

pub fn validate_core_api_v1(api: &UrgalCoreApiV1) -> bool {
    if api.abi_version != URGAL_CORE_ABI_VERSION_1 {
        return false;
    }
    if (api.struct_size as usize) < size_of::<UrgalCoreApiV1>() {
        return false;
    }
    if api.core_name_utf8.is_null() {
        return false;
    }
    // SAFETY: Caller passed a valid `UrgalCoreApiV1` with a NUL-terminated static name pointer.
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

/// Single exported C ABI entrypoint required by `UrgalCoreLoader`.
///
/// # Safety
/// Pure FFI query returning a pointer to a static immutable `UrgalCoreApiV1` table
/// when `abi_version == URGAL_CORE_ABI_VERSION_1`, or null otherwise.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn urgal_core_get_api(abi_version: u32) -> *const UrgalCoreApiV1 {
    let result = std::panic::catch_unwind(|| {
        if abi_version != URGAL_CORE_ABI_VERSION_1 {
            return core::ptr::null();
        }
        crate::core_api_v1() as *const UrgalCoreApiV1
    });
    match result {
        Ok(ptr) => ptr,
        Err(_) => core::ptr::null(),
    }
}
