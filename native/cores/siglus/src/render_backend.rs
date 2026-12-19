// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Upstream `siglus_scene_vm` render-frame translator and software RGBA8 compositor.
//!
//! Exhaustively matches upstream `SpriteBlend`, `SpriteFit`, `SpriteSizeMode`,
//! and `RenderFrame` (`sprites` + `wipe: Option<WipeRenderPlan>`) without
//! wildcard enum arms, emitting canonical Schema v1 `UrgalRenderIR` JSON and
//! compositing decoded RGBA8 textures from `ImageManager` into `framebuffer_rgba`.

#![deny(clippy::wildcard_enum_match_arm)]

use std::fmt::Write as _;
use std::sync::Arc;

use siglus_scene_vm::assets::RgbaImage;
use siglus_scene_vm::image_manager::{ImageHandle, ImageManager};
use siglus_scene_vm::layer::{
    ClipRect, RenderFrame, RenderSprite, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode,
    WipeRenderPlan,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum RenderPassKind {
    WipeUnder = 0,
    WipeCurrent = 1,
    WipeNext = 2,
    WipeComposite = 3,
    Main = 4,
}

impl RenderPassKind {
    pub fn pass_name(self) -> &'static str {
        match self {
            Self::WipeUnder => "wipe_under",
            Self::WipeCurrent => "wipe_current",
            Self::WipeNext => "wipe_next",
            Self::WipeComposite => "wipe_composite",
            Self::Main => "main",
        }
    }

    pub fn render_target(self) -> &'static str {
        match self {
            Self::WipeUnder => "rt_under",
            Self::WipeCurrent => "rt_current",
            Self::WipeNext => "rt_next",
            Self::WipeComposite | Self::Main => "swapchain",
        }
    }
}

pub fn sprite_blend_name(blend: SpriteBlend) -> &'static str {
    match blend {
        SpriteBlend::Normal => "Normal",
        SpriteBlend::Add => "Add",
        SpriteBlend::Sub => "Sub",
        SpriteBlend::Mul => "Mul",
        SpriteBlend::Screen => "Screen",
        SpriteBlend::Overlay => "Overlay",
    }
}

pub fn sprite_blend_code(blend: SpriteBlend) -> u32 {
    match blend {
        SpriteBlend::Normal => 0,
        SpriteBlend::Add => 1,
        SpriteBlend::Sub => 2,
        SpriteBlend::Mul => 3,
        SpriteBlend::Screen => 4,
        SpriteBlend::Overlay => 5,
    }
}

pub fn sprite_fit_name(fit: SpriteFit) -> &'static str {
    match fit {
        SpriteFit::FullScreen => "FullScreen",
        SpriteFit::PixelRect => "PixelRect",
    }
}

pub fn sprite_size_mode_name(mode: SpriteSizeMode) -> &'static str {
    match mode {
        SpriteSizeMode::Intrinsic => "Intrinsic",
        SpriteSizeMode::Explicit { .. } => "Explicit",
    }
}

fn mesh_kind_name(mesh_kind: u8) -> &'static str {
    match mesh_kind {
        0 => "sprite_quad",
        1 => "static_mesh",
        2 => "billboard_mesh",
        3 => "skinned_mesh",
        _ => "unknown_mesh",
    }
}

fn mesh_command_kind(mesh_kind: u8) -> &'static str {
    if mesh_kind == 0 {
        "sprite_2d"
    } else {
        "mesh_3d"
    }
}

/// Deterministic 64-bit FNV-1a content hash of an RGBA8 image `(width, height, rgba)`.
pub fn hash_rgba_image(width: u32, height: u32, rgba: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in width
        .to_le_bytes()
        .into_iter()
        .chain(height.to_le_bytes())
        .chain(rgba.iter().copied())
    {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

fn resolve_sprite_dimensions(
    sprite: &Sprite,
    img_size: Option<(u32, u32)>,
    logical_width: u32,
    logical_height: u32,
) -> (u32, u32) {
    match sprite.fit {
        SpriteFit::FullScreen => (logical_width, logical_height),
        SpriteFit::PixelRect => match sprite.size_mode {
            SpriteSizeMode::Intrinsic => img_size.unwrap_or((0, 0)),
            SpriteSizeMode::Explicit { width, height } => (width, height),
        },
    }
}

// ---------------------------------------------------------------------------
// Deterministic Zero-Dependency JSON Writer (RFC 8259, No NaN/Inf)
// ---------------------------------------------------------------------------

fn push_json_escaped(out: &mut String, s: &str) {
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0C}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn push_json_opt_str(out: &mut String, opt: Option<&str>) {
    match opt {
        Some(s) => push_json_escaped(out, s),
        None => out.push_str("null"),
    }
}

fn push_json_f32(out: &mut String, val: f32) -> Result<(), String> {
    if !val.is_finite() {
        return Err(format!("non-finite float in Render IR: {val}"));
    }
    let snapped = (f64::from(val) * 1_000_000.0).round() / 1_000_000.0;
    let clean = if snapped == 0.0 { 0.0 } else { snapped };
    let mut formatted = format!("{clean:.6}");
    while formatted.ends_with('0') && !formatted.ends_with(".0") {
        formatted.pop();
    }
    out.push_str(&formatted);
    Ok(())
}

fn push_json_vec3(out: &mut String, v: [f32; 3]) -> Result<(), String> {
    out.push('[');
    for (idx, item) in v.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        push_json_f32(out, *item)?;
    }
    out.push(']');
    Ok(())
}

fn push_json_vec4(out: &mut String, v: [f32; 4]) -> Result<(), String> {
    out.push('[');
    for (idx, item) in v.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        push_json_f32(out, *item)?;
    }
    out.push(']');
    Ok(())
}

fn push_json_i32_slice(out: &mut String, vals: &[i32]) {
    out.push('[');
    for (idx, item) in vals.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        let _ = write!(out, "{item}");
    }
    out.push(']');
}

fn push_json_clip(out: &mut String, clip: Option<ClipRect>) {
    match clip {
        None => out.push_str("null"),
        Some(c) => {
            let _ = write!(
                out,
                "{{\"bottom\":{},\"left\":{},\"right\":{},\"top\":{}}}",
                c.bottom, c.left, c.right, c.top
            );
        }
    }
}

struct TranslateCtx<'a> {
    images: &'a ImageManager,
    logical_width: u32,
    logical_height: u32,
    frame_index: u64,
}

fn append_siglus_sprite_command(
    json: &mut String,
    pass_kind: RenderPassKind,
    item: &RenderSprite,
    ctx: &TranslateCtx<'_>,
) -> Result<(), String> {
    let sp = &item.sprite;
    let img = sp.image_id.as_ref().and_then(|h| ctx.images.get(h));
    let (img_w, img_h, img_hash_str, tex0_key) = match img.as_deref() {
        Some(im) => {
            let hash = hash_rgba_image(im.width, im.height, &im.rgba);
            let h_str = format!("{hash:016x}");
            let key = format!("img_{h_str}");
            (im.width, im.height, Some(h_str), Some(key))
        }
        None => (0, 0, None, None),
    };
    let mask_img = sp.mask_image_id.as_ref().and_then(|h| ctx.images.get(h));
    let (mask_key, mask_center_x, mask_center_y) = match mask_img.as_deref() {
        Some(im) => {
            let hash = hash_rgba_image(im.width, im.height, &im.rgba);
            (Some(format!("img_{hash:016x}")), im.center_x, im.center_y)
        }
        None => (None, 0, 0),
    };
    let (explicit_w, explicit_h) = resolve_sprite_dimensions(
        sp,
        img.as_deref().map(|im| (im.width, im.height)),
        ctx.logical_width,
        ctx.logical_height,
    );
    let depth_test = sp.mesh_kind != 0;
    let depth_write = depth_test
        && match sp.blend {
            SpriteBlend::Normal => true,
            SpriteBlend::Add
            | SpriteBlend::Sub
            | SpriteBlend::Mul
            | SpriteBlend::Screen
            | SpriteBlend::Overlay => false,
        };
    let pass_name = pass_kind.pass_name();
    let target = pass_kind.render_target();

    json.push_str("{\"blend_state\":{\"alpha_blend\":");
    json.push_str(if sp.alpha_blend { "true" } else { "false" });
    json.push_str(",\"alpha_test\":");
    json.push_str(if sp.alpha_test { "true" } else { "false" });
    json.push_str(",\"blend\":");
    push_json_escaped(json, sprite_blend_name(sp.blend));
    let _ = write!(
        json,
        ",\"blend_code\":{},\"culling\":{}}},\"depth_state\":{{\"depth_test\":{},\"depth_write\":{}}},\"kind\":",
        sprite_blend_code(sp.blend),
        if sp.culling { "true" } else { "false" },
        if depth_test { "true" } else { "false" },
        if depth_write { "true" } else { "false" }
    );
    push_json_escaped(json, mesh_command_kind(sp.mesh_kind));
    json.push_str(",\"pass_name\":");
    push_json_escaped(json, pass_name);
    json.push_str(",\"render_target\":");
    push_json_escaped(json, target);
    json.push_str(",\"scissor_rect\":");
    push_json_clip(json, sp.dst_clip);
    json.push_str(",\"texture_keys\":{\"image_hash\":");
    push_json_opt_str(json, img_hash_str.as_deref());
    let _ = write!(
        json,
        ",\"image_height\":{img_h},\"image_width\":{img_w},\"mask\":"
    );
    push_json_opt_str(json, mask_key.as_deref());
    json.push_str(",\"tex0\":");
    push_json_opt_str(json, tex0_key.as_deref());
    json.push_str("},\"transform\":{");
    if sp.mesh_kind != 0 {
        let _ = write!(
            json,
            "\"camera_enabled\":{},\"camera_eye\":",
            if sp.camera_enabled { "true" } else { "false" }
        );
        push_json_vec3(json, sp.camera_eye)?;
        json.push_str(",\"camera_target\":");
        push_json_vec3(json, sp.camera_target)?;
        json.push_str(",\"camera_up\":");
        push_json_vec3(json, sp.camera_up)?;
        json.push(',');
    }
    let _ = write!(
        json,
        "\"explicit_height\":{explicit_h},\"explicit_width\":{explicit_w},\"fit\":"
    );
    push_json_escaped(json, sprite_fit_name(sp.fit));
    json.push_str(",\"rotate\":");
    push_json_f32(json, sp.rotate)?;
    json.push_str(",\"scale_x\":");
    push_json_f32(json, sp.scale_x)?;
    json.push_str(",\"scale_y\":");
    push_json_f32(json, sp.scale_y)?;
    json.push_str(",\"size_mode\":");
    push_json_escaped(json, sprite_size_mode_name(sp.size_mode));
    json.push_str(",\"src_clip\":");
    push_json_clip(json, sp.src_clip);
    if sp.mesh_kind != 0 {
        json.push_str(",\"view_angle_deg\":");
        push_json_f32(json, sp.camera_view_angle_deg)?;
    }
    let _ = write!(json, ",\"x\":{},\"y\":{},\"z\":", sp.x, sp.y);
    push_json_f32(json, sp.z)?;
    let _ = write!(
        json,
        "}},\"uniforms\":{{\"alpha\":{},\"bright\":{},\"color_add_b\":{},\"color_add_g\":{},\"color_add_r\":{},\"color_b\":{},\"color_g\":{},\"color_r\":{},\"color_rate\":{},\"dark\":{},\"frame_index\":{},",
        sp.alpha,
        sp.bright,
        sp.color_add_b,
        sp.color_add_g,
        sp.color_add_r,
        sp.color_b,
        sp.color_g,
        sp.color_r,
        sp.color_rate,
        sp.dark,
        ctx.frame_index,
    );
    if sp.mesh_kind != 0 {
        let _ = write!(
            json,
            "\"light_ambient\":[{},{},{},{}],\"light_diffuse\":[{},{},{},{}],\"light_dir\":[{},{},{}],\"light_enabled\":{},\"light_factor\":",
            sp.light_ambient[0],
            sp.light_ambient[1],
            sp.light_ambient[2],
            sp.light_ambient[3],
            sp.light_diffuse[0],
            sp.light_diffuse[1],
            sp.light_diffuse[2],
            sp.light_diffuse[3],
            sp.light_dir[0],
            sp.light_dir[1],
            sp.light_dir[2],
            if sp.light_enabled { "true" } else { "false" }
        );
        push_json_f32(json, sp.light_factor)?;
        json.push(',');
        if let Some(fname) = sp.mesh_file_name.as_deref()
            && let Ok(asset) =
                siglus_scene_vm::mesh3d::load_mesh_asset(ctx.images.project_dir(), "", fname)
        {
            json.push_str("\"mesh_triangles\":[");
            let mut first_v = true;
            for prim in &asset.primitives {
                for v in &prim.vertices {
                    if !first_v {
                        json.push(',');
                    }
                    first_v = false;
                    let _ = write!(
                        json,
                        "[{:.6},{:.6},{:.6},{:.6},{:.6},{:.6},{:.6},{:.6}]",
                        v.pos[0],
                        v.pos[1],
                        v.pos[2],
                        v.uv[0],
                        v.uv[1],
                        v.normal[0],
                        v.normal[1],
                        v.normal[2]
                    );
                }
            }
            json.push_str("],");
        }
    }
    let _ = write!(
        json,
        "\"mask_center_x\":{mask_center_x},\"mask_center_y\":{mask_center_y},\"mask_mode\":{},\"mask_offset_x\":{},\"mask_offset_y\":{},\"mesh_kind\":",
        sp.mask_mode, sp.mask_offset_x, sp.mask_offset_y
    );
    push_json_escaped(json, mesh_kind_name(sp.mesh_kind));
    let _ = write!(json, ",\"mono\":{},\"reverse\":{},", sp.mono, sp.reverse);
    if sp.mesh_kind != 0 {
        let _ = write!(
            json,
            "\"shadow_cast\":{},\"shadow_receive\":{},",
            if sp.shadow_cast { "true" } else { "false" },
            if sp.shadow_receive { "true" } else { "false" }
        );
    }
    let _ = write!(
        json,
        "\"sorter_layer\":{},\"sorter_order\":{},\"tr\":{},\"wipe_fx_mode\":{}}}}}",
        item.sorter_layer, item.sorter_order, sp.tr, sp.wipe_fx_mode
    );
    Ok(())
}

fn append_wipe_composite_command(
    json: &mut String,
    wipe: &WipeRenderPlan,
    ctx: &TranslateCtx<'_>,
) -> Result<(), String> {
    let mask_hash = wipe.mask_image_id.as_ref().and_then(|h| {
        ctx.images
            .get(h)
            .map(|im| format!("{:016x}", hash_rgba_image(im.width, im.height, &im.rgba)))
    });
    let pass_name = RenderPassKind::WipeComposite.pass_name();
    let target = RenderPassKind::WipeComposite.render_target();
    let w = ctx.logical_width;
    let h = ctx.logical_height;
    let fi = ctx.frame_index;
    json.push_str(
        "{\"blend_state\":{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"Normal\",\"blend_code\":0,\"culling\":false},\"depth_state\":{\"depth_test\":false,\"depth_write\":false},\"kind\":\"wipe_composite\",\"pass_name\":",
    );
    push_json_escaped(json, pass_name);
    json.push_str(",\"render_target\":");
    push_json_escaped(json, target);
    let mask_key = mask_hash.as_deref().map(|mh| format!("img_{mh}"));
    json.push_str(",\"scissor_rect\":null,\"texture_keys\":{\"current\":\"rt_current\",\"mask\":");
    push_json_opt_str(json, mask_key.as_deref());
    let _ = write!(
        json,
        ",\"next\":\"rt_next\",\"under\":\"rt_under\"}},\"transform\":{{\"explicit_height\":{h},\"explicit_width\":{w},\"fit\":\"FullScreen\",\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\",\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0}},\"uniforms\":{{\"frame_index\":{fi},\"option\":"
    );
    push_json_i32_slice(json, &wipe.option);
    json.push_str(",\"progress\":");
    push_json_f32(json, wipe.progress)?;
    let _ = write!(
        json,
        ",\"random_seed\":{},\"wipe_type\":{}}}}}",
        wipe.random_seed, wipe.wipe_type
    );
    Ok(())
}

fn append_emote_compose_passes(
    json: &mut String,
    sprites: &[RenderSprite],
    ctx: &TranslateCtx<'_>,
    emitted_passes: &mut usize,
    total_cmds: &mut u32,
) {
    let mut seen_ids: Vec<u64> = Vec::new();
    for item in sprites {
        if !item.sprite.visible {
            continue;
        }
        let Some(emote) = &item.sprite.emote_render else {
            continue;
        };
        if seen_ids.contains(&emote.render_id) {
            continue;
        }
        seen_ids.push(emote.render_id);
        if *emitted_passes > 0 {
            json.push(',');
        }
        let pass_name = format!("emote_compose_{}", emote.render_id);
        let rt_name = format!("rt_emote_{}", emote.render_id);
        let _ = write!(
            json,
            "{{\"clear_color\":[0.0,0.0,0.0,0.0],\"commands\":[{{\"blend_state\":{{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"Normal\",\"blend_code\":0,\"culling\":false,\"rgb_mul_2\":false}},\"depth_state\":{{\"depth_test\":false,\"depth_write\":false,\"stencil_final_reference\":0,\"stencil_initial_reference\":0,\"stencil_phase\":0}},\"kind\":\"emote_sprite\",\"pass_name\":\"{pass_name}\",\"render_target\":\"{rt_name}\",\"scissor_rect\":null,\"texture_keys\":{{\"tex0\":null}},\"transform\":{{\"explicit_height\":{},\"explicit_width\":{},\"fit\":\"PixelRect\",\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\",\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0}},\"uniforms\":{{\"frame_index\":{},\"render_id\":{},\"version\":{}}}}}],\"name\":\"{pass_name}\",\"render_target\":\"{rt_name}\"}}",
            emote.height, emote.width, ctx.frame_index, emote.render_id, emote.version
        );
        *emitted_passes += 1;
        *total_cmds = total_cmds.saturating_add(1);
    }
}

fn append_pass_from_sprites(
    json: &mut String,
    pass_kind: RenderPassKind,
    clear_color: Option<[f32; 4]>,
    sprites: &[RenderSprite],
    ctx: &TranslateCtx<'_>,
    total_cmds: &mut u32,
) -> Result<(), String> {
    json.push_str("{\"clear_color\":");
    if let Some(clear) = clear_color {
        push_json_vec4(json, clear)?;
    } else {
        json.push_str("null");
    }
    json.push_str(",\"commands\":[");
    let mut emitted = 0usize;
    for item in sprites {
        if !item.sprite.visible {
            continue;
        }
        if emitted > 0 {
            json.push(',');
        }
        append_siglus_sprite_command(json, pass_kind, item, ctx)?;
        emitted += 1;
        *total_cmds = total_cmds.saturating_add(1);
    }
    json.push_str("],\"name\":");
    push_json_escaped(json, pass_kind.pass_name());
    json.push_str(",\"render_target\":");
    push_json_escaped(json, pass_kind.render_target());
    json.push('}');
    Ok(())
}

// ---------------------------------------------------------------------------
// Software RGBA8 Compositor
// ---------------------------------------------------------------------------

fn blend_rgba8(dst: [u8; 4], src: [u8; 4], blend: SpriteBlend) -> [u8; 4] {
    let sa = u16::from(src[3]);
    let inv_sa = 255u16 - sa;
    let mut out = [0u8; 4];
    for c in 0..3 {
        let s = u16::from(src[c]);
        let d = u16::from(dst[c]);
        let val: u16 = match blend {
            SpriteBlend::Normal => (s * sa + d * inv_sa) / 255,
            SpriteBlend::Add => d.saturating_add((s * sa) / 255).min(255),
            SpriteBlend::Sub => d.saturating_sub((s * sa) / 255),
            SpriteBlend::Mul => {
                let premix = (255 * inv_sa + s * sa) / 255;
                (d * premix) / 255
            }
            SpriteBlend::Screen => {
                let premix = (s * sa) / 255;
                255 - ((255 - d) * (255 - premix)) / 255
            }
            SpriteBlend::Overlay => {
                let ov = if d < 128 {
                    (2 * d * s) / 255
                } else {
                    255 - (2 * (255 - d) * (255 - s)) / 255
                };
                (ov * sa + d * inv_sa) / 255
            }
        };
        out[c] = val.min(255) as u8;
    }
    out[3] = dst[3].saturating_add(src[3]);
    out
}

fn composite_siglus_sprite(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    sprite: &Sprite,
    img: &RgbaImage,
    opacity_scale: u8,
) {
    if !sprite.visible || img.width == 0 || img.height == 0 {
        return;
    }
    let expected_len = (img.width as usize)
        .saturating_mul(img.height as usize)
        .saturating_mul(4);
    if img.rgba.len() < expected_len {
        return;
    }
    let eff_a = ((u32::from(sprite.alpha) * u32::from(sprite.tr) * u32::from(opacity_scale))
        / (255 * 255)) as u8;
    if eff_a == 0 {
        return;
    }

    let (base_x, base_y, dst_w_u, dst_h_u) = match sprite.fit {
        SpriteFit::FullScreen => (0i32, 0i32, fb_w, fb_h),
        SpriteFit::PixelRect => {
            let (raw_w, raw_h) = match sprite.size_mode {
                SpriteSizeMode::Intrinsic => (img.width, img.height),
                SpriteSizeMode::Explicit { width, height } => (width, height),
            };
            let sx = if sprite.scale_x.is_finite() && sprite.scale_x > 0.0 {
                sprite.scale_x
            } else {
                1.0
            };
            let sy = if sprite.scale_y.is_finite() && sprite.scale_y > 0.0 {
                sprite.scale_y
            } else {
                1.0
            };
            let sw = ((raw_w as f32) * sx).round().max(0.0) as u32;
            let sh = ((raw_h as f32) * sy).round().max(0.0) as u32;
            (sprite.x, sprite.y, sw, sh)
        }
    };
    if dst_w_u == 0 || dst_h_u == 0 {
        return;
    }

    let (src_l, src_t, src_w, src_h) = match sprite.src_clip {
        Some(c) => {
            let l = c.left.clamp(0, img.width as i32) as u32;
            let t = c.top.clamp(0, img.height as i32) as u32;
            let r = c.right.clamp(l as i32, img.width as i32) as u32;
            let b = c.bottom.clamp(t as i32, img.height as i32) as u32;
            (l, t, r.saturating_sub(l), b.saturating_sub(t))
        }
        None => (0, 0, img.width, img.height),
    };
    if src_w == 0 || src_h == 0 {
        return;
    }

    let x0 = base_x.max(0);
    let y0 = base_y.max(0);
    let x1 = base_x.saturating_add(dst_w_u as i32).min(fb_w as i32);
    let y1 = base_y.saturating_add(dst_h_u as i32).min(fb_h as i32);
    let (cx0, cy0, cx1, cy1) = match sprite.dst_clip {
        Some(c) => (
            x0.max(c.left),
            y0.max(c.top),
            x1.min(c.right),
            y1.min(c.bottom),
        ),
        None => (x0, y0, x1, y1),
    };
    if cx0 >= cx1 || cy0 >= cy1 {
        return;
    }

    let dst_w_f = u64::from(dst_w_u);
    let dst_h_f = u64::from(dst_h_u);
    let src_w_u = u64::from(src_w);
    let src_h_u = u64::from(src_h);
    let fb_stride = (fb_w as usize) * 4;
    let img_stride = (img.width as usize) * 4;

    for py in cy0..cy1 {
        let local_y = (py - base_y) as u64;
        let sy = src_t + ((local_y * src_h_u) / dst_h_f).min(src_h_u - 1) as u32;
        let dst_row = (py as usize) * fb_stride;
        let src_row = (sy as usize) * img_stride;
        for px in cx0..cx1 {
            let local_x = (px - base_x) as u64;
            let sx = src_l + ((local_x * src_w_u) / dst_w_f).min(src_w_u - 1) as u32;
            let s_idx = src_row + (sx as usize) * 4;
            let d_idx = dst_row + (px as usize) * 4;
            let sa = ((u16::from(img.rgba[s_idx + 3]) * u16::from(eff_a)) / 255) as u8;
            if sa == 0 {
                continue;
            }
            let src_px = [
                img.rgba[s_idx],
                img.rgba[s_idx + 1],
                img.rgba[s_idx + 2],
                sa,
            ];
            let dst_px = [fb[d_idx], fb[d_idx + 1], fb[d_idx + 2], fb[d_idx + 3]];
            let blended = blend_rgba8(dst_px, src_px, sprite.blend);
            fb[d_idx..d_idx + 4].copy_from_slice(&blended);
        }
    }
}

fn composite_sprite_slice(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    sprites: &[RenderSprite],
    images: &ImageManager,
    opacity_scale: u8,
) {
    for item in sprites {
        if !item.sprite.visible {
            continue;
        }
        if let Some(handle) = &item.sprite.image_id
            && let Some(img) = images.get(handle)
        {
            composite_siglus_sprite(fb, fb_w, fb_h, &item.sprite, &img, opacity_scale);
        }
    }
}

// ---------------------------------------------------------------------------
// Public Translation & Compositing Entry Points
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct TranslatedRenderOutput {
    pub logical_width: u32,
    pub logical_height: u32,
    pub ir_json: Vec<u8>,
    pub command_count: u32,
    pub framebuffer_rgba: Vec<u8>,
    pub referenced_images: Vec<(u32, Arc<RgbaImage>)>,
}

/// Translate an upstream `siglus_scene_vm::layer::RenderFrame` and `ImageManager`
/// into canonical Schema v1 `UrgalRenderIR` JSON and a composited RGBA8 framebuffer.
pub fn translate_siglus_render_frame(
    frame: &RenderFrame,
    images: &ImageManager,
    logical_width: u32,
    logical_height: u32,
    frame_index: u64,
) -> Result<TranslatedRenderOutput, String> {
    if logical_width == 0 || logical_height == 0 {
        return Err("logical dimensions must be positive".to_string());
    }

    let ctx = TranslateCtx {
        images,
        logical_width,
        logical_height,
        frame_index,
    };

    let mut json = String::with_capacity(512 + frame.submitted_sprite_count() * 384);
    let _ = write!(
        json,
        "{{\"logical_size\":[{logical_width},{logical_height}],\"passes\":["
    );

    let mut total_cmds: u32 = 0;
    let mut emitted_passes: usize = 0;
    if let Some(wipe) = &frame.wipe {
        for slice in [&wipe.under, &wipe.current, &wipe.next, &wipe.over] {
            append_emote_compose_passes(
                &mut json,
                slice,
                &ctx,
                &mut emitted_passes,
                &mut total_cmds,
            );
        }
        if emitted_passes > 0 {
            json.push(',');
        }
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeUnder,
            Some([0.0, 0.0, 0.0, 1.0]),
            &wipe.under,
            &ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeCurrent,
            Some([0.0, 0.0, 0.0, 0.0]),
            &wipe.current,
            &ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeNext,
            Some([0.0, 0.0, 0.0, 0.0]),
            &wipe.next,
            &ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        json.push_str("{\"clear_color\":[0.0,0.0,0.0,1.0],\"commands\":[");
        append_wipe_composite_command(&mut json, wipe, &ctx)?;
        total_cmds = total_cmds.saturating_add(1);
        json.push_str("],\"name\":\"wipe_composite\",\"render_target\":\"swapchain\"}");
        if !wipe.over.is_empty() {
            json.push(',');
            append_pass_from_sprites(
                &mut json,
                RenderPassKind::Main,
                None,
                &wipe.over,
                &ctx,
                &mut total_cmds,
            )?;
        }
    } else {
        append_emote_compose_passes(
            &mut json,
            &frame.sprites,
            &ctx,
            &mut emitted_passes,
            &mut total_cmds,
        );
        if emitted_passes > 0 {
            json.push(',');
        }
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::Main,
            Some([0.0, 0.0, 0.0, 1.0]),
            &frame.sprites,
            &ctx,
            &mut total_cmds,
        )?;
    }
    json.push_str("],\"schema_version\":1}");

    // Composite RGBA8 framebuffer from decoded upstream textures.
    let byte_len = (logical_width as usize)
        .saturating_mul(logical_height as usize)
        .saturating_mul(4);
    let mut fb = vec![0u8; byte_len];
    for px in fb.as_chunks_mut::<4>().0 {
        px[3] = 255;
    }

    if let Some(wipe) = &frame.wipe {
        let lw = logical_width;
        let lh = logical_height;
        composite_sprite_slice(&mut fb, lw, lh, &wipe.under, images, 255);
        let p = wipe.progress.clamp(0.0, 1.0);
        // Matches upstream wipe.wgsl: kind 0 transitions NEXT (old) -> CURRENT (new).
        let (cur_a, next_a) = match wipe.wipe_type {
            1 => (255u8, 0u8),
            2 => (0u8, 255u8),
            _ => {
                let ca = (p * 255.0).round() as u8;
                (ca, 255u8.saturating_sub(ca))
            }
        };
        composite_sprite_slice(&mut fb, lw, lh, &wipe.next, images, next_a);
        composite_sprite_slice(&mut fb, lw, lh, &wipe.current, images, cur_a);
        composite_sprite_slice(&mut fb, lw, lh, &wipe.over, images, 255);
    } else {
        let lw = logical_width;
        let lh = logical_height;
        composite_sprite_slice(&mut fb, lw, lh, &frame.sprites, images, 255);
    }

    // Collect distinct referenced textures so C ABI `acquire_texture` can expose them.
    let mut referenced_images: Vec<(u32, Arc<RgbaImage>)> = Vec::new();
    let mut collect_handle = |handle: &ImageHandle| {
        let tex_id = handle.key().0.saturating_add(1);
        if !referenced_images.iter().any(|(id, _)| *id == tex_id)
            && let Some(img) = images.get(handle)
        {
            referenced_images.push((tex_id, img));
        }
    };
    if let Some(wipe) = &frame.wipe {
        if let Some(mask_h) = &wipe.mask_image_id {
            collect_handle(mask_h);
        }
        for item in wipe
            .under
            .iter()
            .chain(&wipe.current)
            .chain(&wipe.next)
            .chain(&wipe.over)
        {
            if let Some(h) = &item.sprite.image_id {
                collect_handle(h);
            }
            if let Some(h) = &item.sprite.mask_image_id {
                collect_handle(h);
            }
        }
    } else {
        for item in &frame.sprites {
            if let Some(h) = &item.sprite.image_id {
                collect_handle(h);
            }
            if let Some(h) = &item.sprite.mask_image_id {
                collect_handle(h);
            }
        }
    }

    Ok(TranslatedRenderOutput {
        logical_width,
        logical_height,
        ir_json: json.into_bytes(),
        command_count: total_cmds,
        framebuffer_rgba: fb,
        referenced_images,
    })
}

/// Build canonical Schema v1 `UrgalRenderIR` JSON for a flat RGBA8 surface
/// produced by upstream `RealLive` or `AVG32`.
pub fn translate_flat_rgba_frame(
    engine_tag: &str,
    width: u32,
    height: u32,
    rgba: &[u8],
    frame_index: u64,
) -> Result<(Vec<u8>, u32), String> {
    if width == 0 || height == 0 {
        return Err("surface dimensions must be positive".to_string());
    }
    let expected = (width as usize)
        .saturating_mul(height as usize)
        .saturating_mul(4);
    if rgba.len() != expected {
        return Err(format!(
            "surface byte length mismatch: expected {expected}, got {}",
            rgba.len()
        ));
    }
    let hash = hash_rgba_image(width, height, rgba);
    let hash_str = format!("{hash:016x}");
    let tex0 = format!("{engine_tag}_{hash_str}");
    let mut json = String::with_capacity(512);
    let _ = write!(
        json,
        "{{\"logical_size\":[{width},{height}],\"passes\":[{{\"clear_color\":[0.0,0.0,0.0,1.0],\"commands\":[{{\"blend_state\":{{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"Normal\",\"blend_code\":0,\"culling\":false}},\"depth_state\":{{\"depth_test\":false,\"depth_write\":false}},\"kind\":\"sprite_2d\",\"pass_name\":\"main\",\"render_target\":\"swapchain\",\"scissor_rect\":null,\"texture_keys\":{{\"image_hash\":"
    );
    push_json_escaped(&mut json, &hash_str);
    let _ = write!(
        json,
        ",\"image_height\":{height},\"image_width\":{width},\"mask\":null,\"tex0\":"
    );
    push_json_escaped(&mut json, &tex0);
    let _ = write!(
        json,
        "}},\"transform\":{{\"explicit_height\":{height},\"explicit_width\":{width},\"fit\":\"FullScreen\",\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\",\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0}},\"uniforms\":{{\"alpha\":255,\"bright\":0,\"color_add_b\":0,\"color_add_g\":0,\"color_add_r\":0,\"color_b\":0,\"color_g\":0,\"color_r\":0,\"color_rate\":0,\"dark\":0,\"frame_index\":{frame_index},\"mask_center_x\":0,\"mask_center_y\":0,\"mask_mode\":0,\"mask_offset_x\":0,\"mask_offset_y\":0,\"mesh_kind\":\"sprite_quad\",\"mono\":0,\"reverse\":0,\"sorter_layer\":0,\"sorter_order\":0,\"tr\":255,\"wipe_fx_mode\":0}}}}],\"name\":\"main\",\"render_target\":\"swapchain\"}}],\"schema_version\":1}}"
    );
    Ok((json.into_bytes(), 1))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn emits_mask_wipe_option_and_3d_camera_metadata() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let tex = images.solid_rgba((200, 100, 50, 255));
        let mask = images.solid_rgba((128, 128, 128, 255));

        let mut sp = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            size_mode: SpriteSizeMode::Explicit {
                width: 16,
                height: 16,
            },
            image_id: Some(tex.clone()),
            mask_image_id: Some(mask.clone()),
            mask_offset_x: 4,
            mask_offset_y: 6,
            mesh_kind: 1,
            camera_enabled: true,
            camera_eye: [0.0, 10.0, -500.0],
            camera_target: [0.0, 0.0, 0.0],
            camera_up: [0.0, 1.0, 0.0],
            camera_view_angle_deg: 45.0,
            light_enabled: true,
            light_factor: 0.75,
            shadow_cast: true,
            shadow_receive: true,
            ..Sprite::default()
        };
        sp.x = 8;
        sp.y = 4;

        let frame = RenderFrame {
            sprites: Vec::new(),
            wipe: Some(WipeRenderPlan {
                under: Vec::new(),
                current: vec![RenderSprite::with_sorter(None, None, 0, 0, sp)],
                next: Vec::new(),
                over: Vec::new(),
                wipe_type: 900,
                option: vec![1, 0],
                progress: 0.5,
                mask_image_id: Some(mask),
                random_seed: 7,
            }),
        };

        let out = translate_siglus_render_frame(&frame, &images, 64, 48, 1)
            .expect("translate_siglus_render_frame must succeed");
        let text = String::from_utf8(out.ir_json).expect("valid utf8");
        assert!(text.contains("\"kind\":\"mesh_3d\""));
        assert!(text.contains("\"camera_enabled\":true"));
        assert!(text.contains("\"light_enabled\":true"));
        assert!(text.contains("\"shadow_cast\":true"));
        assert!(text.contains("\"mask_offset_x\":4"));
        assert!(text.contains("\"option\":[1,0]"));
        assert!(text.contains("\"wipe_type\":900"));
        assert_eq!(out.referenced_images.len(), 2);
    }
}
