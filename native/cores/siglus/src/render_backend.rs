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

use crate::render_texture::FrameTextures;
pub(crate) use crate::render_texture::ImageHashMemo;
pub use crate::render_texture::{FrameTexture, hash_rgba_image};
use eluna::{
    EmoteDrawFrameInfo, EmoteDrawPass, EmoteMeshPatch, EmoteStaticScene, EmoteStaticSprite,
};
use siglus_scene_vm::emote::EmoteRenderPacket;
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
    cpu_frame_omits_emote: bool,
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
        texture: EmoteTexRef,
    ) -> Result<(Option<String>, bool), String> {
        match texture {
            EmoteTexRef::Resource(idx) => {
                let material = packet.textures.get(&idx).ok_or("missing E-mote material")?;
                Ok((
                    Some(
                        self.textures
                            .material(material, self.image_hashes.as_deref_mut())?,
                    ),
                    false,
                ))
            }
            EmoteTexRef::Feedback => Ok((None, true)), // previous composed target, never a native texture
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
    // This command is visible, unlike a merely prepared hidden target. The
    // CPU body below only draws image_id textures. An ordinary image on the
    // same sprite cannot witness the omitted offscreen E-mote composition.
    ctx.cpu_frame_omits_emote |= sp.emote_render.is_some();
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
    ctx: &mut TranslateCtx<'_>,
) -> Result<(), String> {
    let mask_hash = ctx
        .sprite(wipe.mask_image_id.as_ref())
        .map(|(_, hash)| format!("{hash:016x}"));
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

#[derive(Clone, Copy)]
enum EmoteTexRef {
    Resource(u32),
    Feedback,
}

struct EmoteStencilSourceOut {
    texture: EmoteTexRef,
    vertices: Vec<[f32; 18]>,
}

struct EmoteStencilGroupOut {
    phase: u32,
    sources: Vec<EmoteStencilSourceOut>,
}

struct EmoteDrawOut {
    texture: EmoteTexRef,
    vertices: Vec<[f32; 18]>,
    blend_mode: u32,
    blend_index: usize,
    stencil_groups: Vec<EmoteStencilGroupOut>,
    stencil_initial_reference: u32,
    stencil_final_reference: u32,
}

fn emote_native_blend_index(blend_mode: u32) -> usize {
    match blend_mode & 0xFF0F {
        0..=5 => (blend_mode & 0xFF0F) as usize,
        _ => 0,
    }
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

fn emote_native_corner_color(sprite: &EmoteStaticSprite, packed: u32) -> [f32; 4] {
    let r = ((packed >> 24) & 0xff) as f32 / 255.0;
    let g = ((packed >> 16) & 0xff) as f32 / 255.0;
    let b = ((packed >> 8) & 0xff) as f32 / 255.0;
    let a = (packed & 0xff) as f32 / 255.0;
    [r, g, b, (a * sprite.opacity).clamp(0.0, 1.0)]
}

fn emote_bilerp_color(corners: [[f32; 4]; 4], u: f32, v: f32) -> [f32; 4] {
    let mut out = [0.0; 4];
    for i in 0..4 {
        let top = corners[0][i] + (corners[1][i] - corners[0][i]) * u;
        let bottom = corners[2][i] + (corners[3][i] - corners[2][i]) * u;
        out[i] = top + (bottom - top) * v;
    }
    out
}

fn emote_transform_point(sprite: &EmoteStaticSprite, point: [f32; 2]) -> [f32; 2] {
    let sx = if sprite.scale_x.is_finite() {
        sprite.scale_x
    } else {
        1.0
    };
    let sy = if sprite.scale_y.is_finite() {
        sprite.scale_y
    } else {
        1.0
    };
    let angle = if sprite.rotation_degrees.is_finite() {
        sprite.rotation_degrees.to_radians()
    } else {
        0.0
    };
    let (sin, cos) = angle.sin_cos();
    let dx = (point[0] - sprite.center_x) * sx;
    let dy = (point[1] - sprite.center_y) * sy;
    let local = [
        sprite.center_x + dx * cos - dy * sin,
        sprite.center_y + dx * sin + dy * cos,
    ];
    let m = sprite.world_transform;
    [
        m[0] * local[0] + m[1] * local[1] + m[4],
        m[2] * local[0] + m[3] * local[1] + m[5],
    ]
}

fn emote_make_vertex(
    packet: &EmoteRenderPacket,
    sprite: &EmoteStaticSprite,
    model_position: [f32; 2],
    texcoord: [f32; 2],
    color: [f32; 4],
) -> [f32; 18] {
    let clip_x = 2.0 * (model_position[0] - packet.rep_x - 0.5) / packet.width.max(1) as f32;
    let clip_y = 2.0 * (0.5 - (model_position[1] + packet.rep_y)) / packet.height.max(1) as f32;
    let clip_rect = sprite
        .draw_frame_info
        .clip_rect
        .unwrap_or([-1.0e30, -1.0e30, 1.0e30, 1.0e30]);
    let wipe_enabled = if sprite.draw_frame_info.stencil_wipe_enabled {
        1.0
    } else {
        0.0
    };
    [
        clip_x,
        clip_y,
        model_position[0],
        model_position[1],
        texcoord[0],
        texcoord[1],
        color[0],
        color[1],
        color[2],
        color[3],
        sprite.blend_mode as f32,
        clip_rect[0],
        clip_rect[1],
        clip_rect[2],
        clip_rect[3],
        sprite.draw_frame_info.stencil_wipe_scale,
        sprite.draw_frame_info.stencil_wipe_bias,
        wipe_enabled,
    ]
}

fn emote_mesh_vertices(
    packet: &EmoteRenderPacket,
    sprite: &EmoteStaticSprite,
    mesh: &EmoteMeshPatch,
) -> Vec<[f32; 18]> {
    let div_x = mesh.division_x.max(1) as usize;
    let div_y = mesh.division_y.max(1) as usize;
    let left = sprite.left();
    let top = sprite.top();
    let corners = [
        emote_native_corner_color(sprite, sprite.corner_colors[0]),
        emote_native_corner_color(sprite, sprite.corner_colors[1]),
        emote_native_corner_color(sprite, sprite.corner_colors[2]),
        emote_native_corner_color(sprite, sprite.corner_colors[3]),
    ];
    let vertex_at = |ix: usize, iy: usize| {
        let u = ix as f32 / div_x as f32;
        let v = iy as f32 / div_y as f32;
        let p = mesh.sample(u, v);
        let pos = [left + p[0] * sprite.width, top + p[1] * sprite.height];
        emote_make_vertex(
            packet,
            sprite,
            emote_transform_point(sprite, pos),
            [
                sprite.uv_left + (sprite.uv_right - sprite.uv_left) * u,
                sprite.uv_top + (sprite.uv_bottom - sprite.uv_top) * v,
            ],
            emote_bilerp_color(corners, u, v),
        )
    };
    let mut verts = Vec::with_capacity(div_x * div_y * 6);
    for y in 0..div_y {
        for x in 0..div_x {
            let tl = vertex_at(x, y);
            let bl = vertex_at(x, y + 1);
            let tr = vertex_at(x + 1, y);
            let br = vertex_at(x + 1, y + 1);
            verts.extend_from_slice(&[tl, bl, tr, tr, bl, br]);
        }
    }
    verts
}

fn emote_sprite_vertices(packet: &EmoteRenderPacket, sprite: &EmoteStaticSprite) -> Vec<[f32; 18]> {
    if let Some(mesh) = &sprite.mesh {
        return emote_mesh_vertices(packet, sprite, mesh);
    }
    let left = sprite.left();
    let right = sprite.right();
    let top = sprite.top();
    let bottom = sprite.bottom();
    let tl = emote_native_corner_color(sprite, sprite.corner_colors[0]);
    let tr = emote_native_corner_color(sprite, sprite.corner_colors[1]);
    let bl = emote_native_corner_color(sprite, sprite.corner_colors[2]);
    let br = emote_native_corner_color(sprite, sprite.corner_colors[3]);
    let make = |pos: [f32; 2], uv: [f32; 2], col: [f32; 4]| {
        emote_make_vertex(packet, sprite, emote_transform_point(sprite, pos), uv, col)
    };
    vec![
        make([left, top], [sprite.uv_left, sprite.uv_top], tl),
        make([left, bottom], [sprite.uv_left, sprite.uv_bottom], bl),
        make([right, top], [sprite.uv_right, sprite.uv_top], tr),
        make([right, top], [sprite.uv_right, sprite.uv_top], tr),
        make([left, bottom], [sprite.uv_left, sprite.uv_bottom], bl),
        make([right, bottom], [sprite.uv_right, sprite.uv_bottom], br),
    ]
}

fn emote_stencil_groups(
    packet: &EmoteRenderPacket,
    scene: &EmoteStaticScene,
    key_to_sprite: &HashMap<Vec<u64>, &EmoteStaticSprite>,
    layer_infos: &HashMap<Vec<u64>, &EmoteDrawFrameInfo>,
    sprite: &EmoteStaticSprite,
) -> (Vec<EmoteStencilGroupOut>, u32, u32) {
    let mut chain = Vec::<&EmoteDrawFrameInfo>::new();
    let mut cursor = sprite.draw_frame_info.stencil_parent_native_key.as_ref();
    let mut visited = HashSet::<Vec<u64>>::new();
    while let Some(key) = cursor {
        if !visited.insert(key.clone()) {
            break;
        }
        let Some(info) = layer_infos.get(key).copied() else {
            break;
        };
        if matches!(info.stencil_phase, 1 | 2) {
            chain.push(info);
        }
        cursor = info.stencil_parent_native_key.as_ref();
    }
    if chain.is_empty() {
        return (Vec::new(), 0, 0);
    }
    let initial_ref: u32 = if chain.iter().any(|info| info.stencil_phase == 2) {
        1
    } else {
        0
    };
    let mut final_ref = initial_ref;
    let mut groups = Vec::new();
    for phase in [1i64, 2i64] {
        for info in chain
            .iter()
            .copied()
            .filter(|info| info.stencil_phase == phase)
        {
            let source_keys = if (info.stencil_type & 4) != 0 {
                scene
                    .composite_mask_sources_by_key
                    .get(&info.native_draw_key)
                    .cloned()
                    .unwrap_or_default()
            } else {
                vec![info.native_draw_key.clone()]
            };
            let mut sources = Vec::new();
            for key in source_keys {
                let Some(source) = key_to_sprite.get(&key).copied() else {
                    continue;
                };
                if !source.feedback_history
                    && !packet.textures.contains_key(&source.texture_resource_index)
                {
                    continue;
                }
                let vertices = emote_sprite_vertices(packet, source);
                if vertices.is_empty() {
                    continue;
                }
                sources.push(EmoteStencilSourceOut {
                    texture: if source.feedback_history {
                        EmoteTexRef::Feedback
                    } else {
                        EmoteTexRef::Resource(source.texture_resource_index)
                    },
                    vertices,
                });
            }
            groups.push(EmoteStencilGroupOut {
                phase: phase as u32,
                sources,
            });
            if phase == 1 {
                final_ref = final_ref.saturating_add(1).min(255);
            }
        }
    }
    (groups, initial_ref, final_ref)
}

fn plan_emote_draws_for_ir(packet: &EmoteRenderPacket) -> Vec<EmoteDrawOut> {
    let scene = packet.scene.as_ref();
    let visible: Vec<&EmoteStaticSprite> = scene
        .sprites
        .iter()
        .filter(|sprite| sprite.visible && sprite.opacity > 0.0)
        .collect();
    let mut key_to_sprite = HashMap::<Vec<u64>, &EmoteStaticSprite>::new();
    for sprite in &visible {
        key_to_sprite.insert(sprite.draw_frame_info.native_draw_key.clone(), *sprite);
    }
    let layer_infos: HashMap<Vec<u64>, &EmoteDrawFrameInfo> = scene
        .layer_states
        .iter()
        .map(|state| {
            (
                state.draw_frame_info.native_draw_key.clone(),
                &state.draw_frame_info,
            )
        })
        .collect();

    let mut draws = Vec::new();
    for sprite in visible {
        if matches!(
            sprite.draw_frame_info.pass,
            EmoteDrawPass::MaskGeneration | EmoteDrawPass::StencilCompositeMask
        ) {
            continue;
        }
        if !sprite.feedback_history && !packet.textures.contains_key(&sprite.texture_resource_index)
        {
            continue;
        }
        let (stencil_groups, initial_ref, final_ref) =
            emote_stencil_groups(packet, scene, &key_to_sprite, &layer_infos, sprite);
        let vertices = emote_sprite_vertices(packet, sprite);
        if vertices.is_empty() {
            continue;
        }
        draws.push(EmoteDrawOut {
            texture: if sprite.feedback_history {
                EmoteTexRef::Feedback
            } else {
                EmoteTexRef::Resource(sprite.texture_resource_index)
            },
            vertices,
            blend_mode: sprite.blend_mode,
            blend_index: emote_native_blend_index(sprite.blend_mode),
            stencil_groups,
            stencil_initial_reference: initial_ref,
            stencil_final_reference: final_ref,
        });
    }
    draws
}

fn push_emote_vertices_json(json: &mut String, verts: &[[f32; 18]]) {
    json.push('[');
    let mut first = true;
    for v in verts {
        for &f in v {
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

fn append_emote_compose_passes(
    json: &mut String,
    sprites: &[RenderSprite],
    ctx: &mut TranslateCtx<'_>,
    emitted_passes: &mut usize,
    total_cmds: &mut u32,
) -> Result<(), String> {
    let mut seen_ids: Vec<u64> = Vec::new();
    for item in sprites {
        // The upstream compositor prepares every submitted packet. Object visibility
        // affects the main draw, not whether a still-live offscreen target can update.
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
        let draws = plan_emote_draws_for_ir(emote);
        let _ = write!(json, "{{\"clear_color\":[0.0,0.0,0.0,0.0],\"commands\":[");
        for (di, draw) in draws.iter().enumerate() {
            if di > 0 {
                json.push(',');
            }
            let rgb_mul_2 = (draw.blend_mode & 0xF0) == 0x10;
            let (tex0_key, is_feedback) = ctx.emote_binding(emote, draw.texture)?;
            let stencil_phase = if draw.stencil_groups.is_empty() { 0 } else { 1 };
            let _ = write!(
                json,
                "{{\"blend_state\":{{\"alpha_blend\":true,\"alpha_test\":false,\"blend\":\"{}\",\"blend_code\":{},\"blend_index\":{},\"culling\":false,\"rgb_mul_2\":{}}},\"depth_state\":{{\"depth_test\":false,\"depth_write\":false,\"stencil_final_reference\":{},\"stencil_initial_reference\":{},\"stencil_phase\":{}}},\"kind\":\"emote_sprite\",\"pass_name\":\"{pass_name}\",\"render_target\":\"{rt_name}\",\"scissor_rect\":null,\"texture_keys\":{{\"tex0\":",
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
                        "{{\"is_feedback\":{},\"tex0\":",
                        if src_fb { "true" } else { "false" }
                    );
                    push_json_opt_str(json, src_tex.as_deref());
                    json.push_str(",\"vertices\":");
                    push_emote_vertices_json(json, &source.vertices);
                    json.push('}');
                }
                json.push_str("]}");
            }
            let _ = write!(json, "],\"version\":{},\"vertices\":", emote.version);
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
            let dst = py as usize * fb_stride + dst_x;
            let (source, _) = img.rgba[src..src + row_bytes].as_chunks::<4>();
            let (target, _) = fb[dst..dst + row_bytes].as_chunks_mut::<4>();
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
    /// Visible render plan requires E-mote. CPU output remains best effort;
    /// this says nothing about equality or completeness of other features.
    pub cpu_frame_omits_emote: bool,
    pub referenced_images: Vec<(u32, FrameTexture)>,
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
    )
}

pub(crate) fn translate_siglus_render_frame_with_memo(
    frame: &RenderFrame,
    images: &ImageManager,
    logical_width: u32,
    logical_height: u32,
    frame_index: u64,
    image_hashes: Option<&mut ImageHashMemo>,
) -> Result<TranslatedRenderOutput, String> {
    if logical_width == 0 || logical_height == 0 {
        return Err("logical dimensions must be positive".to_string());
    }

    let mut ctx = TranslateCtx {
        images,
        logical_width,
        logical_height,
        frame_index,
        image_hashes,
        textures: FrameTextures::default(),
        cpu_frame_omits_emote: false,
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
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeCurrent,
            Some([0.0, 0.0, 0.0, 0.0]),
            &wipe.current,
            &mut ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        append_pass_from_sprites(
            &mut json,
            RenderPassKind::WipeNext,
            Some([0.0, 0.0, 0.0, 0.0]),
            &wipe.next,
            &mut ctx,
            &mut total_cmds,
        )?;
        json.push(',');
        json.push_str("{\"clear_color\":[0.0,0.0,0.0,1.0],\"commands\":[");
        append_wipe_composite_command(&mut json, wipe, &mut ctx)?;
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
        append_emote_compose_passes(
            &mut json,
            &frame.sprites,
            &mut ctx,
            &mut emitted_passes,
            &mut total_cmds,
        )?;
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

    let referenced_images = ctx.textures.into_lease()?;

    Ok(TranslatedRenderOutput {
        logical_width,
        logical_height,
        ir_json: json.into_bytes(),
        command_count: total_cmds,
        framebuffer_rgba: fb,
        cpu_frame_omits_emote: ctx.cpu_frame_omits_emote,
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
    use crate::render_texture::RECENT_IMAGE_HASHES;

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
            size_mode: SpriteSizeMode::Explicit {
                width: 3,
                height: 3,
            },
            x: -1,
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
        let mut memo = ImageHashMemo::default();
        let held =
            translate_siglus_render_frame_with_memo(&frame, &images, 8, 4, 1, Some(&mut memo))
                .unwrap();
        let baseline = translate_siglus_render_frame(&frame, &images, 8, 4, 1).unwrap();
        assert_eq!(held.ir_json, baseline.ir_json);
        assert_eq!(held.framebuffer_rgba, baseline.framebuffer_rgba);
        assert_eq!(held.referenced_images.len(), 1);
        assert_eq!(memo.len(), 1); // same allocation as sprite and both masks
        assert!(Arc::ptr_eq(
            &held.referenced_images[0].1.owner,
            &baseline.referenced_images[0].1.owner
        ));
        drop(baseline);

        let old_owner = Arc::downgrade(&held.referenced_images[0].1.owner);
        let old_ir = String::from_utf8_lossy(&held.ir_json);
        let old_key = image.key();
        images
            .replace_image(&image, memo_test_image(195, 6))
            .unwrap();
        let actual =
            translate_siglus_render_frame_with_memo(&frame, &images, 8, 4, 2, Some(&mut memo))
                .unwrap();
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
        assert!(!Arc::ptr_eq(
            &actual.referenced_images[0].1.owner,
            &held.referenced_images[0].1.owner
        ));
        assert_eq!(memo.len(), 2);
        drop(held);
        assert!(old_owner.upgrade().is_none()); // memo must never extend pixel lifetime

        let mut other = ImageManager::new(std::env::temp_dir());
        let foreign = other.insert_image(memo_test_image(104, 0));
        assert_eq!(foreign.key(), old_key);
        let foreign = other.get(&foreign).unwrap();
        assert_eq!(
            memo.hash(&foreign),
            hash_rgba_image(foreign.width, foreign.height, &foreign.rgba)
        );
        assert_ne!(memo.hash(&foreign), new_hash);
    }

    #[test]
    fn memo_weak_lru_is_bounded_and_does_not_follow_copy_on_write() {
        let mut memo = ImageHashMemo::default();
        let mut image = Arc::new(memo_test_image(201, 1));
        let old_hash = memo.hash(&image);
        let witness = Arc::downgrade(&image);
        assert_eq!(Arc::strong_count(&image), 1);
        Arc::make_mut(&mut image).rgba[0] = 19;
        assert!(witness.upgrade().is_none());
        let live_hash = memo.hash(&image);
        assert_ne!(live_hash, old_hash);

        for i in 0..=RECENT_IMAGE_HASHES * 2 {
            let next = Arc::new(memo_test_image((i % 251) as u8, 0));
            assert_eq!(
                memo.hash(&next),
                hash_rgba_image(next.width, next.height, &next.rgba)
            );
            assert_eq!(Arc::strong_count(&next), 1);
            assert_eq!(memo.hash(&image), live_hash);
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
        assert_eq!(memo.hash(&tiny), hash_rgba_image(1, 1, &tiny.rgba));
        assert_eq!(Arc::weak_count(&tiny), 0);
        assert!(!memo.contains_sprite(&witness)); // evicted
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
                    wipe_type: 0,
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
        }
        src.sprites[0].sprite.emote_render = None;
        let out = translate_siglus_render_frame(&src, &images, 64, 48, 0).unwrap();
        assert!(!out.cpu_frame_omits_emote);
    }

    #[test]
    fn emote_color_and_stencil_are_leased_once_and_feedback_is_not_a_phantom_source() {
        let images = ImageManager::new(std::env::temp_dir());
        let (a, b) = crate::synthetic_psb::build_emote_feature_matrix_packets(64, 48).unwrap();
        let mut memo = ImageHashMemo::default();
        for (i, packet) in [a, b].into_iter().enumerate() {
            let out = translate_siglus_render_frame_with_memo(
                &frame(packet.clone()),
                &images,
                64,
                48,
                i as u64,
                Some(&mut memo),
            )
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
            cpu_frame_omits_emote: false,
        };
        assert!(
            ctx.emote_binding(&a, EmoteTexRef::Resource(u32::MAX))
                .is_err()
        );
        assert_eq!(
            ctx.emote_binding(&a, EmoteTexRef::Feedback).unwrap(),
            (None, true)
        );
        assert!(ctx.textures.into_lease().unwrap().is_empty());
    }
}
