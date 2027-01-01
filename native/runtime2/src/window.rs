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

use crate::{
    gpu::fixture_pipeline,
    player_protocol::{self, Control},
    session::Session,
    target_gate::{Extent, TargetGate},
};

const FRAME_LIMIT: u32 = 120;
const PERIOD: Duration = Duration::from_millis(16);
const TIMEOUT: Duration = Duration::from_secs(15);
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mode {
    Smoke,
    Player(u64),
}

fn admit_stop(mode: Mode, control: Control) -> Result<()> {
    match mode {
        Mode::Player(id) if player_protocol::accepts_close(id, control) => Ok(()),
        _ => bail!("invalid player control request"),
    }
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

struct Presentation {
    mode: Mode,
    window: Arc<Window>,
    instance: wgpu::Instance,
    adapter: wgpu::Adapter,
    device: wgpu::Device,
    device_lost: Arc<AtomicBool>,
    queue: wgpu::Queue,
    config: wgpu::SurfaceConfiguration,
    pipeline: wgpu::RenderPipeline,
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
                    })
                    .with_inner_size(PhysicalSize::new(320, 200)),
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
        let pipeline = fixture_pipeline(&device, config.format);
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
            pipeline,
            gate,
            epoch: 1,
            size,
            configured: false,
            last_submission: None,
            session: Session::start(Duration::ZERO),
            origin,
            focused,
            occluded: false,
            surface_occluded: false,
            draw_right: false,
            presents: 0,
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
        self.session.set_running(
            drawable(self.size) && self.focused && !self.occluded && !self.surface_occluded,
            self.origin.elapsed(),
        )
    }

    fn configure(&mut self) -> Result<()> {
        ensure!(!self.device_lost.load(Ordering::Acquire), "GPU device lost");
        if !drawable(self.size) {
            self.configured = false;
            return Ok(());
        }
        self.config.width = self.size.width;
        self.config.height = self.size.height;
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

    fn keyboard(&mut self, event: winit::event::KeyEvent, synthetic: bool) {
        if event.physical_key == PhysicalKey::Code(KeyCode::Enter) {
            match event.state {
                ElementState::Released => self.session.confirm(false),
                ElementState::Pressed if self.focused && !event.repeat && !synthetic => {
                    self.session.confirm(true);
                }
                _ => (),
            }
        }
    }

    fn draw(&mut self) -> Result<()> {
        ensure!(!self.device_lost.load(Ordering::Acquire), "GPU device lost");
        if !self.configured || self.occluded {
            return Ok(());
        }
        // The texture is acquired, submitted and presented inside the owner
        // borrow. No surface/texture clone or per-frame CPU wait escapes it.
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
                    self.session
                        .set_running(self.focused && !self.occluded, self.origin.elapsed())?;
                }
                let confirmed = self
                    .session
                    .step(self.origin.elapsed())?
                    .is_some_and(|step| step.confirm_pressed);
                if confirmed {
                    self.draw_right = !self.draw_right;
                    self.confirms = self
                        .confirms
                        .checked_add(1)
                        .context("confirm count overflow")?;
                }
                let view = frame.texture.create_view(&Default::default());
                let mut encoder = self.device.create_command_encoder(&Default::default());
                {
                    let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                        color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                            view: &view,
                            depth_slice: None,
                            resolve_target: None,
                            ops: wgpu::Operations {
                                load: wgpu::LoadOp::Clear(wgpu::Color::RED),
                                store: wgpu::StoreOp::Store,
                            },
                        })],
                        ..Default::default()
                    });
                    let half = (self.size.width / 2).max(1);
                    pass.set_pipeline(&self.pipeline);
                    pass.set_scissor_rect(
                        if self.draw_right {
                            self.size.width - half
                        } else {
                            0
                        },
                        0,
                        half,
                        self.size.height,
                    );
                    pass.draw(0..3, 0..1);
                }
                self.last_submission = Some(self.queue.submit([encoder.finish()]));
                self.window.pre_present_notify();
                self.queue.present(frame);
                self.presents = self
                    .presents
                    .checked_add(1)
                    .context("present count overflow")?;
                // A mapped window is not initialized. Only emit READY and
                // input/resize receipts after a real successful queue present.
                if self.presents == 1 {
                    match self.mode {
                        Mode::Smoke => receipt(format_args!(
                            "window READY present=1 focused={}",
                            self.focused
                        ))?,
                        Mode::Player(id) => receipt(format_args!("URGAL/1 READY {id}"))?,
                    }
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
        if let Some(submission_index) = self.last_submission.take() {
            self.device.poll(wgpu::PollType::Wait {
                submission_index: Some(submission_index),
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
        self.pipeline = fixture_pipeline(&self.device, self.config.format);
        self.gate
            .attach(epoch, self.size, surface)
            .map_err(|_| anyhow::anyhow!("replacement surface attach rejected"))?;
        self.epoch = epoch;
        self.recoveries = self
            .recoveries
            .checked_add(1)
            .context("recovery count overflow")?;
        self.configure()
    }

    fn close(&mut self) -> Result<()> {
        // Once retired, no further submission can use the surface. Keep it
        // alive through the last GPU wait, then drop it before window teardown.
        let retired = self.gate.retire_through(self.epoch);
        self.configured = false;
        self.drain()?;
        drop(retired);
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
                    && matches!(self.mode, Mode::Player(_))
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
            } => {
                presentation.keyboard(event, is_synthetic);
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
            || self.presentation.as_ref().is_none_or(|p| p.presents == 0)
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
    if matches!(mode, Mode::Player(_)) {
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
    match run(Mode::Player(id)) {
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
