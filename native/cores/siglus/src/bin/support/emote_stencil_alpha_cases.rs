// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Generated diagnostics for the categorical stencil threshold. This is
//! not a change to the production renderer or a parity assertion about a
//! particular GPU's permitted texture filtering precision.
use anyhow::{Context, Result, ensure};
use siglus_scene_vm::{
    emote::{EmoteDecodedTexture, EmoteRenderPacket, plan_emote_draws},
    image_manager::{ImageHandle, ImageManager},
    layer::{RenderFrame, RenderSprite, Sprite, SpriteFit},
};
use std::{collections::HashMap, fs, path::Path, sync::Arc};
use urgal_siglus_core::synthetic_psb::build_emote_feature_matrix_packets;
use wgpu::util::DeviceExt;

const ALPHA_THRESHOLD: f32 = 0.003;
const MASK: [u8; 16] = [
    255, 255, 255, 0, 255, 255, 255, 255, 255, 255, 255, 0, 255, 255, 255, 0,
];
const INK: [u8; 4] = [102, 51, 204, 255];

#[derive(Clone, Copy)]
struct Case {
    name: &'static str,
    tx: f32,
    ty: f32,
    opacity: f32,
}
const CASES: [Case; 11] = [
    Case {
        name: "below_round",
        tx: 1. / 128.,
        ty: 13. / 16.,
        opacity: 1.,
    },
    Case {
        name: "original_corner",
        tx: 1. / 66.,
        ty: 163. / 198.,
        opacity: 1.,
    },
    Case {
        name: "dyadic_below",
        tx: 1. / 64.,
        ty: 13. / 16.,
        opacity: 1.,
    },
    Case {
        name: "dyadic_above",
        tx: 1. / 64.,
        ty: 3. / 4.,
        opacity: 1.,
    },
    Case {
        name: "larger",
        tx: 1. / 32.,
        ty: 3. / 4.,
        opacity: 1.,
    },
    Case {
        name: "opacity_075",
        tx: 1. / 64.,
        ty: 13. / 16.,
        opacity: 0.75,
    },
    Case {
        name: "opacity_080",
        tx: 1. / 64.,
        ty: 13. / 16.,
        opacity: 0.8,
    },
    Case {
        name: "control_zero",
        tx: 0.,
        ty: 0.,
        opacity: 1.,
    },
    Case {
        name: "control_opaque",
        tx: 1.,
        ty: 0.,
        opacity: 1.,
    },
    Case {
        name: "clamped_left",
        tx: -0.25,
        ty: 0.,
        opacity: 1.,
    },
    Case {
        name: "clamped_right",
        tx: 1.25,
        ty: 0.,
        opacity: 1.,
    },
];

impl Case {
    // Independent analytic 2x2 bilinear interpolation, including clamp.
    // Use the actual f32 UV transmitted to both rendering paths.
    fn ideal_alpha(self) -> f64 {
        let u = f64::from((0.5 + self.tx) / 2.);
        let v = f64::from((0.5 + self.ty) / 2.);
        let tx = (u * 2. - 0.5).clamp(0., 1.);
        let ty = (v * 2. - 0.5).clamp(0., 1.);
        tx * (1. - ty) * f64::from(self.opacity)
    }
}

fn tex1(rgba: [u8; 4]) -> EmoteDecodedTexture {
    EmoteDecodedTexture {
        width: 1,
        height: 1,
        rgba: Arc::new(rgba.to_vec()),
    }
}

fn frame(black: &ImageHandle, mut packet: EmoteRenderPacket, version: u64) -> RenderFrame {
    packet.render_id = 999;
    packet.version = version;
    RenderFrame::ordinary(vec![
        RenderSprite::with_sorter(
            None,
            None,
            0,
            0,
            Sprite {
                visible: true,
                image_id: Some(black.clone()),
                fit: SpriteFit::FullScreen,
                ..Default::default()
            },
        ),
        RenderSprite::with_sorter(
            None,
            None,
            0,
            1,
            Sprite {
                visible: true,
                emote_render: Some(Arc::new(packet)),
                fit: SpriteFit::FullScreen,
                ..Default::default()
            },
        ),
    ])
}

/// Paired inner-increment and outer-decrement frames for each sampled alpha.
/// Complete constant ink/black output avoids color quantization ambiguity.
pub(super) fn build(w: u32, h: u32) -> Result<(ImageManager, Vec<RenderFrame>)> {
    let mut images = ImageManager::new(std::env::temp_dir());
    let black = images.solid_rgba((0, 0, 0, 255));
    let (a, _) = build_emote_feature_matrix_packets(w, h)?;
    let mut base = a.as_ref().clone();
    base.rep_x = 0.;
    base.rep_y = 0.;
    let inner = base
        .scene
        .sprites
        .iter()
        .find(|s| s.draw_frame_info.stencil_phase == 1)
        .context("missing generated inner stencil source")?
        .clone();
    let outer = base
        .scene
        .sprites
        .iter()
        .find(|s| s.draw_frame_info.stencil_phase == 2)
        .context("missing generated outer stencil source")?
        .clone();
    let color = base
        .scene
        .sprites
        .iter()
        .find(|s| {
            s.draw_frame_info.stencil_phase == 0
                && s.draw_frame_info.stencil_parent_native_key.as_ref()
                    == Some(&outer.draw_frame_info.native_draw_key)
        })
        .context("missing generated stencil destination")?
        .clone();
    let mut frames = Vec::new();
    for case in CASES {
        let u = (0.5 + case.tx) / 2.;
        let v = (0.5 + case.ty) / 2.;
        for is_outer in [false, true] {
            let mut packet = base.clone();
            let mut mask = if is_outer {
                outer.clone()
            } else {
                inner.clone()
            };
            let mut solid_inner = inner.clone();
            let mut ink = color.clone();
            mask.texture_resource_index = 2;
            mask.opacity = case.opacity;
            mask.uv_left = u;
            mask.uv_right = u;
            mask.uv_top = v;
            mask.uv_bottom = v;
            solid_inner.texture_resource_index = 3;
            solid_inner.opacity = 1.;
            ink.texture_resource_index = 1;
            ink.opacity = 1.;
            if !is_outer {
                ink.draw_frame_info.stencil_parent_native_key =
                    Some(mask.draw_frame_info.native_draw_key.clone());
            }
            let mut sprites = if is_outer {
                vec![solid_inner, mask, ink]
            } else {
                vec![mask, ink]
            };
            for sp in &mut sprites {
                sp.visible = true;
                sp.center_x = 0.5;
                sp.center_y = 0.5;
                sp.width = w as f32;
                sp.height = h as f32;
                sp.scale_x = 1.;
                sp.scale_y = 1.;
                sp.world_transform = [1., 0., 0., 1., 0., 0.];
                sp.rotation_degrees = 0.;
                sp.corner_colors = [u32::MAX; 4];
                sp.blend_mode = 0;
                sp.feedback_history = false;
                sp.draw_frame_info.clip_rect = None;
                sp.draw_frame_info.stencil_wipe_enabled = false;
                let dim = if sp.texture_resource_index == 2 { 2 } else { 1 };
                sp.texture_width = dim;
                sp.texture_height = dim;
            }
            packet.textures = Arc::new(HashMap::from([
                (1, tex1(INK)),
                (
                    2,
                    EmoteDecodedTexture {
                        width: 2,
                        height: 2,
                        rgba: Arc::new(MASK.to_vec()),
                    },
                ),
                (3, tex1([255; 4])),
            ]));
            let scene = Arc::make_mut(&mut packet.scene);
            scene.draw_frame_info = sprites.iter().map(|s| s.draw_frame_info.clone()).collect();
            scene.layer_states.retain(|s| {
                sprites.iter().any(|sp| {
                    sp.draw_frame_info.native_draw_key == s.draw_frame_info.native_draw_key
                })
            });
            for state in &mut scene.layer_states {
                state.draw_frame_info = sprites
                    .iter()
                    .find(|sp| {
                        sp.draw_frame_info.native_draw_key == state.draw_frame_info.native_draw_key
                    })
                    .context("missing source for generated layer state")?
                    .draw_frame_info
                    .clone();
            }
            scene.sprites = sprites;
            let draws = plan_emote_draws(&packet);
            ensure!(draws.len() == 1, "unexpected stencil destination count");
            ensure!(
                draws[0].stencil_groups.len() == if is_outer { 2 } else { 1 },
                "unexpected stencil phase count"
            );
            ensure!(
                draws[0].stencil_groups.iter().all(|g| g.sources.len() == 1),
                "missing stencil source"
            );
            frames.push(frame(&black, packet, 100 + frames.len() as u64));
        }
    }
    Ok((images, frames))
}

/// Read the sampler's raw f32 alpha directly, not from an 8-bit color
/// framebuffer. The separate device is dropped before the WGPU renderer
/// starts. No assumption that a particular adapter rounds to 8-bit.
pub(super) fn probe_sampler(out: &Path) -> Result<()> {
    fs::create_dir_all(out)?;
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
        backends: wgpu::Backends::VULKAN,
        ..wgpu::InstanceDescriptor::new_without_display_handle()
    });
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))
    .context("Vulkan diagnostic adapter")?;
    let adapter_info = adapter.get_info();
    let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("generated-stencil-alpha-sampler-probe"),
        required_features: wgpu::Features::empty(),
        required_limits: wgpu::Limits::default(),
        ..Default::default()
    }))
    .context("Vulkan diagnostic device")?;
    let size = wgpu::Extent3d {
        width: 2,
        height: 2,
        depth_or_array_layers: 1,
    };
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("generated-alpha-mask"),
        size,
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    queue.write_texture(
        wgpu::TexelCopyTextureInfo {
            texture: &texture,
            mip_level: 0,
            origin: wgpu::Origin3d::ZERO,
            aspect: wgpu::TextureAspect::All,
        },
        &MASK,
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(8),
            rows_per_image: Some(2),
        },
        size,
    );
    let view = texture.create_view(&Default::default());
    let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
        address_mode_u: wgpu::AddressMode::ClampToEdge,
        address_mode_v: wgpu::AddressMode::ClampToEdge,
        address_mode_w: wgpu::AddressMode::ClampToEdge,
        mag_filter: wgpu::FilterMode::Linear,
        min_filter: wgpu::FilterMode::Linear,
        mipmap_filter: wgpu::MipmapFilterMode::Nearest,
        ..Default::default()
    });
    let mut params = Vec::with_capacity(CASES.len() * 16);
    for case in CASES {
        for value in [case.tx, case.ty, case.opacity, 0.] {
            params.extend_from_slice(&value.to_le_bytes());
        }
    }
    let input = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("sample-cases"),
        contents: &params,
        usage: wgpu::BufferUsages::STORAGE,
    });
    let nbytes = params.len() as u64;
    let output = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("raw-f32-sampler-results"),
        size: nbytes,
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
        mapped_at_creation: false,
    });
    let readback = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("sampler-readback"),
        size: nbytes,
        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("diagnostic-sampler-wgsl"),
        source: wgpu::ShaderSource::Wgsl(include_str!("emote_stencil_alpha_probe.wgsl").into()),
    });
    let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
        label: Some("diagnostic-sampler"),
        layout: None,
        module: &shader,
        entry_point: Some("main"),
        compilation_options: Default::default(),
        cache: None,
    });
    let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: Some("diagnostic-sampler-bindings"),
        layout: &pipeline.get_bind_group_layout(0),
        entries: &[
            wgpu::BindGroupEntry {
                binding: 0,
                resource: wgpu::BindingResource::TextureView(&view),
            },
            wgpu::BindGroupEntry {
                binding: 1,
                resource: wgpu::BindingResource::Sampler(&sampler),
            },
            wgpu::BindGroupEntry {
                binding: 2,
                resource: input.as_entire_binding(),
            },
            wgpu::BindGroupEntry {
                binding: 3,
                resource: output.as_entire_binding(),
            },
        ],
    });
    let mut encoder = device.create_command_encoder(&Default::default());
    {
        let mut pass = encoder.begin_compute_pass(&Default::default());
        pass.set_pipeline(&pipeline);
        pass.set_bind_group(0, &bind_group, &[]);
        pass.dispatch_workgroups(CASES.len() as u32, 1, 1);
    }
    encoder.copy_buffer_to_buffer(&output, 0, &readback, 0, nbytes);
    queue.submit([encoder.finish()]);
    let slice = readback.slice(..);
    let (tx, rx) = std::sync::mpsc::channel();
    slice.map_async(wgpu::MapMode::Read, move |result| {
        let _ = tx.send(result);
    });
    device
        .poll(wgpu::PollType::wait_indefinitely())
        .context("sampler GPU readback")?;
    rx.recv()
        .context("sampler callback")?
        .context("sampler map")?;
    let data = slice.get_mapped_range()?;
    let mut tsv = String::from(
        "case\ttx\tty\topacity\tideal\thardware\tmanual\thardware_effective\tmanual_effective\thardware_bits\tmanual_bits\thardware_effective_bits\tmanual_effective_bits\n",
    );
    let (rows, trailing) = data.as_chunks::<16>();
    ensure!(
        trailing.is_empty() && rows.len() == CASES.len(),
        "invalid sampler readback length"
    );
    for (case, bytes) in CASES.into_iter().zip(rows) {
        let values = std::array::from_fn::<_, 4, _>(|i| {
            f32::from_le_bytes(
                bytes[i * 4..i * 4 + 4]
                    .try_into()
                    .expect("four float bytes"),
            )
        });
        ensure!(
            values
                .iter()
                .all(|v| v.is_finite() && (0.0..=1.0).contains(v)),
            "{}: invalid sample",
            case.name
        );
        let [hardware, manual, hardware_effective, manual_effective] = values;
        let ideal = case.ideal_alpha();
        let ideal_unmodulated = Case {
            opacity: 1.,
            ..case
        }
        .ideal_alpha() as f32;
        // All but the original corner use exact dyadic sample coordinates.
        // Check value and modulation, not merely the final binary decision.
        if case.name != "original_corner" {
            ensure!(
                manual.to_bits() == ideal_unmodulated.to_bits(),
                "{}: explicit dyadic alpha differs",
                case.name
            );
        }
        ensure!(
            manual_effective.to_bits() == (manual * case.opacity).to_bits()
                && hardware_effective.to_bits() == (hardware * case.opacity).to_bits(),
            "{}: inconsistent pre/post-opacity sample",
            case.name
        );
        if ideal_unmodulated == 0. || ideal_unmodulated == 1. {
            ensure!(
                hardware.to_bits() == ideal_unmodulated.to_bits(),
                "{}: hardware endpoint not exact",
                case.name
            );
        }
        // Exact binary membership, never normalize to sampler quantization.
        ensure!(
            (manual_effective > ALPHA_THRESHOLD) == (ideal > f64::from(ALPHA_THRESHOLD)),
            "{}: explicit sample changed mathematical membership",
            case.name
        );
        use std::fmt::Write as _;
        writeln!(
            &mut tsv,
            "{}\t{}\t{}\t{}\t{ideal:.12}\t{hardware:.12}\t{manual:.12}\t{hardware_effective:.12}\t{manual_effective:.12}\t{:08x}\t{:08x}\t{:08x}\t{:08x}",
            case.name,
            case.tx,
            case.ty,
            case.opacity,
            hardware.to_bits(),
            manual.to_bits(),
            hardware_effective.to_bits(),
            manual_effective.to_bits()
        )?;
    }
    drop(data);
    readback.unmap();
    fs::write(out.join("stencil_alpha_probe.tsv"), tsv)?;
    fs::write(
        out.join("stencil_alpha_probe_adapter.txt"),
        format!("{}\n", adapter_info.name),
    )?;
    println!(
        "[OK] generated stencil sampler witness: {} alpha rows, no color readback quantization",
        CASES.len()
    );
    Ok(())
}
