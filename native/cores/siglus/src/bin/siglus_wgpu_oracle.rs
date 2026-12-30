// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Real upstream `siglus_scene_vm::render::Renderer` (wgpu) pixel oracle.
//!
//! Instantiates unmodified upstream `siglus_scene_vm::render::Renderer` on a
//! host-owned non-sRGB offscreen wgpu target (Vulkan lavapipe in CI), renders a
//! deterministic 11-frame suite covering:
//!   - Frame 0: Opaque BG + Alpha FG + `ClipRect` (`dst_clip`)
//!   - Frame 1: `Add`, `Sub`, `Mul`, `Screen` blend modes
//!   - Frame 2: `Overlay` blend mode
//!   - Frame 3: Color transforms (`mono`, `reverse`, `bright`, `dark`, `color_rate`, `color_add`)
//!   - Frame 4: `WipeRenderPlan` crossfade (`wipe_type = 0`, asymmetric `progress = 0.25`) + `over`
//!   - Frame 5: `WipeRenderPlan` soft gradient mask wipe (`wipe_type = 900`, `option = [1]`, `progress = 0.5`)
//!   - Frame 6: 4-quadrant atlas + `src_clip` UV sub-rect + `scale_x` / `scale_y`
//!   - Frame 7: Per-sprite `mask_image_id` + `mask_mode = 1` + `alpha_test`
//!   - Frame 8: Anti-aliased bitmap font/glyph alpha texture + `color_rate` + `tr` + `dst_clip`
//!   - Frame 9: Hard-edge mask wipe (`wipe_type = 900`, `option = [0]`, `progress = 0.35`)
//!   - Frame 10: Fixed FRONT wipe (`wipe_type = 1`) + `wipe.over` overlay

#[path = "support/emote_clip_cases.rs"]
mod emote_clip_cases;
#[path = "support/global_wipe_cases.rs"]
mod global_wipe_cases;
#[path = "support/texture_export.rs"]
mod texture_export;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use texture_export::TextureExporter;

use anyhow::{Context, Result, anyhow, bail};
use siglus_scene_vm::assets::RgbaImage;
use siglus_scene_vm::emote::SiglusEmoteRuntime;
use siglus_scene_vm::image_manager::{ImageHandle, ImageManager};
use siglus_scene_vm::layer::{
    ClipRect, RenderFrame, RenderSprite, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode,
    WipeRenderPlan,
};
use siglus_scene_vm::render::Renderer;
use siglus_scene_vm::runtime::FrameCaptureBackend;
use siglus_scene_vm::text_render::{FontCache, PositionedTextGlyph, TextStyle};
use urgal_siglus_core::render_backend::RenderFrameCache;
use urgal_siglus_core::synthetic_psb::{
    build_emote_feature_matrix_packets, build_synthetic_emote_psb_mdf,
};

const WIDTH: u32 = 64;
const HEIGHT: u32 = 48;

fn make_rect_sprite(
    img: ImageHandle,
    x: i32,
    y: i32,
    w: u32,
    h: u32,
    blend: SpriteBlend,
) -> Sprite {
    Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: w,
            height: h,
        },
        x,
        y,
        image_id: Some(img),
        blend,
        ..Sprite::default()
    }
}

fn make_horizontal_gradient_mask(w: u32, h: u32) -> RgbaImage {
    let mut rgba = vec![0u8; (w as usize) * (h as usize) * 4];
    for y in 0..h {
        for x in 0..w {
            let v = if w > 1 {
                ((x * 255) / (w - 1)) as u8
            } else {
                255
            };
            let idx = ((y * w + x) as usize) * 4;
            rgba[idx] = v;
            rgba[idx + 1] = v;
            rgba[idx + 2] = v;
            rgba[idx + 3] = 255;
        }
    }
    RgbaImage {
        width: w,
        height: h,
        center_x: 0,
        center_y: 0,
        rgba,
    }
}

fn make_quadrant_atlas(w: u32, h: u32) -> RgbaImage {
    let mut rgba = vec![0u8; (w as usize) * (h as usize) * 4];
    let hw = w / 2;
    let hh = h / 2;
    for y in 0..h {
        for x in 0..w {
            let px: [u8; 4] = match (x < hw, y < hh) {
                (true, true) => [220, 40, 40, 255],
                (false, true) => [40, 210, 80, 255],
                (true, false) => [50, 90, 230, 255],
                (false, false) => [235, 200, 45, 255],
            };
            let idx = ((y * w + x) as usize) * 4;
            rgba[idx..idx + 4].copy_from_slice(&px);
        }
    }
    RgbaImage {
        width: w,
        height: h,
        center_x: 0,
        center_y: 0,
        rgba,
    }
}

fn make_sprite_mask(w: u32, h: u32) -> RgbaImage {
    let mut rgba = vec![0u8; (w as usize) * (h as usize) * 4];
    let third = w / 3;
    for y in 0..h {
        for x in 0..w {
            let px: [u8; 4] = if x < third {
                [255, 255, 255, 255]
            } else if x < third * 2 {
                [180, 180, 180, 140]
            } else {
                [0, 0, 0, 0]
            };
            let idx = ((y * w + x) as usize) * 4;
            rgba[idx..idx + 4].copy_from_slice(&px);
        }
    }
    RgbaImage {
        width: w,
        height: h,
        center_x: 0,
        center_y: 0,
        rgba,
    }
}

/// Decode a deterministic 64x48 YUV420p (I420) SMPTE-style video frame into BT.601 RGBA8,
/// matching Siglus OMV / Theora movie frame upload into `ImageManager`.
fn make_video_yuv420_frame(width: u32, height: u32) -> RgbaImage {
    let w = width as usize;
    let h = height as usize;
    let uv_w = w / 2;
    let uv_h = h / 2;
    let mut y_plane = vec![16u8; w * h];
    let mut u_plane = vec![128u8; uv_w * uv_h];
    let mut v_plane = vec![128u8; uv_w * uv_h];

    // 4 vertical color bars + bottom luminance ramp in YUV420p.
    let bars: [(u8, u8, u8); 4] = [
        (210, 128, 128), // light gray
        (180, 44, 142),  // yellow
        (145, 166, 44),  // cyan
        (107, 84, 212),  // crimson
    ];
    for py in 0..h {
        for px in 0..w {
            let idx = (px * 4 / w).min(3);
            let y_val = if py >= h * 3 / 4 {
                (16 + (px * 219 / w.max(1))) as u8
            } else {
                bars[idx].0
            };
            y_plane[py * w + px] = y_val;
        }
    }
    for uy in 0..uv_h {
        for ux in 0..uv_w {
            let idx = (ux * 4 / uv_w.max(1)).min(3);
            let (u_val, v_val) = if uy >= uv_h * 3 / 4 {
                (128, 128)
            } else {
                (bars[idx].1, bars[idx].2)
            };
            u_plane[uy * uv_w + ux] = u_val;
            v_plane[uy * uv_w + ux] = v_val;
        }
    }

    let mut rgba = vec![0u8; w * h * 4];
    for py in 0..h {
        for px in 0..w {
            let y = f32::from(y_plane[py * w + px]) - 16.0;
            let u = f32::from(u_plane[(py / 2) * uv_w + (px / 2)]) - 128.0;
            let v = f32::from(v_plane[(py / 2) * uv_w + (px / 2)]) - 128.0;
            let r = (1.164 * y + 1.596 * v).round().clamp(0.0, 255.0) as u8;
            let g = (1.164 * y - 0.392 * u - 0.813 * v)
                .round()
                .clamp(0.0, 255.0) as u8;
            let b = (1.164 * y + 2.017 * u).round().clamp(0.0, 255.0) as u8;
            let idx = (py * w + px) * 4;
            rgba[idx..idx + 4].copy_from_slice(&[r, g, b, 255]);
        }
    }
    RgbaImage {
        width,
        height,
        center_x: 0,
        center_y: 0,
        rgba,
    }
}

/// Rasterize real TrueType base text + Ruby (furigana) annotations through upstream
/// `siglus_scene_vm::text_render::TextRenderer::render_positioned_glyphs_into`.
fn build_real_ruby_text_image(images: &mut ImageManager) -> ImageHandle {
    let font_candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
    ];
    for candidate in font_candidates {
        if Path::new(candidate).is_file() {
            let _ = game_fs::add_host_font_path(candidate);
            break;
        }
    }
    let mut renderer = FontCache::new();
    let _loaded = renderer.load_for_project(Path::new("."));

    let base_style = TextStyle {
        color: (255, 255, 255),
        shadow_color: (16, 16, 24),
        fuchi_color: (0, 0, 0),
        shadow_mode: 3,
        shadow: true,
        fuchi: true,
        bold: false,
    };
    let ruby_style = TextStyle {
        color: (255, 224, 96),
        shadow_color: (0, 0, 0),
        fuchi_color: (24, 16, 0),
        shadow_mode: 2,
        shadow: false,
        fuchi: true,
        bold: false,
    };

    let glyphs = vec![
        // Ruby (furigana) row centered directly above base characters
        PositionedTextGlyph {
            ch: 'r',
            x: 8,
            y: 6,
            size: 9.0,
            vertical: false,
            style: ruby_style,
        },
        PositionedTextGlyph {
            ch: 'u',
            x: 16,
            y: 6,
            size: 9.0,
            vertical: false,
            style: ruby_style,
        },
        PositionedTextGlyph {
            ch: 'b',
            x: 24,
            y: 6,
            size: 9.0,
            vertical: false,
            style: ruby_style,
        },
        PositionedTextGlyph {
            ch: 'y',
            x: 32,
            y: 6,
            size: 9.0,
            vertical: false,
            style: ruby_style,
        },
        // Base text row with outline (fuchi) + shadow
        PositionedTextGlyph {
            ch: 'A',
            x: 6,
            y: 18,
            size: 18.0,
            vertical: false,
            style: base_style,
        },
        PositionedTextGlyph {
            ch: 'B',
            x: 22,
            y: 18,
            size: 18.0,
            vertical: false,
            style: base_style,
        },
        PositionedTextGlyph {
            ch: 'C',
            x: 38,
            y: 18,
            size: 18.0,
            vertical: false,
            style: base_style,
        },
    ];

    if let Some(rendered) = renderer.render_positioned_glyphs_into(images, None, &glyphs, 60, 42) {
        rendered.image
    } else {
        images.insert_image(make_glyph_bitmap())
    }
}

fn make_glyph_bitmap() -> RgbaImage {
    const GW: u32 = 16;
    const GH: u32 = 16;
    // Deterministic 16x16 anti-aliased glyph bitmap ('A'-like stroke with 4 alpha levels).
    let rows: [&str; 16] = [
        "................",
        "......+##+......",
        ".....+#++#+.....",
        "....+#+..+#+....",
        "...+#+....+#+...",
        "...+#+....+#+...",
        "..+#+......+#+..",
        "..+#++++++++#+..",
        "..+#++++++++#+..",
        "..+#+......+#+..",
        "..+#+......+#+..",
        "..+#+......+#+..",
        "..+#+......+#+..",
        "..+#+......+#+..",
        "................",
        "................",
    ];
    let mut rgba = vec![0u8; (GW as usize) * (GH as usize) * 4];
    for (y, row) in rows.iter().enumerate() {
        for (x, ch) in row.bytes().enumerate() {
            let a: u8 = match ch {
                b'#' => 255,
                b'+' => 160,
                _ => 0,
            };
            let idx = (y * (GW as usize) + x) * 4;
            rgba[idx] = 255;
            rgba[idx + 1] = 255;
            rgba[idx + 2] = 255;
            rgba[idx + 3] = a;
        }
    }
    RgbaImage {
        width: GW,
        height: GH,
        center_x: 0,
        center_y: 0,
        rgba,
    }
}

fn build_test_suite() -> (ImageManager, Vec<ImageHandle>, Vec<RenderFrame>) {
    let mesh_project_dir = env::temp_dir().join("urgal_siglus_wgpu_oracle_mesh");
    let mesh_x_dir = mesh_project_dir.join("x");
    let _ = fs::create_dir_all(&mesh_x_dir);
    // Perspective-tilted 3D textured quad (CW front-facing in D3D9 LH NDC).
    let quad_3d_obj = concat!(
        "v -42.0 30.0 -20.0\n",
        "v 42.0 30.0 -20.0\n",
        "v 34.0 -28.0 35.0\n",
        "v -34.0 -28.0 35.0\n",
        "vt 0.0 1.0\n",
        "vt 1.0 1.0\n",
        "vt 1.0 0.0\n",
        "vt 0.0 0.0\n",
        "vn 0.0 0.0 -1.0\n",
        "f 1/1/1 2/2/1 3/3/1\n",
        "f 1/1/1 3/3/1 4/4/1\n",
    );
    let _ = fs::write(mesh_x_dir.join("quad_3d.obj"), quad_3d_obj);
    let mut images = ImageManager::new(mesh_project_dir);
    let bg_slate = images.solid_rgba((48, 64, 96, 255));
    let fg_coral = images.solid_rgba((220, 80, 60, 160));
    let fg_mint = images.solid_rgba((60, 200, 140, 192));
    let fg_gold = images.solid_rgba((230, 190, 50, 180));
    let fg_violet = images.solid_rgba((150, 90, 210, 200));
    let fg_cyan = images.solid_rgba((80, 180, 220, 255));
    let fg_warm = images.solid_rgba((210, 130, 70, 255));
    let grad_mask = images.insert_image(make_horizontal_gradient_mask(WIDTH, HEIGHT));
    let quad_atlas = images.insert_image(make_quadrant_atlas(16, 16));
    let sp_mask = images.insert_image(make_sprite_mask(24, 24));
    let glyph_a = images.insert_image(make_glyph_bitmap());

    let mut handles = vec![
        bg_slate.clone(),
        fg_coral.clone(),
        fg_mint.clone(),
        fg_gold.clone(),
        fg_violet.clone(),
        fg_cyan.clone(),
        fg_warm.clone(),
        grad_mask.clone(),
        quad_atlas.clone(),
        sp_mask.clone(),
        glyph_a.clone(),
    ];

    let full_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(bg_slate.clone()),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };

    // Frame 0: Opaque BG + Alpha-blended FG + ClipRect.
    let mut clipped_fg = make_rect_sprite(fg_coral.clone(), 8, 6, 32, 24, SpriteBlend::Normal);
    clipped_fg.dst_clip = Some(ClipRect {
        left: 12,
        top: 10,
        right: 36,
        bottom: 26,
    });
    let f0_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, clipped_fg),
    ];

    // Frame 1: Add, Sub, Mul, Screen blend modes.
    let f1_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(
            None,
            None,
            1,
            1,
            make_rect_sprite(fg_coral.clone(), 4, 4, 24, 18, SpriteBlend::Add),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            2,
            2,
            make_rect_sprite(fg_mint.clone(), 32, 4, 24, 18, SpriteBlend::Sub),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            3,
            3,
            make_rect_sprite(fg_gold.clone(), 4, 26, 24, 18, SpriteBlend::Mul),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            4,
            4,
            make_rect_sprite(fg_violet.clone(), 32, 26, 24, 18, SpriteBlend::Screen),
        ),
    ];

    // Frame 2: Real Overlay blend mode.
    let f2_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(
            None,
            None,
            1,
            1,
            make_rect_sprite(fg_cyan.clone(), 10, 8, 44, 32, SpriteBlend::Normal),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            2,
            2,
            make_rect_sprite(fg_gold.clone(), 18, 12, 28, 24, SpriteBlend::Overlay),
        ),
    ];

    // Frame 3: Color transforms (mono, reverse, bright, dark, color_rate, color_add).
    let mut sp_mono = make_rect_sprite(fg_warm.clone(), 4, 4, 16, 18, SpriteBlend::Normal);
    sp_mono.mono = 255;
    let mut sp_rev = make_rect_sprite(fg_cyan.clone(), 24, 4, 16, 18, SpriteBlend::Normal);
    sp_rev.reverse = 255;
    let mut sp_bright = make_rect_sprite(fg_mint.clone(), 44, 4, 16, 18, SpriteBlend::Normal);
    sp_bright.bright = 128;
    let mut sp_dark = make_rect_sprite(fg_gold.clone(), 4, 26, 16, 18, SpriteBlend::Normal);
    sp_dark.dark = 128;
    let mut sp_crate = make_rect_sprite(fg_violet.clone(), 24, 26, 16, 18, SpriteBlend::Normal);
    sp_crate.color_rate = 128;
    sp_crate.color_r = 255;
    sp_crate.color_g = 64;
    sp_crate.color_b = 32;
    let mut sp_cadd = make_rect_sprite(bg_slate.clone(), 44, 26, 16, 18, SpriteBlend::Normal);
    sp_cadd.color_add_r = 80;
    sp_cadd.color_add_g = 40;
    sp_cadd.color_add_b = 20;

    let f3_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, sp_mono),
        RenderSprite::with_sorter(None, None, 2, 2, sp_rev),
        RenderSprite::with_sorter(None, None, 3, 3, sp_bright),
        RenderSprite::with_sorter(None, None, 4, 4, sp_dark),
        RenderSprite::with_sorter(None, None, 5, 5, sp_crate),
        RenderSprite::with_sorter(None, None, 6, 6, sp_cadd),
    ];

    // Frame 4: Asymmetric WipeRenderPlan crossfade (progress = 0.32) + wipe.over badge.
    // Uses 0.32 rather than 0.25 to avoid landing all 3 RGB channels on exact .5 UNORM8 tie-breaks.
    let curr_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(fg_warm.clone()),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };
    let next_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(fg_cyan.clone()),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };
    let over_badge = make_rect_sprite(fg_coral.clone(), 44, 30, 14, 12, SpriteBlend::Normal);
    let f4_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone())],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg.clone())],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg.clone())],
        over: vec![RenderSprite::with_sorter(
            None,
            None,
            10,
            10,
            over_badge.clone(),
        )],
        wipe_type: 0,
        option: Vec::new(),
        progress: 0.32,
        mask_image_id: None,
        random_seed: 1,
    };

    // Frame 5: Soft gradient mask wipe (wipe_type = 900, option = [1] -> fade=0.5, progress = 0.5).
    let f5_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone())],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg.clone())],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg.clone())],
        over: vec![RenderSprite::with_sorter(None, None, 10, 10, over_badge)],
        wipe_type: 900,
        option: vec![1],
        progress: 0.5,
        mask_image_id: Some(grad_mask.clone()),
        random_seed: 2,
    };

    // Frame 6: 4-quadrant atlas + src_clip UV sub-rect + scale_x / scale_y.
    let mut sp_atlas_full = make_rect_sprite(quad_atlas.clone(), 4, 4, 16, 16, SpriteBlend::Normal);
    sp_atlas_full.scale_x = 1.0;
    sp_atlas_full.scale_y = 1.0;

    let mut sp_atlas_clipped =
        make_rect_sprite(quad_atlas.clone(), 16, 10, 16, 16, SpriteBlend::Normal);
    sp_atlas_clipped.src_clip = Some(ClipRect {
        left: 8,
        top: 0,
        right: 16,
        bottom: 16,
    });
    sp_atlas_clipped.scale_x = 2.0;
    sp_atlas_clipped.scale_y = 1.5;

    let f6_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, sp_atlas_full),
        RenderSprite::with_sorter(None, None, 2, 2, sp_atlas_clipped),
    ];

    // Frame 7: Per-sprite mask_image_id + mask_mode = 1 + alpha_test.
    let mut sp_masked = make_rect_sprite(fg_warm.clone(), 12, 8, 24, 24, SpriteBlend::Normal);
    sp_masked.mask_image_id = Some(sp_mask);
    sp_masked.mask_offset_x = 12;
    sp_masked.mask_offset_y = 8;
    sp_masked.alpha_test = true;

    let mut sp_luma_alpha = make_rect_sprite(fg_gold, 40, 12, 18, 20, SpriteBlend::Normal);
    sp_luma_alpha.mask_mode = 1;

    let f7_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, sp_masked),
        RenderSprite::with_sorter(None, None, 2, 2, sp_luma_alpha),
    ];

    // Frame 8: Bitmap font/glyph alpha texture + color_rate tint + tr + dst_clip text box.
    let mut glyph_1 = make_rect_sprite(glyph_a.clone(), 8, 12, 16, 16, SpriteBlend::Normal);
    glyph_1.color_rate = 255;
    glyph_1.color_r = 255;
    glyph_1.color_g = 220;
    glyph_1.color_b = 90;

    let mut glyph_2 = make_rect_sprite(glyph_a, 28, 12, 16, 16, SpriteBlend::Normal);
    glyph_2.color_rate = 255;
    glyph_2.color_r = 120;
    glyph_2.color_g = 240;
    glyph_2.color_b = 255;
    glyph_2.tr = 192;
    glyph_2.dst_clip = Some(ClipRect {
        left: 28,
        top: 12,
        right: 38,
        bottom: 24,
    });

    let f8_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, glyph_1),
        RenderSprite::with_sorter(None, None, 2, 2, glyph_2),
    ];

    // Frame 9: Hard-edge mask wipe (wipe_type = 900, option = [0] -> fade=0.0, progress = 0.35).
    let f9_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone())],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg.clone())],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg.clone())],
        over: Vec::new(),
        wipe_type: 900,
        option: vec![0],
        progress: 0.35,
        mask_image_id: Some(grad_mask),
        random_seed: 3,
    };

    // Frame 10: Fixed FRONT wipe (wipe_type = 1) with wipe.over.
    let over_mint = make_rect_sprite(fg_mint, 6, 6, 16, 12, SpriteBlend::Normal);
    let f10_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone())],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg)],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg)],
        over: vec![RenderSprite::with_sorter(None, None, 5, 5, over_mint)],
        wipe_type: 1,
        option: Vec::new(),
        progress: 0.5,
        mask_image_id: None,
        random_seed: 4,
    };

    // Frame 11: Real 3D perspective-tilted mesh (.obj) rendered via upstream wgpu sprite.wgsl.
    let mut mesh_sp = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: WIDTH,
            height: HEIGHT,
        },
        image_id: Some(quad_atlas),
        blend: SpriteBlend::Normal,
        mesh_kind: 1,
        mesh_file_name: Some("quad_3d.obj".to_string()),
        camera_enabled: true,
        camera_eye: [0.0, 0.0, -200.0],
        camera_target: [0.0, 0.0, 0.0],
        camera_up: [0.0, 1.0, 0.0],
        camera_view_angle_deg: 45.0,
        light_enabled: false,
        ..Sprite::default()
    };
    mesh_sp.alpha_blend = false;
    let f11_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, mesh_sp),
    ];

    // Frame 12 & 13: Synthetic MDF-wrapped PSB v3 loaded through unmodified upstream
    // SiglusEmoteRuntime::from_psb_bytes -> EmoteRenderPacket -> upstream wgpu EmoteCompositor.
    let synthetic_psb_mdf = build_synthetic_emote_psb_mdf();
    let mut emote_rt = SiglusEmoteRuntime::from_psb_bytes(&synthetic_psb_mdf, None)
        .expect("synthetic MDF PSB must load in upstream SiglusEmoteRuntime");
    let emote_pkt_0 = emote_rt.packet(i64::from(WIDTH), i64::from(HEIGHT), 0, 0, false);
    let mut emote_sp_0 = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: WIDTH,
            height: HEIGHT,
        },
        blend: SpriteBlend::Normal,
        emote_render: Some(emote_pkt_0),
        ..Sprite::default()
    };
    emote_sp_0.alpha_blend = true;
    let f12_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, emote_sp_0),
    ];

    emote_rt
        .progress_ms(250)
        .expect("emote progress_ms(250) must succeed");
    emote_rt
        .play_timeline("talk", 0)
        .expect("emote play_timeline(talk) must succeed");
    emote_rt
        .set_face_talk(0.75)
        .expect("emote set_face_talk(0.75) must succeed");
    emote_rt
        .progress_ms(125)
        .expect("emote progress_ms(125) must succeed");
    let emote_pkt_1 = emote_rt.packet(i64::from(WIDTH), i64::from(HEIGHT), 0, 0, false);
    let mut emote_sp_1 = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: WIDTH,
            height: HEIGHT,
        },
        blend: SpriteBlend::Normal,
        emote_render: Some(emote_pkt_1),
        ..Sprite::default()
    };
    emote_sp_1.alpha_blend = true;
    let f13_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, emote_sp_1),
    ];

    // Frame 14 & 15: High-order E-mote feature matrix (all 6 native blend modes 0..=5,
    // rgb_mul_2 + clip_rect, nested inner+outer stencil + wipe, and Frame 15 feedback_history).
    let (matrix_pkt_a, matrix_pkt_b) = build_emote_feature_matrix_packets(WIDTH, HEIGHT)
        .expect("emote feature matrix packets must build");
    let mut emote_sp_a = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: WIDTH,
            height: HEIGHT,
        },
        blend: SpriteBlend::Normal,
        emote_render: Some(matrix_pkt_a),
        ..Sprite::default()
    };
    emote_sp_a.alpha_blend = true;
    let f14_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, emote_sp_a),
    ];

    let mut emote_sp_b = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: WIDTH,
            height: HEIGHT,
        },
        blend: SpriteBlend::Normal,
        emote_render: Some(matrix_pkt_b),
        ..Sprite::default()
    };
    emote_sp_b.alpha_blend = true;
    let f15_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, emote_sp_b),
    ];

    // Frame 16: YUV420p -> BT.601 RGBA8 movie video frame + translucent HUD subtitle overlay.
    let video_handle = images.insert_image(make_video_yuv420_frame(WIDTH, HEIGHT));
    handles.push(video_handle.clone());
    let video_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(video_handle),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };
    let mut subtitle_bar = make_rect_sprite(
        images.solid_rgba((12, 18, 36, 255)),
        4,
        34,
        56,
        10,
        SpriteBlend::Normal,
    );
    subtitle_bar.tr = 200;
    subtitle_bar.dst_clip = Some(ClipRect {
        left: 6,
        top: 34,
        right: 58,
        bottom: 44,
    });
    if let Some(id) = subtitle_bar.image_id.clone() {
        handles.push(id);
    }
    let f16_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, video_bg),
        RenderSprite::with_sorter(None, None, 1, 1, subtitle_bar),
    ];

    // Frame 17: Real upstream TextRenderer (TrueType) base glyphs + Ruby (furigana) layout.
    let ruby_handle = build_real_ruby_text_image(&mut images);
    handles.push(ruby_handle.clone());
    let mut ruby_sp = make_rect_sprite(ruby_handle, 2, 3, 60, 42, SpriteBlend::Normal);
    ruby_sp.tr = 255;
    ruby_sp.dst_clip = Some(ClipRect {
        left: 2,
        top: 3,
        right: 62,
        bottom: 45,
    });
    let f17_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg),
        RenderSprite::with_sorter(None, None, 1, 1, ruby_sp),
    ];

    let mut frames = vec![
        RenderFrame::ordinary(f0_sprites),
        RenderFrame::ordinary(f1_sprites),
        RenderFrame::ordinary(f2_sprites),
        RenderFrame::ordinary(f3_sprites),
        RenderFrame {
            sprites: Vec::new(),
            wipe: Some(f4_wipe),
        },
        RenderFrame {
            sprites: Vec::new(),
            wipe: Some(f5_wipe),
        },
        RenderFrame::ordinary(f6_sprites),
        RenderFrame::ordinary(f7_sprites),
        RenderFrame::ordinary(f8_sprites),
        RenderFrame {
            sprites: Vec::new(),
            wipe: Some(f9_wipe),
        },
        RenderFrame {
            sprites: Vec::new(),
            wipe: Some(f10_wipe),
        },
        RenderFrame::ordinary(f11_sprites),
        RenderFrame::ordinary(f12_sprites),
        RenderFrame::ordinary(f13_sprites),
        RenderFrame::ordinary(f14_sprites),
        RenderFrame::ordinary(f15_sprites),
        RenderFrame::ordinary(f16_sprites),
        RenderFrame::ordinary(f17_sprites),
    ];

    // Frames 18–22: raw alpha_blend=false still requires compositing for
    // uniform alpha, transparency and a resolved mask. The opaque and
    // texture-alpha-only controls retain the raw replacement pipeline.
    let alpha_bg = images.solid_rgba((51, 85, 153, 255));
    let solid = images.solid_rgba((153, 34, 0, 255));
    let translucent = images.solid_rgba((153, 34, 0, 85));
    let alpha_mask = images.solid_rgba((255, 255, 255, 85));
    handles.extend([
        alpha_bg.clone(),
        solid.clone(),
        translucent.clone(),
        alpha_mask.clone(),
    ]);
    for (alpha, tr, mask, image) in [
        (255, 255, None, solid.clone()),
        (85, 255, None, solid.clone()),
        (255, 85, None, solid.clone()),
        (255, 255, Some(alpha_mask), solid),
        (255, 255, None, translucent),
    ] {
        let bg = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(alpha_bg.clone()),
            ..Sprite::default()
        };
        let fg = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(image),
            alpha_blend: false,
            alpha,
            tr,
            mask_image_id: mask,
            ..Sprite::default()
        };
        frames.push(RenderFrame::ordinary(vec![
            RenderSprite::with_sorter(None, None, 0, 0, bg),
            RenderSprite::with_sorter(None, None, 1, 1, fg),
        ]));
    }

    // Frames 23–24: a separate stationary UNDER makes the moving
    // partitions transparent outside their sprites. Basic crossfade mixes
    // those partitions alone; the masked wipe composites over white UNDER.
    let under_image = images.solid_rgba((255, 255, 255, 255));
    let current_image = images.solid_rgba((102, 204, 0, 255));
    let next_image = images.solid_rgba((0, 102, 204, 255));
    let mask = images.insert_image(make_horizontal_gradient_mask(WIDTH, HEIGHT));
    handles.extend([
        under_image.clone(),
        current_image.clone(),
        next_image.clone(),
        mask.clone(),
    ]);
    for kind in [0, 900] {
        let under = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(under_image.clone()),
            ..Sprite::default()
        };
        let current = make_rect_sprite(current_image.clone(), 4, 4, 32, 24, SpriteBlend::Normal);
        let next = make_rect_sprite(next_image.clone(), 20, 10, 36, 30, SpriteBlend::Normal);
        frames.push(RenderFrame {
            sprites: vec![],
            wipe: Some(WipeRenderPlan {
                under: vec![RenderSprite::new(None, None, under)],
                current: vec![RenderSprite::new(None, None, current)],
                next: vec![RenderSprite::new(None, None, next)],
                over: vec![],
                wipe_type: kind,
                progress: 0.5,
                option: vec![0],
                mask_image_id: (kind == 900).then(|| mask.clone()),
                random_seed: 0,
            }),
        });
    }

    // Frames 25–30: masked Mul's neutral premix precedes mask sampling,
    // luminance alpha override and final source-factor clamping. Include
    // zero-mask-alpha discard and unmasked negative controls.
    let mul_bg = images.solid_rgba((51, 85, 153, 255));
    let mul_src = images.solid_rgba((153, 34, 0, 255));
    let mul_black = images.solid_rgba((0, 0, 0, 255));
    let mul_bright = images.solid_rgba((255, 34, 0, 255));
    let mask_partial = images.solid_rgba((85, 255, 170, 85));
    let mask_zero_a = images.solid_rgba((85, 255, 170, 0));
    handles.extend([
        mul_bg.clone(),
        mul_src.clone(),
        mul_black.clone(),
        mul_bright.clone(),
        mask_partial.clone(),
        mask_zero_a.clone(),
    ]);
    for (image, mask, mode, test, add_r) in [
        (mul_src.clone(), Some(mask_partial.clone()), 2, false, 0),
        (mul_black, Some(mask_zero_a.clone()), 1, true, 0),
        (mul_src.clone(), Some(mask_zero_a.clone()), 2, false, 0),
        (mul_src.clone(), Some(mask_zero_a), 2, true, 0),
        (mul_bright, Some(mask_partial), 2, false, 255),
        (mul_src, None, 0, false, 0),
    ] {
        let bg = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(mul_bg.clone()),
            ..Sprite::default()
        };
        let fg = Sprite {
            visible: true,
            fit: SpriteFit::FullScreen,
            image_id: Some(image),
            blend: SpriteBlend::Mul,
            alpha: 85,
            mask_image_id: mask,
            mask_mode: mode,
            alpha_test: test,
            color_add_r: add_r,
            ..Sprite::default()
        };
        frames.push(RenderFrame::ordinary(vec![
            RenderSprite::with_sorter(None, None, 0, 0, bg),
            RenderSprite::with_sorter(None, None, 1, 1, fg),
        ]));
    }

    // Frames 31–44 exercise the consecutive Overlay backdrop contract,
    // including the upstream copy-pass uniform lifetime and independent wipe
    // partitions. These controls use only generated solid-color materials.
    let ov_bg = images.solid_rgba((51, 85, 153, 255));
    let ov_a = images.solid_rgba((255, 0, 255, 255));
    let ov_b = images.solid_rgba((0, 255, 0, 255));
    let ov_normal = images.solid_rgba((153, 51, 85, 255));
    let ov_white = images.solid_rgba((255, 255, 255, 255));
    let ov_zero_mask = images.solid_rgba((255, 255, 255, 0));
    let ov_transparent = images.solid_rgba((51, 85, 153, 85));
    handles.extend([
        ov_bg.clone(),
        ov_a.clone(),
        ov_b.clone(),
        ov_normal.clone(),
        ov_white.clone(),
        ov_zero_mask.clone(),
        ov_transparent.clone(),
    ]);
    let bg = |image: &ImageHandle| Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(image.clone()),
        ..Sprite::default()
    };
    let list = |sprites: Vec<Sprite>| {
        sprites
            .into_iter()
            .enumerate()
            .map(|(i, s)| RenderSprite::with_sorter(None, None, 0, i as i32, s))
            .collect::<Vec<_>>()
    };
    let mut a = make_rect_sprite(ov_a, 4, 4, 36, 28, SpriteBlend::Overlay);
    a.alpha = 170;
    let mut b = make_rect_sprite(ov_b.clone(), 15, 7, 36, 28, SpriteBlend::Overlay);
    b.alpha = 85;
    let normal = make_rect_sprite(ov_normal.clone(), 18, 8, 8, 8, SpriteBlend::Normal);
    let mut zero = b.clone();
    zero.alpha = 0;
    let mut raw_off = b.clone();
    raw_off.alpha_blend = false;
    let mut raw_bg = bg(&ov_transparent);
    raw_bg.alpha_blend = false;
    let mut empty_scissor = normal.clone();
    empty_scissor.dst_clip = Some(ClipRect {
        left: 70,
        top: 5,
        right: 80,
        bottom: 10,
    });
    let mut degenerate = normal.clone();
    degenerate.scale_x = 0.;
    let mut masked = b.clone();
    masked.mask_image_id = Some(ov_zero_mask);
    masked.mask_mode = 2;
    masked.alpha_test = true;
    let mut nonoverlap = make_rect_sprite(ov_b, 44, 4, 16, 20, SpriteBlend::Overlay);
    nonoverlap.alpha = 85;
    let mut empty_src = normal.clone();
    empty_src.src_clip = Some(ClipRect {
        left: 90,
        top: 90,
        right: 100,
        bottom: 100,
    });
    let mut colored_bg = bg(&ov_bg);
    colored_bg.color_rate = 255;
    colored_bg.color_r = 153;
    colored_bg.color_g = 51;
    colored_bg.color_b = 85;
    let mut omitted_degenerate_scissor = degenerate.clone();
    omitted_degenerate_scissor.dst_clip = empty_scissor.dst_clip;
    let mut omitted_degenerate_src = degenerate.clone();
    omitted_degenerate_src.src_clip = empty_src.src_clip;
    for sprites in [
        vec![bg(&ov_bg), a.clone(), b.clone()],
        vec![bg(&ov_bg), a.clone(), normal.clone(), b.clone()],
        vec![bg(&ov_bg), a.clone(), zero],
        vec![bg(&ov_bg), raw_off],
        vec![raw_bg, b.clone()],
        vec![bg(&ov_bg), a.clone(), empty_scissor, b.clone()],
        vec![bg(&ov_bg), a.clone(), degenerate, b.clone()],
        vec![bg(&ov_bg), a.clone(), masked],
        vec![bg(&ov_bg), a.clone(), nonoverlap],
        vec![bg(&ov_bg), a.clone(), empty_src, b.clone()],
        vec![b.clone()],
        vec![colored_bg, b.clone()],
    ] {
        frames.push(RenderFrame::ordinary(list(sprites)));
    }
    for over in [vec![b.clone()], vec![normal, b.clone()]] {
        frames.push(RenderFrame {
            sprites: vec![],
            wipe: Some(WipeRenderPlan {
                under: list(vec![bg(&ov_white)]),
                current: list(vec![bg(&ov_bg), a.clone(), b.clone()]),
                next: list(vec![bg(&ov_normal), b.clone(), a.clone()]),
                over: list(over),
                wipe_type: 1,
                progress: 0.5,
                option: vec![],
                mask_image_id: None,
                random_seed: 1,
            }),
        });
    }

    // Frames 45–46: an omitted clip wins over degenerate scale; the
    // upstream draw list does not contain the clipped-out normal sprite.
    for omitted in [omitted_degenerate_scissor, omitted_degenerate_src] {
        frames.push(RenderFrame::ordinary(list(vec![
            bg(&ov_bg),
            a.clone(),
            omitted,
            b.clone(),
        ])));
    }

    // Frames 47–52: Screen premultiplies RGB by the original alpha,
    // then applies the resolved mask. The fixed Screen equation consumes
    // that RGB even if the mask alpha is zero (unless alpha test discards).
    let screen_src = images.solid_rgba((225, 225, 0, 255));
    let screen_partial_mask = images.solid_rgba((85, 255, 170, 85));
    let screen_zero_alpha = images.solid_rgba((85, 255, 170, 0));
    handles.extend([
        screen_src.clone(),
        screen_partial_mask.clone(),
        screen_zero_alpha.clone(),
    ]);
    for (mask, mode, test) in [
        (Some(screen_partial_mask), 2, false),
        (Some(screen_zero_alpha.clone()), 2, false),
        (Some(screen_zero_alpha.clone()), 2, true),
        (Some(screen_zero_alpha.clone()), 1, true),
        (None, 0, false),
        (Some(screen_zero_alpha), 1, false),
    ] {
        let fg = Sprite {
            blend: SpriteBlend::Screen,
            alpha: 85,
            mask_image_id: mask,
            mask_mode: mode,
            alpha_test: test,
            ..bg(&screen_src)
        };
        frames.push(RenderFrame::ordinary(list(vec![bg(&ov_bg), fg])));
    }

    // Reuse the authored perspective-tilted mesh from frame 11. The
    // normalized quadrant pattern and geometry stay unchanged while the
    // source texture crosses the minification boundary.
    for dim in [8, 32] {
        let mut control = frames[11].clone();
        control.sprites[1].sprite.image_id =
            Some(images.insert_image(make_quadrant_atlas(dim, dim)));
        frames.push(control);
    }
    // Same mesh, RGBA gradients across quadrant boundaries: exercise mip
    // alpha as well as RGB in the existing replacement-alpha material.
    let mut alpha_atlas = make_quadrant_atlas(32, 32);
    for (i, pixel) in alpha_atlas
        .rgba
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .enumerate()
    {
        pixel[3] = match (i % 32 < 16, i / 32 < 16) {
            (true, true) => 48,
            (false, true) => 128,
            (true, false) => 192,
            (false, false) => 255,
        };
    }
    let mut alpha = frames[11].clone();
    alpha.sprites[1].sprite.image_id = Some(images.insert_image(alpha_atlas));
    frames.push(alpha);

    let mut untextured = frames[11].clone();
    untextured.sprites[1].sprite.image_id = None;
    frames.push(untextured);

    // Sample both axes outside [0,1] on the same geometry, using the
    // existing mesh clamp sampler rather than a separate UV path.
    let wide_uv_obj = quad_3d_obj
        .replace("vt 0.0 1.0", "vt -0.25 1.25")
        .replace("vt 1.0 1.0", "vt 1.25 1.25")
        .replace("vt 1.0 0.0", "vt 1.25 -0.25")
        .replace("vt 0.0 0.0", "vt -0.25 -0.25");
    fs::write(mesh_x_dir.join("quad_3d_wide_uv.obj"), wide_uv_obj)
        .expect("write generated clamped mesh UV control");
    let mut uv = frames[11].clone();
    uv.sprites[1].sprite.mesh_file_name = Some("quad_3d_wide_uv.obj".into());
    frames.push(uv);

    // Shift the same camera across the left viewport boundary. No change to
    // near-plane behavior, source texture, or depth ordering.
    let mut clipped = frames[11].clone();
    clipped.sprites[1].sprite.camera_eye[0] = 60.0;
    clipped.sprites[1].sprite.camera_target[0] = 60.0;
    frames.push(clipped);

    (images, handles, frames)
}

#[derive(Clone, Copy)]
enum OracleSuite {
    Standard,
    ClipControls(u32, u32),
    StencilAlphaControls,
    GlobalWipeControls(u32, u32),
    GlobalWipeLifecycle(u32, u32),
    BasicWipeCpuControls(u32, u32),
    TransparentAlphaControls(i32),
}

impl OracleSuite {
    fn dimensions(self) -> (u32, u32) {
        match self {
            Self::ClipControls(width, height)
            | Self::GlobalWipeControls(width, height)
            | Self::GlobalWipeLifecycle(width, height)
            | Self::BasicWipeCpuControls(width, height) => (width, height),
            Self::Standard | Self::StencilAlphaControls | Self::TransparentAlphaControls(..) => {
                (WIDTH, HEIGHT)
            }
        }
    }
}

struct OracleApp {
    out_dir: PathBuf,
    suite: OracleSuite,
}

impl OracleApp {
    fn execute_render(&self) -> Result<()> {
        fs::create_dir_all(&self.out_dir)
            .with_context(|| format!("create output dir {}", self.out_dir.display()))?;

        let (width, height) = self.suite.dimensions();
        // Use upstream's real embedded renderer with an owned attachment.
        // No window, display server, leaked surface or alternative renderer.
        let instance =
            wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            apply_limit_buckets: false,
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
        }))
        .context("initialize upstream wgpu adapter")?;
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            required_features: wgpu::Features::empty(),
            required_limits: wgpu::Limits::default(),
            ..Default::default()
        }))
        .context("initialize upstream wgpu device")?;
        let format = wgpu::TextureFormat::Rgba8Unorm;
        let target = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("siglus oracle host target"),
            size: wgpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let view = target.create_view(&Default::default());
        let mut renderer = Renderer::for_host(
            &instance, &adapter, &device, &queue, &view, format, width, height,
        )
        .context("initialize upstream embedded Renderer")?;
        let adapter_name = renderer.adapter_name();
        renderer
            .resize_with_logical_viewport(width, height, 1.0, width, height, 0, 0, width, height);

        let (images, _handles, frames, mut verifier) = match self.suite {
            OracleSuite::StencilAlphaControls => {
                let (images, frames, verifier) =
                    emote_clip_cases::build_stencil_alpha(width, height)?;
                (images, Vec::new(), frames, Some(verifier))
            }
            OracleSuite::ClipControls(..) => {
                let (images, frames, verifier) = emote_clip_cases::build(width, height)?;
                (images, Vec::new(), frames, Some(verifier))
            }
            OracleSuite::GlobalWipeControls(..) => {
                let (images, frames) =
                    global_wipe_cases::build(&self.out_dir.join("generated_game"), width, height)?;
                (images, Vec::new(), frames, None)
            }
            OracleSuite::GlobalWipeLifecycle(..) => {
                let (images, frames) = global_wipe_cases::build_lifecycle(
                    &self.out_dir.join("generated_game"),
                    width,
                    height,
                )?;
                (images, Vec::new(), frames, None)
            }
            OracleSuite::TransparentAlphaControls(blend) => {
                let (images, frames) = global_wipe_cases::build_transparent_alpha(
                    &self.out_dir.join("generated_game"),
                    width,
                    height,
                    blend,
                )?;
                (images, Vec::new(), frames, None)
            }
            OracleSuite::BasicWipeCpuControls(..) => {
                let (images, frames) = urgal_siglus_core::fixture::basic_wipe_control_frames(
                    &self.out_dir.join("generated_game"),
                    width,
                    height,
                )?;
                (images, Vec::new(), frames, None)
            }
            OracleSuite::Standard => {
                let (images, handles, frames) = build_test_suite();
                (images, handles, frames, None)
            }
        };

        let mut tex_exporter = TextureExporter::new(self.out_dir.clone());
        let mut render_cache = RenderFrameCache::default();
        let mut frame_indices = Vec::with_capacity(frames.len());
        let basic_cpu = matches!(self.suite, OracleSuite::BasicWipeCpuControls(..));
        let native_frames = basic_cpu || matches!(self.suite, OracleSuite::GlobalWipeLifecycle(..));
        let mut texture_frames = Vec::new();
        for (idx, frame) in frames.iter().enumerate() {
            let frame_index = (idx as u64) + 1;
            let translated = render_cache
                .translate(frame, &images, width, height, frame_index)
                .map_err(anyhow::Error::msg)?;
            tex_exporter.export_lease(&translated.referenced_images)?;
            if native_frames {
                let keys = translated
                    .referenced_images
                    .iter()
                    .map(|(_, t)| format!("\"{}\"", t.key()))
                    .collect::<Vec<_>>();
                texture_frames.push(format!("[{}]", keys.join(", ")));
            }
            fs::write(
                self.out_dir.join(format!("frame_{idx}_ir.json")),
                &translated.ir_json,
            )?;

            let captured = renderer
                .capture_render_frame(&images, frame, width, height)
                .with_context(|| format!("upstream wgpu capture_render_frame {idx}"))?;
            if captured.width != width || captured.height != height {
                bail!(
                    "frame {idx}: wgpu capture size {}x{} != expected {}x{}",
                    captured.width,
                    captured.height,
                    width,
                    height
                );
            }
            let expected_len = (width as usize) * (height as usize) * 4;
            if captured.rgba.len() != expected_len {
                bail!(
                    "frame {idx}: wgpu capture len {} != expected {}",
                    captured.rgba.len(),
                    expected_len
                );
            }
            if basic_cpu {
                if translated.cpu_frame_omits_emote
                    || translated.framebuffer_rgba.len() != expected_len
                {
                    bail!("CPU basic WIPE frame {idx} lacks a complete ordinary output");
                }
                if let Some(byte) = translated
                    .framebuffer_rgba
                    .iter()
                    .zip(&captured.rgba)
                    .position(|(a, b)| a != b)
                {
                    bail!(
                        "CPU basic WIPE frame {idx} differs from independently drawn WGPU at byte {byte}: CPU {} WGPU {}",
                        translated.framebuffer_rgba[byte],
                        captured.rgba[byte]
                    );
                }
            }
            if let Some(ref mut verifier) = verifier {
                verifier.verify(idx, &captured.rgba)?;
            }
            fs::write(
                self.out_dir.join(format!("frame_{idx}_fb.rgba")),
                &captured.rgba,
            )?;
            frame_indices.push(frame_index);
        }

        if basic_cpu {
            println!(
                "[OK] actual authored basic WIPE sorters: native CPU vs independent WGPU all {} frames byte-exact ({width}x{height})",
                frames.len()
            );
        }
        tex_exporter.write_manifest()?;

        let indices_str = frame_indices
            .iter()
            .map(u64::to_string)
            .collect::<Vec<_>>()
            .join(", ");
        let escaped_adapter = adapter_name.replace('\\', "\\\\").replace('"', "\\\"");
        let leases = if native_frames {
            format!(
                ",\n  \"native_texture_frames\": [{}]",
                texture_frames.join(", ")
            )
        } else {
            String::new()
        };
        let manifest = format!(
            "{{\n  \"adapter_name\": \"{escaped_adapter}\",\n  \"width\": {width},\n  \"height\": {height},\n  \"frame_count\": {},\n  \"frame_indices\": [{indices_str}]{leases}\n}}\n",
            frames.len()
        );
        fs::write(self.out_dir.join("manifest.json"), manifest)?;

        println!(
            "[OK] siglus_wgpu_oracle: adapter=\"{adapter_name}\" dumped {} frames ({width}x{height}) to {}",
            frames.len(),
            self.out_dir.display()
        );
        Ok(())
    }
}

fn parse_args() -> Result<(PathBuf, OracleSuite)> {
    let args: Vec<String> = env::args().skip(1).collect();
    let mut out_dir: Option<PathBuf> = None;
    let mut suite = None;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--out" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    bail!("missing value for --out");
                };
                out_dir = Some(PathBuf::from(val));
            }
            "--clip-controls" => {
                i += 1;
                let size = args.get(i).map(String::as_str);
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                suite = Some(match size {
                    Some("1280x720") => OracleSuite::ClipControls(1280, 720),
                    Some("1920x1080") => OracleSuite::ClipControls(1920, 1080),
                    _ => bail!("--clip-controls requires 1280x720 or 1920x1080"),
                });
            }
            "--global-wipe-controls" => {
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                i += 1;
                suite = Some(match args.get(i).map(String::as_str) {
                    Some("64x48") => OracleSuite::GlobalWipeControls(64, 48),
                    Some("65x49") => OracleSuite::GlobalWipeControls(65, 49),
                    _ => bail!("--global-wipe-controls requires 64x48 or 65x49"),
                });
            }
            "--global-wipe-lifecycle" => {
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                i += 1;
                suite = Some(match args.get(i).map(String::as_str) {
                    Some("64x48") => OracleSuite::GlobalWipeLifecycle(64, 48),
                    Some("65x49") => OracleSuite::GlobalWipeLifecycle(65, 49),
                    _ => bail!("--global-wipe-lifecycle requires 64x48 or 65x49"),
                });
            }
            "--basic-wipe-cpu-controls" => {
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                i += 1;
                suite = Some(match args.get(i).map(String::as_str) {
                    Some("64x48") => OracleSuite::BasicWipeCpuControls(64, 48),
                    Some("65x49") => OracleSuite::BasicWipeCpuControls(65, 49),
                    _ => bail!("--basic-wipe-cpu-controls requires 64x48 or 65x49"),
                });
            }
            "--transparent-alpha-controls" => {
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                i += 1;
                let blend: i32 = args
                    .get(i)
                    .context("--transparent-alpha-controls requires OBJECT.BLEND 0..4")?
                    .parse()
                    .context("invalid transparent alpha blend selector")?;
                if !(0..=4).contains(&blend) {
                    bail!("--transparent-alpha-controls requires OBJECT.BLEND 0..4");
                }
                suite = Some(OracleSuite::TransparentAlphaControls(blend));
            }
            "--stencil-alpha-controls" => {
                if suite.is_some() {
                    bail!("only one diagnostic suite can be selected");
                }
                suite = Some(OracleSuite::StencilAlphaControls);
            }
            other => bail!("unknown argument: {other}"),
        }
        i += 1;
    }
    Ok((
        out_dir.ok_or_else(|| anyhow!("missing required --out <dir>"))?,
        suite.unwrap_or(OracleSuite::Standard),
    ))
}

fn main() -> ExitCode {
    env_logger::Builder::from_env(
        env_logger::Env::default().default_filter_or("wgpu_hal=info,wgpu_core=warn"),
    )
    .init();
    let (out_dir, suite) = match parse_args() {
        Ok(args) => args,
        Err(err) => {
            eprintln!("[FAIL] siglus_wgpu_oracle: {err:#}");
            return ExitCode::from(2);
        }
    };
    let app = OracleApp { out_dir, suite };
    let outcome = app.execute_render();
    match outcome {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("[FAIL] siglus_wgpu_oracle: {err:#}");
            ExitCode::from(2)
        }
    }
}
