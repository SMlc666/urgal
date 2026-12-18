// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Exhaustive `RenderBackend` trait, `UrgalRenderIrBackend` (Stage-1 Schema v1
//! deterministic canonical JSON emitter), and `CpuFramebufferBackend` (RGBA8
//! software rasterizer for RealLive / AVG32 / UK2 and 2D fallback paths).

#![deny(clippy::wildcard_enum_match_arm)]

use std::fmt::Write as _;

/// All 6 Siglus `SpriteBlend` modes (matching `docs/SIGLUS_RENDER_MATRIX.md` §1.1
/// and `addons/urgal_core/render/urgal_render_ir.gd`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpriteBlend {
    Normal = 0,
    Add = 1,
    Sub = 2,
    Mul = 3,
    Screen = 4,
    Overlay = 5,
}

impl SpriteBlend {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Normal => "Normal",
            Self::Add => "Add",
            Self::Sub => "Sub",
            Self::Mul => "Mul",
            Self::Screen => "Screen",
            Self::Overlay => "Overlay",
        }
    }

    pub fn code(self) -> u32 {
        match self {
            Self::Normal => 0,
            Self::Add => 1,
            Self::Sub => 2,
            Self::Mul => 3,
            Self::Screen => 4,
            Self::Overlay => 5,
        }
    }
}

/// All 4 Siglus draw-plan `MeshDrawKind` variants (matching `docs/SIGLUS_RENDER_MATRIX.md` §2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MeshDrawKind {
    SpriteQuad = 0,
    StaticMesh = 1,
    SkinnedMesh = 2,
    ShadowCaster = 3,
}

impl MeshDrawKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::SpriteQuad => "sprite_quad",
            Self::StaticMesh => "static_mesh",
            Self::SkinnedMesh => "skinned_mesh",
            Self::ShadowCaster => "shadow_caster",
        }
    }

    pub fn command_kind(self) -> &'static str {
        match self {
            Self::SpriteQuad => "sprite_2d",
            Self::StaticMesh | Self::SkinnedMesh => "mesh_3d",
            Self::ShadowCaster => "shadow_caster",
        }
    }

    pub fn is_3d(self) -> bool {
        match self {
            Self::SpriteQuad => false,
            Self::StaticMesh | Self::SkinnedMesh | Self::ShadowCaster => true,
        }
    }
}

/// All 7 Siglus render graph passes (matching `urgal_render_ir.gd` normalized draw-plan passes).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum RenderPassKind {
    ShadowMap = 0,
    EmoteCompose = 1,
    WipeUnder = 2,
    WipeCurrent = 3,
    WipeNext = 4,
    WipeComposite = 5,
    Main = 6,
}

impl RenderPassKind {
    pub fn pass_name(self) -> &'static str {
        match self {
            Self::ShadowMap => "shadow_map",
            Self::EmoteCompose => "emote_compose_0",
            Self::WipeUnder => "wipe_under",
            Self::WipeCurrent => "wipe_current",
            Self::WipeNext => "wipe_next",
            Self::WipeComposite => "wipe_composite",
            Self::Main => "main",
        }
    }

    pub fn render_target(self) -> &'static str {
        match self {
            Self::ShadowMap => "rt_shadow_map",
            Self::EmoteCompose => "emote_rt_0",
            Self::WipeUnder => "rt_under",
            Self::WipeCurrent => "rt_current",
            Self::WipeNext => "rt_next",
            Self::WipeComposite | Self::Main => "swapchain",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ClipRect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

#[derive(Debug, Clone)]
pub struct RenderSpriteSpec {
    pub sprite_id: u32,
    pub pass_kind: RenderPassKind,
    pub sorter_order: i32,
    pub sorter_layer: i32,
    pub visible: bool,
    pub image_key: Option<String>,
    pub x: i32,
    pub y: i32,
    pub z: f32,
    pub width: u32,
    pub height: u32,
    pub alpha: u8,
    pub color_rgba: [u8; 4],
    pub blend: SpriteBlend,
    pub mesh_kind: MeshDrawKind,
    pub culling: bool,
    pub alpha_test: bool,
    pub alpha_blend: bool,
    pub dst_clip: Option<ClipRect>,
}

#[derive(Debug, Clone)]
pub struct RenderFrameSpec {
    pub logical_width: u32,
    pub logical_height: u32,
    pub clear_color: [f32; 4],
    pub frame_index: u64,
    pub sprites: Vec<RenderSpriteSpec>,
}

/// Target 7-method `RenderBackend` contract (`docs/SIGLUS_RENDER_MATRIX.md` §5.2).
pub trait RenderBackend {
    fn adapter_name(&self) -> &str;
    fn logical_size(&self) -> (u32, u32);
    fn resize_with_logical_viewport(&mut self, logical_width: u32, logical_height: u32);
    fn set_wait_display_vsync(&mut self, wait_display_vsync: bool);
    fn clear_runtime_image_textures(&mut self);
    fn render_frame(&mut self, frame: &RenderFrameSpec) -> Result<(), String>;
    fn capture_render_frame(&self) -> &[u8];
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

// ---------------------------------------------------------------------------
// Backend 1: UrgalRenderIrBackend (Stage-1 Lockstep Schema v1 JSON)
// ---------------------------------------------------------------------------

pub struct UrgalRenderIrBackend {
    logical_width: u32,
    logical_height: u32,
    wait_vsync: bool,
    generation: u64,
    command_count: u32,
    ir_json: Vec<u8>,
}

impl UrgalRenderIrBackend {
    pub fn new(logical_width: u32, logical_height: u32) -> Self {
        Self {
            logical_width: logical_width.max(1),
            logical_height: logical_height.max(1),
            wait_vsync: true,
            generation: 0,
            command_count: 0,
            ir_json: Vec::new(),
        }
    }

    pub fn ir_bytes(&self) -> &[u8] {
        &self.ir_json
    }

    pub fn command_count(&self) -> u32 {
        self.command_count
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn wait_display_vsync(&self) -> bool {
        self.wait_vsync
    }
}

impl RenderBackend for UrgalRenderIrBackend {
    fn adapter_name(&self) -> &str {
        "urgal_render_ir_v1"
    }

    fn logical_size(&self) -> (u32, u32) {
        (self.logical_width, self.logical_height)
    }

    fn resize_with_logical_viewport(&mut self, logical_width: u32, logical_height: u32) {
        self.logical_width = logical_width.max(1);
        self.logical_height = logical_height.max(1);
    }

    fn set_wait_display_vsync(&mut self, wait_display_vsync: bool) {
        self.wait_vsync = wait_display_vsync;
    }

    fn clear_runtime_image_textures(&mut self) {
        self.generation = self.generation.saturating_add(1);
    }

    fn render_frame(&mut self, frame: &RenderFrameSpec) -> Result<(), String> {
        if frame.logical_width == 0 || frame.logical_height == 0 {
            return Err("logical dimensions must be positive".to_string());
        }
        self.logical_width = frame.logical_width;
        self.logical_height = frame.logical_height;

        // Partition visible sprites into deterministic pass order, then painter order.
        let mut ordered: Vec<(usize, &RenderSpriteSpec)> = frame
            .sprites
            .iter()
            .enumerate()
            .filter(|(_, s)| s.visible)
            .collect();
        ordered.sort_by(|(ia, a), (ib, b)| {
            a.pass_kind
                .cmp(&b.pass_kind)
                .then_with(|| a.sorter_order.cmp(&b.sorter_order))
                .then_with(|| a.sorter_layer.cmp(&b.sorter_layer))
                .then_with(|| ia.cmp(ib))
        });

        // Always emit at least the `Main` pass so Stage-1 schema has deterministic passes.
        let mut active_passes: Vec<RenderPassKind> = Vec::new();
        for (_, sp) in &ordered {
            if !active_passes.contains(&sp.pass_kind) {
                active_passes.push(sp.pass_kind);
            }
        }
        if !active_passes.contains(&RenderPassKind::Main) {
            active_passes.push(RenderPassKind::Main);
        }
        active_passes.sort();

        let mut json = String::with_capacity(512 + ordered.len() * 256);
        let _ = write!(
            json,
            "{{\"logical_size\":[{},{}],\"passes\":[",
            frame.logical_width, frame.logical_height
        );

        let mut total_cmds: u32 = 0;
        for (pass_idx, pass_kind) in active_passes.iter().copied().enumerate() {
            if pass_idx > 0 {
                json.push(',');
            }
            let pass_name = pass_kind.pass_name();
            let target = pass_kind.render_target();
            let pass_clear = match pass_kind {
                RenderPassKind::ShadowMap => [1.0, 1.0, 1.0, 1.0],
                RenderPassKind::EmoteCompose
                | RenderPassKind::WipeCurrent
                | RenderPassKind::WipeNext => [0.0, 0.0, 0.0, 0.0],
                RenderPassKind::WipeUnder
                | RenderPassKind::WipeComposite
                | RenderPassKind::Main => frame.clear_color,
            };

            json.push_str("{\"clear_color\":");
            push_json_vec4(&mut json, pass_clear)?;
            json.push_str(",\"commands\":[");

            for (cmd_in_pass, (_, sp)) in ordered
                .iter()
                .filter(|(_, s)| s.pass_kind == pass_kind)
                .enumerate()
            {
                if cmd_in_pass > 0 {
                    json.push(',');
                }
                let depth_test = sp.mesh_kind.is_3d();
                let depth_write = sp.mesh_kind.is_3d()
                    && match sp.blend {
                        SpriteBlend::Normal => true,
                        SpriteBlend::Add
                        | SpriteBlend::Sub
                        | SpriteBlend::Mul
                        | SpriteBlend::Screen
                        | SpriteBlend::Overlay => false,
                    };

                json.push_str("{\"blend_state\":{\"alpha_blend\":");
                json.push_str(if sp.alpha_blend { "true" } else { "false" });
                json.push_str(",\"alpha_test\":");
                json.push_str(if sp.alpha_test { "true" } else { "false" });
                json.push_str(",\"blend\":");
                push_json_escaped(&mut json, sp.blend.as_str());
                let _ = write!(
                    json,
                    ",\"blend_code\":{},\"culling\":{}}},\"depth_state\":{{\"depth_test\":{},\"depth_write\":{}}},\"kind\":",
                    sp.blend.code(),
                    if sp.culling { "true" } else { "false" },
                    if depth_test { "true" } else { "false" },
                    if depth_write { "true" } else { "false" }
                );
                push_json_escaped(&mut json, sp.mesh_kind.command_kind());
                json.push_str(",\"pass_name\":");
                push_json_escaped(&mut json, pass_name);
                json.push_str(",\"render_target\":");
                push_json_escaped(&mut json, target);
                json.push_str(",\"scissor_rect\":");
                push_json_clip(&mut json, sp.dst_clip);
                json.push_str(",\"texture_keys\":{\"tex0\":");
                push_json_opt_str(&mut json, sp.image_key.as_deref());
                let _ = write!(
                    json,
                    "}},\"transform\":{{\"explicit_height\":{},\"explicit_width\":{},\"x\":{},\"y\":{},\"z\":",
                    sp.height, sp.width, sp.x, sp.y
                );
                push_json_f32(&mut json, sp.z)?;
                let _ = write!(
                    json,
                    "}},\"uniforms\":{{\"alpha\":{},\"frame_index\":{},\"mesh_kind\":",
                    sp.alpha, frame.frame_index
                );
                push_json_escaped(&mut json, sp.mesh_kind.as_str());
                let _ = write!(
                    json,
                    ",\"sorter_layer\":{},\"sorter_order\":{},\"sprite_id\":{}}}}}",
                    sp.sorter_layer, sp.sorter_order, sp.sprite_id
                );

                total_cmds = total_cmds.saturating_add(1);
            }

            json.push_str("],\"name\":");
            push_json_escaped(&mut json, pass_name);
            json.push_str(",\"render_target\":");
            push_json_escaped(&mut json, target);
            json.push('}');
        }

        json.push_str("],\"schema_version\":1}");
        self.ir_json = json.into_bytes();
        self.command_count = total_cmds;
        self.generation = self.generation.saturating_add(1);
        Ok(())
    }

    fn capture_render_frame(&self) -> &[u8] {
        &self.ir_json
    }
}

// ---------------------------------------------------------------------------
// Backend 2: CpuFramebufferBackend (Deterministic RGBA8 Software Rasterizer)
// ---------------------------------------------------------------------------

fn float_to_u8(v: f32) -> u8 {
    if !v.is_finite() {
        return 0;
    }
    (v.clamp(0.0, 1.0) * 255.0).round() as u8
}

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

pub struct CpuFramebufferBackend {
    width: u32,
    height: u32,
    wait_vsync: bool,
    generation: u64,
    pixels: Vec<u8>,
}

impl CpuFramebufferBackend {
    pub fn new(width: u32, height: u32) -> Self {
        let w = width.max(1);
        let h = height.max(1);
        let byte_len = (w as usize).saturating_mul(h as usize).saturating_mul(4);
        Self {
            width: w,
            height: h,
            wait_vsync: true,
            generation: 0,
            pixels: vec![0u8; byte_len],
        }
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn stride_bytes(&self) -> u32 {
        self.width.saturating_mul(4)
    }

    pub fn wait_display_vsync(&self) -> bool {
        self.wait_vsync
    }
}

impl RenderBackend for CpuFramebufferBackend {
    fn adapter_name(&self) -> &str {
        "urgal_cpu_rgba8_software"
    }

    fn logical_size(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    fn resize_with_logical_viewport(&mut self, logical_width: u32, logical_height: u32) {
        self.width = logical_width.max(1);
        self.height = logical_height.max(1);
        let needed = (self.width as usize)
            .saturating_mul(self.height as usize)
            .saturating_mul(4);
        self.pixels.resize(needed, 0);
    }

    fn set_wait_display_vsync(&mut self, wait_display_vsync: bool) {
        self.wait_vsync = wait_display_vsync;
    }

    fn clear_runtime_image_textures(&mut self) {
        self.generation = self.generation.saturating_add(1);
    }

    fn render_frame(&mut self, frame: &RenderFrameSpec) -> Result<(), String> {
        if frame.logical_width == 0 || frame.logical_height == 0 {
            return Err("framebuffer dimensions must be positive".to_string());
        }
        self.resize_with_logical_viewport(frame.logical_width, frame.logical_height);

        let clear = [
            float_to_u8(frame.clear_color[0]),
            float_to_u8(frame.clear_color[1]),
            float_to_u8(frame.clear_color[2]),
            float_to_u8(frame.clear_color[3]),
        ];
        for px in self.pixels.as_chunks_mut::<4>().0 {
            px.copy_from_slice(&clear);
        }

        let mut ordered: Vec<(usize, &RenderSpriteSpec)> = frame
            .sprites
            .iter()
            .enumerate()
            .filter(|(_, s)| s.visible)
            .collect();
        ordered.sort_by(|(ia, a), (ib, b)| {
            a.sorter_order
                .cmp(&b.sorter_order)
                .then_with(|| a.sorter_layer.cmp(&b.sorter_layer))
                .then_with(|| ia.cmp(ib))
        });

        let fb_w = self.width as i32;
        let fb_h = self.height as i32;

        for (_, sp) in ordered {
            let x0 = sp.x.max(0);
            let y0 = sp.y.max(0);
            let x1 = sp.x.saturating_add(sp.width as i32).min(fb_w);
            let y1 = sp.y.saturating_add(sp.height as i32).min(fb_h);

            let (cx0, cy0, cx1, cy1) = match sp.dst_clip {
                Some(clip) => (
                    x0.max(clip.left),
                    y0.max(clip.top),
                    x1.min(clip.right),
                    y1.min(clip.bottom),
                ),
                None => (x0, y0, x1, y1),
            };
            if cx0 >= cx1 || cy0 >= cy1 {
                continue;
            }

            let effective_a = ((u16::from(sp.color_rgba[3]) * u16::from(sp.alpha)) / 255) as u8;
            let src = [
                sp.color_rgba[0],
                sp.color_rgba[1],
                sp.color_rgba[2],
                effective_a,
            ];

            for py in cy0..cy1 {
                let row_off = (py as usize) * (self.width as usize) * 4;
                for px in cx0..cx1 {
                    let idx = row_off + (px as usize) * 4;
                    let dst = [
                        self.pixels[idx],
                        self.pixels[idx + 1],
                        self.pixels[idx + 2],
                        self.pixels[idx + 3],
                    ];
                    let blended = blend_rgba8(dst, src, sp.blend);
                    self.pixels[idx..idx + 4].copy_from_slice(&blended);
                }
            }
        }

        self.generation = self.generation.saturating_add(1);
        Ok(())
    }

    fn capture_render_frame(&self) -> &[u8] {
        &self.pixels
    }
}
