// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#![deny(unsafe_op_in_unsafe_fn)]

mod render_plan;
mod storage;
use render_plan::{PlanFrame, PlanHost};

use ethornell_vm::{HostConfig, HostFrameLease, HostRuntime};
use std::{
    cell::RefCell,
    collections::VecDeque,
    ffi::{CStr, CString, c_char},
    io,
    mem::size_of,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Mutex},
};
use storage::{HostResources, HostSaves};
use urgal_core_host::{
    abi::*,
    instance::{OwnerInstance, check_struct},
    render::{RenderIrLease, TextureProvenanceMemo},
    vfs::{SaveWriterLease, UrgalVfsClient, VfsError},
};

const SAMPLE_RATE: u32 = 48_000;
const CHANNELS: u32 = 2;
const PCM_CAPACITY: usize = 2 * SAMPLE_RATE as usize;
const MAX_STEP_US: u64 = 1_000_000;
const MAX_DIMENSION: u32 = 8192;

struct AudioQueue(Mutex<VecDeque<[f32; 2]>>);
impl AudioQueue {
    fn new() -> Self {
        Self(Mutex::new(VecDeque::new()))
    }
    fn available(&self, max_append: usize) -> Result<bool, i32> {
        let queue = self.0.lock().map_err(|_| URGAL_CORE_ERR_INTERNAL)?;
        Ok(queue.len().saturating_add(max_append) <= PCM_CAPACITY)
    }
    fn append(&self, samples: Vec<[f32; 2]>) -> Result<bool, i32> {
        let mut queue = self.0.lock().map_err(|_| URGAL_CORE_ERR_INTERNAL)?;
        if queue.len().saturating_add(samples.len()) > PCM_CAPACITY {
            return Err(PCM_OVERFLOW);
        }
        queue.extend(samples);
        Ok(!queue.is_empty())
    }
    fn pull(&self, out: &mut [f32]) -> Result<i32, i32> {
        let mut queue = self.0.lock().map_err(|_| URGAL_CORE_ERR_INTERNAL)?;
        let n = (out.len() / 2).min(queue.len());
        for (frame, pcm) in out.as_chunks_mut::<2>().0.iter_mut().zip(queue.drain(..n)) {
            *frame = pcm;
        }
        Ok(n as i32)
    }
}

const PCM_OVERFLOW: i32 = URGAL_CORE_ERR_IO;
struct BorrowedFrame {
    view: UrgalFramebufferViewV1,
    _lease: HostFrameLease,
}
struct PendingMessage {
    id: u64,
    generation: u64,
    kind: u32,
    default_first: bool,
    text: String,
    caption: String,
}
struct State {
    runtime: HostRuntime,
    callbacks: Option<UrgalHostCallbacksV1>,
    latest: Option<HostFrameLease>,
    borrowed: Option<BorrowedFrame>,
    plan_host: Option<PlanHost>,
    latest_ir: Option<PlanFrame>,
    borrowed_ir: Option<RenderIrLease>,
    texture_provenance: TextureProvenanceMemo,
    generation: u64,
    frame_index: u64,
    clock_ns: u64,
    error: CString,
    pending_interaction: bool, // terminal, unsupported/unnegotiated interaction
    interactions_enabled: bool,
    message_generation: u64,
    pending_message: Option<PendingMessage>,
    bitmap_frame_hint: std::rc::Rc<std::cell::Cell<u64>>,
    // Runtime precedes the lease, so its final store callbacks remain
    // exclusive through all VM teardown.
    _save_writer: Option<SaveWriterLease>,
}
type Instance = OwnerInstance<State, AudioQueue>;

fn io_code(error: io::Error) -> i32 {
    match error.kind() {
        io::ErrorKind::Unsupported => URGAL_CORE_ERR_UNSUPPORTED,
        io::ErrorKind::NotFound => URGAL_CORE_ERR_NOT_FOUND,
        io::ErrorKind::InvalidInput | io::ErrorKind::InvalidData => URGAL_CORE_ERR_INVALID_ARG,
        _ => URGAL_CORE_ERR_IO,
    }
}

impl State {
    fn fail(&mut self, message: &str, code: i32) -> i32 {
        self.error = CString::new(message.replace('\0', "�")).unwrap_or_default();
        code
    }
    fn frame_view(&mut self) -> Result<UrgalFramebufferViewV1, i32> {
        if self.borrowed.is_some() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let lease = self.latest.clone().ok_or(URGAL_CORE_ERR_NOT_FOUND)?;
        let stride = lease
            .width()
            .checked_mul(4)
            .ok_or(URGAL_CORE_ERR_INTERNAL)?;
        let bytes = (stride as usize)
            .checked_mul(lease.height() as usize)
            .ok_or(URGAL_CORE_ERR_INTERNAL)?;
        if bytes != lease.rgba().len() || bytes == 0 {
            return Err(URGAL_CORE_ERR_INTERNAL);
        }
        self.generation = self
            .generation
            .checked_add(1)
            .ok_or(URGAL_CORE_ERR_INTERNAL)?;
        let view = UrgalFramebufferViewV1 {
            struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
            width: lease.width(),
            height: lease.height(),
            stride_bytes: stride,
            pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
            reserved: 0,
            generation: self.generation,
            pixels: lease.rgba().as_ptr(),
            byte_len: bytes,
        };
        self.borrowed = Some(BorrowedFrame {
            view,
            _lease: lease,
        });
        Ok(view)
    }
    fn deliver_events(&mut self) -> Result<(), i32> {
        while let Some(event) = self.runtime.poll_event() {
            match event.kind {
                1 => {
                    if let Some(callbacks) = self.callbacks
                        && let Some(log) = callbacks.log
                    {
                        unsafe {
                            log(
                                callbacks.user_data,
                                URGAL_LOG_INFO,
                                event.text.as_ptr().cast(),
                                event.text.len(),
                            )
                        }
                    }
                }
                3 => {
                    if let Some(callbacks) = self.callbacks
                        && let Some(quit) = callbacks.request_quit
                    {
                        unsafe { quit(callbacks.user_data, event.code) }
                    }
                }
                4 => {
                    if let Some(callbacks) = self.callbacks
                        && let Some(title) = callbacks.set_window_title
                    {
                        unsafe {
                            title(
                                callbacks.user_data,
                                event.text.as_ptr().cast(),
                                event.text.len(),
                            )
                        }
                    }
                }
                2 | 5 => {
                    // Structured dialogs and file retries are independent
                    // capabilities, not implicit Yes/No messages.
                    if self.interactions_enabled
                        && event.kind == 2
                        && let Some(prompt) = self.runtime.message_prompt(event.request_id)
                        && self.pending_message.is_none()
                        && event.request_id > 0
                        && prompt.caption.len() <= URGAL_HOST_INTERACTION_TEXT_MAX
                        && event.text.len() <= URGAL_HOST_INTERACTION_TEXT_MAX
                        && !prompt.caption.contains('\0')
                        && !event.text.contains('\0')
                    {
                        use ethornell_vm::HostMessageKind;
                        let kind = match prompt.kind {
                            HostMessageKind::Acknowledge => URGAL_HOST_INTERACTION_ACK,
                            HostMessageKind::YesNo => URGAL_HOST_INTERACTION_YES_NO,
                            HostMessageKind::OkCancel => URGAL_HOST_INTERACTION_OK_CANCEL,
                        };
                        if event.code == i32::from(kind != URGAL_HOST_INTERACTION_ACK) {
                            self.message_generation = self
                                .message_generation
                                .checked_add(1)
                                .ok_or(URGAL_CORE_ERR_INTERNAL)?;
                            self.pending_message = Some(PendingMessage {
                                id: event.request_id,
                                generation: self.message_generation,
                                kind,
                                default_first: prompt.default_first,
                                text: event.text,
                                caption: prompt.caption.clone(),
                            });
                            // Do not consume a later queued request until this
                            // exact owner acknowledges the current one.
                            return Ok(());
                        }
                    }
                    self.pending_interaction = true;
                    return Err(self.fail(
                        "native host interaction requires a supported negotiated response capability",
                        URGAL_CORE_ERR_UNSUPPORTED,
                    ));
                }
                _ => return Err(self.fail("unknown native host event", URGAL_CORE_ERR_UNSUPPORTED)),
            }
        }
        Ok(())
    }
}

fn valid_size(w: u32, h: u32) -> bool {
    (1..=MAX_DIMENSION).contains(&w) && (1..=MAX_DIMENSION).contains(&h)
}

unsafe extern "C" fn create(
    desc: *const UrgalCreateDescV1,
    out: *mut *mut UrgalCoreInstance,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| -> Result<(), i32> {
        if out.is_null() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        unsafe {
            out.write(core::ptr::null_mut());
            check_struct(desc)?;
        }
        let desc = unsafe { &*desc };
        if desc.engine_kind != URGAL_ENGINE_ETHORNELL
            || !valid_size(desc.viewport_width, desc.viewport_height)
        {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        if !matches!(
            desc.render_mode,
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER | URGAL_RENDER_MODE_RENDER_IR
        ) || !matches!(desc.audio_sample_rate, 0 | SAMPLE_RATE)
            || !matches!(desc.audio_channels, 0 | CHANNELS)
            || !matches!(desc.nls, URGAL_NLS_SHIFT_JIS | URGAL_NLS_GBK)
        {
            return Err(URGAL_CORE_ERR_UNSUPPORTED);
        }
        let client = Arc::new(
            unsafe { UrgalVfsClient::from_raw(desc.vfs) }
                .map_err(|_| URGAL_CORE_ERR_ABI_MISMATCH)?,
        );
        let resources = Arc::new(HostResources::new(client.clone()).map_err(io_code)?);
        // A real early open also verifies the optional native descriptor
        // capability; virtual providers that cannot supply it fail explicitly.
        resources.verify_bootstrap().map_err(io_code)?;
        let writable = !desc.save_root_utf8.is_null()
            && !unsafe { CStr::from_ptr(desc.save_root_utf8) }
                .to_bytes()
                .is_empty();
        let save_writer = if writable {
            Some(client.acquire_save_writer().map_err(|error| {
                let (message, code) = match error {
                    VfsError::Unsupported => (
                        "The host does not support exclusive save sessions",
                        URGAL_CORE_ERR_UNSUPPORTED,
                    ),
                    VfsError::Io(URGAL_VFS_SAVE_WRITER_BUSY) => (
                        "The installation save root is already in use",
                        URGAL_CORE_ERR_IO,
                    ),
                    _ => (
                        "Could not acquire exclusive save session",
                        URGAL_CORE_ERR_IO,
                    ),
                };
                if !desc.host_callbacks.is_null()
                    && unsafe { check_struct(desc.host_callbacks) }.is_ok()
                    && let Some(log) = unsafe { (*desc.host_callbacks).log }
                {
                    unsafe {
                        log(
                            (*desc.host_callbacks).user_data,
                            URGAL_LOG_ERROR,
                            message.as_ptr().cast(),
                            message.len(),
                        )
                    }
                }
                code
            })?)
        } else {
            None
        };
        let saves = Arc::new(HostSaves::new(client, writable));
        let restored = saves.restore().map_err(io_code)?;
        let callbacks = if desc.host_callbacks.is_null() {
            None
        } else {
            unsafe {
                check_struct(desc.host_callbacks)?;
                Some(*desc.host_callbacks)
            }
        };
        // Synthetic labels select the injected ResourceFiles/UserStore
        // capabilities, never process-global physical directory fallbacks.
        let mut config = HostConfig::new("urgal-game", "urgal-user");
        config.gbk = desc.nls == URGAL_NLS_GBK;
        let mut runtime = HostRuntime::create_with_storage(
            config,
            "system.arc:ipl._bp",
            resources,
            saves,
            restored,
        )
        .map_err(|_| URGAL_CORE_ERR_IO)?;
        runtime.use_virtual_display();
        runtime
            .resize_surface(desc.viewport_width, desc.viewport_height)
            .map_err(|_| URGAL_CORE_ERR_IO)?;
        let plan_host = if desc.render_mode == URGAL_RENDER_MODE_RENDER_IR {
            let (host, sink) = PlanHost::new()?;
            runtime
                .enable_render_plan(sink)
                .map_err(|_| URGAL_CORE_ERR_UNSUPPORTED)?;
            Some(host)
        } else {
            None
        };
        runtime.step(0).map_err(|_| URGAL_CORE_ERR_IO)?;
        let state = State {
            runtime,
            callbacks,
            latest: None,
            borrowed: None,
            plan_host,
            latest_ir: None,
            borrowed_ir: None,
            texture_provenance: TextureProvenanceMemo::default(),
            generation: 0,
            frame_index: 0,
            clock_ns: 0,
            error: CString::default(),
            pending_interaction: false,
            interactions_enabled: false,
            message_generation: 0,
            pending_message: None,
            bitmap_frame_hint: std::rc::Rc::new(std::cell::Cell::new(0)),
            _save_writer: save_writer,
        };
        unsafe { out.write(Instance::into_raw(state, AudioQueue::new())) };
        Ok(())
    }))
    .unwrap_or(Err(URGAL_CORE_ERR_INTERNAL))
    .map_or_else(|e| e, |_| URGAL_CORE_OK)
}

unsafe extern "C" fn destroy(instance: *mut UrgalCoreInstance) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let Ok(state) = (unsafe { Instance::owner_state(instance, true) }) else {
            return;
        };
        if state.borrowed.is_some() || state.borrowed_ir.is_some() {
            return;
        }
        drop(state);
        unsafe { Instance::drop_instance(instance) };
    }));
}

unsafe extern "C" fn step(
    instance: *mut UrgalCoreInstance,
    dt_us: u64,
    out: *mut UrgalStepResultV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(out)?;
            if dt_us > MAX_STEP_US {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            if s.plan_host.as_ref().is_some_and(|plan| plan.failed) {
                return Err(s.fail(
                    "native draw plan requires restart",
                    URGAL_CORE_ERR_UNSUPPORTED,
                ));
            }
            if s.pending_interaction {
                return Err(s.fail(
                    "native host interaction requires a response capability",
                    URGAL_CORE_ERR_UNSUPPORTED,
                ));
            }
            if s.pending_message.is_some() {
                out.write(UrgalStepResultV1 {
                    struct_size: size_of::<UrgalStepResultV1>() as u32,
                    flags: URGAL_STEP_FLAG_HOST_INTERACTION_PENDING,
                    frame_index: s.frame_index,
                    next_poll_hint_ms: 0,
                    exit_code: 0,
                });
                return Ok(());
            }
            let audio = Instance::audio_ref(instance)?;
            // Bound queue before mutating the VM or its clock.
            let max_pcm = ((dt_us * SAMPLE_RATE as u64).div_ceil(1_000_000)) as usize;
            if !audio.available(max_pcm)? {
                return Err(s.fail("native PCM queue is full", PCM_OVERFLOW));
            }
            let next = s
                .clock_ns
                .checked_add(dt_us * 1000)
                .ok_or(URGAL_CORE_ERR_INTERNAL)?;
            s.bitmap_frame_hint.set(
                s.frame_index
                    .checked_add(1)
                    .ok_or(URGAL_CORE_ERR_INTERNAL)?,
            );
            if let Err(error) = s.runtime.step(next) {
                let code = if matches!(
                    &error,
                    ethornell_vm::core::EthornellError::UnsupportedFormat(_)
                ) && s.plan_host.is_some()
                {
                    if let Some(plan) = s.plan_host.as_mut() {
                        plan.failed = true;
                    }
                    URGAL_CORE_ERR_UNSUPPORTED
                } else {
                    URGAL_CORE_ERR_IO
                };
                return Err(s.fail(&error.to_string(), code));
            }
            s.clock_ns = next;
            s.frame_index = s
                .frame_index
                .checked_add(1)
                .ok_or(URGAL_CORE_ERR_INTERNAL)?;
            let mut flags = 0;
            if let Some(frame) = s.runtime.take_frame_lease() {
                s.latest = Some(frame);
                flags |= URGAL_STEP_FLAG_FRAME_DIRTY;
            }
            if let Some(plan) = s.runtime.take_render_plan() {
                let frame_index = s.frame_index;
                let frame = s
                    .plan_host
                    .as_mut()
                    .ok_or(URGAL_CORE_ERR_INTERNAL)?
                    .capture(plan, frame_index)
                    .map_err(|(message, code)| s.fail(&message, code))?;
                s.latest_ir = Some(frame);
                flags |= URGAL_STEP_FLAG_IR_DIRTY;
            }
            if audio.append(s.runtime.take_pcm())? {
                flags |= URGAL_STEP_FLAG_AUDIO_ACTIVE;
            }
            if s.runtime.is_closed() {
                flags |= URGAL_STEP_FLAG_QUIT_REQUESTED;
            }
            s.deliver_events()?;
            if s.pending_message.is_some() {
                flags |= URGAL_STEP_FLAG_HOST_INTERACTION_PENDING;
            }
            s.error = CString::default();
            out.write(UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                flags,
                frame_index: s.frame_index,
                next_poll_hint_ms: 0,
                exit_code: 0,
            });
            Ok(())
        })
    }
}

unsafe extern "C" fn acquire(
    instance: *mut UrgalCoreInstance,
    out: *mut UrgalFramebufferViewV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(out)?;
            out.write(s.frame_view()?);
            Ok(())
        })
    }
}

unsafe extern "C" fn release(
    instance: *mut UrgalCoreInstance,
    view: *const UrgalFramebufferViewV1,
) {
    let _ = unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(view)?;
            let view = &*view;
            let retained = s.borrowed.as_ref().ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
            if view.generation != retained.view.generation || view.pixels != retained.view.pixels {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            s.borrowed = None;
            Ok(())
        })
    };
}

unsafe extern "C" fn acquire_ir(
    instance: *mut UrgalCoreInstance,
    out: *mut UrgalRenderIrViewV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(out)?;
            if s.borrowed_ir.is_some() || s.plan_host.as_ref().is_none_or(|p| p.failed) {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let frame = s.latest_ir.as_ref().ok_or(URGAL_CORE_ERR_NOT_FOUND)?;
            s.generation = s.generation.checked_add(1).ok_or(URGAL_CORE_ERR_INTERNAL)?;
            let mut lease = frame.acquire(s.generation)?;
            lease.write_view(out, &mut s.texture_provenance);
            s.borrowed_ir = Some(lease);
            Ok(())
        })
    }
}

unsafe extern "C" fn release_ir(
    instance: *mut UrgalCoreInstance,
    view: *const UrgalRenderIrViewV1,
) {
    let _ = unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(view)?;
            let retained = s.borrowed_ir.as_ref().ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
            if !retained.matches_view(&*view) {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            s.borrowed_ir = None;
            Ok(())
        })
    };
}

unsafe extern "C" fn acquire_texture(
    instance: *mut UrgalCoreInstance,
    id: u32,
    out: *mut UrgalTextureViewV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(out)?;
            let ir = s.borrowed_ir.as_ref().ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
            let texture = ir.texture(id).ok_or(URGAL_CORE_ERR_NOT_FOUND)?;
            out.write(*texture);
            Ok(())
        })
    }
}

unsafe extern "C" fn pull(
    instance: *mut UrgalCoreInstance,
    out: *mut f32,
    frames: u32,
    channels: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| -> Result<i32, i32> {
        if out.is_null() || channels != CHANNELS || frames > i32::MAX as u32 {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let samples = (frames as usize)
            .checked_mul(channels as usize)
            .ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
        if samples > (isize::MAX as usize) / size_of::<f32>() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let queue = unsafe { Instance::audio_ref(instance)? };
        let out = unsafe { std::slice::from_raw_parts_mut(out, samples) };
        queue.pull(out)
    }))
    .unwrap_or(Err(URGAL_CORE_ERR_INTERNAL))
    .unwrap_or_else(|e| e)
}

unsafe extern "C" fn pointer(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    x: f32,
    y: f32,
    button: u32,
    dx: f32,
    dy: f32,
    _: u32,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if s.pending_message.is_some() || s.pending_interaction {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            if ![x, y, dx, dy].iter().all(|v| v.is_finite()) {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let event = match kind {
                URGAL_POINTER_MOVE => 1,
                URGAL_POINTER_DOWN | URGAL_POINTER_UP if (1..=3).contains(&button) => {
                    if kind == URGAL_POINTER_DOWN { 2 } else { 3 }
                }
                URGAL_POINTER_WHEEL if dx == 0.0 => 6,
                URGAL_POINTER_WHEEL => return Err(URGAL_CORE_ERR_UNSUPPORTED),
                _ => return Err(URGAL_CORE_ERR_INVALID_ARG),
            };
            s.runtime
                .input(event, x, y, button as i32, dy)
                .map_err(|e| s.fail(&e.to_string(), URGAL_CORE_ERR_IO))
        })
    }
}

unsafe extern "C" fn key(
    instance: *mut UrgalCoreInstance,
    kind: u32,
    code: u32,
    _: u32,
    _: u32,
    _: u32,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if s.pending_message.is_some() || s.pending_interaction {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            if code == 0 || code > 255 {
                return Err(URGAL_CORE_ERR_UNSUPPORTED);
            }
            let event = match kind {
                URGAL_KEY_UP => 5,
                URGAL_KEY_DOWN | URGAL_KEY_REPEAT => 4,
                _ => return Err(URGAL_CORE_ERR_INVALID_ARG),
            };
            s.runtime
                .input(event, 0.0, 0.0, code as i32, 0.0)
                .map_err(|e| s.fail(&e.to_string(), URGAL_CORE_ERR_IO))
        })
    }
}
unsafe extern "C" fn resize(instance: *mut UrgalCoreInstance, w: u32, h: u32) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if !valid_size(w, h) {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            s.runtime
                .resize_surface(w, h)
                .map_err(|e| s.fail(&e.to_string(), URGAL_CORE_ERR_IO))
        })
    }
}

thread_local! { static ERROR: RefCell<CString> = RefCell::new(CString::default()); }
unsafe extern "C" fn last_error(instance: *mut UrgalCoreInstance) -> *const c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(state) = (unsafe { Instance::owner_state(instance, true) }) else {
            return c"".as_ptr();
        };
        ERROR.with(|slot| {
            let Ok(mut slot) = slot.try_borrow_mut() else {
                return c"".as_ptr();
            };
            *slot = state.error.clone();
            slot.as_ptr()
        })
    }))
    .unwrap_or(c"".as_ptr())
}

unsafe extern "C" fn enable_interactions(instance: *mut UrgalCoreInstance) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if s.frame_index != 0 || s.pending_interaction || s.pending_message.is_some() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            s.interactions_enabled = true;
            Ok(())
        })
    }
}
unsafe extern "C" fn peek_interaction(
    instance: *mut UrgalCoreInstance,
    out: *mut UrgalHostInteractionViewV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            check_struct(out)?;
            if !s.interactions_enabled || s.pending_interaction {
                return Err(URGAL_CORE_ERR_UNSUPPORTED);
            }
            let view = if let Some(message) = s.pending_message.as_ref() {
                UrgalHostInteractionViewV1 {
                    struct_size: size_of::<UrgalHostInteractionViewV1>() as u32,
                    kind: message.kind,
                    default_first: u32::from(message.default_first),
                    reserved: 0,
                    request_id: message.id,
                    generation: message.generation,
                    text_utf8: message.text.as_ptr().cast(),
                    text_len: message.text.len(),
                    caption_utf8: message.caption.as_ptr().cast(),
                    caption_len: message.caption.len(),
                }
            } else {
                UrgalHostInteractionViewV1 {
                    struct_size: size_of::<UrgalHostInteractionViewV1>() as u32,
                    kind: URGAL_HOST_INTERACTION_NONE,
                    default_first: 0,
                    reserved: 0,
                    request_id: 0,
                    generation: 0,
                    text_utf8: core::ptr::null(),
                    text_len: 0,
                    caption_utf8: core::ptr::null(),
                    caption_len: 0,
                }
            };
            out.write(view);
            Ok(())
        })
    }
}
unsafe extern "C" fn respond_interaction(
    instance: *mut UrgalCoreInstance,
    id: u64,
    generation: u64,
    action: i32,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if !s.interactions_enabled
                || s.pending_interaction
                || s.borrowed.is_some()
                || s.borrowed_ir.is_some()
            {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let Some(message) = s.pending_message.as_ref() else {
                return Err(URGAL_CORE_ERR_NOT_FOUND);
            };
            if id != message.id
                || generation != message.generation
                || !matches!(action, 0 | 1)
                || (message.kind == URGAL_HOST_INTERACTION_ACK && action != 1)
            {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            // Never re-deliver a response if the runtime fails during completion.
            s.pending_message = None;
            if s.runtime.complete_request(id, action).is_err() {
                s.pending_interaction = true;
                return Err(s.fail("native host message response failed", URGAL_CORE_ERR_IO));
            }
            s.error = CString::default();
            s.deliver_events()
        })
    }
}
static INTERACTION_API: UrgalHostInteractionApiV1 = UrgalHostInteractionApiV1 {
    abi_version: URGAL_HOST_INTERACTION_VERSION_1,
    struct_size: size_of::<UrgalHostInteractionApiV1>() as u32,
    enable: Some(enable_interactions),
    peek: Some(peek_interaction),
    respond: Some(respond_interaction),
};
#[unsafe(no_mangle)]
pub extern "C" fn urgal_core_get_host_interaction_api(
    version: u32,
) -> *const UrgalHostInteractionApiV1 {
    if version == URGAL_HOST_INTERACTION_VERSION_1 {
        &INTERACTION_API
    } else {
        core::ptr::null()
    }
}

unsafe extern "C" fn enable_bitmap_work(
    instance: *mut UrgalCoreInstance,
    callbacks: *const UrgalHostBitmapWorkCallbacksV1,
) -> i32 {
    unsafe {
        Instance::owner_call(instance, |s| {
            if s.frame_index != 0
                || callbacks.is_null()
                || s.borrowed.is_some()
                || s.borrowed_ir.is_some()
            {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            if (*callbacks).struct_size as usize != size_of::<UrgalHostBitmapWorkCallbacksV1>() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let callback = *callbacks;
            if callback.reserved != 0 || callback.execute.is_none() {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let plan = s.plan_host.as_ref().ok_or(URGAL_CORE_ERR_UNSUPPORTED)?;
            let executor = plan.bitmap_executor(s.bitmap_frame_hint.clone(), callback);
            s.runtime
                .enable_bitmap_work(executor)
                .map_err(|_| URGAL_CORE_ERR_INVALID_ARG)
        })
    }
}
static BITMAP_WORK_API: UrgalHostBitmapWorkApiV1 = UrgalHostBitmapWorkApiV1 {
    abi_version: URGAL_HOST_BITMAP_WORK_VERSION_1,
    struct_size: size_of::<UrgalHostBitmapWorkApiV1>() as u32,
    enable: Some(enable_bitmap_work),
};
#[unsafe(no_mangle)]
pub extern "C" fn urgal_core_get_host_bitmap_work_api(
    version: u32,
) -> *const UrgalHostBitmapWorkApiV1 {
    if version == URGAL_HOST_BITMAP_WORK_VERSION_1 {
        &BITMAP_WORK_API
    } else {
        core::ptr::null()
    }
}

static API: UrgalCoreApiV1 = UrgalCoreApiV1 {
    abi_version: URGAL_CORE_ABI_VERSION_1,
    struct_size: size_of::<UrgalCoreApiV1>() as u32,
    engine_kind: URGAL_ENGINE_ETHORNELL,
    supported_render_modes: urgal_render_mode_bit(URGAL_RENDER_MODE_CPU_FRAMEBUFFER)
        | urgal_render_mode_bit(URGAL_RENDER_MODE_RENDER_IR),
    core_name_utf8: c"urgal_ethornell_core".as_ptr(),
    core_version_utf8: c"0.1.0".as_ptr(),
    create: Some(create),
    destroy: Some(destroy),
    step: Some(step),
    acquire_framebuffer: Some(acquire),
    release_framebuffer: Some(release),
    acquire_render_ir: Some(acquire_ir),
    release_render_ir: Some(release_ir),
    acquire_texture: Some(acquire_texture),
    audio_pull_f32: Some(pull),
    on_pointer: Some(pointer),
    on_key: Some(key),
    on_resize: Some(resize),
    last_error: Some(last_error),
};

#[unsafe(no_mangle)]
pub extern "C" fn urgal_core_get_api(version: u32) -> *const UrgalCoreApiV1 {
    if version == URGAL_CORE_ABI_VERSION_1 {
        &API
    } else {
        core::ptr::null()
    }
}
