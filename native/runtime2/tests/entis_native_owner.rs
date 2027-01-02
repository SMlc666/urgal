//! Generated authored Entis native owner acceptance. Real offscreen GPU
//! targets, resize/retirement, no physical window claim or game resources.
#![forbid(unsafe_code)]

use anyhow::{Context, Result, ensure};
use std::{sync::mpsc, time::Duration};
use urgal_native_runtime::{
    Extent, TargetGate,
    entis::{GeneratedEntis, WindowRenderer, generated_viewport},
};

const EXPECTED: &str = include_str!("../entis-adapter/tests/fixtures/native_owner_scene.rgba.hex");

fn expected(stage: usize, extent: Extent) -> Vec<u8> {
    let logical = EXPECTED
        .lines()
        .nth(stage)
        .unwrap()
        .as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect::<Vec<_>>();
    let [x, y, w, h] = generated_viewport(extent).unwrap();
    let mut bytes = vec![0; extent.width as usize * extent.height as usize * 4];
    for px in bytes.as_chunks_mut::<4>().0 {
        px[3] = 255;
    }
    for iy in 0..h {
        for ix in 0..w {
            let sx = (2 * ix + 1) * 8 / (2 * w);
            let sy = (2 * iy + 1) * 6 / (2 * h);
            let from = ((sy * 8 + sx) * 4) as usize;
            let to = (((y + iy) * extent.width + x + ix) * 4) as usize;
            bytes[to..to + 3].copy_from_slice(&logical[from..from + 3]);
        }
    }
    bytes
}

#[test]
fn generated_entis_owner_only_accepts_current_prepared_frame_and_anchored_input() -> Result<()> {
    let mut one = GeneratedEntis::open()?;
    let mut two = GeneratedEntis::open()?;
    let initial = one.executed();
    ensure!(!one.ready() && one.prepare(true).is_err());
    ensure!(one.executed() == initial);
    let first = one.prepare(false)?;
    let foreign = two.prepare(false)?;
    ensure!(one.after_present(&foreign).is_err());
    ensure!(one.prepare(false).is_err());
    ensure!(one.after_present(&first)?.first_ready && one.ready());
    ensure!(one.after_present(&first).is_err());
    let idle = one.prepare(false)?;
    ensure!(idle.stage() == 0 && one.executed() == initial);
    ensure!(!one.after_present(&idle)?.changed_revision);
    let step = one.prepare(true)?;
    ensure!(step.stage() == 1 && step.request().revision == 2 && one.executed() > initial);
    ensure!(one.after_present(&step)?.changed_revision);
    let step = one.prepare(true)?;
    ensure!(step.stage() == 2 && step.request().revision == 3);
    one.after_present(&step)?;
    ensure!(one.prepare(true).is_err());
    one.close();
    ensure!(!one.ready() && one.prepare(false).is_err() && one.after_present(&step).is_err());
    Ok(())
}

fn target(device: &wgpu::Device, extent: Extent, format: wgpu::TextureFormat) -> wgpu::Texture {
    device.create_texture(&wgpu::TextureDescriptor {
        label: Some("generated Entis actual offscreen owner target"),
        size: wgpu::Extent3d {
            width: extent.width,
            height: extent.height,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    })
}

#[test]
#[ignore = "explicit actual native GPU owner witness; select on a configured backend"]
fn generated_entis_owner_actual_gpu_resize_and_retirement() -> Result<()> {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("actual owner GPU adapter")?;
    let info = adapter.get_info();
    let (device, queue) =
        pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))?;
    let mut owner = GeneratedEntis::open()?;
    let mut gate = TargetGate::new();
    let first = Extent {
        width: 32,
        height: 24,
    };
    let second = Extent {
        width: 40,
        height: 28,
    };
    let mut renderer = WindowRenderer::new(&device, wgpu::TextureFormat::Rgba8Unorm);
    gate.attach(
        1,
        first,
        target(&device, first, wgpu::TextureFormat::Rgba8Unorm),
    )
    .map_err(|_| anyhow::anyhow!("initial target"))?;
    let mut pixels = 0usize;
    let mut redraws = 0u32;
    for (epoch, extent, confirm, stage, redraw) in [
        (1, first, false, 0, true),
        (1, first, false, 0, false),
        (2, second, false, 0, false),
        (2, second, true, 1, true),
        (2, second, true, 2, true),
    ] {
        if epoch == 2 && extent == second && stage == 0 {
            // Actual old target becomes undrawable before retirement.
            ensure!(gate.resize(
                1,
                Extent {
                    width: 0,
                    height: 0
                }
            ));
            ensure!(gate.draw(1, first, |_| ()).is_none());
            let retired = gate.retire_through(1).context("old target retirement")?;
            device.poll(wgpu::PollType::Wait {
                submission_index: None,
                timeout: Some(Duration::from_secs(10)),
            })?;
            drop(retired);
            renderer.resize_format(&device, wgpu::TextureFormat::Rgba8UnormSrgb)?;
            gate.attach(
                2,
                second,
                target(&device, second, wgpu::TextureFormat::Rgba8UnormSrgb),
            )
            .map_err(|_| anyhow::anyhow!("new target"))?;
            ensure!(gate.draw(1, first, |_| ()).is_none());
        }
        let before = owner.executed();
        let frame = owner.prepare(confirm)?;
        ensure!(frame.stage() == stage && owner.executed() == [39, 59, 79][stage as usize]);
        ensure!(confirm == (owner.executed() > before));
        let mut submission = None;
        gate.draw(epoch, extent, |surface| -> Result<()> {
            let view = surface.create_view(&Default::default());
            let row = (extent.width * 4).div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT)
                * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
            let buffer = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("test-only actual Entis target readback"),
                size: u64::from(row) * u64::from(extent.height),
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            });
            let mut encoder = device.create_command_encoder(&Default::default());
            ensure!(renderer.encode(&device, &mut encoder, &view, extent, &frame)? == redraw);
            encoder.copy_texture_to_buffer(
                surface.as_image_copy(),
                wgpu::TexelCopyBufferInfo {
                    buffer: &buffer,
                    layout: wgpu::TexelCopyBufferLayout {
                        offset: 0,
                        bytes_per_row: Some(row),
                        rows_per_image: Some(extent.height),
                    },
                },
                wgpu::Extent3d {
                    width: extent.width,
                    height: extent.height,
                    depth_or_array_layers: 1,
                },
            );
            let index = queue.submit([encoder.finish()]);
            let (tx, rx) = mpsc::sync_channel(1);
            buffer
                .slice(..)
                .map_async(wgpu::MapMode::Read, move |result| {
                    let _ = tx.send(result);
                });
            device.poll(wgpu::PollType::Wait {
                submission_index: Some(index.clone()),
                timeout: Some(Duration::from_secs(10)),
            })?;
            rx.recv_timeout(Duration::from_secs(2))??;
            let mapped = buffer.slice(..).get_mapped_range()?;
            let mut bytes = Vec::new();
            for y in 0..extent.height {
                let at = (y * row) as usize;
                bytes.extend_from_slice(&mapped[at..at + (extent.width * 4) as usize]);
            }
            ensure!(
                bytes == expected(stage as usize, extent),
                "actual generated Entis physical target pixels differ"
            );
            submission = Some(index);
            Ok(())
        })
        .context("active owner target")??;
        ensure!(submission.is_some(), "missing actual submission");
        // Completion above is offscreen GPU only, not a swapchain present.
        renderer.after_present(&frame)?;
        let presented = owner.after_present(&frame)?;
        ensure!(presented.changed_revision == redraw && owner.ready());
        pixels += (extent.width * extent.height) as usize;
        redraws += u32::from(redraw);
    }
    let retired = gate.retire_through(2).context("final target retirement")?;
    device.poll(wgpu::PollType::Wait {
        submission_index: None,
        timeout: Some(Duration::from_secs(10)),
    })?;
    drop(retired);
    owner.close();
    drop(renderer);
    ensure!(
        gate.draw(2, second, |_| ()).is_none() && !owner.ready() && owner.prepare(false).is_err()
    );
    ensure!(redraws == 3 && pixels == 4896);
    println!(
        "ENTIS_NATIVE_OWNER_GPU=PASS backend={:?} type={:?} adapter={:?} submissions=5 redraws=3 resized=1 retired=2 pixels={} physical_present=false cpu_frame_upload=false",
        info.backend, info.device_type, info.name, pixels
    );
    Ok(())
}
