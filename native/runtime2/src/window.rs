//! Shared native desktop presentation owner; generated smoke and player only.
use std::{
    fmt,
    io::{self, Write},
    path::PathBuf,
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
use urgal_native_runtime::{
    Extent, FixtureRenderer, HyFixtureRenderer, Session, TargetGate,
    entis::{GeneratedEntis, WindowRenderer as EntisWindowRenderer},
    hy::{
        generated::{ChoiceDirection, GeneratedHy},
        vm::avg::CtrlSide,
    },
    hy_read_ledger::AuthoredReadLedger,
    hy_system_save::SystemSave,
};

const FRAME_LIMIT: u32 = 120;
const PERIOD: Duration = Duration::from_millis(16);
const TIMEOUT: Duration = Duration::from_secs(15);
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mode {
    Smoke,
    Player(u64),
    HyPlayer(u64),
    HyChoicePlayer(u64),
    EntisPlayer(u64),
    #[cfg(feature = "siglus-upstream-fixture")]
    SiglusPlayer(u64),
    #[cfg(feature = "ethornell-upstream")]
    EthornellPlayer(u64),
}
impl Mode {
    fn player_id(self) -> Option<u64> {
        match self {
            Self::Smoke => None,
            Self::Player(id)
            | Self::HyPlayer(id)
            | Self::HyChoicePlayer(id)
            | Self::EntisPlayer(id) => Some(id),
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
    fn is_hy(self) -> bool {
        matches!(self, Self::HyPlayer(_) | Self::HyChoicePlayer(_))
    }
    fn is_hy_choice(self) -> bool {
        matches!(self, Self::HyChoicePlayer(_))
    }
    fn is_entis(self) -> bool {
        matches!(self, Self::EntisPlayer(_))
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum HyChoiceEdge {
    Move(ChoiceDirection),
    Submit,
}
#[derive(Default)]
struct HyChoiceInput {
    pending: Option<HyChoiceEdge>,
}
impl HyChoiceInput {
    fn stage(&mut self, edge: HyChoiceEdge) {
        if self.pending.is_none() {
            self.pending = Some(edge);
        }
    }
    fn retire(&mut self) {
        self.pending = None;
    }
    fn take(&mut self) -> Option<HyChoiceEdge> {
        self.pending.take()
    }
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
    hy_renderer: Option<HyFixtureRenderer>,
    hy: Option<GeneratedHy>,
    hy_read_ledger: Option<AuthoredReadLedger>,
    hy_system_save: Option<SystemSave>,
    hy_choice_input: HyChoiceInput,
    entis: Option<GeneratedEntis>,
    entis_renderer: Option<EntisWindowRenderer>,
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
        let attributes = Window::default_attributes()
            .with_title(match mode {
                Mode::Smoke => "Urgal native window smoke",
                Mode::Player(_) => "Urgal native generated player",
                Mode::HyPlayer(_) => "Urgal native generated Hy player",
                Mode::HyChoicePlayer(_) => "Urgal native generated Hy choice player",
                Mode::EntisPlayer(_) => "Urgal native generated Entis player",
                #[cfg(feature = "siglus-upstream-fixture")]
                Mode::SiglusPlayer(_) => "Urgal native generated Siglus player",
                #[cfg(feature = "ethornell-upstream")]
                Mode::EthornellPlayer(_) => "Urgal native generated Ethornell player",
            })
            .with_inner_size(PhysicalSize::new(
                320,
                if mode.is_siglus() {
                    180
                } else if mode.is_ethornell() || mode.is_hy() || mode.is_entis() {
                    240
                } else {
                    200
                },
            ));
        let attributes = if mode.is_hy() || mode.is_entis() {
            attributes.with_min_inner_size(PhysicalSize::new(128, 96))
        } else {
            attributes
        };
        let window = Arc::new(event_loop.create_window(attributes)?);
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
        let renderer = (!mode.is_direct() && !mode.is_hy() && !mode.is_entis())
            .then(|| FixtureRenderer::new(&device, config.format));
        let hy_renderer = mode
            .is_hy()
            .then(|| HyFixtureRenderer::new(&device, config.format));
        let profile = if matches!(mode, Mode::HyPlayer(_)) {
            std::env::var_os("URGAL2_GENERATED_HY_READ_DIR").map(PathBuf::from)
        } else {
            None
        };
        let hy_read_ledger = profile.clone().map(AuthoredReadLedger::load).transpose()?;
        let hy_system_save = profile.map(SystemSave::load).transpose()?;
        let mut hy = if mode.is_hy() {
            let generated = if mode.is_hy_choice() {
                GeneratedHy::new_choice()
            } else if let Some(save) = &hy_system_save {
                GeneratedHy::with_system_flags(save.flags())
            } else {
                GeneratedHy::new()
            };
            Some(generated.map_err(|e| anyhow::anyhow!("generated Hy startup: {e:?}"))?)
        } else {
            None
        };
        if let (Some(hy), Some(ledger)) = (&mut hy, &hy_read_ledger) {
            hy.seed_reads(ledger.keys());
        }
        let (entis, entis_renderer) = if mode.is_entis() {
            (
                Some(GeneratedEntis::open()?),
                Some(EntisWindowRenderer::new(&device, config.format)),
            )
        } else {
            (None, None)
        };
        let mut gate = TargetGate::new();
        gate.attach(1, size, surface)
            .map_err(|_| anyhow::anyhow!("initial surface attach rejected"))?;
        let origin = Instant::now();
        let focused = window.has_focus();
        if let Some(hy) = hy.as_mut() {
            hy.focus(focused);
            // Initial state is a real winit window query; subsequent
            // focus transitions remain actual WindowEvent receipts.
            eprintln!("hy FOCUS focused={focused}");
        }
        if mode.is_entis() {
            eprintln!("entis FOCUS focused={focused}");
        }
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
            hy_renderer,
            hy,
            hy_read_ledger,
            hy_system_save,
            hy_choice_input: HyChoiceInput::default(),
            entis,
            entis_renderer,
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
        // sees READY. Advance only authored Ethornell/Hy startup while
        // unfocused; once ready has actually presented, normal focus
        // suspension resumes. No input is accepted during startup.
        let running = owner_running(
            self.size,
            self.focused,
            self.occluded,
            self.surface_occluded,
            (self.mode.is_ethornell() || self.mode.is_hy() || self.mode.is_entis())
                && !self.ready_presented,
        ) && (!self.mode.is_hy() || HyFixtureRenderer::drawable(self.size))
            && (!self.mode.is_entis() || EntisWindowRenderer::drawable(self.size));
        if !running && let Some(hy) = self.hy.as_mut() {
            self.hy_choice_input.retire();
            hy.suspended();
        }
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
        if !drawable(self.size)
            || self.mode.is_hy() && !HyFixtureRenderer::drawable(self.size)
            || self.mode.is_entis() && !EntisWindowRenderer::drawable(self.size)
        {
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
            if let Some(hy) = self.hy.as_mut() {
                // Invalidate any held/pending physical input at a new target
                // extent; no previous Enter edge is replayed after resize.
                self.hy_choice_input.retire();
                hy.suspended();
                self.session.set_running(false, self.origin.elapsed())?;
                self.session.confirm(false);
            }
            if self.mode.is_entis() {
                self.session.set_running(false, self.origin.elapsed())?;
                self.session.confirm(false);
            }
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
        if let Some(hy) = self.hy.as_mut() {
            hy.focus(focused);
        }
        self.sync_running()?;
        if !focused {
            self.hy_choice_input.retire();
            // Lost-focus releases may never arrive. Clear held state while
            // suspended; synthetic/repeated presses are ignored on resume.
            self.session.confirm(false);
        }
        if self.mode == Mode::Smoke {
            receipt(format_args!("window FOCUS focused={focused}"))?;
        } else if self.mode.is_hy() {
            eprintln!("hy FOCUS focused={focused}");
        } else if self.mode.is_entis() {
            eprintln!("entis FOCUS focused={focused}");
        }
        Ok(())
    }

    fn keyboard(&mut self, event: winit::event::KeyEvent, synthetic: bool) -> Result<()> {
        if let Some(hy) = self.hy.as_mut() {
            let side = match event.physical_key {
                PhysicalKey::Code(KeyCode::ControlLeft) => Some(CtrlSide::Left),
                PhysicalKey::Code(KeyCode::ControlRight) => Some(CtrlSide::Right),
                _ => None,
            };
            if let Some(side) = side {
                match event.state {
                    ElementState::Released => hy.ctrl(side, false, false),
                    ElementState::Pressed
                        if self.ready_presented
                            && self.focused
                            && self.configured
                            && !self.occluded
                            && !self.surface_occluded
                            && !synthetic =>
                    {
                        hy.ctrl(side, true, event.repeat)
                    }
                    _ => (),
                }
                return Ok(());
            }
            if !self.ready_presented && event.state == ElementState::Pressed {
                return Ok(());
            }
            if self.mode.is_hy_choice() {
                let choice = hy.choice_selection();
                let edge = match event.physical_key {
                    PhysicalKey::Code(KeyCode::ArrowUp) => {
                        Some(HyChoiceEdge::Move(ChoiceDirection::Up))
                    }
                    PhysicalKey::Code(KeyCode::ArrowDown) => {
                        Some(HyChoiceEdge::Move(ChoiceDirection::Down))
                    }
                    PhysicalKey::Code(KeyCode::Enter) if choice.is_some() => {
                        Some(HyChoiceEdge::Submit)
                    }
                    _ => None,
                };
                if let Some(edge) = edge {
                    if event.physical_key == PhysicalKey::Code(KeyCode::Enter)
                        && event.state == ElementState::Released
                    {
                        self.session.confirm(false);
                    }
                    // No unpresented choice edge, held keyboard repeat,
                    // synthetic focus event, or second edge from the same
                    // paint crosses the native acquired-frame boundary.
                    if event.state == ElementState::Pressed
                        && !event.repeat
                        && !synthetic
                        && self.ready_presented
                        && self.focused
                        && self.configured
                        && !self.occluded
                        && !self.surface_occluded
                        && choice.is_some_and(|selection| selection.presented)
                    {
                        self.hy_choice_input.stage(edge);
                    }
                    return Ok(());
                }
            }
        }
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
        if let Some(game) = self.entis.as_ref() {
            match event.state {
                ElementState::Released => self.session.confirm(false),
                ElementState::Pressed
                    if self.ready_presented
                        && self.focused
                        && self.configured
                        && !self.occluded
                        && !self.surface_occluded
                        && !event.repeat
                        && !synthetic
                        && game.stage() < 2 =>
                {
                    self.session.confirm(true)
                }
                _ => (),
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
                        (self.mode.is_ethornell() || self.mode.is_hy() || self.mode.is_entis())
                            && !self.ready_presented,
                    ) && (!self.mode.is_hy()
                        || HyFixtureRenderer::drawable(self.size))
                        && (!self.mode.is_entis() || EntisWindowRenderer::drawable(self.size));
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
                let confirmed = step.as_ref().is_some_and(|step| step.confirm_pressed);
                if confirmed && !self.mode.is_hy() && !self.mode.is_entis() {
                    self.draw_right = !self.draw_right;
                    self.confirms = self
                        .confirms
                        .checked_add(1)
                        .context("confirm count overflow")?;
                }
                let view = frame.texture.create_view(&Default::default());
                let mut encoder = self.device.create_command_encoder(&Default::default());
                let hy_frame = if let Some(hy) = self.hy.as_mut() {
                    let delta = step.as_ref().map_or(0.0, |s| s.delta.as_secs_f64());
                    let choice_edge = self.hy_choice_input.take();
                    ensure!(
                        !(confirmed && choice_edge.is_some()),
                        "overlapping Hy input edges"
                    );
                    let direction = match choice_edge {
                        Some(HyChoiceEdge::Move(direction)) => Some(direction),
                        _ => None,
                    };
                    let choice_confirm = choice_edge == Some(HyChoiceEdge::Submit);
                    let plan = hy
                        .prepare_input(
                            delta,
                            (confirmed || choice_confirm) && self.focused && self.ready_presented,
                            direction,
                            step.is_some(),
                        )
                        .map_err(|e| anyhow::anyhow!("generated Hy frame: {e:?}"))?;
                    self.hy_renderer
                        .as_ref()
                        .context("missing generated Hy renderer")?
                        .encode(&mut encoder, &view, self.size, &plan)?;
                    Some(plan)
                } else {
                    None
                };
                let entis_frame = if let Some(game) = self.entis.as_mut() {
                    let frame = game.prepare(confirmed && self.focused && self.ready_presented)?;
                    let redrawn = self
                        .entis_renderer
                        .as_mut()
                        .context("missing native Entis renderer")?
                        .encode(&self.device, &mut encoder, &view, self.size, &frame)?;
                    Some((frame, redrawn))
                } else {
                    None
                };
                if self.mode.is_entis() {
                    ensure!(entis_frame.is_some(), "missing native Entis owner");
                } else if self.mode.is_hy() {
                    ensure!(hy_frame.is_some(), "missing generated Hy owner");
                } else if let Some(renderer) = self.renderer.as_ref() {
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
                let entis_ready = if let Some((frame, redrawn)) = entis_frame {
                    // The target owner has actual submit/present above.
                    self.entis_renderer
                        .as_mut()
                        .context("missing rendered Entis owner")?
                        .after_present(&frame)?;
                    let game = self.entis.as_mut().context("missing presented Entis owner")?;
                    let result = game.after_present(&frame)?;
                    if result.first_ready || result.changed_revision {
                        eprintln!(
                            "entis PRESENTED revision={} stage={} redraw={} first_ready={} executed={}",
                            result.request.revision,
                            result.stage,
                            redrawn,
                            result.first_ready,
                            game.executed()
                        );
                    }
                    game.ready()
                } else {
                    true
                };
                let hy_ready = if let Some(plan) = hy_frame {
                    let hy = self.hy.as_mut().context("missing presented Hy owner")?;
                    let old_reads = hy.read_count();
                    let result = hy
                        .after_present(plan.id)
                        .map_err(|e| anyhow::anyhow!("generated Hy present receipt: {e:?}"))?;
                    if result.first_ready
                        || result.input.is_some()
                        || result.read_count != old_reads
                    {
                        eprintln!(
                            "hy PRESENTED stage={} visible={} reads={} input={:?} first_ready={}",
                            plan.stage_asset,
                            plan.visible_chars,
                            result.read_count,
                            result.input,
                            result.first_ready
                        );
                    }
                    hy.ready()
                } else {
                    true
                };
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
                if !self.ready_presented && engine_ready && hy_ready && entis_ready {
                    if self.mode.is_hy() {
                        let info = self.adapter.get_info();
                        eprintln!(
                            "hy TARGET backend={:?} type={:?} adapter={:?}",
                            info.backend, info.device_type, info.name
                        );
                    }
                    if self.mode.is_entis() {
                        let info = self.adapter.get_info();
                        eprintln!(
                            "entis TARGET backend={:?} type={:?} adapter={:?}",
                            info.backend, info.device_type, info.name
                        );
                    }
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
                    } else if self.mode.is_hy() {
                        eprintln!(
                            "hy RESIZE count={count} width={} height={} present={}",
                            size.width, size.height, self.presents
                        );
                    }
                    if let Some(game) = self.entis.as_ref() {
                        eprintln!(
                            "entis RESIZE count={count} width={} height={} present={} stage={}",
                            size.width,
                            size.height,
                            self.presents,
                            game.stage()
                        );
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
        if !was_ready
            && self.ready_presented
            && (self.mode.is_ethornell() || self.mode.is_hy() || self.mode.is_entis())
        {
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
                    if self.mode.is_hy_choice() {
                        self.hy_choice_input.retire();
                        if let Some(hy) = self.hy.as_mut() {
                            hy.suspended();
                        }
                        self.session.set_running(false, self.origin.elapsed())?;
                        self.session.confirm(false);
                        self.sync_running()?;
                    }
                    if self.mode.is_entis() {
                        self.session.set_running(false, self.origin.elapsed())?;
                        self.session.confirm(false);
                        self.sync_running()?;
                    }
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
        if let Some(hy) = self.hy.as_mut() {
            self.hy_choice_input.retire();
            hy.suspended();
            self.session.confirm(false);
        }
        if self.mode.is_entis() {
            self.session.confirm(false);
        }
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
        if self.mode.is_hy() {
            self.hy_renderer = Some(HyFixtureRenderer::new(&self.device, self.config.format));
        } else if let Some(renderer) = self.entis_renderer.as_mut() {
            renderer.resize_format(&self.device, self.config.format)?;
        } else if !self.mode.is_direct() {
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
        if let Some(mut game) = self.entis.take() {
            game.close();
            drop(self.entis_renderer.take());
            eprintln!(
                "entis RETIRED stage={} executed={}",
                game.stage(),
                game.executed()
            );
        }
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

pub(crate) fn hy_player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    finish_player(id, Mode::HyPlayer(id))
}

pub(crate) fn hy_choice_player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    finish_player(id, Mode::HyChoicePlayer(id))
}

pub(crate) fn entis_player(raw_id: &str) -> Result<()> {
    let id = player_protocol::session_id(raw_id).context("invalid player session identifier")?;
    finish_player(id, Mode::EntisPlayer(id))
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
    let finished = run(mode).and_then(|mut owner| {
        if let Some(presentation) = &mut owner
            && let (Some(hy), Some(ledger)) = (&presentation.hy, presentation.hy_read_ledger.take())
        {
            ledger
                .commit(&hy.read_keys())
                .context("commit generated Hy reads")?;
        }
        if let Some(save) = owner.as_mut().and_then(|p| p.hy_system_save.take()) {
            save.commit().context("commit generated Hy system flags")?;
        }
        Ok(owner)
    });
    match finished {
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
    fn generated_hy_choice_input_is_one_edge_and_retires_without_replay() {
        let mut input = HyChoiceInput::default();
        input.stage(HyChoiceEdge::Move(ChoiceDirection::Down));
        input.stage(HyChoiceEdge::Submit);
        assert_eq!(
            input.take(),
            Some(HyChoiceEdge::Move(ChoiceDirection::Down))
        );
        assert_eq!(input.take(), None);
        input.stage(HyChoiceEdge::Submit);
        input.retire();
        assert_eq!(input.take(), None);
        input.stage(HyChoiceEdge::Move(ChoiceDirection::Up));
        assert_eq!(input.take(), Some(HyChoiceEdge::Move(ChoiceDirection::Up)));
    }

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
