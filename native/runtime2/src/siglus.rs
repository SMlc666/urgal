//! P2 direct, owner-thread integration of the clean upstream embedded host.
//! This module is a source spike, not the old renderer or C ABI.
use std::{path::Path, sync::Arc};

use anyhow::{Context, Result, ensure};
use siglus_scene_vm::{
    host::{SiglusHost, SiglusHostConfig},
    render::Renderer,
    storage::{Directory, RemoteStorage},
};

use crate::siglus_time::delta_ms;
use urgal_native_runtime::Step;

/// The existing presentation owner's exact shared upstream GPU handles.
/// This is a borrowed argument group, not a new renderer/device owner.
pub(crate) struct SiglusGpu<'a> {
    pub instance: &'a wgpu::Instance,
    pub adapter: &'a wgpu::Adapter,
    pub device: &'a wgpu::Device,
    pub queue: &'a wgpu::Queue,
}

pub(crate) struct SiglusSession {
    host: SiglusHost,
    delivered_ms: u64,
}

impl SiglusSession {
    /// The platform retains its own texture and composites/presents on the
    /// same queue. Upstream clones the handles; it owns no window/swapchain.
    pub fn open(
        gpu: SiglusGpu<'_>,
        target: &wgpu::Texture,
        config: SiglusHostConfig,
        files: Arc<dyn RemoteStorage>,
        user_root: &Path,
    ) -> Result<Self> {
        let size = target.size();
        ensure!(
            target.format() == wgpu::TextureFormat::Rgba8Unorm
                && target.dimension() == wgpu::TextureDimension::D2
                && target.sample_count() == 1
                && size.width > 0
                && size.height > 0
                && size.depth_or_array_layers == 1
                && target.usage().contains(
                    wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING
                ),
            "Siglus needs a persistent single-sample RGBA8Unorm host target"
        );
        let view = target.create_view(&Default::default());
        let renderer = Renderer::for_host(
            gpu.instance,
            gpu.adapter,
            gpu.device,
            gpu.queue,
            &view,
            target.format(),
            size.width,
            size.height,
        )?;
        let source = Directory::from_provider(files)?;
        let host = SiglusHost::new_with_resources(config, renderer, source, user_root)?;
        Ok(Self {
            host,
            delivered_ms: 0,
        })
    }

    /// Input/font/UI remain the upstream host's public methods (including
    /// key down/up, mouse, touch, text and IME). Do not approximate a complete
    /// input event stream from the P1 confirm-only synthetic witness.
    pub fn host_mut(&mut self) -> &mut SiglusHost {
        &mut self.host
    }

    /// Called only on the Session owner; suspended sessions produce no Step.
    /// A host step error is terminal, rather than replaying a possibly applied
    /// VM step. Return true only for upstream's explicit exit request.
    pub fn step(&mut self, step: &Step) -> Result<bool> {
        let (whole, delta) = delta_ms(step.elapsed, self.delivered_ms)
            .context("Siglus host clock regressed or delta exceeds u32 milliseconds")?;
        self.delivered_ms = whole;
        self.host.step(delta)
    }

    /// The common audio producer, not its device callback, fills this buffer
    /// at upstream's native 48 kHz stereo f32 format and queues it for playback.
    pub fn render_pcm(&mut self, frames: &mut [[f32; 2]]) -> Result<()> {
        self.host.render_host_pcm(frames)
    }

    /// Explicit owner-thread persistence; no silent save from Drop.
    pub fn save_before_exit(&mut self) -> Result<()> {
        self.host.try_save_before_exit()
    }
}

#[cfg(all(test, feature = "siglus-upstream-fixture"))]
#[path = "siglus_direct.rs"]
mod direct;

#[cfg(all(
    feature = "siglus-upstream-fixture",
    any(test, feature = "desktop-window")
))]
#[path = "siglus_generated.rs"]
mod generated;

#[cfg(all(feature = "siglus-upstream-fixture", feature = "desktop-window"))]
#[path = "siglus_window.rs"]
pub(crate) mod window;
