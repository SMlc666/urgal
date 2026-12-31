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

use std::collections::{HashMap, HashSet};
use std::fmt::Write as _;

use crate::cpu_emote;

use crate::render_texture::FrameTextures;
use crate::render_texture::ImageHashMemo;
pub use crate::render_texture::{FrameTexture, hash_rgba_image};
use siglus_scene_vm::emote::{
    EmoteDraw, EmoteRenderPacket, EmoteTexture, EmoteVertex, emote_target_clip, plan_emote_draws,
};
use siglus_scene_vm::{GeneratedWipeMaskCache, WipeEffectState, build_page_wipe_draws};
use std::sync::{Arc, OnceLock};

use siglus_scene_vm::assets::RgbaImage;
use siglus_scene_vm::image_manager::{ImageHandle, ImageManager};
use siglus_scene_vm::layer::{
    ClipRect, RenderFrame, RenderSprite, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode,
    WipeRenderPlan,
};

pub(crate) const MAX_VIEWPORT_DIM: u32 = 8192;

pub(crate) fn validate_logical_dimensions(width: u32, height: u32) -> Result<(), String> {
    if width == 0 || height == 0 {
        return Err("logical dimensions must be positive".to_string());
    }
    if width > MAX_VIEWPORT_DIM || height > MAX_VIEWPORT_DIM {
        return Err(format!(
            "logical dimensions exceed the {MAX_VIEWPORT_DIM} viewport limit"
        ));
    }
    Ok(())
}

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
    image_hashes: Option<&'a mut ImageHashMemo>,
    textures: FrameTextures,
}

impl TranslateCtx<'_> {
    fn sprite(&mut self, handle: Option<&ImageHandle>) -> Option<(Arc<RgbaImage>, u64)> {
        let handle = handle?;
        let img = self.images.get(handle)?;
        let hash = self.textures.sprite(
            handle.key().0.saturating_add(1),
            &img,
            self.image_hashes.as_deref_mut(),
        );
        Some((img, hash))
    }

    fn emote_binding(
        &mut self,
        packet: &EmoteRenderPacket,
        texture: EmoteTexture,
    ) -> Result<(Option<String>, bool), String> {
        match texture {
            EmoteTexture::Resource(idx) => {
                let material = packet.textures.get(&idx).ok_or("missing E-mote material")?;
                Ok((
                    Some(
                        self.textures
                            .material(material, self.image_hashes.as_deref_mut())?,
                    ),
                    false,
                ))
            }
            EmoteTexture::Feedback => Ok((None, true)), // previous composed target, never a native texture
        }
    }
}

fn append_siglus_sprite_command(
    json: &mut String,
    pass_kind: RenderPassKind,
    item: &RenderSprite,
    ctx: &mut TranslateCtx<'_>,
) -> Result<(), String> {
    let sp = &item.sprite;
    let img = ctx.sprite(sp.image_id.as_ref());
    let (img_w, img_h, img_hash_str, tex0_key) = match img.as_ref() {
        Some((im, hash)) => {
            let h_str = format!("{hash:016x}");
            let key = format!("img_{h_str}");
            (im.width, im.height, Some(h_str), Some(key))
        }
        None => match sp.emote_render.as_deref() {
            Some(emote) => (
                emote.width,
                emote.height,
                None,
                Some(format!("rt_emote_{}", emote.render_id)),
            ),
            None => (0, 0, None, None),
        },
    };
    let mask_img = ctx.sprite(sp.mask_image_id.as_ref());
    let (mask_key, mask_center_x, mask_center_y) = match mask_img.as_ref() {
        Some((im, hash)) => (Some(format!("img_{hash:016x}")), im.center_x, im.center_y),
        None => (None, 0, 0),
    };
    let (explicit_w, explicit_h) = resolve_sprite_dimensions(
        sp,
        img.as_ref()
            .map(|(im, _)| (im.width, im.height))
            .or_else(|| sp.emote_render.as_deref().map(|e| (e.width, e.height))),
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

    // WGPU's ordinary 2-D pipeline enables alpha composition even if the
    // sprite's raw alpha-blend switch is off, when an opacity/material
    // modifier needs it. Keep the separate Overlay and mesh pipelines intact.
    let alpha_blend = sp.alpha_blend
        || (sp.mesh_kind == 0
            && sp.blend != SpriteBlend::Overlay
            && (sp.alpha < 255
                || sp.tr < 255
                || mask_img.is_some()
                || sp
                    .tonecurve_image_id
                    .as_ref()
                    .is_some_and(|id| ctx.images.get(id).is_some())
                || sp
                    .wipe_src_image_id
                    .as_ref()
                    .is_some_and(|id| ctx.images.get(id).is_some())
                || sp.wipe_fx_mode != 0));
    json.push_str("{\"blend_state\":{\"alpha_blend\":");
    json.push_str(if alpha_blend { "true" } else { "false" });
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
    // The 2-D backend needs the original anchor and center-relative pivot.
    // Match the normalized GDScript transform schema; leave common defaults
    // absent so existing ordinary IR bytes are unchanged.
    if sp.mesh_kind == 0 {
        if sp.object_anchor {
            json.push_str(",\"object_anchor\":true");
        }
        if sp.pivot_x != 0.0 || sp.pivot_y != 0.0 || sp.pivot_z != 0.0 {
            json.push_str(",\"pivot\":");
            push_json_vec3(json, [sp.pivot_x, sp.pivot_y, sp.pivot_z])?;
        }
    }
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
    if sp.mesh_kind == 0
        && sp.object_anchor
        && (sp.texture_center_x != 0.0 || sp.texture_center_y != 0.0)
    {
        json.push_str(",\"texture_center\":[");
        push_json_f32(json, sp.texture_center_x)?;
        json.push(',');
        push_json_f32(json, sp.texture_center_y)?;
        json.push(']');
    }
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
            let verts = if asset.vertices.is_empty() {
                asset.sample_vertices(0.0)
            } else {
                asset.vertices.clone()
            };
            json.push_str("\"mesh_triangles\":[");
            for (idx, v) in verts.iter().enumerate() {
                if idx > 0 {
                    json.push(',');
                }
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
    generated_mask: Option<&Arc<RgbaImage>>,
    effect_option3: Option<[f32; 4]>,
    ctx: &mut TranslateCtx<'_>,
) -> Result<(), String> {
    let mask_key = if let Some((_, hash)) = ctx.sprite(wipe.mask_image_id.as_ref()) {
        Some(format!("img_{hash:016x}"))
    } else if let Some(mask) = generated_mask {
        Some(
            ctx.textures
                .generated_mask(mask, ctx.image_hashes.as_deref_mut())?,
        )
    } else {
        None
    };
    let pass_name = RenderPassKind::WipeComposite.pass_name();
    let target = RenderPassKind::WipeComposite.render_target();
    let w = ctx.logical_width;
    let h = ctx.logical_height;
    let fi = ctx.frame_index;
    let page = matches!(wipe.wipe_type, 300 | 301);
    let kind = if page { "page_wipe" } else { "wipe_composite" };
    let _ = write!(
        json,
        "{{\"blend_state\":{{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"Normal\",\"blend_code\":0,\"culling\":{page}}},\"depth_state\":{{\"depth_test\":{page},\"depth_write\":{page}}},\"kind\":\"{kind}\",\"pass_name\":"
    );
    push_json_escaped(json, pass_name);
    json.push_str(",\"render_target\":");
    push_json_escaped(json, target);
    json.push_str(",\"scissor_rect\":null,\"texture_keys\":{\"current\":\"rt_current\",\"mask\":");
    push_json_opt_str(json, mask_key.as_deref());
    let _ = write!(
        json,
        ",\"next\":\"rt_next\",\"under\":\"rt_under\"}},\"transform\":{{\"explicit_height\":{h},\"explicit_width\":{w},\"fit\":\"FullScreen\",\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\",\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0}},\"uniforms\":{{\"frame_index\":{fi},\"option\":"
    );
    push_json_i32_slice(json, &wipe.option);
    json.push_str(",\"progress\":");
    if !wipe.progress.is_finite() {
        return Err("non-finite wipe progress in Render IR".to_string());
    }
    // Discrete wipe cells and thresholds depend on the original f32
    // progress. Preserve its shortest round-trip JSON value instead of
    // snapping it to six decimals as for ordinary transform diagnostics.
    let _ = write!(json, "{:?}", wipe.progress);
    if let Some(effect) = effect_option3 {
        if !effect.iter().all(|value| value.is_finite()) {
            return Err("non-finite native WIPE effect constants".to_owned());
        }
        let _ = write!(
            json,
            ",\"effect_option3\":[{:?},{:?},{:?},{:?}]",
            effect[0], effect[1], effect[2], effect[3]
        );
    }
    if page {
        json.push_str(",\"page_draws\":[");
        for (di, draw) in build_page_wipe_draws(wipe, w as f32, h as f32)
            .iter()
            .enumerate()
        {
            if di != 0 {
                json.push(',');
            }
            let _ = write!(
                json,
                "{{\"use_current\":{},\"vertices\":[",
                draw.use_current
            );
            for (vi, v) in draw.vertices.iter().enumerate() {
                if vi != 0 {
                    json.push(',');
                }
                json.push('[');
                for (i, val) in v.clip_position.iter().chain(v.uv.iter()).enumerate() {
                    if !val.is_finite() {
                        return Err("non-finite native page vertex".into());
                    }
                    if i != 0 {
                        json.push(',');
                    }
                    let _ = write!(json, "{val:?}");
                }
                json.push(']');
            }
            json.push_str("]}");
        }
        json.push(']');
    }
    let _ = write!(
        json,
        ",\"random_seed\":{},\"wipe_type\":{}}}}}",
        wipe.random_seed, wipe.wipe_type
    );
    Ok(())
}

fn emote_blend_name(blend_index: usize) -> &'static str {
    match blend_index {
        1 => "Add",
        2 => "Sub",
        3 => "Multiply",
        4 => "Screen",
        5 => "InvSub",
        _ => "Normal",
    }
}

fn push_emote_vertices_json(json: &mut String, verts: &[EmoteVertex]) {
    json.push('[');
    let mut first = true;
    for v in verts {
        for &f in v.as_shader_floats() {
            if !first {
                json.push(',');
            }
            first = false;
            if f.is_finite() {
                let _ = write!(json, "{f}");
            } else {
                json.push_str("0.0");
            }
        }
    }
    json.push(']');
}

struct PlannedEmote<'a> {
    packet: &'a EmoteRenderPacket,
    draws: Vec<EmoteDraw>,
}

fn plan_emote_targets(sprites: &[RenderSprite]) -> Vec<PlannedEmote<'_>> {
    let mut seen = HashSet::new();
    sprites
        .iter()
        // Hidden targets still participate in the GPU's offscreen lifecycle.
        .filter_map(|item| item.sprite.emote_render.as_deref())
        .filter(|emote| seen.insert(emote.render_id))
        .map(|packet| PlannedEmote {
            packet,
            draws: plan_emote_draws(packet),
        })
        .collect()
}

fn append_emote_compose_passes(
    json: &mut String,
    plans: &[PlannedEmote<'_>],
    ctx: &mut TranslateCtx<'_>,
    emitted_passes: &mut usize,
    total_cmds: &mut u32,
) -> Result<(), String> {
    for PlannedEmote {
        packet: emote,
        draws,
    } in plans
    {
        if *emitted_passes > 0 {
            json.push(',');
        }
        let pass_name = format!("emote_compose_{}", emote.render_id);
        let rt_name = format!("rt_emote_{}", emote.render_id);
        let _ = write!(json, "{{\"clear_color\":[0.0,0.0,0.0,0.0],\"commands\":[");
        for (di, draw) in draws.iter().enumerate() {
            if di > 0 {
                json.push(',');
            }
            let rgb_mul_2 = (draw.blend_mode & 0xF0) == 0x10;
            let (tex0_key, is_feedback) = ctx.emote_binding(emote, draw.texture)?;
            let stencil_phase = if draw.stencil_groups.is_empty() { 0 } else { 1 };
            let mut projected_clip = String::new();
            push_json_clip(
                &mut projected_clip,
                Some(emote_target_clip(emote, &draw.vertices).map_err(str::to_owned)?),
            );
            let _ = write!(
                json,
                "{{\"blend_state\":{{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"{}\",\"blend_code\":{},\"blend_index\":{},\"culling\":false,\"rgb_mul_2\":{}}},\"depth_state\":{{\"depth_test\":false,\"depth_write\":false,\"stencil_final_reference\":{},\"stencil_initial_reference\":{},\"stencil_phase\":{}}},\"kind\":\"emote_sprite\",\"pass_name\":\"{pass_name}\",\"render_target\":\"{rt_name}\",\"scissor_rect\":{projected_clip},\"texture_keys\":{{\"tex0\":",
                emote_blend_name(draw.blend_index),
                draw.blend_mode,
                draw.blend_index,
                if rgb_mul_2 { "true" } else { "false" },
                draw.stencil_final_reference,
                draw.stencil_initial_reference,
                stencil_phase,
            );
            push_json_opt_str(json, tex0_key.as_deref());
            let _ = write!(
                json,
                "}},\"transform\":{{\"explicit_height\":{},\"explicit_width\":{},\"fit\":\"PixelRect\",\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\",\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0}},\"uniforms\":{{\"blend_index\":{},\"blend_mode\":{},\"emote_height\":{},\"emote_width\":{},\"frame_index\":{},\"is_feedback\":{},\"render_id\":{},\"stencil_groups\":[",
                emote.height,
                emote.width,
                draw.blend_index,
                draw.blend_mode,
                emote.height,
                emote.width,
                ctx.frame_index,
                if is_feedback { "true" } else { "false" },
                emote.render_id,
            );
            for (gi, group) in draw.stencil_groups.iter().enumerate() {
                if gi > 0 {
                    json.push(',');
                }
                let _ = write!(json, "{{\"phase\":{},\"sources\":[", group.phase);
                for (si, source) in group.sources.iter().enumerate() {
                    if si > 0 {
                        json.push(',');
                    }
                    let (src_tex, src_fb) = ctx.emote_binding(emote, source.texture)?;
                    let _ = write!(
                        json,
                        "{{\"is_feedback\":{},\"scissor_rect\":",
                        if src_fb { "true" } else { "false" }
                    );
                    push_json_clip(
                        json,
                        Some(emote_target_clip(emote, &source.vertices).map_err(str::to_owned)?),
                    );
                    json.push_str(",\"tex0\":");
                    push_json_opt_str(json, src_tex.as_deref());
                    json.push_str(",\"vertices\":");
                    push_emote_vertices_json(json, &source.vertices);
                    json.push('}');
                }
                json.push_str("]}");
            }
            let _ = write!(
                json,
                "],\"target_clip_projected\":true,\"version\":{},\"vertices\":",
                emote.version
            );
            push_emote_vertices_json(json, &draw.vertices);
            json.push_str("}}");
            *total_cmds = total_cmds.saturating_add(1);
        }
        let _ = write!(
            json,
            "],\"name\":\"{pass_name}\",\"render_target\":\"{rt_name}\",\"target_size\":[{},{}],\"target_version\":\"{}\"}}",
            emote.width, emote.height, emote.version
        );
        *emitted_passes += 1;
    }
    Ok(())
}

fn append_pass_from_sprites(
    json: &mut String,
    pass_kind: RenderPassKind,
    clear_color: Option<[f32; 4]>,
    sprites: &[RenderSprite],
    ctx: &mut TranslateCtx<'_>,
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

/// Exactly the ordinary software compositor's input, with no live ImageHandle
/// or unrelated material, mesh, E-mote or album owner. Both eager and deferred
/// drawing compile the actual Sprite into this same typed operation.
#[derive(Debug, Clone, Copy)]
struct CpuSpriteGeometry {
    visible: bool,
    alpha: u8,
    tr: u8,
    fit: SpriteFit,
    size_mode: SpriteSizeMode,
    x: i32,
    y: i32,
    scale_x: f32,
    scale_y: f32,
    src_clip: Option<ClipRect>,
    src_clip_center: [f32; 2],
    dst_clip: Option<ClipRect>,
    blend: SpriteBlend,
}

impl From<&Sprite> for CpuSpriteGeometry {
    fn from(sprite: &Sprite) -> Self {
        Self {
            visible: sprite.visible,
            alpha: sprite.alpha,
            tr: sprite.tr,
            fit: sprite.fit,
            size_mode: sprite.size_mode,
            x: sprite.x,
            y: sprite.y,
            scale_x: sprite.scale_x,
            scale_y: sprite.scale_y,
            src_clip: sprite.src_clip,
            src_clip_center: [
                sprite.pivot_x
                    + if sprite.object_anchor {
                        sprite.texture_center_x
                    } else {
                        0.0
                    },
                sprite.pivot_y
                    + if sprite.object_anchor {
                        sprite.texture_center_y
                    } else {
                        0.0
                    },
            ],
            dst_clip: sprite.dst_clip,
            blend: sprite.blend,
        }
    }
}

fn composite_siglus_sprite(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    sprite: &Sprite,
    img: &RgbaImage,
    opacity_scale: u8,
) {
    composite_cpu_sprite(fb, fb_w, fb_h, &sprite.into(), img, opacity_scale);
}

fn composite_cpu_sprite(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    sprite: &CpuSpriteGeometry,
    img: &RgbaImage,
    opacity_scale: u8,
) {
    composite_cpu_sprite_rows(fb, fb_w, fb_h, 0..fb_h, sprite, img, opacity_scale);
}

#[cfg(test)]
fn composite_siglus_sprite_rows(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    rows: std::ops::Range<u32>,
    sprite: &Sprite,
    img: &RgbaImage,
    opacity_scale: u8,
) {
    composite_cpu_sprite_rows(fb, fb_w, fb_h, rows, &sprite.into(), img, opacity_scale);
}

// SRC_CLIP for a PixelRect is an intersection in center-relative logical
// coordinates, not a cropped texture stretched over the whole destination.
// Map that intersection to the current CPU rectangle's pixel-center interval;
// the original destination and full texture UV mapping remain unchanged.
fn pixel_rect_clip_axis(
    start: i32,
    end: i32,
    center: f32,
    logical: u32,
    scaled: u32,
) -> Option<(i32, i32)> {
    if logical == 0 || scaled == 0 || !center.is_finite() {
        return None;
    }
    let extent = f64::from(logical);
    let left = (f64::from(start) + f64::from(center)).clamp(0.0, extent);
    let right = (f64::from(end) + f64::from(center)).clamp(0.0, extent);
    if right <= left {
        return None;
    }
    let scale = f64::from(scaled) / extent;
    let boundary = |value: f64| (value * scale - 0.5).ceil().clamp(0.0, f64::from(scaled)) as i32;
    let (lo, hi) = (boundary(left), boundary(right));
    (lo < hi).then_some((lo, hi))
}

// The ordinary sprite operates in the full logical canvas's coordinates.
// Only the destination storage is a contiguous range of rows; source UVs,
// fit, scaling and clipping never restart at a strip boundary.
fn composite_cpu_sprite_rows(
    fb: &mut [u8],
    fb_w: u32,
    fb_h: u32,
    rows: std::ops::Range<u32>,
    sprite: &CpuSpriteGeometry,
    img: &RgbaImage,
    opacity_scale: u8,
) {
    debug_assert!(rows.start <= rows.end && rows.end <= fb_h);
    debug_assert_eq!(
        fb.len(),
        fb_w as usize * (rows.end - rows.start) as usize * 4
    );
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

    let (base_x, base_y, dst_w_u, dst_h_u, logical_w, logical_h) = match sprite.fit {
        SpriteFit::FullScreen => (0i32, 0i32, fb_w, fb_h, fb_w, fb_h),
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
            (sprite.x, sprite.y, sw, sh, raw_w, raw_h)
        }
    };
    if dst_w_u == 0 || dst_h_u == 0 {
        return;
    }

    // Fullscreen presentation keeps the original source-pixel crop/stretch
    // contract. Ordinary object source clips only restrict drawn geometry.
    let (src_l, src_t, src_w, src_h) = match (sprite.fit, sprite.src_clip) {
        (SpriteFit::FullScreen, Some(c)) => {
            let l = c.left.clamp(0, img.width as i32) as u32;
            let t = c.top.clamp(0, img.height as i32) as u32;
            let r = c.right.clamp(l as i32, img.width as i32) as u32;
            let b = c.bottom.clamp(t as i32, img.height as i32) as u32;
            (l, t, r.saturating_sub(l), b.saturating_sub(t))
        }
        _ => (0, 0, img.width, img.height),
    };
    if src_w == 0 || src_h == 0 {
        return;
    }

    let mut x0 = base_x.max(0);
    let mut y0 = base_y.max(0);
    let mut x1 = base_x.saturating_add(dst_w_u as i32).min(fb_w as i32);
    let mut y1 = base_y.saturating_add(dst_h_u as i32).min(fb_h as i32);
    if sprite.fit == SpriteFit::PixelRect
        && let Some(c) = sprite.src_clip
    {
        let Some((left, right)) = pixel_rect_clip_axis(
            c.left,
            c.right,
            sprite.src_clip_center[0],
            logical_w,
            dst_w_u,
        ) else {
            return;
        };
        let Some((top, bottom)) = pixel_rect_clip_axis(
            c.top,
            c.bottom,
            sprite.src_clip_center[1],
            logical_h,
            dst_h_u,
        ) else {
            return;
        };
        x0 = x0.max(base_x.saturating_add(left));
        y0 = y0.max(base_y.saturating_add(top));
        x1 = x1.min(base_x.saturating_add(right));
        y1 = y1.min(base_y.saturating_add(bottom));
    }
    let (cx0, cy0, cx1, cy1) = match sprite.dst_clip {
        Some(c) => (
            x0.max(c.left),
            y0.max(c.top),
            x1.min(c.right),
            y1.min(c.bottom),
        ),
        None => (x0, y0, x1, y1),
    };
    let cy0 = cy0.max(rows.start as i32);
    let cy1 = cy1.min(rows.end as i32);
    if cx0 >= cx1 || cy0 >= cy1 {
        return;
    }

    let fb_stride = (fb_w as usize) * 4;
    let img_stride = (img.width as usize) * 4;
    if (src_w, src_h) == (dst_w_u, dst_h_u) && eff_a == 255 && sprite.blend == SpriteBlend::Normal {
        // With a 1:1 mapping the clipped span advances one source pixel per
        // destination pixel. Preserve the old integer blend for soft edges.
        let row_bytes = (cx1 - cx0) as usize * 4;
        let src_x = (src_l as usize + (i64::from(cx0) - i64::from(base_x)) as usize) * 4;
        let dst_x = cx0 as usize * 4;
        for py in cy0..cy1 {
            let src_y = src_t as usize + (i64::from(py) - i64::from(base_y)) as usize;
            let src = src_y * img_stride + src_x;
            let dst = (py as u32 - rows.start) as usize * fb_stride + dst_x;
            let (source, _) = img.rgba[src..src + row_bytes].as_chunks::<4>();
            let (target, _) = fb[dst..dst + row_bytes].as_chunks_mut::<4>();
            // Copy the proven opaque prefix of a wide clipped row in bulk.
            // Stop at the first mixed block; the untouched tail keeps the
            // exact blend/skip path without rescanning its alpha.
            const ALPHA: u128 = 0xff00_0000_ff00_0000_ff00_0000_ff00_0000;
            let opaque = if source.len() >= 32 && source[0][3] == 255 {
                source
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .take_while(|pixels| {
                        let rgba = u128::from_le_bytes(
                            *pixels.as_flattened().first_chunk::<16>().unwrap(),
                        );
                        rgba & ALPHA == ALPHA
                    })
                    .count()
                    * 4
            } else {
                0
            };
            let (source, target) = if opaque == 0 {
                (source, target)
            } else {
                let (opaque_source, tail_source) = source.split_at(opaque);
                let (opaque_target, tail_target) = target.split_at_mut(opaque);
                opaque_target.copy_from_slice(opaque_source);
                (tail_source, tail_target)
            };
            for (d, s) in target.iter_mut().zip(source) {
                match s[3] {
                    0 => (),
                    255 => *d = *s,
                    _ => *d = blend_rgba8(*d, *s, SpriteBlend::Normal),
                }
            }
        }
        return;
    }

    let dst_w_f = u64::from(dst_w_u);
    let dst_h_f = u64::from(dst_h_u);
    let src_w_u = u64::from(src_w);
    let src_h_u = u64::from(src_h);

    for py in cy0..cy1 {
        let local_y = (py - base_y) as u64;
        let sy = src_t + ((local_y * src_h_u) / dst_h_f).min(src_h_u - 1) as u32;
        let dst_row = (py as u32 - rows.start) as usize * fb_stride;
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

#[derive(Default)]
struct CpuEmoteFrame<'a> {
    targets: HashMap<u64, (&'a EmoteRenderPacket, cpu_emote::Target)>,
    budget: cpu_emote::Budget,
}

impl<'a> CpuEmoteFrame<'a> {
    fn prepare(&mut self, plans: &[PlannedEmote<'a>], sprites: &[RenderSprite]) {
        let visible: HashSet<_> = sprites
            .iter()
            .filter_map(|item| {
                let sprite = &item.sprite;
                let packet = sprite.emote_render.as_deref()?;
                (sprite.visible && cpu_emote::supports_sprite(sprite)).then_some(packet.render_id)
            })
            .collect();
        for PlannedEmote { packet, draws } in plans {
            if visible.contains(&packet.render_id)
                && let Some(target) = cpu_emote::compose(packet, draws, &mut self.budget)
            {
                self.targets.insert(packet.render_id, (packet, target));
            }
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
    mut emotes: Option<&mut CpuEmoteFrame<'_>>,
) -> bool {
    let mut omitted = false;
    for item in sprites {
        let sprite = &item.sprite;
        if !sprite.visible {
            continue;
        }
        if let Some(packet) = sprite.emote_render.as_deref() {
            if let Some(emotes) = emotes.as_deref_mut()
                && let Some((prepared, target)) = emotes.targets.get(&packet.render_id)
                && std::ptr::eq(*prepared, packet)
                && target
                    .composite(fb, [fb_w, fb_h], sprite, &mut emotes.budget)
                    .is_some()
            {
                continue;
            }
            // Preserve ordinary image fallback, but it is not E-mote evidence.
            omitted = true;
        }
        if let Some(handle) = &sprite.image_id
            && let Some(img) = images.get(handle)
        {
            composite_siglus_sprite(fb, fb_w, fb_h, sprite, &img, opacity_scale);
        }
    }
    omitted
}

type FrozenCpuDraws = Vec<(CpuSpriteGeometry, Arc<RgbaImage>)>;

fn freeze_cpu_draws(sprites: &[RenderSprite], images: &ImageManager) -> FrozenCpuDraws {
    sprites
        .iter()
        .filter_map(|item| {
            let sprite = &item.sprite;
            if !sprite.visible {
                return None;
            }
            Some((
                CpuSpriteGeometry::from(sprite),
                images.get(sprite.image_id.as_ref()?)?,
            ))
        })
        .collect()
}

fn composite_frozen_draws(
    fb: &mut [u8],
    width: u32,
    height: u32,
    draws: &[(CpuSpriteGeometry, Arc<RgbaImage>)],
    opacity: u8,
) {
    for (sprite, image) in draws {
        composite_cpu_sprite(fb, width, height, sprite, image, opacity);
    }
}

/// The exact existing CPU WIPE composition, frozen to the frame's own
/// geometry and Arc pixel allocations. No live VM, image handle, generated
/// mask or E-mote packet is needed by the old CPU ABI. This is still the
/// original best-effort CPU operation for non-basic WIPE families.
#[derive(Debug)]
struct FrozenCpuWipe {
    wipe_type: i32,
    progress: f32,
    under: FrozenCpuDraws,
    current: FrozenCpuDraws,
    next: FrozenCpuDraws,
    over: FrozenCpuDraws,
}

impl FrozenCpuWipe {
    fn capture(wipe: &WipeRenderPlan, images: &ImageManager) -> Self {
        let basic = matches!(wipe.wipe_type, 0..=2);
        let p = wipe.progress.clamp(0.0, 1.0);
        let only_current = wipe.wipe_type == 1 || (wipe.wipe_type == 0 && p >= 1.0);
        Self {
            wipe_type: wipe.wipe_type,
            progress: wipe.progress,
            under: if basic {
                Vec::new()
            } else {
                freeze_cpu_draws(&wipe.under, images)
            },
            current: if !basic || only_current || (wipe.wipe_type == 0 && p > 0.0) {
                freeze_cpu_draws(&wipe.current, images)
            } else {
                Vec::new()
            },
            next: if !basic || !only_current {
                freeze_cpu_draws(&wipe.next, images)
            } else {
                Vec::new()
            },
            over: freeze_cpu_draws(&wipe.over, images),
        }
    }

    fn composite(&self, fb: &mut [u8], width: u32, height: u32) {
        let p = self.progress.clamp(0.0, 1.0);
        if !matches!(self.wipe_type, 0..=2) {
            composite_frozen_draws(fb, width, height, &self.under, 255);
            let cur_a = (p * 255.0).round() as u8;
            let next_a = 255u8.saturating_sub(cur_a);
            composite_frozen_draws(fb, width, height, &self.next, next_a);
            composite_frozen_draws(fb, width, height, &self.current, cur_a);
        } else if self.wipe_type == 1 || (self.wipe_type == 0 && p >= 1.0) {
            // Complete inputs already promote lower-order sprites; never
            // apply the independent UNDER a second time for a basic WIPE.
            composite_frozen_draws(fb, width, height, &self.current, 255);
        } else {
            composite_frozen_draws(fb, width, height, &self.next, 255);
            if self.wipe_type == 0 && p > 0.0 {
                // Preserve the existing exact bounded row-strip crossfade.
                let stride = width as usize * 4;
                let rows_per_strip = (BASIC_WIPE_STRIP_BYTES / stride)
                    .max(1)
                    .min(height as usize);
                let mut scratch = vec![0u8; rows_per_strip * stride];
                for first in (0..height as usize).step_by(rows_per_strip) {
                    let end = (first + rows_per_strip).min(height as usize);
                    let strip = &mut scratch[..(end - first) * stride];
                    for pixel in strip.as_chunks_mut::<4>().0 {
                        *pixel = [0, 0, 0, 255];
                    }
                    for (sprite, image) in &self.current {
                        composite_cpu_sprite_rows(
                            strip,
                            width,
                            height,
                            first as u32..end as u32,
                            sprite,
                            image,
                            255,
                        );
                    }
                    for (old, current) in fb[first * stride..end * stride]
                        .iter_mut()
                        .zip(strip.iter())
                    {
                        *old =
                            (f32::from(*old) * (1.0 - p) + f32::from(*current) * p).round() as u8;
                    }
                }
            }
        }
        composite_frozen_draws(fb, width, height, &self.over, 255);
    }
}

const BASIC_WIPE_STRIP_BYTES: usize = 1024 * 1024;

fn wipe_omits_emote(wipe: &WipeRenderPlan) -> bool {
    // Conservative visible-E-mote omission even in the unselected input.
    [&wipe.under, &wipe.current, &wipe.next, &wipe.over]
        .into_iter()
        .flatten()
        .any(|item| item.sprite.visible && item.sprite.emote_render.is_some())
}

// ---------------------------------------------------------------------------
// Public Translation & Compositing Entry Points
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct TranslatedRenderOutput<Framebuffer = Vec<u8>> {
    pub logical_width: u32,
    pub logical_height: u32,
    pub ir_json: Vec<u8>,
    pub command_count: u32,
    pub framebuffer_rgba: Framebuffer,
    /// At least one visible E-mote draw was not executed by the CPU.
    /// A clear flag does not establish numerical or general feature parity.
    pub cpu_frame_omits_emote: bool,
    pub referenced_images: Vec<(u32, FrameTexture)>,
}

impl<Framebuffer> TranslatedRenderOutput<Framebuffer> {
    fn map_framebuffer<T>(self, map: impl FnOnce(Framebuffer) -> T) -> TranslatedRenderOutput<T> {
        TranslatedRenderOutput {
            logical_width: self.logical_width,
            logical_height: self.logical_height,
            ir_json: self.ir_json,
            command_count: self.command_count,
            framebuffer_rgba: map(self.framebuffer_rgba),
            cpu_frame_omits_emote: self.cpu_frame_omits_emote,
            referenced_images: self.referenced_images,
        }
    }
}

/// The eager public translator continues to return actual RGBA8 bytes. Only
/// the owner-side IR-only translator can defer CPU composition.
#[derive(Debug)]
enum CpuPreparation {
    Eager(Vec<u8>),
    Deferred,
}

enum CpuRenderPolicy {
    Eager { emote: bool },
    Deferred,
}

impl CpuPreparation {
    fn into_eager(self) -> Vec<u8> {
        match self {
            Self::Eager(rgba) => rgba,
            Self::Deferred => unreachable!("public translation always renders CPU"),
        }
    }
}

/// A current CPU frame is either materialized, or an immutable
/// fallback from the very same captured VM submission and pixel allocations.
/// ImageHandle alone is not a snapshot: an ImageManager can replace its
/// backing in place before a later framebuffer lease is acquired.
#[derive(Debug)]
pub(crate) enum CapturedFramebuffer {
    Eager(Arc<Vec<u8>>),
    Deferred(DeferredFramebuffer),
}

#[derive(Debug)]
pub(crate) struct DeferredFramebuffer {
    width: u32,
    height: u32,
    scene: FrozenCpuScene,
    rgba: OnceLock<Arc<Vec<u8>>>,
}

#[derive(Debug)]
enum FrozenCpuScene {
    Ordinary(FrozenCpuDraws),
    Wipe(FrozenCpuWipe),
}

impl CapturedFramebuffer {
    pub(crate) fn eager(rgba: Vec<u8>) -> Self {
        Self::Eager(Arc::new(rgba))
    }

    fn capture(
        preparation: CpuPreparation,
        frame: RenderFrame,
        images: &ImageManager,
        width: u32,
        height: u32,
    ) -> Self {
        match preparation {
            CpuPreparation::Eager(rgba) => Self::eager(rgba),
            CpuPreparation::Deferred => {
                let scene = match frame.wipe.as_ref() {
                    Some(wipe) => FrozenCpuScene::Wipe(FrozenCpuWipe::capture(wipe, images)),
                    None => FrozenCpuScene::Ordinary(freeze_cpu_draws(&frame.sprites, images)),
                };
                Self::Deferred(DeferredFramebuffer {
                    width,
                    height,
                    scene,
                    rgba: OnceLock::new(),
                })
            }
        }
    }

    pub(crate) fn materialized(&self) -> Option<&Arc<Vec<u8>>> {
        match self {
            Self::Eager(rgba) => Some(rgba),
            Self::Deferred(frame) => frame.rgba.get(),
        }
    }

    pub(crate) fn pixels(&self) -> &Arc<Vec<u8>> {
        match self {
            Self::Eager(rgba) => rgba,
            Self::Deferred(frame) => frame.rgba.get_or_init(|| {
                let mut rgba = opaque_black_framebuffer(frame.width, frame.height);
                // IR-only historically omitted CPU E-mote execution but
                // used each ordinary image fallback. This is that exact
                // operation, with no VM or mutable resource access.
                match &frame.scene {
                    FrozenCpuScene::Ordinary(draws) => {
                        composite_frozen_draws(&mut rgba, frame.width, frame.height, draws, 255)
                    }
                    FrozenCpuScene::Wipe(wipe) => {
                        wipe.composite(&mut rgba, frame.width, frame.height)
                    }
                }
                Arc::new(rgba)
            }),
        }
    }
}

fn opaque_black_framebuffer(width: u32, height: u32) -> Vec<u8> {
    let byte_len = (width as usize)
        .saturating_mul(height as usize)
        .saturating_mul(4);
    let mut rgba = vec![0u8; byte_len];
    for px in rgba.as_chunks_mut::<4>().0 {
        px[3] = 255;
    }
    rgba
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
    translate_siglus_render_frame_with_memo(
        frame,
        images,
        logical_width,
        logical_height,
        frame_index,
        None,
        CpuRenderPolicy::Eager { emote: true },
    )
    .map(|output| output.map_framebuffer(CpuPreparation::into_eager))
}

/// Owner-scoped translation state. Ordinary texture hashes remain weak,
/// only the active mask retains its pixels, and quake jitter is isolated
/// from both sibling render sessions and the script VM.
#[derive(Default)]
pub struct RenderFrameCache {
    image_hashes: ImageHashMemo,
    wipe_mask: GeneratedWipeMaskCache,
    wipe_effects: WipeEffectState,
}

impl RenderFrameCache {
    pub(crate) fn clear_texture_history(&mut self) {
        self.image_hashes = ImageHashMemo::default();
        self.wipe_mask = GeneratedWipeMaskCache::default();
    }

    pub fn translate(
        &mut self,
        frame: &RenderFrame,
        images: &ImageManager,
        logical_width: u32,
        logical_height: u32,
        frame_index: u64,
    ) -> Result<TranslatedRenderOutput, String> {
        translate_siglus_render_frame_with_memo(
            frame,
            images,
            logical_width,
            logical_height,
            frame_index,
            Some(self),
            CpuRenderPolicy::Eager { emote: true },
        )
        .map(|output| output.map_framebuffer(CpuPreparation::into_eager))
    }

    pub(crate) fn translate_for_host(
        &mut self,
        frame: RenderFrame,
        images: &ImageManager,
        logical_width: u32,
        logical_height: u32,
        frame_index: u64,
        ir_only: bool,
    ) -> Result<TranslatedRenderOutput<CapturedFramebuffer>, String> {
        let policy = if ir_only {
            CpuRenderPolicy::Deferred
        } else {
            CpuRenderPolicy::Eager { emote: !ir_only }
        };
        let output = translate_siglus_render_frame_with_memo(
            &frame,
            images,
            logical_width,
            logical_height,
            frame_index,
            Some(self),
            policy,
        )?;
        Ok(output.map_framebuffer(|preparation| {
            CapturedFramebuffer::capture(preparation, frame, images, logical_width, logical_height)
        }))
    }
}

fn translate_siglus_render_frame_with_memo(
    frame: &RenderFrame,
    images: &ImageManager,
    logical_width: u32,
    logical_height: u32,
    frame_index: u64,
    memo: Option<&mut RenderFrameCache>,
    cpu_policy: CpuRenderPolicy,
) -> Result<TranslatedRenderOutput<CpuPreparation>, String> {
    validate_logical_dimensions(logical_width, logical_height)?;
    let cpu_emote = matches!(cpu_policy, CpuRenderPolicy::Eager { emote: true });

    let (generated_mask, image_hashes, owned_effects) = if let Some(memo) = memo {
        let mask = memo
            .wipe_mask
            .resolve(frame.wipe.as_ref(), logical_width, logical_height);
        (
            mask,
            Some(&mut memo.image_hashes),
            Some(&mut memo.wipe_effects),
        )
    } else {
        let mask = GeneratedWipeMaskCache::default().resolve(
            frame.wipe.as_ref(),
            logical_width,
            logical_height,
        );
        (mask, None, None)
    };
    // The finished frame owns its frozen values. A failed admission must not
    // spend the visual RNG, and replaying a lease does not call this planner.
    let mut effects = owned_effects.as_deref().copied().unwrap_or_default();
    let effect_option3 = frame
        .wipe
        .as_ref()
        .and_then(|wipe| effects.parameters(wipe, logical_width as f32, logical_height as f32));
    let mut ctx = TranslateCtx {
        images,
        logical_width,
        logical_height,
        frame_index,
        image_hashes,
        textures: FrameTextures::default(),
    };

    let mut json = String::with_capacity(512 + frame.submitted_sprite_count() * 384);
    let _ = write!(
        json,
        "{{\"logical_size\":[{logical_width},{logical_height}],\"passes\":["
    );

    let mut total_cmds: u32 = 0;
    let mut emitted_passes: usize = 0;
    let mut emotes = CpuEmoteFrame::default();
    if let Some(wipe) = &frame.wipe {
        for slice in [&wipe.under, &wipe.current, &wipe.next, &wipe.over] {
            append_emote_compose_passes(
                &mut json,
                &plan_emote_targets(slice),
                &mut ctx,
                &mut emitted_passes,
                &mut total_cmds,
            )?;
        }
        if emitted_passes > 0 {
            json.push(',');
        }
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeUnder,
            Some([0.0, 0.0, 0.0, 1.0]),
            &wipe.under,
            &mut ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        // Match the upstream scene-pair load policy: a distinct stationary
        // UNDER remains visible through the moving layers, whereas complete
        // FRONT/NEXT scenes clear to opaque black. Do not use emitted draw
        // count here; upstream chooses by the source partition's presence.
        let affected_clear = Some([0.0, 0.0, 0.0, if wipe.under.is_empty() { 1.0 } else { 0.0 }]);
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeCurrent,
            affected_clear,
            &wipe.current,
            &mut ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeNext,
            affected_clear,
            &wipe.next,
            &mut ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        json.push_str("{\"clear_color\":[0.0,0.0,0.0,1.0],\"commands\":[");
        append_wipe_composite_command(
            &mut json,
            wipe,
            generated_mask.as_ref(),
            effect_option3,
            &mut ctx,
        )?;
        total_cmds = total_cmds.saturating_add(1);
        json.push_str("],\"name\":\"wipe_composite\",\"render_target\":\"swapchain\"}");
        if !wipe.over.is_empty() {
            json.push(',');
            append_pass_from_sprites(
                &mut json,
                RenderPassKind::Main,
                None,
                &wipe.over,
                &mut ctx,
                &mut total_cmds,
            )?;
        }
    } else {
        // Serialize and execute the same resource-backed draw plan.
        let plans = plan_emote_targets(&frame.sprites);
        append_emote_compose_passes(
            &mut json,
            &plans,
            &mut ctx,
            &mut emitted_passes,
            &mut total_cmds,
        )?;
        if cpu_emote && !plans.is_empty() {
            emotes.prepare(&plans, &frame.sprites);
        }
        if emitted_passes > 0 {
            json.push(',');
        }
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::Main,
            Some([0.0, 0.0, 0.0, 1.0]),
            &frame.sprites,
            &mut ctx,
            &mut total_cmds,
        )?;
    }
    json.push_str("],\"schema_version\":1}");

    let finish = |framebuffer_rgba, cpu_frame_omits_emote| {
        let referenced_images = ctx.textures.into_lease()?;
        if let Some(state) = owned_effects {
            *state = effects;
        }
        Ok(TranslatedRenderOutput {
            logical_width,
            logical_height,
            ir_json: json.into_bytes(),
            command_count: total_cmds,
            framebuffer_rgba,
            cpu_frame_omits_emote,
            referenced_images,
        })
    };

    if matches!(cpu_policy, CpuRenderPolicy::Deferred) {
        let omitted = if let Some(wipe) = &frame.wipe {
            wipe_omits_emote(wipe)
        } else {
            frame
                .sprites
                .iter()
                .any(|item| item.sprite.visible && item.sprite.emote_render.is_some())
        };
        return finish(CpuPreparation::Deferred, omitted);
    }

    // Composite RGBA8 framebuffer from decoded upstream textures.
    let mut fb = opaque_black_framebuffer(logical_width, logical_height);

    let cpu_frame_omits_emote = if let Some(wipe) = &frame.wipe {
        let lw = logical_width;
        let lh = logical_height;
        FrozenCpuWipe::capture(wipe, images).composite(&mut fb, lw, lh);
        wipe_omits_emote(wipe)
    } else {
        let lw = logical_width;
        let lh = logical_height;
        composite_sprite_slice(
            &mut fb,
            lw,
            lh,
            &frame.sprites,
            images,
            255,
            Some(&mut emotes),
        )
    };

    finish(CpuPreparation::Eager(fb), cpu_frame_omits_emote)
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
    use crate::render_texture::{RECENT_IMAGE_HASHES, hash_sprite};

    #[test]
    fn native_sprite_affine_metadata_is_present_only_when_relevant() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let handle = images.solid_rgba((51, 85, 153, 255));
        let default = Sprite {
            visible: true,
            image_id: Some(handle),
            ..Sprite::default()
        };
        let frame =
            |sprite: Sprite| RenderFrame::ordinary(vec![RenderSprite::new(None, None, sprite)]);
        let ordinary =
            translate_siglus_render_frame(&frame(default.clone()), &images, 64, 48, 1).unwrap();
        let text = std::str::from_utf8(&ordinary.ir_json).unwrap();
        assert!(
            !text.contains("\"object_anchor\"")
                && !text.contains("\"pivot\"")
                && !text.contains("\"texture_center\"")
        );
        let mut changed = default;
        changed.object_anchor = true;
        changed.pivot_x = 3.;
        changed.pivot_y = -2.;
        changed.texture_center_x = 8.;
        changed.texture_center_y = 5.;
        changed.scale_x = -1.;
        changed.rotate = 0.5;
        let out = translate_siglus_render_frame(&frame(changed), &images, 64, 48, 1).unwrap();
        let text = std::str::from_utf8(&out.ir_json).unwrap();
        assert!(text.contains(r#""object_anchor":true"#));
        assert!(text.contains(r#""pivot":[3.0,-2.0,0.0]"#));
        assert!(text.contains(r#""texture_center":[8.0,5.0]"#));
        assert!(text.contains(r#""scale_x":-1.0"#));
        assert!(text.contains(r#""rotate":0.5"#));
        // Only IR metadata changes. Legacy CPU composition remains intact.
        assert_eq!(out.framebuffer_rgba, ordinary.framebuffer_rgba);
    }

    #[test]
    fn native_sprite_effective_alpha_blend_only_for_ordinary_2d() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let handle = images.solid_rgba((51, 85, 153, 255));
        let raw = Sprite {
            visible: true,
            image_id: Some(handle.clone()),
            alpha_blend: false,
            ..Sprite::default()
        };
        let test = |sprite: Sprite, expected: bool| {
            let frame = RenderFrame::ordinary(vec![RenderSprite::new(None, None, sprite)]);
            let out = translate_siglus_render_frame(&frame, &images, 4, 4, 1).unwrap();
            let ir = std::str::from_utf8(&out.ir_json).unwrap();
            assert!(
                ir.contains(if expected {
                    r#""alpha_blend":true"#
                } else {
                    r#""alpha_blend":false"#
                }),
                "{ir}"
            );
        };
        test(raw.clone(), false);
        test(
            Sprite {
                alpha_blend: true,
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                alpha: 85,
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                tr: 85,
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                mask_image_id: Some(handle.clone()),
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                tonecurve_image_id: Some(handle.clone()),
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                wipe_src_image_id: Some(handle),
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                wipe_fx_mode: 1,
                ..raw.clone()
            },
            true,
        );
        test(
            Sprite {
                blend: SpriteBlend::Overlay,
                alpha: 85,
                ..raw.clone()
            },
            false,
        );
        test(
            Sprite {
                mesh_kind: 1,
                alpha: 85,
                ..raw
            },
            false,
        );
    }

    #[test]
    fn wipe_progress_preserves_exact_native_f32() {
        let images = ImageManager::new(std::env::temp_dir());
        for progress in [0.0_f32, 1.0 / 6.0, 1.0 / 3.0, 0.5, 5.0 / 6.0, 1.0] {
            let frame = RenderFrame {
                sprites: Vec::new(),
                wipe: Some(WipeRenderPlan {
                    under: vec![],
                    current: vec![],
                    next: vec![],
                    over: vec![],
                    wipe_type: 231,
                    option: vec![8, 0],
                    progress,
                    mask_image_id: None,
                    random_seed: 0,
                }),
            };
            let out = translate_siglus_render_frame(&frame, &images, 64, 48, 1).unwrap();
            let json = std::str::from_utf8(&out.ir_json).unwrap();
            let value: f32 = json
                .split_once("\"progress\":")
                .unwrap()
                .1
                .split_once(',')
                .unwrap()
                .0
                .parse()
                .unwrap();
            assert_eq!(value.to_bits(), progress.to_bits());
        }
    }

    #[test]
    fn native_wipe_constants_freeze_and_do_not_share_owner_state() {
        fn option3(frame: &TranslatedRenderOutput) -> Vec<f32> {
            std::str::from_utf8(&frame.ir_json)
                .unwrap()
                .split_once("\"effect_option3\":[")
                .unwrap()
                .1
                .split_once(']')
                .unwrap()
                .0
                .split(',')
                .map(|s| s.parse().unwrap())
                .collect()
        }
        let images = ImageManager::new(std::env::temp_dir());
        let mut frame = RenderFrame {
            sprites: Vec::new(),
            wipe: Some(WipeRenderPlan {
                under: vec![],
                current: vec![],
                next: vec![],
                over: vec![],
                wipe_type: 242,
                option: vec![0, 0, 10, 0, 12],
                progress: 0.25,
                mask_image_id: None,
                random_seed: 123456,
            }),
        };
        let mut first_owner = RenderFrameCache::default();
        let mut second_owner = RenderFrameCache::default();
        let first = first_owner.translate(&frame, &images, 64, 48, 1).unwrap();
        let initial = [41.0 / 64.0, 35.0 / 48.0, 3.0 / 64.0, 191.0 / 255.0];
        assert_eq!(option3(&first), initial);
        frame.wipe.as_mut().unwrap().progress = f32::NAN;
        assert!(first_owner.translate(&frame, &images, 64, 48, 2).is_err());
        frame.wipe.as_mut().unwrap().progress = 0.25;
        first_owner.clear_texture_history();
        let later = first_owner.translate(&frame, &images, 64, 48, 2).unwrap();
        assert_ne!(option3(&later)[..2], initial[..2]);
        let first_again = second_owner.translate(&frame, &images, 64, 48, 1).unwrap();
        assert_eq!(option3(&first_again), initial);
        assert_eq!(option3(&first), initial);
        assert_eq!(
            option3(&later),
            option3(&second_owner.translate(&frame, &images, 64, 48, 2).unwrap())
        );
    }

    #[test]
    fn authored_basic_wipe_partitions_match_independent_pixel_math() {
        for (width, height) in [(64, 48), (65, 49), (1025, 517)] {
            let dir = std::env::temp_dir()
                .join(format!("urgal-basic-wipe-{}-{width}", std::process::id()));
            struct Remove(std::path::PathBuf);
            impl Drop for Remove {
                fn drop(&mut self) {
                    let _ = std::fs::remove_dir_all(&self.0);
                }
            }
            let _remove = Remove(dir.clone());
            let (images, frames) =
                crate::fixture::basic_wipe_control_frames(&dir, width, height).unwrap();
            assert_eq!(frames.len(), 18);
            assert_eq!(
                frames
                    .iter()
                    .filter(|f| f.wipe.as_ref().unwrap().progress == 0.0)
                    .count(),
                3
            );
            let span = width / 5;
            let a = [
                [198, 0, 0],
                [78, 42, 162],
                [198, 0, 0],
                [0, 0, 0],
                [0, 0, 0],
            ];
            let b = [
                [0, 0, 240],
                [0, 198, 0],
                [120, 78, 0],
                [0, 198, 0],
                [0, 0, 0],
            ];
            let mut memo = RenderFrameCache::default();
            for (i, frame) in frames.iter().enumerate() {
                let wipe = frame.wipe.as_ref().unwrap();
                let out = memo
                    .translate(frame, &images, width, height, i as u64 + 1)
                    .unwrap();
                assert!(!out.cpu_frame_omits_emote);
                let mut expected = Vec::new();
                for y in 0..height {
                    for x in 0..width {
                        let index = ((x / span) as usize).min(4);
                        let mut rgb = a[index];
                        if wipe.wipe_type == 0 {
                            for c in 0..3 {
                                rgb[c] = (a[index][c] as f32 * (1.0 - wipe.progress)
                                    + b[index][c] as f32 * wipe.progress)
                                    .round() as u8;
                            }
                        }
                        if y == height / 2 && x >= 4 * span {
                            rgb = [12, 24, 36];
                        }
                        expected.extend_from_slice(&[rgb[0], rgb[1], rgb[2], 255]);
                    }
                }
                let mismatch = out
                    .framebuffer_rgba
                    .iter()
                    .zip(&expected)
                    .position(|(a, b)| a != b);
                assert_eq!(
                    mismatch,
                    None,
                    "actual authored WIPE{} frame {i} progress{} first atom {:?}",
                    wipe.wipe_type,
                    wipe.progress,
                    mismatch.map(|j| (j, out.framebuffer_rgba[j], expected[j]))
                );
            }
        }
    }

    #[test]
    fn pixel_rect_source_clip_keeps_full_uv_and_fullscreen_crop_unchanged() {
        let black = [0, 0, 0, 255];
        let red = [255, 0, 0, 255];
        let green = [0, 255, 0, 255];
        let blue = [0, 0, 255, 255];
        let yellow = [255, 255, 0, 255];
        let img = RgbaImage {
            width: 4,
            height: 2,
            center_x: 0,
            center_y: 0,
            rgba: [red, green, blue, yellow]
                .repeat(2)
                .into_iter()
                .flatten()
                .collect(),
        };
        let sprite = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            size_mode: SpriteSizeMode::Explicit {
                width: 8,
                height: 2,
            },
            src_clip: Some(ClipRect {
                left: 2,
                top: 0,
                right: 6,
                bottom: 2,
            }),
            ..Sprite::default()
        };
        let mut cpu = black.repeat(16);
        composite_siglus_sprite(&mut cpu, 8, 2, &sprite, &img, 255);
        assert_eq!(
            cpu,
            [black, black, green, green, blue, blue, black, black]
                .repeat(2)
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
        );
        // The old source-pixel crop clamped [2, 6) to texture [2, 4),
        // then stretched blue/yellow across all eight destination pixels.
        // It cannot satisfy the authored logical intersection above.
        let old_stretched = [blue, blue, blue, blue, yellow, yellow, yellow, yellow]
            .repeat(2)
            .into_iter()
            .flatten()
            .collect::<Vec<_>>();
        assert_ne!(cpu, old_stretched);
        // Destination scissor and row-strip storage cannot rebase clipped UVs.
        let scissored = Sprite {
            dst_clip: Some(ClipRect {
                left: 3,
                top: 0,
                right: 5,
                bottom: 2,
            }),
            ..sprite.clone()
        };
        let mut cpu_rows = black.repeat(16);
        for row in 0..2 {
            composite_siglus_sprite_rows(
                &mut cpu_rows[row as usize * 32..(row as usize + 1) * 32],
                8,
                2,
                row..row + 1,
                &scissored,
                &img,
                255,
            );
        }
        assert_eq!(
            cpu_rows,
            [black, black, black, green, blue, black, black, black]
                .repeat(2)
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
        );
        let fullscreen = Sprite {
            fit: SpriteFit::FullScreen,
            src_clip: Some(ClipRect {
                left: 1,
                top: 0,
                right: 3,
                bottom: 2,
            }),
            ..sprite.clone()
        };
        let mut cropped = black.repeat(16);
        composite_siglus_sprite(&mut cropped, 8, 2, &fullscreen, &img, 255);
        assert_eq!(
            cropped,
            [green, green, green, green, blue, blue, blue, blue]
                .repeat(2)
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
        );
        let empty = Sprite {
            src_clip: Some(ClipRect {
                left: -10,
                top: 0,
                right: -1,
                bottom: 2,
            }),
            ..sprite
        };
        let mut empty_frame = black.repeat(16);
        composite_siglus_sprite(&mut empty_frame, 8, 2, &empty, &img, 255);
        assert_eq!(empty_frame, black.repeat(16));
        // Center-relative translation and fractional boundaries are handled
        // before sampling, independent of the texture's own dimensions.
        assert_eq!(pixel_rect_clip_axis(-1, 1, 2.0, 4, 8), Some((2, 6)));
        assert_eq!(pixel_rect_clip_axis(0, 1, 0.0, 2, 3), Some((0, 1)));
        assert_eq!(pixel_rect_clip_axis(-10, -1, 0.0, 4, 4), None);
    }

    #[test]
    fn basic_wipe_row_strips_keep_full_canvas_sampling_and_clip() {
        let (width, height) = (1025u32, 517u32);
        let stride = width as usize * 4;
        let rows_per_strip = BASIC_WIPE_STRIP_BYTES / stride;
        assert_eq!(rows_per_strip, 255);
        let rgba = (0..65 * 19)
            .flat_map(|i| {
                [
                    ((i * 7) % 256) as u8,
                    ((i * 5) % 256) as u8,
                    ((i * 11) % 256) as u8,
                    [0, 255, 128, 255][i % 4],
                ]
            })
            .collect();
        let img = RgbaImage {
            width: 65,
            height: 19,
            center_x: 0,
            center_y: 0,
            rgba,
        };
        let mut images = ImageManager::new(std::env::temp_dir());
        let mask = images.solid_rgba((70, 20, 125, 180));
        let base = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            src_clip: Some(ClipRect {
                left: 1,
                top: 1,
                right: 64,
                bottom: 18,
            }),
            dst_clip: Some(ClipRect {
                left: 3,
                top: 4,
                right: 993,
                bottom: 513,
            }),
            alpha: 177,
            mask_image_id: Some(mask),
            ..Sprite::default()
        };
        // Row splitting must not introduce new mask/clip/opacity behavior;
        // only the already existing ordinary software operation is compared.
        let fast = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            size_mode: SpriteSizeMode::Explicit {
                width: 65,
                height: 19,
            },
            x: -4,
            y: 249,
            dst_clip: Some(ClipRect {
                left: 0,
                top: 250,
                right: 60,
                bottom: 266,
            }),
            ..Sprite::default()
        };
        let scaled = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            size_mode: SpriteSizeMode::Explicit {
                width: 701,
                height: 280,
            },
            x: 11,
            y: 233,
            src_clip: Some(ClipRect {
                left: 2,
                top: 3,
                right: 61,
                bottom: 17,
            }),
            blend: SpriteBlend::Add,
            scale_x: 1.0,
            scale_y: 1.1,
            ..Sprite::default()
        };
        let sprites = [base, fast, scaled];
        let mut whole = [9, 12, 15, 255].repeat(width as usize * height as usize);
        for s in &sprites {
            composite_siglus_sprite(&mut whole, width, height, s, &img, 255);
        }
        let mut rows = [9, 12, 15, 255].repeat(width as usize * height as usize);
        for first in (0..height as usize).step_by(rows_per_strip) {
            let end = (first + rows_per_strip).min(height as usize);
            for s in &sprites {
                composite_siglus_sprite_rows(
                    &mut rows[first * stride..end * stride],
                    width,
                    height,
                    first as u32..end as u32,
                    s,
                    &img,
                    255,
                );
            }
        }
        assert_eq!(
            rows, whole,
            "both actual strip crossings, nearest/scaled source, clip, mask metadata, and overlap"
        );
    }

    #[test]
    fn basic_wipe_endpoints_and_unrelated_legacy_effect_stay_separate() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let under = images.solid_rgba((0, 0, 240, 255));
        let old = images.solid_rgba((198, 0, 0, 255));
        let current = images.solid_rgba((0, 198, 0, 255));
        let over = images.solid_rgba((12, 24, 36, 255));
        let make = |handle, x, y| {
            RenderSprite::new(
                None,
                None,
                Sprite {
                    visible: true,
                    fit: SpriteFit::PixelRect,
                    size_mode: SpriteSizeMode::Explicit {
                        width: 1,
                        height: 1,
                    },
                    x,
                    y,
                    image_id: Some(handle),
                    ..Sprite::default()
                },
            )
        };
        let mut wipe = WipeRenderPlan {
            under: vec![make(under, 2, 0)],
            next: vec![make(old, 0, 0)],
            current: vec![make(current.clone(), 1, 0)],
            over: vec![make(over, 2, 1)],
            wipe_type: 0,
            progress: 0.,
            option: vec![],
            mask_image_id: None,
            random_seed: 0,
        };
        for (kind, progress, first, second) in [
            (0, 0., [198, 0, 0, 255], [0, 0, 0, 255]),
            (0, 1., [0, 0, 0, 255], [0, 198, 0, 255]),
            (1, 0.25, [0, 0, 0, 255], [0, 198, 0, 255]),
            (2, 0.75, [198, 0, 0, 255], [0, 0, 0, 255]),
        ] {
            wipe.wipe_type = kind;
            wipe.progress = progress;
            let frame = RenderFrame {
                sprites: vec![],
                wipe: Some(wipe.clone()),
            };
            let out = translate_siglus_render_frame(&frame, &images, 3, 2, 1).unwrap();
            let delayed = RenderFrameCache::default()
                .translate_for_host(frame, &images, 3, 2, 1, true)
                .unwrap();
            assert!(delayed.framebuffer_rgba.materialized().is_none());
            assert_eq!(delayed.ir_json, out.ir_json);
            assert_eq!(
                delayed.framebuffer_rgba.pixels().as_slice(),
                out.framebuffer_rgba
            );
            let px = out.framebuffer_rgba.as_chunks::<4>().0;
            assert_eq!(
                px,
                &[
                    first,
                    second,
                    [0, 0, 0, 255],
                    [0, 0, 0, 255],
                    [0, 0, 0, 255],
                    [12, 24, 36, 255]
                ]
            );
        }
        // Manually constructed raw fallback controls remain distinct from
        // actual native-promoted basic plans. All other kinds retain the old
        // approximation byte for byte, not a new parity claim.
        wipe.wipe_type = 220;
        wipe.progress = 0.25;
        let mut legacy = [0, 0, 0, 255].repeat(6);
        for (layer, alpha) in [
            (&wipe.under, 255),
            (&wipe.next, 191),
            (&wipe.current, 64),
            (&wipe.over, 255),
        ] {
            composite_sprite_slice(&mut legacy, 3, 2, layer, &images, alpha, None);
        }
        let frame = RenderFrame {
            sprites: vec![],
            wipe: Some(wipe),
        };
        let out = translate_siglus_render_frame(&frame, &images, 3, 2, 1).unwrap();
        assert_eq!(out.framebuffer_rgba, legacy);
        let mut cache = RenderFrameCache::default();
        let delayed = cache
            .translate_for_host(frame.clone(), &images, 3, 2, 1, true)
            .unwrap();
        assert!(delayed.framebuffer_rgba.materialized().is_none());
        assert_eq!(delayed.ir_json, out.ir_json);
        images
            .replace_image(
                &current,
                RgbaImage {
                    width: 1,
                    height: 1,
                    center_x: 0,
                    center_y: 0,
                    rgba: vec![140, 21, 201, 255],
                },
            )
            .unwrap();
        let next_expected = translate_siglus_render_frame(&frame, &images, 3, 2, 2).unwrap();
        let next_delayed = cache
            .translate_for_host(frame, &images, 3, 2, 2, true)
            .unwrap();
        assert!(next_delayed.framebuffer_rgba.materialized().is_none());
        assert_ne!(next_expected.framebuffer_rgba, legacy);
        drop(images);
        assert_eq!(delayed.framebuffer_rgba.pixels().as_slice(), legacy);
        assert_eq!(
            next_delayed.framebuffer_rgba.pixels().as_slice(),
            next_expected.framebuffer_rgba
        );
        assert!(Arc::ptr_eq(
            delayed.framebuffer_rgba.pixels(),
            delayed.framebuffer_rgba.pixels()
        ));
    }

    #[test]
    fn wipe_partitions_only_clear_transparent_with_a_stationary_under() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let mut frame = RenderFrame {
            sprites: vec![],
            wipe: Some(WipeRenderPlan {
                under: vec![],
                current: vec![],
                next: vec![],
                over: vec![],
                wipe_type: 0,
                progress: 0.5,
                option: vec![],
                mask_image_id: None,
                random_seed: 0,
            }),
        };
        let out = translate_siglus_render_frame(&frame, &images, 4, 4, 1).unwrap();
        let ir = std::str::from_utf8(&out.ir_json).unwrap();
        for name in ["wipe_under", "wipe_current", "wipe_next"] {
            assert!(
                ir.contains(&format!(
                    r#"{{"clear_color":[0.0,0.0,0.0,1.0],"commands":[],"name":"{name}""#
                )),
                "{ir}"
            );
        }

        frame.wipe.as_mut().unwrap().under.push(RenderSprite::new(
            None,
            None,
            Sprite {
                visible: true,
                fit: SpriteFit::FullScreen,
                image_id: Some(images.solid_rgba((255, 255, 255, 255))),
                ..Sprite::default()
            },
        ));
        let out = translate_siglus_render_frame(&frame, &images, 4, 4, 2).unwrap();
        let ir = std::str::from_utf8(&out.ir_json).unwrap();
        let under = ir.split_once(r#""name":"wipe_under""#).unwrap().0;
        assert!(under.contains(r#""passes":[{"clear_color":[0.0,0.0,0.0,1.0],"commands":[{"#));
        for name in ["wipe_current", "wipe_next"] {
            assert!(
                ir.contains(&format!(
                    r#"{{"clear_color":[0.0,0.0,0.0,0.0],"commands":[],"name":"{name}""#
                )),
                "{ir}"
            );
        }
    }

    #[test]
    fn unscaled_normal_sprite_preserves_clips_and_alpha() {
        let mut rgba = vec![99; 4 * 3 * 4];
        rgba[24..32].copy_from_slice(&[230, 10, 41, 255, 91, 85, 17, 0]);
        rgba[40..48].copy_from_slice(&[210, 12, 78, 128, 16, 25, 180, 64]);
        let img = RgbaImage {
            width: 4,
            height: 3,
            center_x: 0,
            center_y: 0,
            rgba,
        };
        let sprite = Sprite {
            visible: true,
            fit: SpriteFit::PixelRect,
            // An unscaled object retains its full native logical extent;
            // source clipping intersects that rectangle instead of resizing.
            size_mode: SpriteSizeMode::Explicit {
                width: 4,
                height: 3,
            },
            x: -2,
            y: 1,
            src_clip: Some(ClipRect {
                left: 1,
                top: 0,
                right: 4,
                bottom: 3,
            }),
            dst_clip: Some(ClipRect {
                left: 0,
                top: 2,
                right: 2,
                bottom: 4,
            }),
            ..Sprite::default()
        };
        let base = [30, 60, 90, 147];
        let mut canvas = base.repeat(4 * 4);
        composite_siglus_sprite(&mut canvas, 4, 4, &sprite, &img, 255);
        let mut expected = [base; 4 * 4];
        expected[8] = [230, 10, 41, 255];
        expected[12] = [120, 35, 83, 255];
        expected[13] = [26, 51, 112, 211];
        assert_eq!(canvas.as_chunks::<4>().0, expected);
    }

    #[test]
    fn wide_unscaled_rows_preserve_clipped_opaque_mixed_and_invalid_pixels() {
        const IW: usize = 97;
        const IH: usize = 6;
        const W: usize = 95;
        const H: usize = 7;
        let mut image = RgbaImage {
            width: IW as u32,
            height: IH as u32,
            center_x: 0,
            center_y: 0,
            rgba: (0..IW * IH)
                .flat_map(|i| {
                    let (x, y) = (i % IW, i / IW);
                    let a = match (x, y) {
                        (13, 3) => 128, // mixed in the first clipped block
                        (75, 4) => 64,  // mixed only after a long opaque prefix
                        (87, 4) | (_, 5) => 0,
                        _ => 255,
                    };
                    [x as u8, (x * 3 + y) as u8, (x + y * 5) as u8, a]
                })
                .collect(),
        };
        let sprite = Sprite {
            visible: true,
            // Keep the full unscaled source and intersect at the same
            // destination/texels as the byte-exact span controls below.
            x: -8,
            y: 1,
            size_mode: SpriteSizeMode::Explicit {
                width: 97,
                height: 6,
            },
            src_clip: Some(ClipRect {
                left: 3,
                top: 1,
                right: 92,
                bottom: 6,
            }),
            dst_clip: Some(ClipRect {
                left: 3,
                top: 3,
                right: 80,
                bottom: 7,
            }),
            ..Sprite::default()
        };
        let base = [21, 32, 60, 188];
        let mut output = base.repeat(W * H);
        let mut expected = output.clone();
        for y in 3..7 {
            for x in 3..80 {
                let i = ((y - 1) * IW + x + 8) * 4;
                let p = (y * W + x) * 4;
                let rgba = image.rgba[i..i + 4].try_into().unwrap();
                expected[p..p + 4].copy_from_slice(&blend_rgba8(base, rgba, SpriteBlend::Normal));
            }
        }
        composite_siglus_sprite(&mut output, W as u32, H as u32, &sprite, &image, 255);
        assert_eq!(output, expected);
        // The existing malformed-input guard must stay before any span copy.
        image.rgba.pop();
        composite_siglus_sprite(&mut output, W as u32, H as u32, &sprite, &image, 255);
        assert_eq!(output, expected);
    }

    fn memo_test_image(red: u8, center_x: i32) -> RgbaImage {
        RgbaImage {
            width: 32,
            height: 16,
            center_x,
            center_y: 0,
            rgba: [red, 17, 129, 255].repeat(512),
        }
    }

    #[test]
    fn memo_tracks_image_replacements_without_changing_texture_leases() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let image = images.insert_image(memo_test_image(30, 0));
        let frame = RenderFrame {
            sprites: Vec::new(),
            wipe: Some(WipeRenderPlan {
                under: vec![RenderSprite::new(
                    None,
                    None,
                    Sprite {
                        visible: true,
                        image_id: Some(image.clone()),
                        mask_image_id: Some(image.clone()),
                        ..Sprite::default()
                    },
                )],
                current: Vec::new(),
                next: Vec::new(),
                over: Vec::new(),
                wipe_type: 900,
                option: Vec::new(),
                progress: 0.5,
                mask_image_id: Some(image.clone()),
                random_seed: 4,
            }),
        };
        let mut memo = RenderFrameCache::default();
        let held = memo.translate(&frame, &images, 8, 4, 1).unwrap();
        let baseline = translate_siglus_render_frame(&frame, &images, 8, 4, 1).unwrap();
        assert_eq!(held.ir_json, baseline.ir_json);
        assert_eq!(held.framebuffer_rgba, baseline.framebuffer_rgba);
        assert_eq!(held.referenced_images.len(), 1);
        assert_eq!(memo.image_hashes.len(), 1); // same allocation as sprite and both masks
        assert!(
            held.referenced_images[0]
                .1
                .same_allocation(&baseline.referenced_images[0].1)
        );
        drop(baseline);

        let old_owner = held.referenced_images[0].1.weak_owner();
        let old_ir = String::from_utf8_lossy(&held.ir_json);
        let old_key = image.key();
        images
            .replace_image(&image, memo_test_image(195, 6))
            .unwrap();
        let actual = memo.translate(&frame, &images, 8, 4, 2).unwrap();
        let baseline = translate_siglus_render_frame(&frame, &images, 8, 4, 2).unwrap();
        let current = images.get(&image).unwrap();
        let now_ir = String::from_utf8_lossy(&actual.ir_json);
        let new_hash = hash_rgba_image(current.width, current.height, &current.rgba);
        assert!(now_ir.contains(&format!(r#""image_hash":"{new_hash:016x}""#)));
        assert_eq!(
            now_ir
                .matches(&format!(r#""mask":"img_{new_hash:016x}""#))
                .count(),
            2
        );
        assert!(now_ir.contains(r#""mask_center_x":6"#));
        assert!(old_ir.contains(r#""mask_center_x":0"#));
        assert_eq!(held.referenced_images[0].1.rgba()[0], 30);
        assert_eq!(actual.referenced_images[0].1.rgba()[0], 195);
        assert_eq!(actual.referenced_images[0].0, held.referenced_images[0].0);
        assert_eq!(image.key(), old_key);
        assert_eq!(actual.ir_json, baseline.ir_json);
        assert_eq!(actual.framebuffer_rgba, baseline.framebuffer_rgba);
        assert!(std::ptr::eq(
            actual.referenced_images[0].1.rgba().as_ptr(),
            current.rgba.as_ptr()
        ));
        assert!(
            !actual.referenced_images[0]
                .1
                .same_allocation(&held.referenced_images[0].1)
        );
        assert_eq!(memo.image_hashes.len(), 2);
        drop(held);
        assert!(old_owner.upgrade().is_none()); // memo must never extend pixel lifetime

        let mut other = ImageManager::new(std::env::temp_dir());
        let foreign = other.insert_image(memo_test_image(104, 0));
        assert_eq!(foreign.key(), old_key);
        let foreign = other.get(&foreign).unwrap();
        assert_eq!(
            hash_sprite(&mut memo.image_hashes, &foreign),
            hash_rgba_image(foreign.width, foreign.height, &foreign.rgba)
        );
        assert_ne!(hash_sprite(&mut memo.image_hashes, &foreign), new_hash);
    }

    #[test]
    fn generated_wipe_mask_lease_reuses_progress_and_releases_inactive_pixels() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let mut frame = RenderFrame {
            sprites: Vec::new(),
            wipe: Some(WipeRenderPlan {
                under: Vec::new(),
                current: Vec::new(),
                next: Vec::new(),
                over: Vec::new(),
                wipe_type: 40,
                option: vec![0, 5, 7],
                progress: 0.1,
                mask_image_id: None,
                random_seed: 12345,
            }),
        };
        let mut cache = RenderFrameCache::default();
        // Reject before either generated grayscale/RGBA or framebuffer allocation.
        for (w, h) in [(0, 48), (MAX_VIEWPORT_DIM + 1, 48), (64, u32::MAX)] {
            assert!(cache.translate(&frame, &images, w, h, 0).is_err());
        }
        let first = cache.translate(&frame, &images, 64, 48, 1).unwrap();
        assert_eq!(first.referenced_images.len(), 1);
        let (id, mask) = &first.referenced_images[0];
        let weak_first = mask.weak_owner();
        let first_key = mask.key();
        assert_eq!((*id, mask.width, mask.height), (u32::MAX, 64, 48));
        assert!(
            std::str::from_utf8(&first.ir_json)
                .unwrap()
                .contains(&format!(r#""mask":"{first_key}""#))
        );
        frame.wipe.as_mut().unwrap().progress = 0.7;
        let next = cache.translate(&frame, &images, 64, 48, 2).unwrap();
        assert!(mask.same_allocation(&next.referenced_images[0].1));
        assert_eq!(next.referenced_images[0].1.key(), first_key);
        // Another ordinary sprite with the same pixels binds the same physical
        // content key and never gets shadowed by a lease-local material id.
        let image = images.insert_image(RgbaImage {
            width: mask.width,
            height: mask.height,
            center_x: 3,
            center_y: 4,
            rgba: mask.rgba().to_vec(),
        });
        frame.wipe.as_mut().unwrap().under.push(RenderSprite::new(
            None,
            None,
            Sprite {
                visible: true,
                image_id: Some(image.clone()),
                ..Sprite::default()
            },
        ));
        let dedup = cache.translate(&frame, &images, 64, 48, 3).unwrap();
        assert_eq!(dedup.referenced_images.len(), 1);
        assert_eq!(dedup.referenced_images[0].0, image.key().0 + 1);
        assert_eq!(dedup.referenced_images[0].1.key(), first_key);
        frame.wipe.as_mut().unwrap().under.clear();
        drop(dedup);
        // New seed must regenerate, not just recycle the same kind/options.
        frame.wipe.as_mut().unwrap().random_seed = 54321;
        let reseeded = cache.translate(&frame, &images, 64, 48, 4).unwrap();
        assert_ne!(reseeded.referenced_images[0].1.key(), first_key);
        assert!(weak_first.upgrade().is_some()); // old frames own their pixels
        drop(first);
        drop(next);
        assert!(weak_first.upgrade().is_none()); // neither cache nor hash memo pins old pixels
        let weak_reseeded = reseeded.referenced_images[0].1.weak_owner();
        let resized = cache.translate(&frame, &images, 65, 49, 5).unwrap();
        assert_eq!(
            (
                resized.referenced_images[0].1.width,
                resized.referenced_images[0].1.height
            ),
            (65, 49)
        );
        assert!(
            !resized.referenced_images[0]
                .1
                .same_allocation(&reseeded.referenced_images[0].1)
        );
        drop(reseeded);
        assert!(weak_reseeded.upgrade().is_none());
        let weak_resized = resized.referenced_images[0].1.weak_owner();
        // External masks take precedence and retire the inactive generated cache.
        frame.wipe.as_mut().unwrap().wipe_type = 900;
        frame.wipe.as_mut().unwrap().mask_image_id = Some(image.clone());
        let external = cache.translate(&frame, &images, 65, 49, 6).unwrap();
        assert_eq!(external.referenced_images.len(), 1);
        assert_eq!(external.referenced_images[0].0, image.key().0 + 1);
        assert_eq!(external.referenced_images[0].1.key(), first_key);
        drop(resized);
        assert!(weak_resized.upgrade().is_none());
        let wipe = frame.wipe.as_mut().unwrap();
        wipe.wipe_type = 40;
        wipe.mask_image_id = None;
        let held = cache.translate(&frame, &images, 64, 48, 7).unwrap();
        let weak_held = held.referenced_images[0].1.weak_owner();
        frame.wipe = None;
        let ordinary = cache.translate(&frame, &images, 64, 48, 8).unwrap();
        assert!(ordinary.referenced_images.is_empty());
        drop(held);
        assert!(weak_held.upgrade().is_none());
    }

    #[test]
    fn memo_weak_lru_is_bounded_and_does_not_follow_copy_on_write() {
        let mut memo = ImageHashMemo::default();
        let mut image = Arc::new(memo_test_image(201, 1));
        let old_hash = hash_sprite(&mut memo, &image);
        let witness = Arc::downgrade(&image);
        assert_eq!(Arc::strong_count(&image), 1);
        Arc::make_mut(&mut image).rgba[0] = 19;
        assert!(witness.upgrade().is_none());
        let live_hash = hash_sprite(&mut memo, &image);
        assert_ne!(live_hash, old_hash);

        for i in 0..=RECENT_IMAGE_HASHES * 2 {
            let next = Arc::new(memo_test_image((i % 251) as u8, 0));
            assert_eq!(
                hash_sprite(&mut memo, &next),
                hash_rgba_image(next.width, next.height, &next.rgba)
            );
            assert_eq!(Arc::strong_count(&next), 1);
            assert_eq!(hash_sprite(&mut memo, &image), live_hash);
            assert!(memo.len() <= RECENT_IMAGE_HASHES);
        }
        assert_eq!(memo.len(), RECENT_IMAGE_HASHES);
        let tiny = Arc::new(RgbaImage {
            width: 1,
            height: 1,
            center_x: 0,
            center_y: 0,
            rgba: vec![0, 1, 2, 255],
        });
        assert_eq!(
            hash_sprite(&mut memo, &tiny),
            hash_rgba_image(1, 1, &tiny.rgba)
        );
        assert_eq!(Arc::weak_count(&tiny), 0);
        assert!(!memo.contains_allocation(&witness)); // evicted
        let live_owner = Arc::downgrade(&image);
        drop(image);
        assert!(live_owner.upgrade().is_none());
    }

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

#[cfg(test)]
mod emote_material_lease_tests {
    use super::*;
    use std::collections::HashSet;

    fn frame(packet: Arc<EmoteRenderPacket>) -> RenderFrame {
        RenderFrame {
            sprites: vec![RenderSprite::new(
                None,
                None,
                Sprite {
                    visible: true,
                    emote_render: Some(packet),
                    ..Sprite::default()
                },
            )],
            wipe: None,
        }
    }

    #[test]
    fn deferred_ordinary_snapshot_survives_image_replace_and_manager_drop() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let mut foreign = ImageManager::new(std::env::temp_dir());
        let image = |red| RgbaImage {
            width: 2,
            height: 2,
            center_x: 0,
            center_y: 0,
            rgba: [
                red, 17, 129, 255, red, 80, 60, 128, red, 90, 40, 255, red, 0, 0, 0,
            ]
            .to_vec(),
        };
        let handle = images.insert_image(image(200));
        let foreign_handle = foreign.insert_image(image(99));
        let (packet, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let packet_owner = Arc::downgrade(&packet);
        let mut source = frame(packet);
        source.sprites[0].sprite.image_id = Some(handle.clone());
        source.sprites[0].sprite.fit = SpriteFit::FullScreen;
        source.sprites.push(RenderSprite::new(
            None,
            None,
            Sprite {
                image_id: Some(handle.clone()),
                visible: true,
                x: 2,
                y: 1,
                alpha: 111,
                blend: SpriteBlend::Add,
                dst_clip: Some(ClipRect {
                    left: 3,
                    top: 2,
                    right: 8,
                    bottom: 7,
                }),
                scale_x: 2.0,
                scale_y: 3.0,
                ..Sprite::default()
            },
        ));
        source.sprites.push(RenderSprite::new(
            None,
            None,
            Sprite {
                image_id: Some(foreign_handle),
                visible: true,
                ..Sprite::default()
            },
        ));
        source.sprites.push(RenderSprite::new(
            None,
            None,
            Sprite {
                image_id: Some(handle.clone()),
                visible: false,
                ..Sprite::default()
            },
        ));
        let mut memo = RenderFrameCache::default();
        let legacy = |images: &ImageManager| {
            translate_siglus_render_frame_with_memo(
                &source,
                images,
                11,
                9,
                1,
                None,
                CpuRenderPolicy::Eager { emote: false },
            )
            .unwrap()
            .map_framebuffer(CpuPreparation::into_eager)
        };
        let expected_old = legacy(&images);
        let old = memo
            .translate_for_host(source.clone(), &images, 11, 9, 1, true)
            .unwrap();
        assert!(old.cpu_frame_omits_emote && expected_old.cpu_frame_omits_emote);
        assert_eq!(old.ir_json, expected_old.ir_json);
        assert!(old.framebuffer_rgba.materialized().is_none());
        images.replace_image(&handle, image(25)).unwrap();
        let expected_new = legacy(&images);
        let new = memo
            .translate_for_host(source.clone(), &images, 11, 9, 1, true)
            .unwrap();
        assert!(new.framebuffer_rgba.materialized().is_none());
        assert_eq!(new.ir_json, expected_new.ir_json);
        assert_ne!(expected_old.framebuffer_rgba, expected_new.framebuffer_rgba);
        drop(source);
        drop(images);
        drop(foreign);
        assert!(
            packet_owner.upgrade().is_none(),
            "CPU fallback must not retain an entire obsolete E-mote packet"
        );
        assert_eq!(
            old.framebuffer_rgba.pixels().as_slice(),
            expected_old.framebuffer_rgba
        );
        assert_eq!(
            new.framebuffer_rgba.pixels().as_slice(),
            expected_new.framebuffer_rgba
        );
        assert!(Arc::ptr_eq(
            old.framebuffer_rgba.pixels(),
            old.framebuffer_rgba.pixels()
        ));
        assert_eq!(
            old.framebuffer_rgba.materialized().unwrap().len(),
            11 * 9 * 4
        );
        assert_eq!(
            new.framebuffer_rgba.materialized().unwrap().len(),
            11 * 9 * 4
        );
    }

    #[test]
    fn emote_shared_planner_preserves_raw_blend_and_packed_vertex_order() {
        let images = ImageManager::new(std::env::temp_dir());
        let (packet, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        // Include all base equations, MODULATE2X and an opaque native word
        // whose integer bits cannot survive the packed f32 shader attribute.
        for (code, expected) in [
            (0, 0),
            (1, 1),
            (2, 2),
            (3, 3),
            (4, 4),
            (5, 5),
            (0x10, 0),
            (0x15, 5),
            (0x01000011, 1),
            (u32::MAX, 0),
        ] {
            let mut p = packet.as_ref().clone();
            Arc::make_mut(&mut p.scene).sprites[0].blend_mode = code;
            let draws = plan_emote_draws(&p);
            let draw = &draws[0];
            assert_eq!(draw.blend_mode, code);
            assert_eq!(draw.blend_index, expected);
            let v = &draw.vertices[0];
            let packed = v.as_shader_floats();
            assert_eq!(&packed[0..2], &v.clip_position);
            assert_eq!(&packed[2..4], &v.model_position);
            assert_eq!(&packed[4..6], &v.texcoord);
            assert_eq!(&packed[6..10], &v.color);
            assert_eq!(packed[10].to_bits(), (code as f32).to_bits());
            assert_eq!(&packed[11..15], &v.clip_rect);
            assert_eq!(&packed[15..18], &v.wipe);
            let out =
                translate_siglus_render_frame(&frame(Arc::new(p)), &images, 64, 48, 1).unwrap();
            let ir = std::str::from_utf8(&out.ir_json).unwrap();
            assert!(ir.contains(&format!(r#""blend_code":{code},"blend_index":{expected}"#)));
            assert!(ir.contains(&format!(r#""blend_index":{expected},"blend_mode":{code}"#)));
        }
        assert_ne!(0x01000011u32 as f32 as u32, 0x01000011);
    }

    #[test]
    fn hidden_packet_still_prepares_its_target_without_drawing_the_object() {
        let images = ImageManager::new(std::env::temp_dir());
        let (packet, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let mut hidden = frame(packet.clone());
        hidden.sprites[0].sprite.visible = false;
        let out = translate_siglus_render_frame(&hidden, &images, 64, 48, 0).unwrap();
        let ir = std::str::from_utf8(&out.ir_json).unwrap();
        assert!(ir.contains(&format!(
            r#""render_target":"rt_emote_{}""#,
            packet.render_id
        )));
        assert!(ir.contains(&format!(r#""target_version":"{}""#, packet.version)));
        assert!(
            !ir.contains(r#""kind":"sprite_2d""#),
            "hidden object must not draw to the main scene"
        );
        assert!(
            !out.referenced_images.is_empty(),
            "a live packet can update its hidden target"
        );
        assert!(!out.cpu_frame_omits_emote, "hidden packet is not a draw");
    }

    #[test]
    fn visible_emote_in_any_wipe_layer_is_not_cpu_visual_evidence() {
        let mut images = ImageManager::new(std::env::temp_dir());
        let (packet, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let mut src = frame(packet);
        src.sprites[0].sprite.image_id = Some(images.solid_rgba((255, 0, 0, 255)));
        for kind in 0..=2 {
            for position in 0..4 {
                let mut layers = std::array::from_fn::<_, 4, _>(|_| Vec::new());
                layers[position] = src.sprites.clone();
                let [under, current, next, over] = layers;
                let wipe = RenderFrame {
                    sprites: Vec::new(),
                    wipe: Some(WipeRenderPlan {
                        under,
                        current,
                        next,
                        over,
                        wipe_type: kind,
                        option: Vec::new(),
                        progress: 0.5,
                        mask_image_id: None,
                        random_seed: 0,
                    }),
                };
                let out = translate_siglus_render_frame(&wipe, &images, 64, 48, 0).unwrap();
                assert!(
                    out.cpu_frame_omits_emote,
                    "ordinary image is not E-mote evidence"
                );
                let delayed = RenderFrameCache::default()
                    .translate_for_host(wipe, &images, 64, 48, 0, true)
                    .unwrap();
                assert!(
                    delayed.cpu_frame_omits_emote
                        && delayed.framebuffer_rgba.materialized().is_none()
                );
                assert_eq!(delayed.ir_json, out.ir_json);
                assert_eq!(
                    delayed.framebuffer_rgba.pixels().as_slice(),
                    out.framebuffer_rgba
                );
            }
        }
        src.sprites[0].sprite.emote_render = None;
        let out = translate_siglus_render_frame(&src, &images, 64, 48, 0).unwrap();
        assert!(!out.cpu_frame_omits_emote);
    }

    #[test]
    fn emote_color_and_stencil_are_leased_once_and_feedback_is_not_a_phantom_source() {
        let images = ImageManager::new(std::env::temp_dir());
        let (a, b) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let mut memo = RenderFrameCache::default();
        for (i, packet) in [a, b].into_iter().enumerate() {
            let out = memo
                .translate(&frame(packet.clone()), &images, 64, 48, i as u64)
                .unwrap();
            let ir = std::str::from_utf8(&out.ir_json).unwrap();
            let ids: &[u32] = if i == 0 { &[0, 1, 2] } else { &[1] };
            let mut expected = HashSet::new();
            for &index in ids {
                let original = &packet.textures[&index];
                let hash = hash_rgba_image(original.width, original.height, &original.rgba);
                let entry = out
                    .referenced_images
                    .iter()
                    .find(|(_, e)| e.hash == hash)
                    .unwrap();
                assert_eq!(
                    entry.1.rgba().as_ptr(),
                    original.rgba.as_ptr(),
                    "material pixels were cloned"
                );
                expected.insert(format!("img_{hash:016x}"));
            }
            let used: HashSet<_> = ir
                .split('"')
                .filter(|key| key.starts_with("img_"))
                .collect();
            assert_eq!(
                used,
                expected.iter().map(String::as_str).collect(),
                "unleased or unused material"
            );
            assert_eq!(
                out.referenced_images.len(),
                ids.len(),
                "duplicate color/stencil registration"
            );
            assert_eq!(ir.contains(r#""is_feedback":true"#), i == 1);
            assert_eq!(ir.contains(r#""phase":2"#), i == 0);
        }
    }

    #[test]
    fn malformed_requested_material_fails_without_exposing_a_partial_lease() {
        let images = ImageManager::new(std::env::temp_dir());
        let (a, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let mut malformed = a.as_ref().clone();
        let mut mats = malformed.textures.as_ref().clone();
        // The material is present and referenced, but its claimed dimensions do not fit.
        mats.get_mut(&2).unwrap().width += 1;
        malformed.textures = Arc::new(mats);
        assert!(
            translate_siglus_render_frame(&frame(Arc::new(malformed)), &images, 64, 48, 1)
                .unwrap_err()
                .contains("RGBA8 length")
        );

        let mut ctx = TranslateCtx {
            images: &images,
            logical_width: 64,
            logical_height: 48,
            frame_index: 1,
            image_hashes: None,
            textures: FrameTextures::default(),
        };
        assert!(
            ctx.emote_binding(&a, EmoteTexture::Resource(u32::MAX))
                .is_err()
        );
        assert_eq!(
            ctx.emote_binding(&a, EmoteTexture::Feedback).unwrap(),
            (None, true)
        );
        assert!(ctx.textures.into_lease().unwrap().is_empty());
    }
}
