#![forbid(unsafe_code)]

//! Thin, owner-thread adapter to the exact upstream embedded API.
//! The caller retains the GPU target/encoder and platform services. No renderer
//! or render plan is translated or reimplemented here.

use std::{marker::PhantomData, rc::Rc, sync::Arc};

pub use ethornell_vm::archive::ArchiveSource;
pub use ethornell_vm::runtime::{
    HostConfig, HostEvent,
    hosted_files::{ResourceFiles, UserStore},
};
use ethornell_vm::{
    core::{EthornellError, Result},
    runtime::HostRuntime,
};

#[cfg(feature = "generated-player")]
pub mod generated_player;

/// Borrowed GPU target configuration from the actual platform owner. The
/// upstream renderer owns its commands; no extra device or render IR exists.
pub struct EthornellGraphics<'a> {
    pub device: &'a wgpu::Device,
    pub queue: &'a wgpu::Queue,
    pub format: wgpu::TextureFormat,
    pub width: u32,
    pub height: u32,
}

pub struct EthornellSession {
    runtime: HostRuntime,
    _owner: PhantomData<Rc<()>>,
}

impl EthornellSession {
    /// Caller owns exclusive access to the user store until this session drops.
    /// A real store should override UserStore::try_persist to propagate errors.
    pub fn open(
        config: HostConfig,
        bootstrap: &str,
        resources: Arc<dyn ResourceFiles>,
        store: Arc<dyn UserStore>,
        restored: Vec<(String, Vec<u8>)>,
        graphics: EthornellGraphics<'_>,
    ) -> Result<Self> {
        let mut runtime =
            HostRuntime::create_with_storage(config, bootstrap, resources, store, restored)?;
        runtime.attach_graphics(
            graphics.device,
            graphics.queue,
            graphics.format,
            graphics.width,
            graphics.height,
        )?;
        Ok(Self {
            runtime,
            _owner: PhantomData,
        })
    }

    /// Absolute monotonic host nanoseconds, not a per-frame delta.
    /// The upstream clock resets its origin after pause, resume or dialog completion.
    pub fn step(&mut self, now_ns: u64) -> Result<()> {
        self.runtime.step(now_ns)?;
        if self.runtime.take_frame().is_some() {
            return Err(EthornellError::Other(
                "unexpected CPU frame in GPU session".into(),
            ));
        }
        Ok(())
    }

    pub fn logical_size(&self) -> [u32; 2] {
        self.runtime.logical_size()
    }

    /// Queue FIFO edges using the upstream embedded logical coordinates and
    /// kinds (1 motion, 2/3 button, 4/5 key, 6 wheel, 7 cancel).
    pub fn input(&mut self, kind: u32, x: f32, y: f32, code: i32, value: f32) -> Result<()> {
        self.runtime.input(kind, x, y, code, value)
    }

    pub fn pause(&mut self, mask: u32) -> Result<()> {
        self.runtime.pause(mask)
    }

    /// Encode into the caller's matching single-sample target; caller submits.
    pub fn render_to(
        &mut self,
        target: &wgpu::TextureView,
        encoder: &mut wgpu::CommandEncoder,
    ) -> Result<()> {
        self.runtime.render_to(target, encoder)
    }

    /// Change the real host target dimensions without replacing the engine.
    pub fn resize_surface(&mut self, width: u32, height: u32) -> Result<()> {
        self.runtime.resize_surface(width, height)
    }

    /// A replacement platform surface can have a different format. Reattach
    /// upstream's own renderer to the same host device and queue explicitly.
    pub fn attach_graphics(&mut self, graphics: EthornellGraphics<'_>) -> Result<()> {
        self.runtime.attach_graphics(
            graphics.device,
            graphics.queue,
            graphics.format,
            graphics.width,
            graphics.height,
        )
    }

    /// Stereo f32 frames, sampled at 48 kHz for the caller's audio ring.
    pub fn take_pcm(&mut self) -> Vec<[f32; 2]> {
        self.runtime.take_pcm()
    }

    pub fn poll_event(&mut self) -> Option<HostEvent> {
        self.runtime.poll_event()
    }

    pub fn request_payload(&self, id: u64) -> Option<String> {
        self.runtime.request_payload(id)
    }

    pub fn complete_request(&mut self, id: u64, result: i32) -> Result<()> {
        self.runtime.complete_request(id, result)
    }

    pub fn complete_dialog(&mut self, id: u64, response: &str) -> Result<()> {
        self.runtime.complete_dialog(id, response)
    }

    pub fn request_close(&mut self) -> Result<()> {
        self.runtime.request_close()
    }

    pub fn is_closed(&self) -> bool {
        self.runtime.is_closed()
    }
}
