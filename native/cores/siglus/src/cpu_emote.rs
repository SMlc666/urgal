// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Software execution of the shared, resource-backed E-mote draw plan.
//! Stateful packets and unsupported outer effects remain explicitly unqualified.

use siglus_scene_vm::emote::{
    EmoteDraw, EmoteRenderPacket, EmoteStencilSource, EmoteTexture, EmoteVertex, emote_target_clip,
};
use siglus_scene_vm::layer::{ClipRect, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode};
use siglus_scene_vm::render_math::sprite_quad_points;

// Bounds shared by all CPU E-mote targets and draws submitted in one frame,
// including the outer quads. They do not change GPU or ordinary CPU rendering.
const TARGET_PIXELS: usize = 16 * 1024 * 1024;
const FRAGMENT_CANDIDATES: usize = 64 * 1024 * 1024;
const SUBPIXEL: i64 = 256;

pub(crate) struct Budget {
    target_pixels: usize,
    candidates: usize,
}

impl Default for Budget {
    fn default() -> Self {
        Self {
            target_pixels: TARGET_PIXELS,
            candidates: FRAGMENT_CANDIDATES,
        }
    }
}

impl Budget {
    fn charge(&mut self, candidates: usize) -> Option<()> {
        self.candidates = self.candidates.checked_sub(candidates)?;
        Some(())
    }
}

#[derive(Clone, Copy)]
struct Bounds {
    left: i64,
    top: i64,
    right: i64,
    bottom: i64,
}

impl Bounds {
    fn clip(size: [u32; 2], clip: Option<ClipRect>) -> Self {
        let [w, h] = size.map(i64::from);
        clip.map_or(
            Self {
                left: 0,
                top: 0,
                right: w,
                bottom: h,
            },
            |c| Self {
                left: i64::from(c.left).clamp(0, w),
                top: i64::from(c.top).clamp(0, h),
                right: i64::from(c.right).clamp(0, w),
                bottom: i64::from(c.bottom).clamp(0, h),
            },
        )
    }

    fn area(self) -> usize {
        self.right.saturating_sub(self.left).max(0) as usize
            * self.bottom.saturating_sub(self.top).max(0) as usize
    }
}

#[derive(Clone, Copy)]
struct Point {
    x: i64,
    y: i64,
}

impl Point {
    fn snap(x: f32, y: f32) -> Option<Self> {
        let [x, y] = [x, y].map(|v| (v * SUBPIXEL as f32).round_ties_even());
        // Enough for any supported viewport, even offscreen geometry. This
        // also proves the signed edge products and subtraction fit in i64.
        let domain = -(1 << 28) as f32..=(1 << 28) as f32;
        (domain.contains(&x) && domain.contains(&y)).then_some(Self {
            x: x as i64,
            y: y as i64,
        })
    }
}

#[derive(Clone, Copy)]
struct Edge {
    a: Point,
    dx: i64,
    dy: i64,
}

impl Edge {
    fn new(a: Point, b: Point) -> Self {
        Self {
            a,
            dx: b.x - a.x,
            dy: b.y - a.y,
        }
    }

    fn at(self, p: Point) -> i64 {
        (p.x - self.a.x) * self.dy - (p.y - self.a.y) * self.dx
    }

    fn inclusive(self) -> bool {
        self.dy > 0 || (self.dy == 0 && self.dx < 0)
    }
}

struct Triangle {
    edges: [Edge; 3],
    area: i64,
    swapped: bool,
    bounds: Bounds,
}

impl Triangle {
    fn new(mut p: [Point; 3], clip: Bounds) -> Self {
        let [a, b, c] = p;
        let signed_area = Edge::new(a, b).at(c);
        let swapped = signed_area < 0;
        if swapped {
            p.swap(1, 2);
        }
        let [a, b, c] = p;
        let lo = |u: i64, v: i64, w: i64| u.min(v).min(w).div_euclid(SUBPIXEL);
        let hi = |u: i64, v: i64, w: i64| u.max(v).max(w).div_euclid(SUBPIXEL) + 1;
        let bounds = Bounds {
            left: clip.left.max(lo(a.x, b.x, c.x)),
            top: clip.top.max(lo(a.y, b.y, c.y)),
            right: clip.right.min(hi(a.x, b.x, c.x)),
            bottom: clip.bottom.min(hi(a.y, b.y, c.y)),
        };
        Self {
            edges: [Edge::new(b, c), Edge::new(c, a), Edge::new(a, b)],
            area: signed_area.abs(),
            swapped,
            bounds,
        }
    }

    fn cost(&self) -> usize {
        if self.area == 0 {
            0
        } else {
            self.bounds.area()
        }
    }

    fn visit(&self, stride: usize, mut pixel: impl FnMut(usize, [f32; 3])) {
        if self.cost() == 0 {
            return;
        }
        let area = self.area as f32;
        let [e0, e1, e2] = self.edges;
        let bias = self.edges.map(|edge| i64::from(!edge.inclusive()));
        for y in self.bounds.top..self.bounds.bottom {
            let p = Point {
                x: self.bounds.left * SUBPIXEL + SUBPIXEL / 2,
                y: y * SUBPIXEL + SUBPIXEL / 2,
            };
            let [mut a, mut b, mut c] = self.edges.map(|edge| edge.at(p));
            let row = y as usize * stride;
            for x in self.bounds.left..self.bounds.right {
                if a >= bias[0] && b >= bias[1] && c >= bias[2] {
                    let mut weights = [a as f32 / area, b as f32 / area, c as f32 / area];
                    if self.swapped {
                        weights.swap(1, 2);
                    }
                    pixel(row + x as usize, weights);
                }
                a += e0.dy * SUBPIXEL;
                b += e1.dy * SUBPIXEL;
                c += e2.dy * SUBPIXEL;
            }
        }
    }
}

fn interpolate<const N: usize>(v: [[f32; N]; 3], w: [f32; 3]) -> [f32; N] {
    std::array::from_fn(|i| w[0] * v[0][i] + w[1] * v[1][i] + w[2] * v[2][i])
}

#[derive(Clone, Copy)]
struct Texture<'a> {
    size: [u32; 2],
    pixels: &'a [[u8; 4]],
}

impl<'a> Texture<'a> {
    fn resource(packet: &'a EmoteRenderPacket, texture: EmoteTexture) -> Option<Self> {
        let EmoteTexture::Resource(id) = texture else {
            return None; // Feedback is not a stateless resource.
        };
        let resource = packet.textures.get(&id)?;
        let (pixels, leftover) = resource.rgba.as_chunks::<4>();
        let size = [resource.width, resource.height];
        if size.contains(&0)
            || !leftover.is_empty()
            || (size[0] as usize).checked_mul(size[1] as usize)? != pixels.len()
        {
            return None;
        }
        Some(Self { size, pixels })
    }

    fn sample(self, [u, v]: [f32; 2]) -> [f32; 4] {
        let [w, h] = self.size;
        let axis = |uv: f32, size: u32| {
            let pos = uv.clamp(0.0, 1.0) * size as f32 - 0.5;
            let base = pos.floor();
            let hi = (size - 1) as i64;
            let left = (base as i64).clamp(0, hi) as usize;
            let right = (base as i64 + 1).clamp(0, hi) as usize;
            (left, right, pos - base)
        };
        let (x0, x1, fx) = axis(u, w);
        let (y0, y1, fy) = axis(v, h);
        let stride = w as usize;
        let texel = |x: usize, y: usize| self.pixels[y * stride + x].map(|c| f32::from(c) / 255.0);
        let a = texel(x0, y0);
        let b = texel(x1, y0);
        let c = texel(x0, y1);
        let d = texel(x1, y1);
        let mix = |lo, hi, f| lo * (1.0 - f) + hi * f;
        std::array::from_fn(|i| mix(mix(a[i], b[i], fx), mix(c[i], d[i], fx), fy))
    }
}

fn unorm(v: f32) -> u8 {
    (v.clamp(0.0, 1.0) * 255.0).round_ties_even() as u8
}

fn color_fragment(dst: &mut [u8; 4], mut src: [f32; 4], blend: usize, raw_blend: u32) {
    let a = src[3];
    let inv_a = 1.0 - a;
    for i in 0..3 {
        if raw_blend & 0xF0 == 0x10 {
            src[i] = (src[i] * 2.0).clamp(0.0, 1.0);
        }
        let d = f32::from(dst[i]) / 255.0;
        let s = src[i];
        dst[i] = unorm(match blend {
            1 => d + s * a,
            2 => d - s * a,
            3 => s * a * d + d * inv_a,
            4 => s * a * (1.0 - d) + d,
            5 => d - (1.0 - s) * a,
            _ => s * a + d * inv_a,
        });
    }
    if blend == 0 {
        dst[3] = unorm(a + f32::from(dst[3]) / 255.0 * inv_a);
    }
}

fn draw_fragments(
    packet: &EmoteRenderPacket,
    vertices: &[EmoteVertex],
    texture: Texture<'_>,
    budget: &mut Budget,
    mut visit: impl FnMut(usize, [f32; 4]),
) -> Option<()> {
    let [w, h] = [packet.width, packet.height];
    let clip = Bounds::clip([w, h], Some(emote_target_clip(packet, vertices).ok()?));
    let (triangles, remainder) = vertices.as_chunks::<3>();
    if !remainder.is_empty() {
        return None;
    }
    for &v in triangles {
        let point = |vertex: EmoteVertex| {
            if vertex.as_shader_floats().iter().any(|v| !v.is_finite()) {
                return None;
            }
            let [x, y] = vertex.clip_position;
            Point::snap((x * 0.5 + 0.5) * w as f32, (0.5 - y * 0.5) * h as f32)
        };
        let tri = Triangle::new([point(v[0])?, point(v[1])?, point(v[2])?], clip);
        budget.charge(tri.cost())?;
        tri.visit(w as usize, |idx, weights| {
            let uv = interpolate(v.map(|v| v.texcoord), weights);
            let color = interpolate(v.map(|v| v.color), weights);
            let sample = texture.sample(uv);
            let mut rgba = std::array::from_fn(|i| color[i] * sample[i]);
            let [scale, bias, enabled] = interpolate(v.map(|v| v.wipe), weights);
            if enabled > 0.5 {
                rgba[3] = (rgba[3] * scale + bias).clamp(0.0, 1.0);
            }
            if rgba[3] > 0.003 {
                visit(idx, rgba);
            }
        });
    }
    Some(())
}

fn stencil_source(
    packet: &EmoteRenderPacket,
    src: &EmoteStencilSource,
    stencil: &mut [u8],
    reference: u8,
    inc: bool,
    budget: &mut Budget,
) -> Option<()> {
    let texture = Texture::resource(packet, src.texture)?;
    draw_fragments(packet, &src.vertices, texture, budget, |idx, _| {
        if stencil[idx] == reference {
            stencil[idx] = if inc {
                stencil[idx].wrapping_add(1)
            } else {
                stencil[idx].wrapping_sub(1)
            };
        }
    })
}

pub(crate) struct Target {
    size: [u32; 2],
    pixels: Vec<[u8; 4]>,
}

/// On any unsupported material or exhausted budget, drop the entire private
/// target. No partial image can certify a visible object.
pub(crate) fn compose(
    packet: &EmoteRenderPacket,
    draws: &[EmoteDraw],
    budget: &mut Budget,
) -> Option<Target> {
    if packet.alpha_readback || packet.width == 0 || packet.height == 0 {
        return None;
    }
    let size = [packet.width, packet.height];
    let len = (size[0] as usize).checked_mul(size[1] as usize)?;
    budget.target_pixels = budget.target_pixels.checked_sub(len)?;
    let mut pixels = Vec::new();
    pixels.try_reserve_exact(len).ok()?;
    pixels.resize(len, [0; 4]);
    let mut stencil = Vec::new();
    for draw in draws {
        let texture = Texture::resource(packet, draw.texture)?;
        let initial = u8::try_from(draw.stencil_initial_reference).ok()?;
        let final_ref = u8::try_from(draw.stencil_final_reference).ok()?;
        let masked = !draw.stencil_groups.is_empty();
        if masked {
            budget.charge(len)?;
            if stencil.is_empty() {
                stencil.try_reserve_exact(len).ok()?;
                stencil.resize(len, initial);
            } else {
                stencil.fill(initial);
            }
            let mut reference = initial;
            for group in &draw.stencil_groups {
                if group.phase == 1 {
                    for src in &group.sources {
                        stencil_source(packet, src, &mut stencil, reference, true, budget)?;
                    }
                    reference = reference.saturating_add(1);
                }
            }
            for group in &draw.stencil_groups {
                if group.phase == 2 {
                    for src in &group.sources {
                        stencil_source(packet, src, &mut stencil, final_ref, false, budget)?;
                    }
                } else if group.phase != 1 {
                    return None;
                }
            }
        }
        draw_fragments(packet, &draw.vertices, texture, budget, |idx, c| {
            if !masked || stencil[idx] == final_ref {
                color_fragment(&mut pixels[idx], c, draw.blend_index, draw.blend_mode);
            }
        })?;
    }
    Some(Target { size, pixels })
}

/// The outer textured quad is a plain 2D normal-alpha sprite. Other outer
/// feature families still use the existing best-effort fallback, not this path.
pub(crate) fn supports_sprite(s: &Sprite) -> bool {
    // Culling/shadow require the excluded depth paths. The VM resolves
    // fog_use to fog_enabled; tint channels are inert at color_rate == 0.
    s.image_id.is_none()
        && s.mesh_kind == 0
        && !s.camera_enabled
        && !s.billboard
        && s.z == 0.0
        && s.pivot_z == 0.0
        && s.scale_z == 1.0
        && s.rotate_x == 0.0
        && s.rotate_y == 0.0
        && [
            s.pivot_x,
            s.pivot_y,
            s.texture_center_x,
            s.texture_center_y,
            s.scale_x,
            s.scale_y,
            s.rotate,
        ]
        .iter()
        .all(|v| v.is_finite())
        && s.src_clip.is_none()
        && s.mask_image_id.is_none()
        && s.mask_mode == 0
        && s.tonecurve_image_id.is_none()
        && s.wipe_src_image_id.is_none()
        && s.wipe_fx_mode == 0
        && !s.light_enabled
        && !s.fog_enabled
        && s.mono == 0
        && s.reverse == 0
        && s.bright == 0
        && s.dark == 0
        && s.color_rate == 0
        && [s.color_add_r, s.color_add_g, s.color_add_b] == [0; 3]
        && s.blend == SpriteBlend::Normal
        && (s.alpha_blend || s.alpha < 255 || s.tr < 255)
}

impl Target {
    pub(crate) fn composite(
        &self,
        fb: &mut [u8],
        size: [u32; 2],
        sprite: &Sprite,
        budget: &mut Budget,
    ) -> Option<()> {
        if !supports_sprite(sprite) {
            return None;
        }
        let [w, h] = size.map(|n| n as f32);
        let (x, y, sw, sh) = match sprite.fit {
            SpriteFit::FullScreen => (0.0, 0.0, w, h),
            SpriteFit::PixelRect => {
                let [sw, sh] = match sprite.size_mode {
                    SpriteSizeMode::Intrinsic => self.size,
                    SpriteSizeMode::Explicit { width, height } => [width.max(1), height.max(1)],
                };
                (sprite.x as f32, sprite.y as f32, sw as f32, sh as f32)
            }
        };
        let [a, b, c, d] = sprite_quad_points(sprite, x, y, sw, sh, w, h)?;
        let [a, b, c, d] = [
            Point::snap(a.x, a.y)?,
            Point::snap(b.x, b.y)?,
            Point::snap(c.x, c.y)?,
            Point::snap(d.x, d.y)?,
        ];
        let clip = Bounds::clip(size, sprite.dst_clip);
        let tris = [
            Triangle::new([a, b, c], clip),
            Triangle::new([a, c, d], clip),
        ];
        budget.charge(tris.iter().map(Triangle::cost).sum())?;
        let texture = Texture {
            size: self.size,
            pixels: &self.pixels,
        };
        let opacity = (f32::from(sprite.alpha) / 255.0) * (f32::from(sprite.tr) / 255.0);
        let (out, _) = fb.as_chunks_mut::<4>();
        for (tri, corners) in tris.iter().zip([
            [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0]],
            [[0.0, 0.0], [1.0, 1.0], [0.0, 1.0]],
        ]) {
            tri.visit(size[0] as usize, |idx, weights| {
                let mut c = texture.sample(interpolate(corners, weights));
                c[3] *= opacity;
                if c[3] > 0.0 && (!sprite.alpha_test || c[3] >= 1.0 / 255.0) {
                    let a = c[3];
                    let d = &mut out[idx];
                    for i in 0..3 {
                        d[i] = unorm(c[i] * a + f32::from(d[i]) / 255.0 * (1.0 - a));
                    }
                }
            });
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use siglus_scene_vm::emote::{EmoteDecodedTexture, EmoteStencilGroup};
    use std::sync::Arc;

    #[test]
    fn native_color_equations_and_raw_rgb_double() {
        // Constant samples, exact offline blend witnesses for all six native
        // operations. Non-normal draws never accumulate target alpha.
        let expected = [
            [96, 96, 192, 192],
            [128, 160, 255, 128],
            [0, 96, 96, 128],
            [48, 80, 168, 128],
            [112, 144, 216, 128],
            [0, 32, 160, 128],
        ];
        for (blend, expected) in expected.into_iter().enumerate() {
            let mut px = [64, 128, 192, 128];
            color_fragment(&mut px, [0.5, 0.25, 0.75, 0.5], blend, blend as u32);
            assert_eq!(px, expected, "mode {blend}");
        }
        let mut px = [0; 4];
        color_fragment(&mut px, [0.25, 0.75, 0.0, 1.0], 0, 0x0100_0010);
        assert_eq!(px, [128, 255, 0, 255]);
    }

    fn quad(rect: [f32; 4], wipe: [f32; 3]) -> Vec<EmoteVertex> {
        let [x0, y0, x1, y1] = rect;
        let corners = [
            [x0, y0, 0.0, 0.0],
            [x1, y0, 1.0, 0.0],
            [x1, y1, 1.0, 1.0],
            [x0, y1, 0.0, 1.0],
        ];
        [0, 1, 2, 0, 2, 3]
            .map(|i| {
                let [x, y, u, v] = corners[i];
                EmoteVertex {
                    clip_position: [x / 4.0 - 1.0, 1.0 - y / 4.0],
                    model_position: [x - 3.5, y - 3.5],
                    texcoord: [u, v],
                    color: [1.0; 4],
                    blend_mode: 0.0,
                    clip_rect: [-100.0, -100.0, 100.0, 100.0],
                    wipe,
                }
            })
            .to_vec()
    }

    fn solid(rgba: [u8; 4]) -> EmoteDecodedTexture {
        EmoteDecodedTexture {
            width: 1,
            height: 1,
            rgba: Arc::new(rgba.to_vec()),
        }
    }

    #[test]
    fn stencil_membership_cutoff_wipe_and_projected_clip() {
        let (packet, _) = crate::synthetic_psb::build_emote_feature_matrix_packets(8, 8).unwrap();
        let mut packet = (*packet).clone();
        packet.rep_x = 0.0;
        packet.rep_y = 0.0;
        packet.alpha_readback = false;
        let red = [120, 30, 50, 255];
        packet.textures = Arc::new(
            [
                (1, solid(red)),
                (2, solid([255, 255, 255, 1])),
                (3, solid([255, 255, 255, 255])),
            ]
            .into_iter()
            .collect(),
        );
        let source = |resource, rect, wipe| EmoteStencilSource {
            texture: EmoteTexture::Resource(resource),
            vertices: quad(rect, wipe),
        };
        let mut vertices = quad([0.0, 0.0, 8.0, 8.0], [0.0; 3]);
        for v in &mut vertices {
            // CPU and WGSL share the inclusive model->exclusive pixel scissor.
            v.clip_rect = [-2.0, -3.0, 2.0, 3.0];
        }
        let mut draw = EmoteDraw {
            texture: EmoteTexture::Resource(1),
            vertices,
            blend_index: 0,
            blend_mode: 0,
            stencil_groups: vec![
                EmoteStencilGroup {
                    phase: 1,
                    sources: vec![source(2, [1.0, 1.0, 7.0, 7.0], [0.0; 3])],
                },
                EmoteStencilGroup {
                    phase: 2,
                    sources: vec![source(3, [3.0, 0.0, 4.0, 8.0], [0.0; 3])],
                },
            ],
            stencil_initial_reference: 0,
            stencil_final_reference: 1,
        };
        let target = compose(&packet, std::slice::from_ref(&draw), &mut Budget::default()).unwrap();
        for y in 0..8 {
            for x in 0..8 {
                let inside = (1..=5).contains(&x) && x != 3 && (1..=6).contains(&y);
                assert_eq!(
                    target.pixels[y * 8 + x],
                    if inside { red } else { [0; 4] },
                    "({x},{y})"
                );
            }
        }

        // 1/255 is visible to a stencil source; 0.75/255 is below 0.003,
        // even though quantizing back to UNORM8 first would preserve it.
        draw.stencil_groups[0].sources[0].vertices = quad([1.0, 1.0, 7.0, 7.0], [0.75, 0.0, 1.0]);
        let target = compose(&packet, std::slice::from_ref(&draw), &mut Budget::default()).unwrap();
        assert!(target.pixels.iter().all(|&p| p == [0; 4]));

        draw.stencil_groups[0].sources[0].texture = EmoteTexture::Feedback;
        assert!(compose(&packet, &[draw], &mut Budget::default()).is_none());
        packet.width = u32::MAX;
        assert!(compose(&packet, &[], &mut Budget::default()).is_none());
    }

    #[test]
    fn outer_quad_rotates_clips_and_refuses_exhausted_budget_atomically() {
        let r = [190, 0, 0, 255];
        let g = [0, 180, 0, 255];
        let target = Target {
            size: [2, 2],
            pixels: vec![r, g, [0, 0, 170, 255], [180; 4]],
        };
        let sprite = Sprite {
            visible: true,
            x: 2,
            y: 2,
            pivot_x: 1.0,
            pivot_y: 1.0,
            rotate: std::f32::consts::FRAC_PI_2,
            dst_clip: Some(ClipRect {
                left: 3,
                top: 2,
                right: 4,
                bottom: 4,
            }),
            ..Sprite::default()
        };
        let black = [0, 0, 0, 255];
        let mut pixels = [black; 36];
        let mut no_work = Budget {
            target_pixels: 0,
            candidates: 0,
        };
        assert!(
            target
                .composite(pixels.as_flattened_mut(), [6, 6], &sprite, &mut no_work)
                .is_none()
        );
        assert_eq!(pixels, [black; 36]);
        target
            .composite(
                pixels.as_flattened_mut(),
                [6, 6],
                &sprite,
                &mut Budget::default(),
            )
            .unwrap();
        let mut expected = [black; 36];
        expected[2 * 6 + 3] = r;
        expected[3 * 6 + 3] = g;
        assert_eq!(pixels, expected);
    }
}
