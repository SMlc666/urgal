//! Asset-free generated Entis blank-window pixels via the actual native
//! owner-local target gate and wgpu device/queue. This is an independent
//! acceptance consumer of the source-specific plan, not production shell
//! integration and not proof of a physical display presentation.
#![forbid(unsafe_code)]
#[path = "../entis-adapter/tests/fixtures/opacity_reference.rs"]
mod opacity_reference;
use anyhow::{Context, Result, ensure};
use std::{cell::RefCell, rc::Rc, sync::mpsc, time::Duration};
use urgal_entis_native_adapter::{
    host_scene::{HostScene, WindowRedrawRequest},
    pure_vm::{PureLoad, PureVm, Step},
};
use urgal_native_runtime::{
    Extent, TargetGate,
    entis::{ENTIS_ALPHA_SHADER, SceneEncoder},
};
use wgpu::util::DeviceExt;

const FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
fn decode(s: &str) -> Vec<u8> {
    s.trim()
        .as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}

#[test]
#[ignore = "explicit actual GPU witness; run with --ignored on a configured GPU backend"]
fn generated_entis_blank_scene_gpu_owner_exact_legacy_pixels() -> Result<()> {
    // Actual legacy source geometry differential anchors all eight fixture
    // files. The native owner renders only authored source plan regions.
    let fixtures = [
        (
            include_str!("../entis-adapter/tests/fixtures/blank_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_scene.rgba.hex"),
            [10, 8],
            2,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_clipped_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_clipped_scene.rgba.hex"),
            [10, 8],
            1,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_child_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_child_scene.rgba.hex"),
            [12, 9],
            2,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_tie_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_tie_scene.rgba.hex"),
            [1, 1],
            2,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_fma_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_fma_scene.rgba.hex"),
            [1, 1],
            2,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_inherited_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_alpha_inherited_scene.rgba.hex"),
            [10, 8],
            2,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_bitmap_fill_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_bitmap_fill_scene.rgba.hex"),
            [8, 7],
            8,
        ),
        (
            include_str!("../entis-adapter/tests/fixtures/blank_bitmap_alpha_scene.hex"),
            include_str!("../entis-adapter/tests/fixtures/blank_bitmap_alpha_scene.rgba.hex"),
            [8, 7],
            8,
        ),
    ];
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("actual native GPU adapter")?;
    let info = adapter.get_info();
    let (device, queue) =
        pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
            .context("actual native GPU device")?;
    let renderer = SceneEncoder::new(&device);
    let mut gate = TargetGate::new();
    let mut pixels_checked = 0usize;
    for (index, (source, rgba, expected_extent, region_count)) in fixtures.into_iter().enumerate() {
        let epoch = index as u64 + 1;
        let csx = decode(source);
        let expected = decode(rgba);
        let events = Rc::new(RefCell::new(Vec::new()));
        let sink = events.clone();
        let PureLoad::Ready(mut vm) = PureVm::load_with_host_scene(
            &csx,
            HostScene::new(move |r| sink.borrow_mut().push(r)),
            None,
        )
        .unwrap() else {
            panic!("generated CSX load failed")
        };
        let mut halted = false;
        for _ in 0..128 {
            if vm.step().expect("generated CSX step") == Step::Halted {
                halted = true;
                break;
            }
        }
        ensure!(halted, "generated scene did not halt");
        ensure!(
            *events.borrow()
                == [WindowRedrawRequest {
                    window: 1,
                    revision: 1
                }],
            "expected exactly one authored redraw"
        );
        let request = events.borrow()[0];
        let plan = vm
            .host_scene()
            .unwrap()
            .project_blank_window(request)
            .expect("qualified plan");
        ensure!(
            plan.extent == expected_extent && plan.regions.len() == region_count,
            "unexpected generated plan"
        );
        let extent = Extent {
            width: plan.extent[0],
            height: plan.extent[1],
        };
        let gpu_extent = wgpu::Extent3d {
            width: extent.width,
            height: extent.height,
            depth_or_array_layers: 1,
        };
        let target = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("generated Entis native owner target"),
            size: gpu_extent,
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT
                | wgpu::TextureUsages::COPY_SRC
                | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
        });
        gate.attach(epoch, extent, target)
            .map_err(|_| anyhow::anyhow!("target gate rejected live epoch"))?;
        let row = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        ensure!(extent.width * 4 <= row, "generated row alignment");
        gate.draw(epoch, extent, |target| -> Result<()> {
            let buffer = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("test-only Entis native readback"),
                size: u64::from(row * extent.height),
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            });
            let mut encoder = device.create_command_encoder(&Default::default());
            renderer.encode(&device, &mut encoder, target, &plan)?;
            encoder.copy_texture_to_buffer(
                target.as_image_copy(),
                wgpu::TexelCopyBufferInfo {
                    buffer: &buffer,
                    layout: wgpu::TexelCopyBufferLayout {
                        offset: 0,
                        bytes_per_row: Some(row),
                        rows_per_image: Some(extent.height),
                    },
                },
                gpu_extent,
            );
            let submission = queue.submit([encoder.finish()]);
            let (tx, rx) = mpsc::sync_channel(1);
            buffer.slice(..).map_async(wgpu::MapMode::Read, move |r| {
                let _ = tx.send(r);
            });
            device.poll(wgpu::PollType::Wait {
                submission_index: Some(submission),
                timeout: Some(Duration::from_secs(10)),
            })?;
            rx.recv_timeout(Duration::from_secs(2))
                .context("native pixel map callback")??;
            let pixels = buffer.slice(..).get_mapped_range()?;
            let mut got = Vec::new();
            for y in 0..extent.height {
                let at = (y * row) as usize;
                got.extend_from_slice(&pixels[at..at + (extent.width * 4) as usize]);
            }
            ensure!(
                got == expected,
                "actual native RGBA differs from legacy bitmap"
            );
            Ok(())
        })
        .context("native owner gate refused exact extent")??;
        let retired = gate
            .retire_through(epoch)
            .context("missing retired generated target")?;
        drop(retired);
        ensure!(
            gate.draw(epoch, extent, |_| ()).is_none(),
            "retired epoch accepted a draw"
        );
        pixels_checked += expected.len() / 4;
    }
    ensure!(pixels_checked == 462, "incomplete generated pixel witness");
    println!(
        "ENTIS_BLANK_NATIVE_GPU=PASS backend={:?} type={:?} adapter={:?} authored_redraws=8 submissions=8 pixels={} physical_present=false",
        info.backend, info.device_type, info.name, pixels_checked
    );
    Ok(())
}

#[test]
#[ignore = "explicit actual GPU arithmetic witness; run with --ignored"]
fn generated_entis_opacity_gpu_exact_source_byte_probe() -> Result<()> {
    const COUNT: u32 = 2 * 98_304;
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("actual GPU arithmetic adapter")?;
    let info = adapter.get_info();
    let (device, queue) =
        pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
            .context("actual GPU arithmetic device")?;
    let module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("Entis exact source byte probe"),
        source: wgpu::ShaderSource::Wgsl(ENTIS_ALPHA_SHADER.into()),
    });
    let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
        label: Some("Entis generated GPU precision witness"),
        layout: None,
        module: &module,
        entry_point: Some("probe"),
        compilation_options: Default::default(),
        cache: None,
    });
    let size = u64::from(COUNT) * 4;
    let output = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("generated GPU probe output"),
        size,
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
        mapped_at_creation: false,
    });
    let readback = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("generated GPU probe readback"),
        size,
        usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
        mapped_at_creation: false,
    });
    let values = [COUNT, 0, 0, 0, 0, 0, 0, 0, 0, 255];
    let bytes = values
        .iter()
        .flat_map(|v| v.to_le_bytes())
        .collect::<Vec<_>>();
    let params = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("generated arithmetic probe metadata"),
        contents: &bytes,
        usage: wgpu::BufferUsages::STORAGE,
    });
    let layout = pipeline.get_bind_group_layout(0);
    let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: Some("generated arithmetic probe state"),
        layout: &layout,
        entries: &[
            wgpu::BindGroupEntry {
                binding: 0,
                resource: output.as_entire_binding(),
            },
            wgpu::BindGroupEntry {
                binding: 1,
                resource: params.as_entire_binding(),
            },
        ],
    });
    let mut encoder = device.create_command_encoder(&Default::default());
    {
        let mut pass = encoder.begin_compute_pass(&Default::default());
        pass.set_pipeline(&pipeline);
        pass.set_bind_group(0, &group, &[]);
        pass.dispatch_workgroups(COUNT.div_ceil(64), 1, 1);
    }
    encoder.copy_buffer_to_buffer(&output, 0, &readback, 0, size);
    let submission = queue.submit([encoder.finish()]);
    let (tx, rx) = mpsc::sync_channel(1);
    readback.slice(..).map_async(wgpu::MapMode::Read, move |r| {
        let _ = tx.send(r);
    });
    device.poll(wgpu::PollType::Wait {
        submission_index: Some(submission),
        timeout: Some(Duration::from_secs(10)),
    })?;
    rx.recv_timeout(Duration::from_secs(2))
        .context("GPU arithmetic map callback")??;
    let mapped = readback.slice(..).get_mapped_range()?;
    let mut differences = 0;
    for index in 0..COUNT {
        let k = index % 98_304;
        let d = k.wrapping_mul(2_654_435_761);
        let c = d
            .wrapping_mul(1_664_525)
            .wrapping_add(1_013_904_223)
            .to_le_bytes();
        let mut n = 1 + k % 255;
        let mut q = 256;
        if k % 3 == 1 {
            n *= 1 + (k * 131) % 255;
            q = 65_536;
        }
        let mut alpha = 255u8;
        if index >= 98_304 {
            let t = k % 257;
            alpha = (((256 - t) * 255 + 128) / 256) as u8;
            n = 256;
            q = 256;
            if k % 3 == 1 {
                n = 1 + (k * 131) % 255;
            }
            if k % 3 == 2 {
                n = (1 + k % 255) * (1 + (k * 131) % 255);
                q = 65_536;
            }
        }
        let a = (f64::from(f32::from(alpha) / 255.0) * f64::from(n) / f64::from(q)) as f32;
        let expected =
            opacity_reference::source_over(d.to_le_bytes(), [c[0], c[1], c[2], alpha], a.to_bits());
        let at = index as usize * 4;
        if mapped[at..at + 4] != expected {
            differences += 1;
            if differences <= 10 {
                eprintln!(
                    "GPU opacity difference case={index} expected={expected:?} actual={:?}",
                    &mapped[at..at + 4]
                );
            }
        }
    }
    ensure!(
        differences == 0,
        "GPU arithmetic differs from qualified source reference at {differences} cases"
    );
    println!(
        "ENTIS_OPACITY_NATIVE_GPU=PASS backend={:?} type={:?} adapter={:?} generated_cases={} cpu_frame_upload=false",
        info.backend, info.device_type, info.name, COUNT
    );
    Ok(())
}
