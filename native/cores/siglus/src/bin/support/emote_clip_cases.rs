// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this file,
// You can obtain one at http://mozilla.org/MPL/2.0/.

//! Generated exact pixel-center clip controls for the existing WGPU oracle.
//! Judge geometry against the same actual unclipped draw, then intersect it
//! with the analytical native model rectangle. Stencil controls use opaque
//! full-target geometry, so their expected coverage is independent of either
//! renderer. No tolerance, game resources, or alternate rasterizer.
use anyhow::{Result, ensure};
use siglus_scene_vm::{
    emote::{EmoteDecodedTexture, EmoteRenderPacket, plan_emote_draws},
    image_manager::{ImageHandle, ImageManager},
    layer::{RenderFrame, RenderSprite, Sprite, SpriteFit},
};
use std::{collections::HashMap, sync::Arc};
use urgal_siglus_core::synthetic_psb::build_emote_feature_matrix_packets;

const REP_X: f32 = 0.375;
const REP_Y: f32 = -0.625;
const INK: [u8; 4] = [102, 51, 204, 255];
const BLACK: [u8; 4] = [0, 0, 0, 255];
type Rect = [f32; 4];

enum Expected {
    Unclipped,
    Clip {
        unclipped: usize,
        rect: Rect,
    },
    Stencil {
        inner: Rect,
        outer: Rect,
        color: Rect,
    },
}

pub(super) struct ClipVerifier {
    width: u32,
    height: u32,
    checks: Vec<(&'static str, Expected)>,
    unclipped: HashMap<usize, Vec<u8>>,
    coverage: Vec<usize>,
}

impl ClipVerifier {
    pub(super) fn verify(&mut self, index: usize, actual: &[u8]) -> Result<()> {
        let (name, expected) = &self.checks[index];
        let mut colored = 0usize;
        let mut changed = 0usize;
        let (pixels, trailing) = actual.as_chunks::<4>();
        ensure!(trailing.is_empty(), "{name}: incomplete RGBA pixel");
        for (i, rgba) in pixels.iter().enumerate() {
            let pixel = rgba.as_slice();
            let x = (i % self.width as usize) as f64 + 1.0 - f64::from(self.width) * 0.5
                + f64::from(REP_X);
            let y = (i / self.width as usize) as f64 + 1.0
                - f64::from(self.height) * 0.5
                - f64::from(REP_Y);
            // Independently evaluate the inclusive model-space rectangle at
            // this physical pixel center; do not call the projected-scissor
            // helper being tested.
            let inside = |r: &Rect| {
                x >= f64::from(r[0])
                    && x <= f64::from(r[2])
                    && y >= f64::from(r[1])
                    && y <= f64::from(r[3])
            };
            let want: &[u8] = match expected {
                Expected::Unclipped => {
                    ensure!(
                        pixel == INK || pixel == BLACK,
                        "{name}: non-constant geometry pixel {i}"
                    );
                    pixel
                }
                Expected::Clip { unclipped, rect } => {
                    let base = self
                        .unclipped
                        .get(unclipped)
                        .ok_or_else(|| anyhow::anyhow!("missing unclipped geometry"))?;
                    let sample = &base[i * 4..i * 4 + 4];
                    let want = if inside(rect) { sample } else { &BLACK };
                    changed += usize::from(want != sample);
                    want
                }
                Expected::Stencil {
                    inner,
                    outer,
                    color,
                } => {
                    if inside(inner) && !inside(outer) && inside(color) {
                        &INK
                    } else {
                        &BLACK
                    }
                }
            };
            ensure!(
                pixel == want,
                "{name}: exact clip pixel {i} differs: {pixel:?} != {want:?}"
            );
            colored += usize::from(want == INK);
        }
        match expected {
            Expected::Unclipped => {
                ensure!(
                    colored > 0 && colored < actual.len() / 4,
                    "{name}: no meaningful geometry coverage"
                );
                self.unclipped.insert(index, actual.to_vec());
            }
            Expected::Clip { unclipped, .. } => {
                ensure!(
                    colored > 0 && changed > 0,
                    "{name}: clip control did not exercise the boundary"
                );
                if matches!(*name, "shear_left_out" | "rotation_near_out") {
                    ensure!(
                        colored == self.coverage[unclipped + 1],
                        "{name}: outward shift must preserve exact-edge coverage"
                    );
                } else if matches!(*name, "shear_left_in" | "rotation_near_in") {
                    ensure!(
                        colored < self.coverage[unclipped + 1],
                        "{name}: inward shift must remove edge coverage"
                    );
                }
            }
            Expected::Stencil { .. } => ensure!(
                (colored == 0) == matches!(*name, "empty_inner" | "empty_destination"),
                "{name}: generated stencil control is vacuous"
            ),
        }
        self.coverage.push(colored);
        println!(
            "[OK] exact clip control {name}: {colored} colored pixels, zero incorrect RGBA pixels"
        );
        Ok(())
    }
}

fn texture(rgba: [u8; 4]) -> EmoteDecodedTexture {
    EmoteDecodedTexture {
        width: 1,
        height: 1,
        rgba: Arc::new(rgba.to_vec()),
    }
}

fn frame(black: &ImageHandle, mut packet: EmoteRenderPacket, id: u64, version: u64) -> RenderFrame {
    packet.render_id = id;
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

pub(super) fn build(w: u32, h: u32) -> Result<(ImageManager, Vec<RenderFrame>, ClipVerifier)> {
    let mut images = ImageManager::new(std::env::temp_dir());
    let black = images.solid_rgba((0, 0, 0, 255));
    let (source, _) = build_emote_feature_matrix_packets(w, h)?;
    let mut base = source.as_ref().clone();
    base.rep_x = REP_X;
    base.rep_y = REP_Y;
    let mut frames = Vec::new();
    let mut checks = Vec::new();

    // A dyadic shear and a non-grid rotation/shear, with fractional viewport translation.
    let mut sprite = base
        .scene
        .sprites
        .iter()
        .find(|s| s.blend_mode == 16)
        .ok_or_else(|| anyhow::anyhow!("missing generated clip sprite"))?
        .clone();
    sprite.blend_mode = 0;
    sprite.center_x = 0.;
    sprite.center_y = 0.;
    sprite.width = w as f32 * 0.75;
    sprite.height = h as f32 * 0.75;
    sprite.opacity = 1.;
    sprite.corner_colors = [u32::MAX; 4];
    sprite.texture_width = 1;
    sprite.texture_height = 1;
    let mut geometry = base.clone();
    geometry.textures = Arc::new(HashMap::from([(
        sprite.texture_resource_index,
        texture(INK),
    )]));
    let rect = [
        -(w as f32) / 4. + REP_X,
        -(h as f32) / 4. - REP_Y,
        REP_X,
        h as f32 / 4. - REP_Y,
    ];
    for rotation in [false, true] {
        let mut geometry_sprite = sprite.clone();
        if rotation {
            geometry_sprite.rotation_degrees = 27.5;
            geometry_sprite.world_transform = [1., 0.17, -0.21, 0.93, 11.25, -6.5];
        } else {
            geometry_sprite.world_transform = [1., 0.125, 0.25, 1., 0.25, -0.125];
        }
        let unclipped = frames.len();
        let name = if rotation {
            "rotation_unclipped"
        } else {
            "shear_unclipped"
        };
        let control_rects = [
            (name, None),
            (
                if rotation {
                    "rotation_exact"
                } else {
                    "shear_exact"
                },
                Some(rect),
            ),
            (
                if rotation {
                    "rotation_near_out"
                } else {
                    "shear_left_out"
                },
                Some(if rotation {
                    [rect[0], rect[1], rect[2] + 1. / 65536., rect[3]]
                } else {
                    [rect[0] - 0.5, rect[1], rect[2], rect[3]]
                }),
            ),
            (
                if rotation {
                    "rotation_near_in"
                } else {
                    "shear_left_in"
                },
                Some(if rotation {
                    [rect[0], rect[1], rect[2] - 1. / 65536., rect[3]]
                } else {
                    [rect[0] + 0.5, rect[1], rect[2], rect[3]]
                }),
            ),
        ];
        for (name, clip) in control_rects {
            let mut packet = geometry.clone();
            let mut sp = geometry_sprite.clone();
            sp.draw_frame_info.clip_rect = clip;
            let scene = Arc::make_mut(&mut packet.scene);
            scene.sprites = vec![sp.clone()];
            scene.draw_frame_info = vec![sp.draw_frame_info.clone()];
            scene.layer_states.retain(|s| {
                s.draw_frame_info.native_draw_key == sp.draw_frame_info.native_draw_key
            });
            ensure!(
                scene.layer_states.len() == 1,
                "generated geometry layer state"
            );
            scene.layer_states[0].draw_frame_info = sp.draw_frame_info.clone();
            checks.push((
                name,
                clip.map_or(Expected::Unclipped, |rect| Expected::Clip {
                    unclipped,
                    rect,
                }),
            ));
            frames.push(frame(&black, packet, 800, 100 + frames.len() as u64));
        }
    }

    // Full target geometry makes the exact expected stencil membership
    // (phase 1 increments, phase 2 decrements) independent of sampling.
    let inner = base
        .scene
        .sprites
        .iter()
        .find(|s| s.draw_frame_info.stencil_phase == 1)
        .ok_or_else(|| anyhow::anyhow!("missing inner stencil"))?
        .clone();
    let outer = base
        .scene
        .sprites
        .iter()
        .find(|s| s.draw_frame_info.stencil_phase == 2)
        .ok_or_else(|| anyhow::anyhow!("missing outer stencil"))?
        .clone();
    let color = base
        .scene
        .sprites
        .iter()
        .find(|s| {
            s.draw_frame_info.stencil_parent_native_key.as_ref()
                == Some(&outer.draw_frame_info.native_draw_key)
                && s.draw_frame_info.stencil_phase == 0
        })
        .ok_or_else(|| anyhow::anyhow!("missing stenciled color"))?
        .clone();
    ensure!(
        inner.texture_resource_index == outer.texture_resource_index
            && inner.texture_resource_index != color.texture_resource_index
    );
    base.textures = Arc::new(HashMap::from([
        (inner.texture_resource_index, texture([255; 4])),
        (color.texture_resource_index, texture(INK)),
    ]));
    let full = [-1.0e30, -1.0e30, 1.0e30, 1.0e30];
    let empty = [w as f32 * 2., 0., w as f32 * 3., 1.];
    let inverted = [10., 0., -10., h as f32];
    let inner_half = [-1.0e30, -1.0e30, REP_X, 1.0e30];
    let outer_stripe = [
        -(w as f32) / 4. + REP_X,
        -(h as f32) / 4. - REP_Y,
        -(w as f32) / 8. + REP_X,
        h as f32 / 4. - REP_Y,
    ];
    let dest = [
        -1.0e30,
        -(h as f32) / 4. - REP_Y,
        1.0e30,
        h as f32 / 4. - REP_Y,
    ];
    for (name, ii, oo, cc) in [
        ("stencil_all_three", inner_half, outer_stripe, dest),
        ("empty_inner", empty, outer_stripe, dest),
        ("empty_destination", inner_half, outer_stripe, empty),
        ("inverted_outer", full, inverted, dest),
    ] {
        let mut packet = base.clone();
        let mut sprites = vec![inner.clone(), outer.clone(), color.clone()];
        for (sp, clip) in sprites.iter_mut().zip([ii, oo, cc]) {
            sp.visible = true;
            sp.center_x = REP_X + 0.5;
            sp.center_y = -REP_Y + 0.5;
            sp.width = w as f32;
            sp.height = h as f32;
            sp.scale_x = 1.;
            sp.scale_y = 1.;
            sp.rotation_degrees = 0.;
            sp.world_transform = [1., 0., 0., 1., 0., 0.];
            sp.opacity = 1.;
            sp.corner_colors = [u32::MAX; 4];
            sp.blend_mode = 0;
            sp.texture_width = 1;
            sp.texture_height = 1;
            sp.feedback_history = false;
            sp.draw_frame_info.clip_rect = Some(clip);
            sp.draw_frame_info.stencil_wipe_enabled = false;
        }
        let scene = Arc::make_mut(&mut packet.scene);
        scene.draw_frame_info = sprites.iter().map(|s| s.draw_frame_info.clone()).collect();
        scene.layer_states.retain(|s| {
            sprites
                .iter()
                .any(|sp| sp.draw_frame_info.native_draw_key == s.draw_frame_info.native_draw_key)
        });
        for state in &mut scene.layer_states {
            state.draw_frame_info = sprites
                .iter()
                .find(|s| {
                    s.draw_frame_info.native_draw_key == state.draw_frame_info.native_draw_key
                })
                .ok_or_else(|| anyhow::anyhow!("generated stencil state"))?
                .draw_frame_info
                .clone();
        }
        scene.sprites = sprites;
        let draws = plan_emote_draws(&packet);
        ensure!(
            draws.len() == 1
                && (
                    draws[0].stencil_initial_reference,
                    draws[0].stencil_final_reference
                ) == (1, 2)
                && draws[0].stencil_groups.iter().map(|g| g.phase).eq([1, 2])
                && draws[0].stencil_groups.iter().all(|g| g.sources.len() == 1),
            "invalid generated two-phase stencil fixture"
        );
        checks.push((
            name,
            Expected::Stencil {
                inner: ii,
                outer: oo,
                color: cc,
            },
        ));
        frames.push(frame(&black, packet, 900, 100 + frames.len() as u64));
    }
    ensure!(frames.len() == 12 && checks.len() == 12);
    Ok((
        images,
        frames,
        ClipVerifier {
            width: w,
            height: h,
            checks,
            unclipped: HashMap::new(),
            coverage: Vec::new(),
        },
    ))
}
