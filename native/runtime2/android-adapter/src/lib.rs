//! Generated Vulkan presentation JNI boundary. All native windows, surfaces,
//! sessions and GPU work remain on the single Kotlin owner worker.
//! Only scalar session/epoch admission is shared with the main thread.
#![deny(unsafe_op_in_unsafe_fn)]

#[cfg(feature = "ethornell-generated")]
mod direct_ethornell;
mod lifetime;
use anyhow::{Context, Result, ensure};
#[cfg(feature = "ethornell-generated")]
use direct_ethornell::{DirectEthornell, DirectTarget, Presented};
use lifetime::*;
use raw_window_handle::{AndroidDisplayHandle, AndroidNdkWindowHandle};
use std::{
    cell::RefCell,
    ffi::c_void,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr::NonNull,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU8, Ordering},
    },
    time::{Duration, Instant},
};
use urgal_native_runtime::{Extent, FixtureRenderer, Session, TargetGate};
#[cfg(feature = "entis-generated")]
use urgal_native_runtime::entis::{GeneratedEntis, PreparedEntisFrame, WindowRenderer};

#[derive(Clone, Copy)]
enum EngineSelection {
    Demo,
    #[cfg(feature = "ethornell-generated")]
    Ethornell,
    #[cfg(feature = "entis-generated")]
    Entis,
}

#[cfg(feature = "entis-generated")]
struct EntisOwner {
    game: GeneratedEntis,
    renderer: Option<WindowRenderer>,
}

#[cfg(feature = "entis-generated")]
impl EntisOwner {
    fn new() -> Result<Self> {
        Ok(Self {
            game: GeneratedEntis::open()?,
            renderer: None,
        })
    }
    fn encode(
        &mut self,
        device: &wgpu::Device,
        format: wgpu::TextureFormat,
        extent: Extent,
        encoder: &mut wgpu::CommandEncoder,
        view: &wgpu::TextureView,
        confirm: bool,
    ) -> Result<PreparedEntisFrame> {
        let renderer = self
            .renderer
            .get_or_insert_with(|| WindowRenderer::new(device, format));
        renderer.resize_format(device, format)?;
        let pending = self.game.prepare(confirm)?;
        renderer.encode(device, encoder, view, extent, &pending)?;
        Ok(pending)
    }
    fn after_actual_present(&mut self, pending: &PreparedEntisFrame, confirm: bool) -> Result<i32> {
        self.renderer
            .as_mut()
            .context("missing Entis GPU renderer")?
            .after_present(pending)?;
        let receipt = self.game.after_present(pending)?;
        ensure!(
            receipt.request.revision == receipt.stage + 1,
            "Entis generated stage/revision changed"
        );
        if confirm {
            ensure!(
                receipt.changed_revision && !receipt.first_ready && receipt.stage > 0,
                "Entis missing authored advance"
            );
        } else {
            ensure!(
                receipt.first_ready == receipt.changed_revision,
                "unexpected Entis revision without input"
            );
        }
        match receipt.stage {
            0 => Ok(ENTIS_STAGE_ZERO),
            1 => Ok(ENTIS_STAGE_ONE),
            2 => Ok(ENTIS_STAGE_TWO),
            _ => anyhow::bail!("unqualified authored Entis stage"),
        }
    }
}


// Public NDK native_window_jni.h/native_window.h ABI. JNIEnv and jobject are
// opaque here; the only native use of the Java Surface is fromSurface while
// that JNI invocation is alive. Never keep a JNI pointer in the owner.
#[link(name = "android")]
unsafe extern "C" {
    fn ANativeWindow_fromSurface(env: *mut c_void, surface: *mut c_void) -> *mut c_void;
    fn ANativeWindow_release(window: *mut c_void);
    fn ANativeWindow_getWidth(window: *mut c_void) -> i32;
    fn ANativeWindow_getHeight(window: *mut c_void) -> i32;
}

struct WindowRef(NonNull<c_void>);
impl WindowRef {
    /// SAFETY: both values must originate from this JNI call and surface must
    /// be a live android.view.Surface. NDK returns one owned reference.
    unsafe fn acquire(env: *mut c_void, surface: *mut c_void) -> Option<Self> {
        if env.is_null() || surface.is_null() {
            return None;
        }
        // SAFETY: caller supplies the current JNI environment and Surface.
        NonNull::new(unsafe { ANativeWindow_fromSurface(env, surface) }).map(Self)
    }
    fn matches_extent(&self, extent: Extent) -> bool {
        // SAFETY: this owned native reference is alive throughout both calls.
        unsafe {
            ANativeWindow_getWidth(self.0.as_ptr()) == extent.width as i32
                && ANativeWindow_getHeight(self.0.as_ptr()) == extent.height as i32
        }
    }
}
impl Drop for WindowRef {
    fn drop(&mut self) {
        // SAFETY: exactly one fromSurface-acquired reference is owned here.
        unsafe {
            ANativeWindow_release(self.0.as_ptr());
        }
    }
}

/// Drop order matters: the raw-handle-created surface must be destroyed before
/// releasing the acquired ANativeWindow. The owner drains before dropping.
struct LiveSurface {
    epoch: u64,
    surface: wgpu::Surface<'static>,
    #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
    format: wgpu::TextureFormat,
    renderer: Option<FixtureRenderer>,
    window: WindowRef,
}

struct Owner {
    id: u64,
    instance: wgpu::Instance,
    adapter: wgpu::Adapter,
    device: wgpu::Device,
    queue: wgpu::Queue,
    lost: Arc<AtomicBool>,
    gate: TargetGate<LiveSurface>,
    active: Option<(u64, Extent)>,
    retained: Option<(u64, LiveSurface)>, // failed drain; never claim cleanup
    last_submission: Option<wgpu::SubmissionIndex>,
    session: Session,
    origin: Instant,
    draw_right: bool,
    #[cfg(feature = "ethornell-generated")]
    direct: Option<DirectEthornell>,
    #[cfg(feature = "entis-generated")]
    entis: Option<EntisOwner>,
}

static LIFE: Mutex<Lifetime> = Mutex::new(Lifetime::new());
// Ordinary app retirement publishes only the scalar watermark and lets the
// worker drain before any producer mutation. True Flutter platform cleanup
// additionally observes this guard before Flutter destroys its reader.
static GPU_OPERATION: Mutex<()> = Mutex::new(());
static GPU_PHASE: AtomicU8 = AtomicU8::new(0);
struct OperationPhase;
impl OperationPhase {
    fn set(phase: u8) {
        GPU_PHASE.store(phase, Ordering::Release);
    }
}
impl Drop for OperationPhase {
    fn drop(&mut self) {
        Self::set(0);
    }
}
thread_local! { static OWNER_SLOT: RefCell<Option<Owner>> = const { RefCell::new(None) }; }
const INVALIDATE_TIMEOUT: Duration = Duration::from_millis(40);
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);
// New codes apply only to opt-in direct-generated native start. Kotlin's
// existing five-method Demo path is unchanged; an eventual host must
// explicitly reconcile these states before enabling the direct choice.
#[cfg(feature = "ethornell-generated")]
const DIRECT_FOLLOWUP: i32 = 4;
#[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
const DIRECT_RETIRED_POISONED: i32 = 5;
#[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
const DIRECT_CLOSED_POISONED: i32 = 6;
#[cfg(feature = "ethornell-generated")]
const DIRECT_CLOSE_UNVERIFIED: i32 = 7;
#[cfg(feature = "ethornell-generated")]
const DIRECT_INPUT_STORED: i32 = 8;
#[cfg(feature = "entis-generated")]
const ENTIS_STAGE_ZERO: i32 = 9;
#[cfg(feature = "entis-generated")]
const ENTIS_STAGE_ONE: i32 = 10;
#[cfg(feature = "entis-generated")]
const ENTIS_STAGE_TWO: i32 = 11;

fn status(id: u64, epoch: u64) -> i32 {
    LIFE.lock()
        .map_or(QUARANTINED, |life| life.draw_status(id, epoch))
}
fn quarantine(id: u64) {
    if let Ok(mut life) = LIFE.lock() {
        life.quarantine(id);
    }
}

impl Owner {
    fn prepare(id: u64, _engine: EngineSelection) -> Result<Self> {
        // Only Vulkan is admitted. No environment override or GLES fallback.
        let mut desc = wgpu::InstanceDescriptor::new_without_display_handle();
        desc.backends = wgpu::Backends::VULKAN;
        let instance = wgpu::Instance::new(desc);
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            apply_limit_buckets: false,
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
        }))
        .context("request Vulkan adapter")?;
        let info = adapter.get_info();
        ensure!(info.backend == wgpu::Backend::Vulkan, "non-Vulkan adapter");
        let (device, queue) =
            pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
                .context("request Vulkan device")?;
        let lost = Arc::new(AtomicBool::new(false));
        device.set_device_lost_callback({
            let lost = Arc::clone(&lost);
            move |_, _| lost.store(true, Ordering::Release)
        });
        let origin = Instant::now();
        let mut session = Session::start(Duration::ZERO);
        session.set_running(false, Duration::ZERO)?;
        eprintln!(
            "urgal generated Android backend=Vulkan type={:?}",
            info.device_type
        );
        Ok(Self {
            id,
            instance,
            adapter,
            device,
            queue,
            lost,
            gate: TargetGate::new(),
            active: None,
            retained: None,
            last_submission: None,
            session,
            origin,
            draw_right: false,
            #[cfg(feature = "ethornell-generated")]
            direct: matches!(_engine, EngineSelection::Ethornell).then(DirectEthornell::default),
            #[cfg(feature = "entis-generated")]
            entis: if matches!(_engine, EngineSelection::Entis) {
                Some(EntisOwner::new()?)
            } else {
                None
            },
        })
    }

    fn is_direct(&self) -> bool {
        #[cfg(feature = "ethornell-generated")]
        if self.direct.is_some() {
            return true;
        }
        #[cfg(feature = "entis-generated")]
        if self.entis.is_some() {
            return true;
        }
        false
    }

    /// The caller holds GPU_OPERATION, owns the JNI call's WindowRef and has
    /// already checked scalar session/epoch admission. No pending target may
    /// be silently replaced.
    fn attach(&mut self, epoch: u64, extent: Extent, window: WindowRef) -> Result<i32> {
        if self.active.is_some() || self.retained.is_some() {
            return Ok(REPLACE);
        }
        let admission = status(self.id, epoch);
        if admission != OK {
            return Ok(admission);
        }
        // SAFETY: LiveSurface owns window until its Surface is dropped, field
        // order is explicit, and the target never crosses the owner thread.
        OperationPhase::set(2); // native surface creation
        let surface = unsafe {
            self.instance
                .create_surface_unsafe(wgpu::SurfaceTargetUnsafe::RawHandle {
                    raw_display_handle: Some(AndroidDisplayHandle::new().into()),
                    raw_window_handle: AndroidNdkWindowHandle::new(window.0).into(),
                })
        }?;
        let config = surface
            .get_default_config(&self.adapter, extent.width, extent.height)
            .context("Vulkan adapter incompatible with Android surface")?;
        OperationPhase::set(3); // renderer setup
        let renderer =
            (!self.is_direct()).then(|| FixtureRenderer::new(&self.device, config.format));
        // A cleanup can publish while creating the surface. Recheck before
        // configure; any abandoned surface drops before its owned window.
        let admission = status(self.id, epoch);
        if admission != OK {
            return Ok(admission);
        }
        OperationPhase::set(4);
        surface.configure(&self.device, &config);
        let target = LiveSurface {
            epoch,
            surface,
            #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
            format: config.format,
            renderer,
            window,
        };
        if let Err(target) = self.gate.attach(epoch, extent, target) {
            drop(target);
            return Ok(STALE);
        }
        self.active = Some((epoch, extent));
        self.session.set_running(true, self.origin.elapsed())?;
        Ok(OK)
    }

    /// Caller has the GPU-operation guard for the whole method. Retry/replace
    /// leaves the supplied pending edge unconsumed. Only actual queue.present
    /// commits input and generated scene state.
    fn draw(
        &mut self,
        epoch: u64,
        extent: Extent,
        window: WindowRef,
        confirm: bool,
    ) -> Result<i32> {
        ensure!(!self.lost.load(Ordering::Acquire), "Vulkan device lost");
        #[cfg(feature = "entis-generated")]
        if let Some(entis) = &self.entis {
            if extent.width < 128
                || extent.height < 96
                || !WindowRenderer::drawable(extent)
                || (confirm && (!entis.game.ready() || entis.game.stage() >= 2))
            {
                return Ok(INVALID);
            }
        }
        if !window.matches_extent(extent) {
            return Ok(REPLACE);
        }
        if let Some((current, size)) = self.active {
            if current != epoch || size != extent {
                return Ok(REPLACE);
            }
            let same = self
                .gate
                .draw(epoch, extent, |target| target.window.0 == window.0)
                .context("active target lost")?;
            if !same {
                return Ok(REPLACE);
            }
            drop(window); // duplicate acquisition, not the target's reference
        } else {
            let attached = self.attach(epoch, extent, window)?;
            if attached != OK {
                return Ok(attached);
            }
        }
        let admission = status(self.id, epoch);
        if admission != OK {
            return Ok(admission);
        }
        let next_right = self.draw_right ^ confirm;
        let direct_mode = self.is_direct();
        let result = self
            .gate
            .draw(epoch, extent, |target| -> Result<i32> {
                OperationPhase::set(5);
                let frame = match target.surface.get_current_texture() {
                    wgpu::CurrentSurfaceTexture::Success(frame) => frame,
                    wgpu::CurrentSurfaceTexture::Suboptimal(frame) => {
                        drop(frame);
                        return Ok(REPLACE);
                    }
                    wgpu::CurrentSurfaceTexture::Timeout
                    | wgpu::CurrentSurfaceTexture::Occluded => return Ok(RETRY),
                    wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                        return Ok(REPLACE);
                    }
                    wgpu::CurrentSurfaceTexture::Validation => {
                        anyhow::bail!("Android surface validation error")
                    }
                };
                if frame.texture.width() != extent.width || frame.texture.height() != extent.height
                {
                    return Ok(REPLACE);
                }
                OperationPhase::set(6);
                let view = frame.texture.create_view(&Default::default());
                let mut encoder = self.device.create_command_encoder(&Default::default());
                // Before irreversible upstream mutation, stale acquisition is
                // an ordinary refusal, not a lost input.
                let admission = status(self.id, epoch);
                if admission != OK {
                    return Ok(admission);
                }
                #[cfg(feature = "ethornell-generated")]
                let direct_frame = if let Some(direct) = self.direct.as_mut() {
                    self.session.confirm(false);
                    self.session.confirm(confirm);
                    let step = self
                        .session
                        .step(self.origin.elapsed())?
                        .context("direct generated owner suspended")?;
                    self.session.confirm(false);
                    Some(direct.encode(
                        DirectTarget {
                            device: &self.device,
                            queue: &self.queue,
                            format: target.format,
                            extent,
                        },
                        &step,
                        confirm,
                        &mut encoder,
                        &view,
                    )?)
                } else {
                    None
                };
                #[cfg(feature = "entis-generated")]
                let entis_frame = if let Some(entis) = self.entis.as_mut() {
                    Some(entis.encode(
                        &self.device,
                        target.format,
                        extent,
                        &mut encoder,
                        &view,
                        confirm,
                    )?)
                } else {
                    None
                };
                if !direct_mode {
                    target
                        .renderer
                        .as_ref()
                        .context("missing generated demo renderer")?
                        .encode(&mut encoder, &view, extent, next_right)?;
                }
                let admission = status(self.id, epoch);
                if admission != OK {
                    ensure!(
                        !direct_mode,
                        "direct engine mutated before surface invalidation"
                    );
                    return Ok(admission);
                }
                OperationPhase::set(7);
                self.last_submission = Some(self.queue.submit([encoder.finish()]));
                // If cleanup arrived after submit, do not present; retire drains
                // the tracked actual submission before releasing the target.
                let admission = status(self.id, epoch);
                if admission != OK {
                    ensure!(
                        !direct_mode,
                        "direct engine mutated before submitted surface invalidation"
                    );
                    return Ok(admission);
                }
                // This operation linearizes at the final admission check.
                // App invalidation may publish afterward, but the producer
                // stays intact until owner retirement; actual platform cleanup
                // still must observe this operation guard.
                OperationPhase::set(8);
                self.queue.present(frame);
                #[cfg(feature = "ethornell-generated")]
                if let Some(transaction) = direct_frame {
                    OperationPhase::set(9);
                    return Ok(match transaction.after_actual_present(&self.adapter)? {
                        Presented::Frame => OK,
                        Presented::InputStored => DIRECT_INPUT_STORED,
                        Presented::Followup => DIRECT_FOLLOWUP,
                    });
                }
                #[cfg(feature = "entis-generated")]
                if let Some(pending) = entis_frame {
                    OperationPhase::set(9);
                    return self
                        .entis
                        .as_mut()
                        .context("Entis owner vanished before actual present")?
                        .after_actual_present(&pending, confirm);
                }
                Ok(OK)
            })
            .context("active target rejected draw")??;
        if result == OK && !direct_mode {
            OperationPhase::set(9);
            self.session.confirm(false);
            self.session.confirm(confirm);
            let step = self
                .session
                .step(self.origin.elapsed())?
                .context("presented suspended session")?;
            ensure!(step.confirm_pressed == confirm, "generated edge mismatch");
            self.session.confirm(false);
            self.draw_right = next_right;
        }
        Ok(result)
    }

    fn drain(&mut self) -> Result<()> {
        // This is the only submission owner. Wait for the actual most recent
        // submission, including an index not returned to us if a call panicked.
        self.device.poll(wgpu::PollType::Wait {
            submission_index: None,
            timeout: Some(DRAIN_TIMEOUT),
        })?;
        ensure!(
            !self.lost.load(Ordering::Acquire),
            "Vulkan device lost while draining"
        );
        self.last_submission = None;
        Ok(())
    }
    fn retire(&mut self, epoch: u64) -> Result<i32> {
        if self.active.is_some_and(|(live, _)| live > epoch)
            || self
                .retained
                .as_ref()
                .is_some_and(|(live, _)| *live > epoch)
        {
            return Ok(STALE);
        }
        let retired = self.gate.retire_through(epoch);
        if let Some(target) = retired {
            let live = target.epoch;
            self.retained = Some((live, target)); // preserve ownership before any error
            ensure!(
                self.active.take().is_some_and(|(active, _)| active == live),
                "retired target absent from owner"
            );
        }
        // Retiring an absent target also waits the actual device queue. This
        // covers a configure/submit panic that never returned a local receipt.
        self.session.set_running(false, self.origin.elapsed())?;
        self.session.confirm(false);
        self.drain()?;
        drop(self.retained.take()); // Surface before WindowRef
        #[cfg(feature = "ethornell-generated")]
        if let Some(direct) = self.direct.as_mut() {
            let suspended = direct.suspend();
            if let Err(error) = &suspended {
                eprintln!("urgal direct generated suspend failed after target drain: {error:#}");
            }
            if suspended.is_err()
                || direct.is_poisoned()
                || LIFE
                    .lock()
                    .map_or(true, |life| life.is_quarantined(self.id))
            {
                quarantine(self.id);
                return Ok(DIRECT_RETIRED_POISONED);
            }
        }
        #[cfg(feature = "entis-generated")]
        if self.entis.is_some()
            && LIFE.lock().map_or(true, |life| life.is_quarantined(self.id))
        {
            quarantine(self.id);
            return Ok(DIRECT_RETIRED_POISONED);
        }
        Ok(OK)
    }
    fn can_close(&self) -> bool {
        self.active.is_none() && self.retained.is_none() && self.last_submission.is_none()
    }
}

fn boundary(id: i64, call: impl FnOnce(u64) -> i32) -> i32 {
    let Ok(id) = u64::try_from(id) else {
        return INVALID;
    };
    if id == 0 {
        return INVALID;
    }
    match catch_unwind(AssertUnwindSafe(|| call(id))) {
        Ok(code) => code,
        Err(_) => {
            quarantine(id);
            PANIC
        }
    }
}
fn on_owner(id: u64, call: impl FnOnce(&mut Owner) -> Result<i32>) -> i32 {
    OWNER_SLOT.with(|slot| {
        let mut slot = slot.borrow_mut();
        let Some(owner) = slot.as_mut().filter(|owner| owner.id == id) else {
            return OWNER;
        };
        match call(owner) {
            Ok(code) => code,
            Err(error) => {
                eprintln!("urgal generated Android owner error: {error:#}");
                quarantine(id);
                GPU
            }
        }
    })
}

// Exact instance JNI symbols for Kotlin NativeGeneratedBridge, no overloads.
// SAFETY: the caller is the declared JNI method; opaque receiver/env are not
// dereferenced. Only nativeDraw forwards the live env/Surface to public NDK.
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeStart(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
) -> i32 {
    start_owner(id, EngineSelection::Demo)
}

// Opt-in generated direct renderer. Future host code must negotiate this
// distinct explicit entrypoint and its additional status codes before use.
#[cfg(feature = "ethornell-generated")]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeStartEthornell(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
) -> i32 {
    start_owner(id, EngineSelection::Ethornell)
}

#[cfg(feature = "entis-generated")]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeStartEntis(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
) -> i32 {
    start_owner(id, EngineSelection::Entis)
}

fn start_owner(id: i64, engine: EngineSelection) -> i32 {
    boundary(id, |id| {
        OWNER_SLOT.with(|slot| {
            let mut slot = slot.borrow_mut();
            if slot.is_some() {
                return OWNER;
            }
            let admission = LIFE.lock().map_or(QUARANTINED, |mut life| life.start(id));
            if admission != OK {
                return admission;
            }
            match Owner::prepare(id, engine) {
                Ok(owner) => {
                    *slot = Some(owner);
                    OK
                }
                Err(_) => {
                    if let Ok(mut life) = LIFE.lock() {
                        life.finish(id);
                    }
                    GPU
                }
            }
        })
    })
}

/// # Safety
/// `env` must be the current JNI environment and `surface` the live Surface
/// argument supplied by the declared JNI method, on the owner worker.
#[unsafe(no_mangle)]
pub unsafe extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeDraw(
    env: *mut c_void,
    _this: *mut c_void,
    surface: *mut c_void,
    id: i64,
    epoch: i64,
    width: i32,
    height: i32,
    confirm: u8,
) -> i32 {
    boundary(id, |id| {
        if epoch <= 0 || !valid_extent(width, height, MAX_EXTENT) || confirm > 1 {
            return INVALID;
        }
        let epoch = epoch as u64;
        let extent = Extent {
            width: width as u32,
            height: height as u32,
        };
        on_owner(id, |owner| {
            if !valid_extent(
                width,
                height,
                owner.device.limits().max_texture_dimension_2d,
            ) {
                return Ok(INVALID);
            }
            let _guard = GPU_OPERATION
                .lock()
                .map_err(|_| anyhow::anyhow!("GPU operation guard poisoned"))?;
            let admission = status(id, epoch);
            if admission != OK {
                return Ok(admission);
            }
            let _phase = OperationPhase;
            OperationPhase::set(1); // NDK acquisition
            // SAFETY: live JNI arguments remain valid for this call only.
            let Some(window) = (unsafe { WindowRef::acquire(env, surface) }) else {
                return Ok(RETRY);
            };
            owner.draw(epoch, extent, window, confirm != 0)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeInvalidate(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
    epoch: i64,
    platform: u8,
) -> i32 {
    boundary(id, |id| {
        if epoch <= 0 || platform > 1 {
            return INVALID;
        }
        let admission = LIFE.lock().map_or(QUARANTINED, |mut life| {
            life.invalidate(id, epoch as u64, platform != 0)
        });
        if admission != OK {
            return admission;
        }
        if platform == 0 {
            // Ordinary app changes never release or configure the producer
            // until worker retirement. No UI-thread wait for the GPU.
            return OK;
        }
        // True platform cleanup may invalidate the reader after returning.
        // An exact duplicate app watermark can be upgraded to this barrier.
        // Encode finite phase and reason, without exposing arbitrary logs.
        let reason = await_operation_barrier(&GPU_OPERATION, INVALIDATE_TIMEOUT);
        let base = match reason {
            BarrierResult::Clear => return OK,
            BarrierResult::Deadline => -100,
            BarrierResult::Poisoned => -200,
        };
        let phase = i32::from(GPU_PHASE.load(Ordering::Acquire));
        quarantine(id);
        base - phase
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeRetire(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
    epoch: i64,
) -> i32 {
    boundary(id, |id| {
        if epoch <= 0 {
            return INVALID;
        }
        let epoch = epoch as u64;
        if !LIFE.lock().is_ok_and(|life| life.may_retire(id, epoch)) {
            return STALE;
        }
        on_owner(id, |owner| {
            // Only this TLS owner can submit. Main invalidation checks a short
            // operation guard; GPU drain is deliberately not under that guard.
            owner.retire(epoch)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_urgal_player_preview_native2_NativeGeneratedBridge_nativeClose(
    _env: *mut c_void,
    _this: *mut c_void,
    id: i64,
) -> i32 {
    boundary(id, |id| {
        OWNER_SLOT.with(|slot| {
            let mut slot = slot.borrow_mut();
            let Some(owner) = slot.as_ref().filter(|owner| owner.id == id) else {
                return OWNER;
            };
            if !owner.can_close() {
                return OWNER;
            }
            #[cfg(feature = "ethornell-generated")]
            let direct_clean =
                if let Some(direct) = slot.as_mut().and_then(|owner| owner.direct.take()) {
                    match direct.close() {
                        Ok(clean) => Some(clean),
                        Err(error) => {
                            eprintln!("urgal direct generated close failed: {error:#}");
                            quarantine(id);
                            // Retired platform resources were released, but no
                            // upstream close receipt is available. Never claim it.
                            drop(slot.take());
                            if let Ok(mut life) = LIFE.lock() {
                                life.finish(id);
                            }
                            return DIRECT_CLOSE_UNVERIFIED;
                        }
                    }
                } else {
                    None
                };
            #[cfg(not(feature = "ethornell-generated"))]
            #[cfg(feature = "entis-generated")]
            let direct_clean: Option<bool> = None;
            #[cfg(feature = "entis-generated")]
            let direct_clean =
                if let Some(mut entis) = slot.as_mut().and_then(|owner| owner.entis.take()) {
                    entis.game.close();
                    Some(true)
                } else {
                    direct_clean
                };
            drop(slot.take());
            #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
            let direct_clean = direct_clean
                .map(|clean| clean && LIFE.lock().is_ok_and(|life| !life.is_quarantined(id)));
            #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
            if direct_clean == Some(false) {
                quarantine(id);
            }
            let result = LIFE.lock().map_or(QUARANTINED, |mut life| life.finish(id));
            #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
            if result == OK && direct_clean == Some(false) {
                return DIRECT_CLOSED_POISONED;
            }
            result
        })
    })
}
