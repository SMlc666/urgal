use std::{sync::mpsc, time::Duration};

use anyhow::{Context, Result, ensure};

use crate::{
    session::Session,
    target_gate::{Extent, TargetGate},
};

const WIDTH: u32 = 16;
const HEIGHT: u32 = 8;
const ROW: u32 = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
const FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
const BYTES: u64 = (ROW * HEIGHT) as u64;

const SHADER: &str = r#"
@vertex fn vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    let vertices = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
    return vec4f(vertices[i], 0, 1);
}
@fragment fn frag() -> @location(0) vec4f {
    return vec4f(0, 1, 0, 1);
}
"#;

/// Same generated draw fixture for offscreen and native-window targets.
pub(crate) fn fixture_pipeline(
    device: &wgpu::Device,
    format: wgpu::TextureFormat,
) -> wgpu::RenderPipeline {
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("native smoke fixture"),
        source: wgpu::ShaderSource::Wgsl(SHADER.into()),
    });
    device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("native smoke rectangle"),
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
    })
}

/// Render actual GPU work into a retained native target. Readback is only for
/// the smoke oracle; it is not the future Flutter presentation path.
pub(crate) fn smoke() -> Result<()> {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("request native wgpu adapter")?;
    let info = adapter.get_info();
    let (device, queue) =
        pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
            .context("request native wgpu device")?;
    let extent = wgpu::Extent3d {
        width: WIDTH,
        height: HEIGHT,
        depth_or_array_layers: 1,
    };
    let create_target = || {
        device.create_texture(&wgpu::TextureDescriptor {
            label: Some("native offscreen smoke attachment"),
            size: extent,
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT
                | wgpu::TextureUsages::TEXTURE_BINDING
                | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        })
    };
    let size = Extent {
        width: WIDTH,
        height: HEIGHT,
    };
    let suspended = Extent {
        width: 0,
        height: HEIGHT,
    };
    let mut targets = TargetGate::new();
    targets
        .attach(1, size, create_target())
        .map_err(|_| anyhow::anyhow!("initial target rejected"))?;
    let mut epoch = 1;
    let pipeline = fixture_pipeline(&device, FORMAT);

    let mut session = Session::start(Duration::ZERO);
    let mut draw_right = false;
    for (index, (now_ms, expected_right)) in [(16, false), (5_016, false), (5_032, true)]
        .into_iter()
        .enumerate()
    {
        if index == 1 {
            // The preceding fixture submission has completed its explicit
            // device.poll wait and pixel verification. No external surface or
            // platform cleanup acknowledgment is involved.
            let old = targets
                .retire_through(epoch)
                .context("missing retired target")?;
            let rejected = targets
                .attach(epoch, size, old)
                .expect_err("retired epoch resurrected");
            drop(rejected);
            epoch += 1;
            targets
                .attach(epoch, suspended, create_target())
                .map_err(|_| anyhow::anyhow!("replacement target rejected"))?;
            ensure!(
                targets.retire_through(epoch - 1).is_none(),
                "stale cleanup retired current target"
            );
            ensure!(
                !targets.resize(epoch - 1, size),
                "stale resize changed target"
            );
            ensure!(
                targets.draw(epoch, suspended, |_| ()).is_none(),
                "suspended target admitted draw"
            );
            ensure!(targets.resize(epoch, size), "active target resize rejected");
            ensure!(
                targets.draw(epoch - 1, size, |_| ()).is_none(),
                "stale epoch admitted draw"
            );
            session.set_running(false, Duration::from_millis(16))?;
            session.confirm(true);
            ensure!(
                session.step(Duration::from_millis(1_000))?.is_none(),
                "suspended session stepped"
            );
            session.set_running(true, Duration::from_secs(5))?;
            session.confirm(true); // held repeat after resume must not change the frame
        } else if index == 2 {
            session.confirm(false);
            session.confirm(true);
        }
        let step = session
            .step(Duration::from_millis(now_ms))?
            .context("running session must produce a step")?;
        ensure!(
            step.delta == Duration::from_millis(16)
                && step.elapsed == Duration::from_millis(16 * (index + 1) as u64),
            "session clock leaked paused time"
        );
        draw_right ^= step.confirm_pressed;
        targets
            .draw(epoch, size, |target| -> Result<()> {
                let view = target.create_view(&Default::default());
                let buffer = device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("test-only native GPU readback"),
                    size: BYTES,
                    usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                    mapped_at_creation: false,
                });
                let mut encoder = device.create_command_encoder(&Default::default());
                {
                    let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                        color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                            view: &view,
                            depth_slice: None,
                            resolve_target: None,
                            ops: wgpu::Operations {
                                load: wgpu::LoadOp::Clear(wgpu::Color {
                                    r: 1.0,
                                    g: 0.0,
                                    b: 0.0,
                                    a: 1.0,
                                }),
                                store: wgpu::StoreOp::Store,
                            },
                        })],
                        ..Default::default()
                    });
                    pass.set_pipeline(&pipeline);
                    pass.set_scissor_rect(
                        if draw_right { WIDTH / 2 } else { 0 },
                        0,
                        WIDTH / 2,
                        HEIGHT,
                    );
                    pass.draw(0..3, 0..1);
                }
                encoder.copy_texture_to_buffer(
                    target.as_image_copy(),
                    wgpu::TexelCopyBufferInfo {
                        buffer: &buffer,
                        layout: wgpu::TexelCopyBufferLayout {
                            offset: 0,
                            bytes_per_row: Some(ROW),
                            rows_per_image: Some(HEIGHT),
                        },
                    },
                    extent,
                );
                let submission = queue.submit([encoder.finish()]);
                let (tx, rx) = mpsc::sync_channel(1);
                buffer
                    .slice(..)
                    .map_async(wgpu::MapMode::Read, move |result| {
                        let _ = tx.send(result);
                    });
                device.poll(wgpu::PollType::Wait {
                    submission_index: Some(submission),
                    timeout: Some(Duration::from_secs(10)),
                })?;
                rx.recv_timeout(Duration::from_secs(2))
                    .context("map callback did not complete")??;
                let pixels = buffer.slice(..).get_mapped_range()?;
                for y in 0..HEIGHT {
                    for x in 0..WIDTH {
                        let offset = (y * ROW + x * 4) as usize;
                        let expected = if (x >= WIDTH / 2) == expected_right {
                            [0, 255, 0, 255]
                        } else {
                            [255, 0, 0, 255]
                        };
                        ensure!(
                            pixels[offset..offset + 4] == expected,
                            "frame {index} pixel ({x},{y}) mismatch"
                        );
                    }
                }
                Ok(())
            })
            .context("active target rejected draw")??;
    }
    // This offscreen witness waits for every submission above; explicitly take
    // and drop the last texture. A real surface adapter still must implement
    // its own stop/drain/drop protocol before platform acknowledgment.
    drop(
        targets
            .retire_through(epoch)
            .context("missing final retired target")?,
    );
    // Virtual/software devices are reported by name and type, not described as hardware.
    println!(
        "gpu PASS backend={:?} type={:?} adapter={:?} frames=3 pixels_checked={}",
        info.backend,
        info.device_type,
        info.name,
        3 * WIDTH * HEIGHT
    );
    Ok(())
}
