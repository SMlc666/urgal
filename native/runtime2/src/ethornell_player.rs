//! Reusable generated interactive Ethornell owner for platform adapters. The upstream renderer writes the
//! host's acquired attachment directly; there is no extra blit/translated IR.
use crate::{Extent, Step};
use anyhow::{Context, Result, ensure};
use std::collections::VecDeque;
use urgal_ethornell_native_adapter::{EthornellGraphics, generated_player::InteractiveFixture};

pub struct GeneratedEthornell {
    fixture: Option<InteractiveFixture>,
    format: wgpu::TextureFormat,
    size: Extent,
    running: bool,
    held: bool,
    edges: VecDeque<bool>,
    delivered_press: bool,
    saved_receipt: bool,
    saved_reported: bool,
}
impl GeneratedEthornell {
    pub fn open(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        format: wgpu::TextureFormat,
        size: Extent,
        first: &Step,
    ) -> Result<Self> {
        Self::open_impl(device, queue, format, size, first, false)
    }

    pub fn open_colored(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        format: wgpu::TextureFormat,
        size: Extent,
        first: &Step,
    ) -> Result<Self> {
        Self::open_impl(device, queue, format, size, first, true)
    }

    fn open_impl(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        format: wgpu::TextureFormat,
        size: Extent,
        first: &Step,
        colored: bool,
    ) -> Result<Self> {
        ensure!(size.width > 0 && size.height > 0, "zero generated target");
        let graphics = EthornellGraphics {
            device,
            queue,
            format,
            width: size.width,
            height: size.height,
        };
        let fixture = if colored {
            InteractiveFixture::open_colored(graphics)?
        } else {
            InteractiveFixture::open(graphics)?
        };
        let mut this = Self {
            fixture: Some(fixture),
            format,
            size,
            running: true,
            held: false,
            edges: VecDeque::new(),
            delivered_press: false,
            saved_receipt: false,
            saved_reported: false,
        };
        this.step(first)?;
        Ok(this)
    }

    fn fixture(&mut self) -> Result<&mut InteractiveFixture> {
        self.fixture
            .as_mut()
            .context("closed generated Ethornell owner")
    }

    pub fn reconfigure(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        format: wgpu::TextureFormat,
        size: Extent,
    ) -> Result<()> {
        ensure!(size.width > 0 && size.height > 0, "zero generated target");
        if format != self.format {
            self.fixture()?
                .session_mut()
                .attach_graphics(EthornellGraphics {
                    device,
                    queue,
                    format,
                    width: size.width,
                    height: size.height,
                })?;
        } else if size != self.size {
            self.fixture()?
                .session_mut()
                .resize_surface(size.width, size.height)?;
        }
        self.size = size;
        self.format = format;
        Ok(())
    }

    pub fn set_running(&mut self, running: bool) -> Result<()> {
        if running != self.running {
            self.fixture()?
                .session_mut()
                .pause(if running { 0 } else { 1 })?;
            self.running = running;
            self.held = false;
            self.edges.clear();
        }
        Ok(())
    }

    /// Ordinary Return down/up in FIFO order. The generated scene observes the
    /// real upstream input accumulator, rather than a host-side confirmation.
    pub fn stage_enter(&mut self, down: bool) -> Result<()> {
        if self.running && down != self.held {
            ensure!(self.edges.len() < 32, "generated input queue exhausted");
            self.edges.push_back(down);
            self.held = down;
        }
        Ok(())
    }

    pub fn step(&mut self, step: &Step) -> Result<()> {
        let now =
            u64::try_from(step.elapsed.as_nanos()).context("Ethornell absolute clock overflow")?;
        while let Some(down) = self.edges.pop_front() {
            self.fixture()?
                .session_mut()
                .input(if down { 4 } else { 5 }, 0.0, 0.0, 13, 0.0)?;
            self.delivered_press |= down;
        }
        let game = self.fixture()?;
        game.session_mut().step(now)?;
        ensure!(
            game.session_mut().take_pcm().iter().all(|p| *p == [0.0; 2]),
            "generated scene unexpectedly produced audio"
        );
        ensure!(
            !game.session_mut().is_closed() && game.drain_events()? == 0,
            "generated scene closed before explicit request"
        );
        let saved = game.saved();
        if saved && !self.saved_reported {
            ensure!(
                self.delivered_press,
                "generated scene saved without actual Enter delivery"
            );
            self.saved_receipt = true;
        }
        Ok(())
    }

    /// Generated input remains owner-local; inspect staging without dispatch.
    pub fn pending_enter_edges(&self) -> impl Iterator<Item = bool> + '_ {
        self.edges.iter().copied()
    }

    pub fn enter_is_held(&self) -> bool {
        self.held
    }

    /// The authored BP emitted the actual upstream title event after close-mode initialization.
    pub fn ready(&self) -> Result<bool> {
        Ok(self
            .fixture
            .as_ref()
            .context("closed generated Ethornell owner")?
            .ready())
    }

    /// Authored colored transition marker, independent of GPU presentation.
    pub fn input_visual_authored(&self) -> Result<bool> {
        Ok(self
            .fixture
            .as_ref()
            .context("closed generated Ethornell owner")?
            .input_visual_authored())
    }

    /// Inspect the actual upstream generated store, never a host flag.
    pub fn stored(&self) -> Result<bool> {
        Ok(self
            .fixture
            .as_ref()
            .context("closed generated Ethornell owner")?
            .saved())
    }

    /// The upstream store has advanced but its frame has not yet been presented.
    pub fn store_awaits_present(&self) -> bool {
        self.saved_receipt && !self.saved_reported
    }

    pub fn encode(
        &mut self,
        encoder: &mut wgpu::CommandEncoder,
        view: &wgpu::TextureView,
    ) -> Result<()> {
        self.fixture()?.session_mut().render_to(view, encoder)?;
        Ok(())
    }

    pub fn presented(&mut self, first: bool, adapter: &wgpu::Adapter) -> Result<()> {
        self.presented_after_store_admission(first, adapter, true)
    }

    /// A real render can precede the authored scene's next redraw deadline;
    /// only the caller's qualified store admission consumes that receipt.
    pub fn presented_after_store_admission(
        &mut self,
        first: bool,
        adapter: &wgpu::Adapter,
        acknowledge_store: bool,
    ) -> Result<()> {
        ensure!(
            self.ready()?,
            "generated frame presented before authored readiness"
        );
        if first {
            let info = adapter.get_info();
            eprintln!(
                "ETHORNELL_GENERATED_PRESENT width={} height={} backend={:?} type={:?} adapter={:?}",
                self.size.width, self.size.height, info.backend, info.device_type, info.name
            );
        }
        if acknowledge_store && self.saved_receipt {
            eprintln!("ETHORNELL_GENERATED_INPUT_STORED");
            self.saved_receipt = false;
            self.saved_reported = true;
        }
        Ok(())
    }

    /// Only for cancelled pre-ready host startup after actual GPU drain.
    /// Drop the uninitialized fixture, not an invented upstream close event.
    pub fn cancel_before_ready(&mut self) -> Result<()> {
        ensure!(!self.ready()?, "ready generated owner needs authored close");
        drop(
            self.fixture
                .take()
                .context("generated owner already closed")?,
        );
        eprintln!("ETHORNELL_GENERATED_CANCELLED_BEFORE_READY");
        Ok(())
    }

    pub fn close(&mut self) -> Result<()> {
        let mut fixture = self
            .fixture
            .take()
            .context("generated owner already closed")?;
        fixture.session_mut().request_close()?;
        // Native close mode 1 belongs to the generated script. No fabricated
        // confirmation, forced close flag, or generic host fallback is used.
        ensure!(
            fixture.session_mut().is_closed() && fixture.drain_events()? == 1,
            "generated upstream did not close explicitly"
        );
        fixture.finish()?;
        eprintln!("ETHORNELL_GENERATED_CLOSED");
        Ok(())
    }
}
