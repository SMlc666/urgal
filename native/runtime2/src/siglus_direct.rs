//! Test-only direct host path. Unmodified upstream generated fixture source is
//! shared with the generated direct desktop player.
use super::{
    SiglusGpu, SiglusSession,
    generated::{Files, SIZE, SaveRoots, is_seed, readback, seed, target},
};
use anyhow::{Context, Result, ensure};
use siglus_scene_vm::host::SiglusHostConfig;
use std::{
    path::Path,
    sync::{Arc, atomic::Ordering},
    time::Duration,
};
use urgal_native_runtime::Session;

// Constant opposite-sign channels, generated solely as an audio transport
// control. Not music, not obtained from or resembling a game sound.
fn transport_wav() -> Vec<u8> {
    const FRAMES: u32 = 4096;
    const BYTES: u32 = FRAMES * 4;
    let mut out = Vec::new();
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + BYTES).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes());
    out.extend_from_slice(&48_000u32.to_le_bytes());
    out.extend_from_slice(&192_000u32.to_le_bytes());
    out.extend_from_slice(&4u16.to_le_bytes());
    out.extend_from_slice(&16u16.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&BYTES.to_le_bytes());
    for _ in 0..FRAMES {
        out.extend_from_slice(&16_384i16.to_le_bytes());
        out.extend_from_slice(&(-8192i16).to_le_bytes());
    }
    out
}

#[test]
fn native2_direct_generated_sessions() -> Result<()> {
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
        info.backend == wgpu::Backend::Vulkan
            && info.device_type == wgpu::DeviceType::Cpu
            && info.name.to_ascii_lowercase().contains("llvmpipe"),
        "expected signed Mesa Vulkan software device, got {info:?}"
    );
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default()))?;
    let roots = SaveRoots::new()?;
    let root_a = roots.root("a");
    let root_b = roots.root("b");
    let files_a = Files::new("generated-a", 1);
    let files_b = Files::new("generated-b", 2);
    let target_a = target(&device);
    let target_b = target(&device);
    let open = |files: Arc<Files>, target: &wgpu::Texture, user: &Path| {
        SiglusSession::open(
            SiglusGpu {
                instance: &instance,
                adapter: &adapter,
                device: &device,
                queue: &queue,
            },
            target,
            SiglusHostConfig::new(user.to_owned()),
            files,
            user,
        )
    };
    let invalid = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("invalid generated Siglus target"),
        size: wgpu::Extent3d {
            width: 1,
            height: 1,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8UnormSrgb,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
        view_formats: &[],
    });
    let invalid_root = roots.root("invalid");
    ensure!(
        open(files_a.clone(), &invalid, &invalid_root).is_err()
            && files_a.reads.load(Ordering::Relaxed) == 0
            && !invalid_root.exists(),
        "invalid host format was not refused before resource/save admission"
    );
    let mut a = open(files_a.clone(), &target_a, &root_a)?;
    let mut b = open(files_b.clone(), &target_b, &root_b)?;
    ensure!(
        files_a.reads.load(Ordering::Relaxed) > 0 && files_b.reads.load(Ordering::Relaxed) > 0,
        "generated project provider was not consumed"
    );
    seed(&queue, &target_a);
    seed(&queue, &target_b);
    ensure!(
        is_seed(&readback(&device, &queue, &target_a)?)
            && is_seed(&readback(&device, &queue, &target_b)?),
        "host target seed failed"
    );

    let mut owner_a = Session::start(Duration::ZERO);
    let mut owner_b = Session::start(Duration::ZERO);
    a.host_mut().mouse_move(40.0, 24.0);
    let state = &a.host_mut().vm_mut().ctx.input;
    ensure!(
        state.has_mouse_position() && (state.mouse_x, state.mouse_y) == (40, 24),
        "ordinary host input did not reach A"
    );
    ensure!(
        !a.step(
            &owner_a
                .step(Duration::from_micros(16_500))?
                .context("first A step")?
        )?
    );
    ensure!(
        a.delivered_ms == 16 && b.delivered_ms == 0,
        "first owner clock delivery"
    );
    owner_a.set_running(false, Duration::from_micros(16_500))?;
    ensure!(
        owner_a.step(Duration::from_secs(2))?.is_none(),
        "suspended owner stepped"
    );
    owner_a.set_running(true, Duration::from_secs(5))?;
    ensure!(
        !a.step(
            &owner_a
                .step(Duration::from_micros(5_000_500))?
                .context("resumed A step")?
        )?
    );
    ensure!(
        a.delivered_ms == 17 && b.delivered_ms == 0,
        "pause leaked or fraction was lost"
    );
    let pixels_a = readback(&device, &queue, &target_a)?;
    ensure!(
        pixels_a.len() == SIZE as usize && !is_seed(&pixels_a),
        "A engine never painted the host target"
    );
    ensure!(
        is_seed(&readback(&device, &queue, &target_b)?),
        "A submission changed B target"
    );

    ensure!(
        !b.step(
            &owner_b
                .step(Duration::from_millis(16))?
                .context("first B step")?
        )?
    );
    ensure!(
        !b.step(
            &owner_b
                .step(Duration::from_millis(32))?
                .context("second B step")?
        )?
    );
    ensure!(
        a.delivered_ms == 17 && b.delivered_ms == 32,
        "B clock delivery affected A"
    );
    let pixels_b = readback(&device, &queue, &target_b)?;
    ensure!(
        pixels_b.len() == SIZE as usize && !is_seed(&pixels_b),
        "B engine never painted its own target"
    );
    ensure!(
        readback(&device, &queue, &target_a)? == pixels_a,
        "B submission changed A target"
    );

    let mut pcm = [[1.0; 2]; 768];
    a.render_pcm(&mut pcm)?;
    ensure!(
        pcm.iter().all(|p| *p == [0.0; 2]),
        "initial host mixer not silent"
    );
    {
        let ctx = &mut a.host_mut().vm_mut().ctx;
        ctx.se.play_decoded_wav_in_slot(
            &mut ctx.audio,
            0,
            "generated transport",
            transport_wav(),
            false,
        )?;
    }
    a.render_pcm(&mut pcm)?;
    ensure!(
        pcm.iter().any(|p| p[0] > 0.0 && p[1] < 0.0),
        "synthetic transport lost channel signs"
    );
    b.render_pcm(&mut pcm)?;
    ensure!(pcm.iter().all(|p| *p == [0.0; 2]), "A mixer leaked into B");

    a.host_mut().vm_mut().ctx.globals.syscom.total_play_time = 9876;
    b.host_mut().vm_mut().ctx.globals.syscom.total_play_time = 4321;
    a.save_before_exit()?;
    b.save_before_exit()?;
    ensure!(
        root_a.join("global.sav").is_file() && root_b.join("global.sav").is_file(),
        "explicit local saves absent"
    );
    drop(a);
    drop(b);
    let mut reopened_a = open(files_a, &target_a, &root_a)?;
    let mut reopened_b = open(files_b, &target_b, &root_b)?;
    ensure!(
        reopened_a
            .host_mut()
            .vm_mut()
            .ctx
            .globals
            .syscom
            .total_play_time
            == 9876,
        "A save reopen changed"
    );
    ensure!(
        reopened_b
            .host_mut()
            .vm_mut()
            .ctx
            .globals
            .syscom
            .total_play_time
            == 4321,
        "B save reopen changed"
    );
    ensure!(
        reopened_a.delivered_ms == 0 && reopened_b.delivered_ms == 0,
        "new session inherited stale owner clock"
    );
    Ok(())
}
