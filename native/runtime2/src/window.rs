//! Shared native desktop presentation owner; generated smoke and player only.
use std::{
    fmt,
    io::{self, Write},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

use anyhow::{Context, Result, bail, ensure};
use winit::{
    application::ApplicationHandler,
    dpi::PhysicalSize,
    event::{ElementState, WindowEvent},
    event_loop::{ActiveEventLoop, ControlFlow, EventLoop},
    keyboard::{KeyCode, PhysicalKey},
    window::{Window, WindowId},
};

use crate::player_protocol::{self, Control};
use urgal_native_runtime::{Extent, FixtureRenderer, Session, TargetGate};

const FRAME_LIMIT: u32 = 120;
const PERIOD: Duration = Duration::from_millis(16);
const TIMEOUT: Duration = Duration::from_secs(15);
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mode {
    Smoke,
    Player(u64),
    #[cfg(feature = "siglus-upstream-fixture")]
    SiglusPlayer(u64),
    #[cfg(feature = "ethornell-upstream")]
    EthornellPlayer(u64),
}
impl Mode {
    fn player_id(self) -> Option<u64> {
        match self {
            Self::Smoke => None,
            Self::Player(id) => Some(id),
            #[cfg(feature = "siglus-upstream-fixture")]
            Self::SiglusPlayer(id) => Some(id),
            #[cfg(feature = "ethornell-upstream")]
            Self::EthornellPlayer(id) => Some(id),
        }
    }
    fn is_siglus(self) -> bool {
        match self {
            #[cfg(feature = "siglus-upstream-fixture")]
            Self::SiglusPlayer(_) => true,
            _ => false,
        }
    }
    fn is_ethornell(self) -> bool {
        match self {
            #[cfg(feature = "ethornell-upstream")]
            Self::EthornellPlayer(_) => true,
            _ => false,
        }
    }
    fn is_direct(self) -> bool {
        self.is_siglus() || self.is_ethornell()
    }
}

fn admit_stop(mode: Mode, control: Control) -> Result<()> {
    ensure!(
        mode.player_id()
            .is_some_and(|id| player_protocol::accepts_close(id, control)),
        "invalid player control request"
    );
    Ok(())
}

/// The bounded smoke driver synchronizes with actual observed receipts.
fn receipt(args: fmt::Arguments<'_>) -> Result<()> {
    let mut stdout = io::stdout().lock();
    writeln!(stdout, "{args}")?;
    stdout.flush()?;
    Ok(())
}

fn extent(size: PhysicalSize<u32>) -> Extent {
    Extent {
        width: size.width,
        height: size.height,
    }
}

fn drawable(size: Extent) -> bool {
    size.width != 0 && size.height != 0
}

fn owner_running(
    size: Extent,
    focused: bool,
    occluded: bool,
    surface_occluded: bool,
    bootstrapping_ethornell: bool,
) -> bool {
    drawable(size) && !occluded && !surface_occluded && (focused || bootstrapping_ethornell)
}

#[cfg(any(feature = "ethornell-upstream", test))]
fn owner_accepts_ethornell_input(ready_presented: bool, focused: bool, synthetic: bool) -> bool {
    ready_presented && focused && !synthetic
}

struct Presentation {
    mode: Mode,
    window: Arc<Window>,
    instance: wgpu::Instance,
    adapter: wgpu::Adapter,
    device: wgpu::Device,
    device_lost: Arc<AtomicBool>,
    queue: wgpu::Queue,
    config: wgpu::SurfaceConfiguration,
    renderer: Option<FixtureRenderer>,
    #[cfg(feature = "siglus-upstream-fixture")]
    siglus: Option<crate::siglus::window::GeneratedSiglus>,
    #[cfg(feature = "ethornell-upstream")]
    ethornell: Option<crate::ethornell_window::GeneratedEthornell>,
    gate: TargetGate<wgpu::Surface<'static>>,
    epoch: u64,
    size: Extent,
    configured: bool,
    last_submission: Option<wgpu::SubmissionIndex>,
    session: Session,
    origin: Instant,
    focused: bool,
    occluded: bool,
    surface_occluded: bool,
    draw_right: bool,
    presents: u32,
    ready_presented: bool,
    resizes: u32,
    observed_size: Extent,
    pending_resize_receipt: Option<(u32, Extent)>,
    confirms: u32,
    recoveries: u32,
}

impl Presentation {
    fn create(event_loop: &ActiveEventLoop, mode: Mode) -> Result<Self> {
        let window = Arc::new(
            event_loop.create_window(
                Window::default_attributes()
                    .with_title(match mode {
                        Mode::Smoke => "Urgal native window smoke",
                        Mode::Player(_) => "Urgal native generated player",
                        #[cfg(feature = "siglus-upstream-fixture")]
                        Mode::SiglusPlayer(_) => "Urgal native generated Siglus player",
                        #[cfg(feature = "ethornell-upstream")]
                        Mode::EthornellPlayer(_) => "Urgal native generated Ethornell player",
                    })
                    .with_inner_size(PhysicalSize::new(
                        320,
                        if mode.is_siglus() {
                            180
                        } else if mode.is_ethornell() {
                            240
                        } else {
                            200
                        },
                    )),
            )?,
        );
        let instance = wgpu::Instance::new(
            wgpu::InstanceDescriptor::new_with_display_handle(Box::new(
                event_loop.owned_display_handle(),
            ))
            .with_env(),
        );
        // Arc keeps the underlying platform window alive for the safe surface.
        let surface = instance.create_surface(Arc::clone(&window))?;
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            apply_limit_buckets: false,
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: Some(&surface),
            force_fallback_adapter: false,
        }))
        .context("request surface-compatible wgpu adapter")?;
        let (device, queue) =
            pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
                .context("request native presentation device")?;
        let device_lost = Arc::new(AtomicBool::new(false));
        device.set_device_lost_callback({
            let device_lost = Arc::clone(&device_lost);
            move |_, _| device_lost.store(true, Ordering::Release)
        });
        let size = extent(window.inner_size());
        let config = surface
            .get_default_config(&adapter, size.width.max(1), size.height.max(1))
            .context("surface is incompatible with adapter")?;
        let session = Session::start(Duration::ZERO);
        #[cfg(feature = "siglus-upstream-fixture")]
        let (session, siglus) = if mode.is_siglus() {
            let mut session = session;
            let first = session
                .step(Duration::ZERO)?
                .context("generated owner bootstrap")?;
            let siglus = crate::siglus::window::GeneratedSiglus::open(
                &instance,
                &adapter,
                &device,
                &queue,
                config.format,
                &first,
            )?;
            (session, Some(siglus))
        } else {
            (session, None)
        };
        #[cfg(feature = "ethornell-upstream")]
        let (session, ethornell) = if mode.is_ethornell() {
            let mut session = session;
            let first = session
                .step(Duration::ZERO)?
                .context("generated owner bootstrap")?;
            let game = crate::ethornell_window::GeneratedEthornell::open(
                &device,
                &queue,
                config.format,
                size,
                &first,
            )?;
            (session, Some(game))
        } else {
            (session, None)
        };
        let renderer = (!mode.is_direct()).then(|| FixtureRenderer::new(&device, config.format));
        let mut gate = TargetGate::new();
        gate.attach(1, size, surface)
            .map_err(|_| anyhow::anyhow!("initial surface attach rejected"))?;
        let origin = Instant::now();
        let focused = window.has_focus();
        let mut this = Self {
            mode,
            window,
            instance,
            adapter,
            device,
            device_lost,
            queue,
            config,
            renderer,
            #[cfg(feature = "siglus-upstream-fixture")]
            siglus,
            #[cfg(feature = "ethornell-upstream")]
            ethornell,
            gate,
            epoch: 1,
            size,
            configured: false,
            last_submission: None,
            session,
            origin,
            focused,
            occluded: false,
            surface_occluded: false,
            draw_right: false,
            presents: 0,
            ready_presented: false,
            resizes: 0,
            observed_size: size,
            pending_resize_receipt: None,
            confirms: 0,
            recoveries: 0,
        };
        this.sync_running()?;
        this.configure()?;
        Ok(this)
    }

    fn sync_running(&mut self) -> Result<()> {
        // The mapped desktop window may not have focus until its host
        // sees READY. Advance only authored Ethornell startup while
        // unfocused; once ready has actually presented, normal focus
        // suspension resumes. No input is accepted during startup.
        let running = owner_running(
            self.size,
            self.focused,
            self.occluded,
            self.surface_occluded,
            self.mode.is_ethornell() && !self.ready_presented,
        );
        #[cfg(feature = "siglus-upstream-fixture")]
        if !running && let Some(siglus) = self.siglus.as_mut() {
            siglus.cancel_input();
        }
        self.session.set_running(running, self.origin.elapsed())?;
        #[cfg(feature = "ethornell-upstream")]
        if let Some(game) = self.ethornell.as_mut() {
            game.set_running(running)?;
        }
        Ok(())
    }

    fn configure(&mut self) -> Result<()> {
        ensure!(!self.device_lost.load(Ordering::Acquire), "GPU device lost");
        if !drawable(self.size) {
            self.configured = false;
            return Ok(());
        }
        self.config.width = self.size.width;
        self.config.height = self.size.height;
        #[cfg(feature = "ethornell-upstream")]
        if let Some(game) = self.ethornell.as_mut() {
            game.reconfigure(&self.device, &self.queue, self.config.format, self.size)?;
        }
        self.gate
            .draw(self.epoch, self.size, |surface| {
                surface.configure(&self.device, &self.config);
            })
            .context("active surface rejected configuration")?;
        self.configured = true;
        Ok(())
    }

    fn resize(&mut self, size: PhysicalSize<u32>) -> Result<()> {
        let next = extent(size);
        if next != self.size {
            ensure!(
                self.gate.resize(self.epoch, next),
                "resize lost active epoch"
            );
            self.size = next;
            #[cfg(feature = "siglus-upstream-fixture")]
            if let Some(siglus) = self.siglus.as_mut() {
                siglus.cancel_input();
            }
            self.sync_running()?;
            self.configure()?;
        }
        Ok(())
    }

    fn observe_resize(&mut self, size: PhysicalSize<u32>) -> Result<()> {
        self.resize(size)?;
        let observed = extent(size);
        if observed != self.observed_size {
            // Count distinct actual Resized events, not recovery-time queries.
            self.observed_size = observed;
            self.resizes = self
                .resizes
                .checked_add(1)
                .context("resize count overflow")?;
            self.pending_resize_receipt = Some((self.resizes, observed));
        }
        Ok(())
    }

    fn focus(&mut self, focused: bool) -> Result<()> {
        self.focused = focused;
        self.sync_running()?;
        if !focused {
            // Lost-focus releases may never arrive. Clear held state while
            // suspended; synthetic/repeated presses are ignored on resume.
            self.session.confirm(false);
        }
        if self.mode == Mode::Smoke {
            receipt(format_args!("window FOCUS focused={focused}"))?;
        }
        Ok(())
    }

    fn keyboard(&mut self, event: winit::event::KeyEvent, synthetic: bool) -> Result<()> {
        if event.physical_key != PhysicalKey::Code(KeyCode::Enter) {
            return Ok(());
        }
        #[cfg(feature = "ethornell-upstream")]
        if let Some(game) = self.ethornell.as_mut() {
            if owner_accepts_ethornell_input(self.ready_presented, self.focused, synthetic) {
                match event.state {
                    ElementState::Pressed if !event.repeat => game.stage_enter(true)?,
                    ElementState::Released => game.stage_enter(false)?,
                    _ => (),
                }
            }
            return Ok(());
        }
        if !self.mode.is_direct() {
            match event.state {
                ElementState::Released => self.session.confirm(false),
                ElementState::Pressed if self.focused && !event.repeat && !synthetic => {
                    self.session.confirm(true)
                }
                _ => (),
            }
        }
        Ok(())
    }

    #[cfg(feature = "siglus-upstream-fixture")]
    fn cursor_moved(&mut self, x: f64, y: f64) {
        if self.focused
            && self.configured
            && !self.occluded
            && !self.surface_occluded
            && let Some(siglus) = self.siglus.as_mut()
        {
            siglus.mouse_move(x, y, self.size);
        }
    }

    fn draw(&mut self) -> Result<()> {
        ensure!(!self.device_lost.load(Ordering::Acquire), "GPU device lost");
        if !self.configured || self.occluded {
            return Ok(());
        }
        // The texture is acquired, submitted and presented inside the owner
        // borrow. No surface/texture clone or per-frame CPU wait escapes it.
        let was_ready = self.ready_presented;
        let status = self
            .gate
            .draw(self.epoch, self.size, |surface| {
                let (frame, reconfigure) = match surface.get_current_texture() {
                    wgpu::CurrentSurfaceTexture::Success(frame) => (frame, false),
                    wgpu::CurrentSurfaceTexture::Suboptimal(frame) => (frame, true),
                    wgpu::CurrentSurfaceTexture::Timeout => return Ok(FrameStatus::Retry),
                    wgpu::CurrentSurfaceTexture::Occluded => return Ok(FrameStatus::Occluded),
                    wgpu::CurrentSurfaceTexture::Outdated => return Ok(FrameStatus::Reconfigure),
                    wgpu::CurrentSurfaceTexture::Lost => return Ok(FrameStatus::Lost),
                    wgpu::CurrentSurfaceTexture::Validation => {
                        bail!("surface acquisition validation error")
                    }
                };
                // A suboptimal texture may no longer match the configured
                // extent. Do not encode a stale scissor into it.
                if frame.texture.width() != self.size.width
                    || frame.texture.height() != self.size.height
                {
                    return Ok(FrameStatus::Reconfigure);
                }
                if self.surface_occluded {
                    self.surface_occluded = false;
                    let running = owner_running(
                        self.size,
                        self.focused,
                        self.occluded,
                        self.surface_occluded,
                        self.mode.is_ethornell() && !self.ready_presented,
                    );
                    self.session.set_running(running, self.origin.elapsed())?;
                    #[cfg(feature = "ethornell-upstream")]
                    if let Some(game) = self.ethornell.as_mut() {
                        game.set_running(running)?;
                    }
                }
                let step = self.session.step(self.origin.elapsed())?;
                #[cfg(feature = "siglus-upstream-fixture")]
                if let (Some(siglus), Some(step)) = (self.siglus.as_mut(), step.as_ref()) {
                    siglus.step(step)?;
                }
                #[cfg(feature = "ethornell-upstream")]
                if let (Some(game), Some(step)) = (self.ethornell.as_mut(), step.as_ref()) {
                    game.step(step)?;
                }
                let confirmed = step.is_some_and(|step| step.confirm_pressed);
                if confirmed {
                    self.draw_right = !self.draw_right;
                    self.confirms = self
                        .confirms
                        .checked_add(1)
                        .context("confirm count overflow")?;
                }
                let view = frame.texture.create_view(&Default::default());
                let mut encoder = self.device.create_command_encoder(&Default::default());
                if let Some(renderer) = self.renderer.as_ref() {
                    renderer.encode(&mut encoder, &view, self.size, self.draw_right)?;
                } else if self.mode.is_siglus() {
                    #[cfg(feature = "siglus-upstream-fixture")]
                    self.siglus
                        .as_ref()
                        .context("missing direct Siglus owner")?
                        .encode(&mut encoder, &view);
                    #[cfg(not(feature = "siglus-upstream-fixture"))]
                    bail!("Siglus owner unavailable");
                } else {
                    #[cfg(feature = "ethornell-upstream")]
                    self.ethornell
                        .as_mut()
                        .context("missing direct Ethornell owner")?
                        .encode(&mut encoder, &view)?;
                    #[cfg(not(feature = "ethornell-upstream"))]
                    bail!("missing fixture renderer");
                }
                self.last_submission = Some(self.queue.submit([encoder.finish()]));
                self.window.pre_present_notify();
                self.queue.present(frame);
                #[cfg(feature = "ethornell-upstream")]
                let engine_ready = if let Some(game) = self.ethornell.as_mut() {
                    let ready = game.ready()?;
                    if ready {
                        game.presented(!self.ready_presented, &self.adapter)?;
                    }
                    ready
                } else {
                    true
                };
                #[cfg(not(feature = "ethornell-upstream"))]
                let engine_ready = true;
                #[cfg(feature = "siglus-upstream-fixture")]
                if let Some(siglus) = self.siglus.as_mut() {
                    siglus.presented();
                }
                self.presents = self
                    .presents
                    .checked_add(1)
                    .context("present count overflow")?;
                // A mapped window or an uninitialized generated BP frame
                // is not READY. Emit once on actual authored readiness plus
                // successful present, retaining the original Demo/Smoke path.
                if !self.ready_presented && engine_ready {
                    if let Some(id) = self.mode.player_id() {
                        receipt(format_args!("URGAL/1 READY {id}"))?;
                    } else {
                        receipt(format_args!(
                            "window READY present=1 focused={}",
                            self.focused
                        ))?;
                    }
                    self.ready_presented = true;
                }
                if let Some((count, size)) = self.pending_resize_receipt
                    && size == self.size
                {
                    if self.mode == Mode::Smoke {
                        receipt(format_args!(
                            "window RESIZE count={count} width={} height={} present={}",
                            size.width, size.height, self.presents
                        ))?;
                    }
                    self.pending_resize_receipt = None;
                }
                if confirmed && self.mode == Mode::Smoke {
                    receipt(format_args!(
                        "window CONFIRM edge={} present={}",
                        self.confirms, self.presents
                    ))?;
                }
                Ok(FrameStatus::Presented { reconfigure })
            })
            .context("active surface rejected draw")??;
        if !was_ready && self.ready_presented && self.mode.is_ethornell() {
            self.sync_running()?;
        }
        match status {
            FrameStatus::Presented { reconfigure: true } | FrameStatus::Reconfigure => {
                self.recoveries = self
                    .recoveries
                    .checked_add(1)
                    .context("recovery count overflow")?;
                // Configure only after the acquired texture has been consumed
                // or dropped, using the latest native window extent.
                let current = self.window.inner_size();
                if extent(current) == self.size {
                    self.configure()?;
                } else {
                    self.resize(current)?;
                }
            }
            FrameStatus::Lost => self.recreate_surface()?,
            FrameStatus::Occluded => {
                self.surface_occluded = true;
                self.sync_running()?;
            }
            FrameStatus::Presented { reconfigure: false } | FrameStatus::Retry => (),
        }
        Ok(())
    }

    fn drain(&mut self) -> Result<()> {
        let submission_index = self.last_submission.take();
        if submission_index.is_some() || self.mode.is_direct() {
            // A direct upstream may have initialized GPU resources before
            // the host obtained its first submission index. Early cancel
            // waits the real device queue rather than assuming no GPU work.
            self.device.poll(wgpu::PollType::Wait {
                submission_index,
                timeout: Some(DRAIN_TIMEOUT),
            })?;
        }
        ensure!(!self.device_lost.load(Ordering::Acquire), "GPU device lost");
        Ok(())
    }

    fn recreate_surface(&mut self) -> Result<()> {
        let retired = self
            .gate
            .retire_through(self.epoch)
            .context("lost surface absent")?;
        self.configured = false;
        // Retiring/reconfiguring a target is an actual owner suspension.
        self.session.set_running(false, self.origin.elapsed())?;
        #[cfg(feature = "siglus-upstream-fixture")]
        if let Some(siglus) = self.siglus.as_mut() {
            siglus.cancel_input();
        }
        #[cfg(feature = "ethornell-upstream")]
        if let Some(game) = self.ethornell.as_mut() {
            game.set_running(false)?;
        }
        self.drain()?;
        drop(retired);
        let epoch = self
            .epoch
            .checked_add(1)
            .context("surface epoch exhausted")?;
        let surface = self.instance.create_surface(Arc::clone(&self.window))?;
        // Surface format can change. Recreate pipeline rather than assuming
        // the previous format is compatible with the new attachment.
        self.config = surface
            .get_default_config(
                &self.adapter,
                self.size.width.max(1),
                self.size.height.max(1),
            )
            .context("new surface is incompatible with the existing adapter")?;
        if !self.mode.is_direct() {
            self.renderer = Some(FixtureRenderer::new(&self.device, self.config.format));
        }
        #[cfg(feature = "siglus-upstream-fixture")]
        if let Some(siglus) = self.siglus.as_mut() {
            siglus.resize_format(&self.device, self.config.format);
        }
        self.gate
            .attach(epoch, self.size, surface)
            .map_err(|_| anyhow::anyhow!("replacement surface attach rejected"))?;
        self.epoch = epoch;
        self.recoveries = self
            .recoveries
            .checked_add(1)
            .context("recovery count overflow")?;
        self.configure()?;
        self.sync_running()
    }

    fn close(&mut self) -> Result<()> {
        // Once retired, no further submission can use the surface. Keep it
        // alive through the last GPU wait, then drop it before window teardown.
        let retired = self.gate.retire_through(self.epoch);
        self.configured = false;
        self.drain()?;
        drop(retired);
        #[cfg(feature = "siglus-upstream-fixture")]
        if let Some(siglus) = self.siglus.as_mut() {
            siglus.save()?;
        }
        #[cfg(feature = "ethornell-upstream")]
        if let Some(game) = self.ethornell.as_mut() {
            if game.ready()? {
                game.close()?;
            } else {
                // Early host cancellation retires and drops genuine resources
                // but cannot claim authored close-mode execution.
                game.cancel_before_ready()?;
            }
        }
        Ok(())
    }
}

enum FrameStatus {
    Presented { reconfigure: bool },
    Retry,
    Occluded,
    Reconfigure,
    Lost,
}

struct App {
    mode: Mode,
    presentation: Option<Presentation>,
    started: Instant,
    next_frame: Instant,
    result: Option<Result<()>>,
}

impl App {
    fn finish(&mut self, event_loop: &ActiveEventLoop, reason: Result<()>) {
        if self.result.is_some() {
            return;
        }
        let cleanup = self
            .presentation
            .as_mut()
            .map(Presentation::close)
            .transpose();
        self.result = Some(reason.and(cleanup.map(|_| ())));
        event_loop.exit();
    }
}

impl ApplicationHandler<Control> for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.presentation.is_none() && self.result.is_none() {
            match Presentation::create(event_loop, self.mode) {
                Ok(presentation) => self.presentation = Some(presentation),
                Err(error) => self.finish(event_loop, Err(error)),
            }
        }
    }

    fn suspended(&mut self, event_loop: &ActiveEventLoop) {
        // This bounded desktop harness does not implement mobile/native
        // window destruction and recreation across app suspend.
        self.finish(event_loop, Err(anyhow::anyhow!("desktop smoke suspended")));
    }

    fn user_event(&mut self, event_loop: &ActiveEventLoop, control: Control) {
        if self.result.is_none() {
            self.finish(event_loop, admit_stop(self.mode, control));
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, id: WindowId, event: WindowEvent) {
        let Some(presentation) = self.presentation.as_mut() else {
            return;
        };
        if self.result.is_some() || id != presentation.window.id() {
            return;
        }
        let result = match event {
            WindowEvent::CloseRequested | WindowEvent::Destroyed => {
                let reason = if matches!(event, WindowEvent::CloseRequested)
                    && self.mode.player_id().is_some()
                {
                    Ok(())
                } else if self.mode == Mode::Smoke {
                    Err(anyhow::anyhow!("window closed before frame limit"))
                } else {
                    Err(anyhow::anyhow!("window closed before clean stop"))
                };
                self.finish(event_loop, reason);
                return;
            }
            WindowEvent::Resized(size) => presentation.observe_resize(size),
            WindowEvent::Focused(focused) => presentation.focus(focused),
            WindowEvent::Occluded(occluded) => {
                presentation.occluded = occluded;
                presentation.sync_running()
            }
            WindowEvent::KeyboardInput {
                event,
                is_synthetic,
                ..
            } => presentation.keyboard(event, is_synthetic),
            #[cfg(feature = "siglus-upstream-fixture")]
            WindowEvent::CursorMoved { position, .. } => {
                presentation.cursor_moved(position.x, position.y);
                Ok(())
            }
            WindowEvent::RedrawRequested => {
                self.next_frame = Instant::now() + PERIOD;
                presentation.draw()
            }
            _ => Ok(()),
        };
        if let Err(error) = result {
            self.finish(event_loop, Err(error));
        } else if self.mode == Mode::Smoke && presentation.presents == FRAME_LIMIT {
            self.finish(event_loop, Ok(()));
        }
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        if self.result.is_some() {
            return;
        }
        let deadline = if self.mode == Mode::Smoke
            || self
                .presentation
                .as_ref()
                .is_none_or(|p| !p.ready_presented)
        {
            Some(self.started + TIMEOUT)
        } else {
            None
        };
        let now = Instant::now();
        if deadline.is_some_and(|deadline| now >= deadline) {
            self.finish(
                event_loop,
                Err(anyhow::anyhow!("window presentation timed out")),
            );
            return;
        }
        if let Some(presentation) = &self.presentation
            && presentation.configured
            && !presentation.occluded
        {
            if now >= self.next_frame {
                presentation.window.request_redraw();
                self.next_frame = now + PERIOD;
            }
            event_loop.set_control_flow(ControlFlow::WaitUntil(
                deadline.map_or(self.next_frame, |deadline| self.next_frame.min(deadline)),
            ));
            return;
        }
        event_loop.set_control_flow(deadline.map_or(ControlFlow::Wait, ControlFlow::WaitUntil));
    }
}

fn run(mode: Mode) -> Result<Option<Presentation>> {
    let event_loop = EventLoop::<Control>::with_user_event().build()?;
    if mode.player_id().is_some() {
        let proxy = event_loop.create_proxy();
        // One terminal message only. On a native window close this blocked
        // reader is intentionally detached; process exit ends it, so input
        // cannot delay GPU/window cleanup or produce late owner callbacks.
        drop(
            thread::Builder::new()
                .name("generated-player-control".into())
                .spawn(move || {
                    let _ = proxy.send_event(player_protocol::read_control(io::stdin().lock()));
                })?,
        );
    }
    let started = Instant::now();
    let mut app = App {
        mode,
        presentation: None,
        started,
        next_frame: started,
        result: None,
    };
    let run = event_loop.run_app(&mut app);
    // Defensive cleanup if the event loop itself failed before finish.
    if app.result.is_none()
        && let Some(presentation) = &mut app.presentation
    {
        presentation.close()?;
    }
    run?;
    app.result.context("event loop exited without a result")??;
    Ok(app.presentation)
}

pub(crate) fn smoke() -> Result<()> {
    let p = run(Mode::Smoke)?.context("window never initialized")?;
    let info = p.adapter.get_info();
    ensure!(p.presents == FRAME_LIMIT, "incomplete presentation witness");
    println!(
        "window PASS backend={:?} type={:?} adapter={:?} presents={} resizes={} confirm_edges={} recoveries={}",
        info.backend, info.device_type, info.name, p.presents, p.resizes, p.confirms, p.recoveries
    );
    Ok(())
}

pub(crate) fn player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    // The owner has retired its surface and drained the final submission.
    // Drop window, device and remaining owner state before acknowledging close.
    finish_player(id, Mode::Player(id))
}

#[cfg(feature = "siglus-upstream-fixture")]
pub(crate) fn siglus_player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    finish_player(id, Mode::SiglusPlayer(id))
}

#[cfg(feature = "ethornell-upstream")]
pub(crate) fn ethornell_player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    finish_player(id, Mode::EthornellPlayer(id))
}

fn finish_player(id: u64, mode: Mode) -> Result<()> {
    match run(mode) {
        Ok(owner) => {
            drop(owner);
            receipt(format_args!("URGAL/1 CLOSED {id}"))
        }
        Err(error) => {
            // All diagnostics from the actual operation go to stderr via
            // main's Result. The protocol contains only a finite error code.
            let _ = receipt(format_args!("URGAL/1 ERROR {id} PLAYER_FAILED"));
            Err(error)
        }
    }
}

#[cfg(test)]
mod bootstrap_tests {
    use super::*;

    #[test]
    fn generated_ethornell_bootstrap_can_run_unfocused_but_input_waits_for_ready_present() {
        let size = Extent {
            width: 320,
            height: 240,
        };
        assert!(owner_running(size, false, false, false, true));
        assert!(!owner_running(size, false, false, false, false));
        assert!(!owner_running(size, true, true, false, true));
        assert!(!owner_running(size, true, false, true, true));
        assert!(!owner_running(
            Extent {
                width: 0,
                height: 240
            },
            true,
            false,
            false,
            true
        ));
        assert!(!owner_accepts_ethornell_input(false, true, false));
        assert!(!owner_accepts_ethornell_input(true, false, false));
        assert!(!owner_accepts_ethornell_input(true, true, true));
        assert!(owner_accepts_ethornell_input(true, true, false));
    }
}
