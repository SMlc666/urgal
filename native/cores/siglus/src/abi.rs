// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Siglus input/observation ABI tails. The generic C V1 prefix is shared.
pub use urgal_core_host::abi::*;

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
