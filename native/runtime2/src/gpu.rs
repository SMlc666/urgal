use std::{sync::mpsc, time::Duration};

use anyhow::{Context, Result, ensure};

use urgal_native_runtime::{Extent, FixtureRenderer, Session, TargetGate};

const WIDTH: u32 = 16;
const HEIGHT: u32 = 8;
const ROW: u32 = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
const FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
const BYTES: u64 = (ROW * HEIGHT) as u64;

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
    let renderer = FixtureRenderer::new(&device, FORMAT);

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
                renderer.encode(&mut encoder, &view, size, draw_right)?;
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

/// Exact generated-only paint encoder witness. This does not manufacture a
/// window present receipt or advance the Hy owner/read ledger offscreen.
pub(crate) fn hy_fixture_smoke() -> Result<()> {
    use urgal_native_runtime::{
        HyFixtureRenderer,
        hy::generated::{Background, Frame, GeneratedHy, Rect},
    };
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("request Hy fixture adapter")?;
    let info = adapter.get_info();
    let (device, queue) =
        pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))?;
    let renderer = HyFixtureRenderer::new(&device, FORMAT);
    let size = Extent {
        width: 384,
        height: 240,
    };
    let extent = wgpu::Extent3d {
        width: size.width,
        height: size.height,
        depth_or_array_layers: 1,
    };
    let row = size.width * 4;
    let target = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("generated Hy offscreen encoder witness"),
        size: extent,
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    });
    let mut owner = GeneratedHy::new().map_err(|e| anyhow::anyhow!("{e:?}"))?;
    let initial = owner
        .prepare(0.0, false, true)
        .map_err(|e| anyhow::anyhow!("{e:?}"))?;
    // Independently authored rectangle geometry validates red and glyph
    // clipping. It is not a second VM frame, and earns no owner/read receipt.
    let encoder_control = Frame {
        id: 0,
        background: Background::Red,
        rects: vec![Rect {
            x: 40,
            y: 178,
            width: 4,
            height: 4,
        }],
        stage_asset: 120,
        visible_chars: 1,
        text: "H".into(),
        input: None,
    };
    for (index, plan) in [initial, encoder_control].iter().enumerate() {
        let buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("generated Hy test-only readback"),
            size: u64::from(row * size.height),
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        let view = target.create_view(&Default::default());
        let mut encoder = device.create_command_encoder(&Default::default());
        renderer.encode(&mut encoder, &view, size, plan)?;
        encoder.copy_texture_to_buffer(
            target.as_image_copy(),
            wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(row),
                    rows_per_image: Some(size.height),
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
        rx.recv_timeout(Duration::from_secs(2))??;
        let pixels = buffer.slice(..).get_mapped_range()?;
        for y in 0..size.height {
            for x in 0..size.width {
                let expected = if !(32..352).contains(&x) {
                    [0, 0, 0, 255]
                } else if index == 0 {
                    [0, 0, 255, 255]
                } else if (72..76).contains(&x) && (178..182).contains(&y) {
                    [0, 255, 0, 255]
                } else {
                    [255, 0, 0, 255]
                };
                let offset = (y * row + x * 4) as usize;
                ensure!(
                    pixels[offset..offset + 4] == expected,
                    "Hy fixture pixel ({x},{y}) frame {index}"
                );
            }
        }
        drop(pixels);
        buffer.unmap();
    }
    ensure!(
        !owner.ready() && owner.read_count() == 0,
        "offscreen witness must not acknowledge window presentation"
    );
    println!(
        "hy gpu encoder PASS backend={:?} type={:?} adapter={:?} frames=2 pixels_checked={} owner_reads=0 window_present=0",
        info.backend,
        info.device_type,
        info.name,
        2 * size.width * size.height,
    );
    Ok(())
}
