//! Generated direct Siglus session on the native desktop presentation owner.
//! No original assets, alternate renderer, CPU-per-frame upload or window API
//! inside upstream. The first target readback is solely a bounded test witness.
use super::{
    SiglusGpu, SiglusSession,
    generated::{Files, SIZE, SaveRoots, is_seed, readback, seed, target},
};
use anyhow::{Context, Result, ensure};
use siglus_scene_vm::host::SiglusHostConfig;
use std::sync::atomic::Ordering;
use urgal_native_runtime::{Extent, Step};

const SHADER: &str = r#"
struct Vertex { @builtin(position) pos: vec4f, @location(0) uv: vec2f }
@group(0) @binding(0) var engine: texture_2d<f32>;
@vertex fn vert(@builtin(vertex_index) i: u32) -> Vertex {
    let vertices = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
    let p = vertices[i];
    return Vertex(vec4f(p, 0, 1), vec2f((p.x + 1) * 0.5, (1 - p.y) * 0.5));
}
@fragment fn frag(v: Vertex) -> @location(0) vec4f {
    let dim = vec2i(textureDimensions(engine));
    let cell = clamp(vec2i(v.uv * vec2f(dim)), vec2i(0), dim - vec2i(1));
    return textureLoad(engine, cell, 0);
}
"#;

struct Blit {
    pipeline: wgpu::RenderPipeline,
    bind: wgpu::BindGroup,
}
impl Blit {
    fn new(device: &wgpu::Device, source: &wgpu::Texture, format: wgpu::TextureFormat) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("direct generated engine texture"),
            source: wgpu::ShaderSource::Wgsl(SHADER.into()),
        });
        let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("direct generated Siglus presentation"),
            layout: None,
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vert"),
                buffers: &[],
                compilation_options: Default::default(),
            },
            primitive: Default::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("frag"),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: None,
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            multiview_mask: None,
            cache: None,
        });
        let bind = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("direct upstream target binding"),
            layout: &pipeline.get_bind_group_layout(0),
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: wgpu::BindingResource::TextureView(
                    &source.create_view(&Default::default()),
                ),
            }],
        });
        Self { pipeline, bind }
    }
    fn encode(&self, encoder: &mut wgpu::CommandEncoder, view: &wgpu::TextureView) {
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color {
                        r: 1.0,
                        g: 0.0,
                        b: 1.0,
                        a: 1.0,
                    }),
                    store: wgpu::StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_pipeline(&self.pipeline);
        pass.set_bind_group(0, &self.bind, &[]);
        pass.draw(0..3, 0..1);
    }
}

pub(crate) struct GeneratedSiglus {
    // Drop upstream before its texture/user root; neither escapes this owner.
    session: SiglusSession,
    blit: Blit,
    target: wgpu::Texture,
    roots: SaveRoots,
    pending_input: Option<(i32, i32)>,
    delivered_input: Option<(i32, i32)>,
}
impl GeneratedSiglus {
    pub fn open(
        instance: &wgpu::Instance,
        adapter: &wgpu::Adapter,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        format: wgpu::TextureFormat,
        first: &Step,
    ) -> Result<Self> {
        let roots = SaveRoots::new()?;
        let user = roots.root("desktop");
        let files = Files::new("generated-desktop-player", 1);
        let target = target(device);
        let mut session = SiglusSession::open(
            SiglusGpu {
                instance,
                adapter,
                device,
                queue,
            },
            &target,
            SiglusHostConfig::new(user.clone()),
            files.clone(),
            &user,
        )?;
        ensure!(
            files.reads.load(Ordering::Relaxed) > 0,
            "generated source was not consumed"
        );
        seed(queue, &target);
        ensure!(
            is_seed(&readback(device, queue, &target)?),
            "generated initial texture seed failed"
        );
        ensure!(
            !session.step(first)?,
            "generated engine requested premature exit"
        );
        let pixels = readback(device, queue, &target)?;
        ensure!(
            pixels.len() == SIZE as usize && !is_seed(&pixels),
            "upstream did not paint the generated target"
        );
        // The upstream fixture is an empty generated scene. Its native
        // renderer clears the actual persistent image to black; retain the
        // independent seeded-image check above to distinguish an absent draw.
        ensure!(
            pixels
                .as_chunks::<4>()
                .0
                .iter()
                .all(|p| p[..3] == [0, 0, 0]),
            "unexpected pixels from generated empty upstream scene"
        );
        // No playback is admitted by this generated player, but the exact
        // upstream mixer must still provide a silent initial block.
        let mut pcm = [[1.0; 2]; 128];
        session.render_pcm(&mut pcm)?;
        ensure!(
            pcm.iter().all(|p| *p == [0.0; 2]),
            "generated scene unexpectedly produced audio"
        );
        let blit = Blit::new(device, &target, format);
        let info = adapter.get_info();
        eprintln!(
            "SIGLUS_GENERATED_FRAME pixels={} backend={:?} type={:?} adapter={:?}",
            pixels.len() / 4,
            info.backend,
            info.device_type,
            info.name
        );
        Ok(Self {
            session,
            blit,
            target,
            roots,
            pending_input: None,
            delivered_input: None,
        })
    }

    pub fn resize_format(&mut self, device: &wgpu::Device, format: wgpu::TextureFormat) {
        self.blit = Blit::new(device, &self.target, format);
    }

    pub fn mouse_move(&mut self, x: f64, y: f64, extent: Extent) {
        let (width, height) = self.session.host_mut().logical_size();
        // Motion is a position, not an edge; keep the most recent in-bounds
        // native observation until a valid acquired target and owner step.
        self.pending_input = logical_pointer(x, y, extent, width, height);
    }

    pub fn step(&mut self, step: &Step) -> Result<()> {
        if let Some((x, y)) = self.pending_input.take() {
            self.session
                .host_mut()
                .mouse_move(f64::from(x), f64::from(y));
            let input = &self.session.host_mut().vm_mut().ctx.input;
            ensure!(
                input.has_mouse_position() && (input.mouse_x, input.mouse_y) == (x, y),
                "actual generated pointer not delivered to upstream VM"
            );
            self.delivered_input = Some((x, y));
        }
        ensure!(
            !self.session.step(step)?,
            "generated engine requested premature exit"
        );
        Ok(())
    }

    pub fn encode(&self, encoder: &mut wgpu::CommandEncoder, view: &wgpu::TextureView) {
        self.blit.encode(encoder, view);
    }

    pub fn presented(&mut self) {
        if let Some((x, y)) = self.delivered_input.take() {
            eprintln!("SIGLUS_GENERATED_INPUT x={x} y={y}");
        }
    }

    pub fn cancel_input(&mut self) {
        self.pending_input = None;
        self.delivered_input = None;
    }

    pub fn save(&mut self) -> Result<()> {
        self.session
            .save_before_exit()
            .context("actual upstream generated save before exit")?;
        ensure!(
            self.roots.root("desktop").join("global.sav").is_file(),
            "generated upstream save absent"
        );
        eprintln!("SIGLUS_GENERATED_SAVED");
        Ok(())
    }
}

fn logical_pointer(x: f64, y: f64, extent: Extent, width: u32, height: u32) -> Option<(i32, i32)> {
    if !x.is_finite()
        || !y.is_finite()
        || x < 0.0
        || y < 0.0
        || x >= f64::from(extent.width)
        || y >= f64::from(extent.height)
        || width == 0
        || height == 0
    {
        return None;
    }
    Some((
        (x * f64::from(width) / f64::from(extent.width))
            .round()
            .min(f64::from(width - 1)) as i32,
        (y * f64::from(height) / f64::from(extent.height))
            .round()
            .min(f64::from(height - 1)) as i32,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    /// An actual offscreen GPU counterpart to the hosted X11 player gate.
    /// The source image, direct engine, GPU blit, input and save are real;
    /// there is deliberately no presentation receipt without a surface.
    #[test]
    fn generated_engine_target_blit_and_input_offscreen() -> Result<()> {
        use std::time::Duration;
        use urgal_native_runtime::Session;
        let instance =
            wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            apply_limit_buckets: false,
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
        }))?;
        let info = adapter.get_info();
        ensure!(
            info.device_type == wgpu::DeviceType::Cpu
                && info.name.to_ascii_lowercase().contains("llvmpipe"),
            "expected explicit software GPU fixture, got {info:?}"
        );
        let (device, queue) = pollster::block_on(adapter.request_device(&Default::default()))?;
        let mut owner = Session::start(Duration::ZERO);
        let mut player = GeneratedSiglus::open(
            &instance,
            &adapter,
            &device,
            &queue,
            wgpu::TextureFormat::Rgba8Unorm,
            &owner.step(Duration::ZERO)?.context("bootstrap")?,
        )?;
        let output = target(&device);
        seed(&queue, &output);
        ensure!(
            is_seed(&readback(&device, &queue, &output)?),
            "output seed failed"
        );
        let before = {
            let input = &player.session.host_mut().vm_mut().ctx.input;
            (input.has_mouse_position(), input.mouse_x, input.mouse_y)
        };
        let extent = Extent {
            width: 320,
            height: 180,
        };
        player.mouse_move(160.0, 90.0, extent);
        player.cancel_input();
        player.step(
            &owner
                .step(Duration::from_millis(8))?
                .context("cancelled motion step")?,
        )?;
        let input = &player.session.host_mut().vm_mut().ctx.input;
        ensure!(
            (input.has_mouse_position(), input.mouse_x, input.mouse_y) == before
                && player.delivered_input.is_none(),
            "cancelled pending motion leaked to upstream"
        );
        player.mouse_move(80.0, 45.0, extent);
        ensure!(
            player.pending_input == Some((320, 180)) && player.delivered_input.is_none(),
            "motion dispatched before a valid step"
        );
        player.step(
            &owner
                .step(Duration::from_millis(16))?
                .context("generated owner step")?,
        )?;
        ensure!(
            player.delivered_input == Some((320, 180)),
            "wrong actual engine input receipt"
        );
        let mut encoder = device.create_command_encoder(&Default::default());
        player.encode(&mut encoder, &output.create_view(&Default::default()));
        queue.submit([encoder.finish()]);
        let pixels = readback(&device, &queue, &output)?;
        ensure!(
            pixels.len() == SIZE as usize
                && pixels
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .all(|p| p[..3] == [0, 0, 0]),
            "actual upstream sample differs at output"
        );
        player.save()?;
        drop(player);
        println!(
            "direct generated Siglus offscreen PASS backend={:?} pixels={} input=1 saved=1",
            info.backend,
            pixels.len() / 4
        );
        Ok(())
    }

    #[test]
    fn generated_pointer_uses_the_same_stretched_target_geometry() {
        let e = Extent {
            width: 320,
            height: 180,
        };
        assert_eq!(logical_pointer(80.0, 45.0, e, 1280, 720), Some((320, 180)));
        assert_eq!(
            logical_pointer(319.99, 179.99, e, 1280, 720),
            Some((1279, 719))
        );
        for (x, y) in [(-1.0, 0.0), (320., 0.), (0., 180.), (f64::NAN, 0.)] {
            assert_eq!(logical_pointer(x, y, e, 1280, 720), None);
        }
        assert_eq!(
            logical_pointer(
                0.,
                0.,
                Extent {
                    width: 0,
                    height: 180
                },
                1280,
                720
            ),
            None
        );
    }
}
