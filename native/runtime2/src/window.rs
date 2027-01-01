//! Bounded native desktop presentation smoke; no Flutter, CPU readback or game assets.
use std::{
    fmt,
    io::{self, Write},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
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
    session::Session,
    target_gate::{Extent, TargetGate},
};

const FRAME_LIMIT: u32 = 120;
const PERIOD: Duration = Duration::from_millis(16);
const TIMEOUT: Duration = Duration::from_secs(15);
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);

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
    fn create(event_loop: &ActiveEventLoop) -> Result<Self> {
        let window = Arc::new(
            event_loop.create_window(
                Window::default_attributes()
                    .with_title("Urgal native window smoke")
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
            self.resizes += 1;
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
        receipt(format_args!("window FOCUS focused={focused}"))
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
                    self.confirms += 1;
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
                self.presents += 1;
                // A mapped window is not initialized. Only emit READY and
                // input/resize receipts after a real successful queue present.
                if self.presents == 1 {
                    receipt(format_args!(
                        "window READY present=1 focused={}",
                        self.focused
                    ))?;
                }
                if let Some((count, size)) = self.pending_resize_receipt
                    && size == self.size
                {
                    receipt(format_args!(
                        "window RESIZE count={count} width={} height={} present={}",
                        size.width, size.height, self.presents
                    ))?;
                    self.pending_resize_receipt = None;
                }
                if confirmed {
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
                self.recoveries += 1;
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
        self.recoveries += 1;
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

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.presentation.is_none() && self.result.is_none() {
            match Presentation::create(event_loop) {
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

    fn window_event(&mut self, event_loop: &ActiveEventLoop, id: WindowId, event: WindowEvent) {
        let Some(presentation) = self.presentation.as_mut() else {
            return;
        };
        if self.result.is_some() || id != presentation.window.id() {
            return;
        }
        let result = match event {
            WindowEvent::CloseRequested | WindowEvent::Destroyed => {
                self.finish(
                    event_loop,
                    Err(anyhow::anyhow!("window closed before frame limit")),
                );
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
        } else if presentation.presents == FRAME_LIMIT {
            self.finish(event_loop, Ok(()));
        }
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        if self.result.is_some() {
            return;
        }
        let deadline = self.started + TIMEOUT;
        let now = Instant::now();
        if now >= deadline {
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
            event_loop.set_control_flow(ControlFlow::WaitUntil(self.next_frame.min(deadline)));
            return;
        }
        event_loop.set_control_flow(ControlFlow::WaitUntil(deadline));
    }
}

pub(crate) fn smoke() -> Result<()> {
    let event_loop = EventLoop::new()?;
    let started = Instant::now();
    let mut app = App {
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
    let p = app.presentation.context("window never initialized")?;
    let info = p.adapter.get_info();
    ensure!(p.presents == FRAME_LIMIT, "incomplete presentation witness");
    println!(
        "window PASS backend={:?} type={:?} adapter={:?} presents={} resizes={} confirm_edges={} recoveries={}",
        info.backend, info.device_type, info.name, p.presents, p.resizes, p.confirms, p.recoveries
    );
    Ok(())
}
