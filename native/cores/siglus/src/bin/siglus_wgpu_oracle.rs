// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Real upstream `siglus_scene_vm::render::Renderer` (wgpu) pixel oracle.
//!
//! Instantiates unmodified upstream `siglus_scene_vm::render::Renderer` on a
//! `winit` window (e.g., under `xvfb-run` + Vulkan lavapipe in CI), renders a
//! deterministic 5-frame suite covering Normal/Alpha + ClipRect, Add/Sub/Mul/
//! Screen, Overlay, color transforms (mono/reverse/bright/dark/color_rate/
//! color_add), and WipeRenderPlan crossfade, reads back the GPU-rendered RGBA8
//! framebuffer via `Renderer::debug_read_render_chain_textures()`, and writes:
//!   - `manifest.json` (with `adapter_name`, `width`, `height`, `frame_count`)
//!   - `textures_manifest.json` + `tex_{i}.rgba` (exact `tex0` keys for Godot)
//!   - `frame_{i}_ir.json` (translated via `urgal_siglus_core::render_backend`)
//!   - `frame_{i}_fb.rgba` (actual upstream `wgpu` GPU-rendered RGBA8 bytes)

use std::cell::RefCell;
use std::env;
use std::fmt::Write as _;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;
use std::rc::Rc;

use anyhow::{Context, Result, anyhow, bail};
use siglus_scene_vm::image_manager::{ImageHandle, ImageManager};
use siglus_scene_vm::layer::{
    ClipRect, RenderFrame, RenderSprite, Sprite, SpriteBlend, SpriteFit, SpriteSizeMode,
    WipeRenderPlan,
};
use siglus_scene_vm::render::Renderer;
use urgal_siglus_core::render_backend::{hash_rgba_image, translate_siglus_render_frame};
use winit::application::ApplicationHandler;
use winit::dpi::PhysicalSize;
use winit::event::WindowEvent;
use winit::event_loop::{ActiveEventLoop, EventLoop};
use winit::window::{Window, WindowAttributes, WindowId};

const WIDTH: u32 = 320;
const HEIGHT: u32 = 240;

struct FrameSpec {
    ir_frame: RenderFrame,
    wgpu_frame: RenderFrame,
    readback_key: &'static str,
}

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

fn make_sentinel_overlay(transparent: ImageHandle) -> RenderSprite {
    let sp = Sprite {
        visible: true,
        fit: SpriteFit::PixelRect,
        size_mode: SpriteSizeMode::Explicit {
            width: 1,
            height: 1,
        },
        x: 0,
        y: 0,
        alpha: 255,
        tr: 255,
        image_id: Some(transparent),
        blend: SpriteBlend::Overlay,
        ..Sprite::default()
    };
    RenderSprite::with_sorter(None, None, 999, 999, sp)
}

fn build_test_suite() -> (ImageManager, Vec<ImageHandle>, Vec<FrameSpec>) {
    let mut images = ImageManager::new(env::temp_dir());
    let bg_slate = images.solid_rgba((48, 64, 96, 255));
    let fg_coral = images.solid_rgba((220, 80, 60, 160));
    let fg_mint = images.solid_rgba((60, 200, 140, 192));
    let fg_gold = images.solid_rgba((230, 190, 50, 180));
    let fg_violet = images.solid_rgba((150, 90, 210, 200));
    let fg_cyan = images.solid_rgba((80, 180, 220, 255));
    let fg_warm = images.solid_rgba((210, 130, 70, 255));
    let transparent = images.solid_rgba((0, 0, 0, 0));

    let handles = vec![
        bg_slate.clone(),
        fg_coral.clone(),
        fg_mint.clone(),
        fg_gold.clone(),
        fg_violet.clone(),
        fg_cyan.clone(),
        fg_warm.clone(),
    ];

    let full_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(bg_slate.clone()),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };

    // Frame 0: Opaque BG + Alpha-blended FG + ClipRect.
    let mut clipped_fg = make_rect_sprite(fg_coral.clone(), 40, 30, 160, 120, SpriteBlend::Normal);
    clipped_fg.dst_clip = Some(ClipRect {
        left: 60,
        top: 50,
        right: 180,
        bottom: 130,
    });
    let f0_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(None, None, 1, 1, clipped_fg),
    ];
    let mut f0_wgpu = f0_sprites.clone();
    f0_wgpu.push(make_sentinel_overlay(transparent.clone()));

    // Frame 1: Add, Sub, Mul, Screen blend modes.
    let f1_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(
            None,
            None,
            1,
            1,
            make_rect_sprite(fg_coral.clone(), 20, 20, 120, 90, SpriteBlend::Add),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            2,
            2,
            make_rect_sprite(fg_mint.clone(), 160, 20, 120, 90, SpriteBlend::Sub),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            3,
            3,
            make_rect_sprite(fg_gold.clone(), 20, 130, 120, 90, SpriteBlend::Mul),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            4,
            4,
            make_rect_sprite(fg_violet.clone(), 160, 130, 120, 90, SpriteBlend::Screen),
        ),
    ];
    let mut f1_wgpu = f1_sprites.clone();
    f1_wgpu.push(make_sentinel_overlay(transparent.clone()));

    // Frame 2: Real Overlay blend mode.
    let f2_sprites = vec![
        RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone()),
        RenderSprite::with_sorter(
            None,
            None,
            1,
            1,
            make_rect_sprite(fg_cyan.clone(), 50, 40, 220, 160, SpriteBlend::Normal),
        ),
        RenderSprite::with_sorter(
            None,
            None,
            2,
            2,
            make_rect_sprite(fg_gold.clone(), 90, 60, 140, 120, SpriteBlend::Overlay),
        ),
    ];

    // Frame 3: Color transforms (mono, reverse, bright, dark, color_rate, color_add).
    let mut sp_mono = make_rect_sprite(fg_warm.clone(), 16, 20, 88, 90, SpriteBlend::Normal);
    sp_mono.mono = 255;
    let mut sp_rev = make_rect_sprite(fg_cyan.clone(), 116, 20, 88, 90, SpriteBlend::Normal);
    sp_rev.reverse = 255;
    let mut sp_bright = make_rect_sprite(fg_mint.clone(), 216, 20, 88, 90, SpriteBlend::Normal);
    sp_bright.bright = 128;
    let mut sp_dark = make_rect_sprite(fg_gold.clone(), 16, 130, 88, 90, SpriteBlend::Normal);
    sp_dark.dark = 128;
    let mut sp_crate = make_rect_sprite(fg_violet.clone(), 116, 130, 88, 90, SpriteBlend::Normal);
    sp_crate.color_rate = 128;
    sp_crate.color_r = 255;
    sp_crate.color_g = 64;
    sp_crate.color_b = 32;
    let mut sp_cadd = make_rect_sprite(bg_slate.clone(), 216, 130, 88, 90, SpriteBlend::Normal);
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
    let mut f3_wgpu = f3_sprites.clone();
    f3_wgpu.push(make_sentinel_overlay(transparent.clone()));

    // Frame 4: WipeRenderPlan crossfade (progress = 0.5).
    let curr_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(fg_warm),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };
    let next_bg = Sprite {
        visible: true,
        fit: SpriteFit::FullScreen,
        image_id: Some(fg_cyan),
        blend: SpriteBlend::Normal,
        ..Sprite::default()
    };
    let f4_ir_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg.clone())],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg.clone())],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg.clone())],
        over: Vec::new(),
        wipe_type: 0,
        option: Vec::new(),
        progress: 0.5,
        mask_image_id: None,
        random_seed: 1,
    };
    let f4_wgpu_wipe = WipeRenderPlan {
        under: vec![RenderSprite::with_sorter(None, None, 0, 0, full_bg)],
        current: vec![RenderSprite::with_sorter(None, None, 0, 0, curr_bg)],
        next: vec![RenderSprite::with_sorter(None, None, 0, 0, next_bg)],
        over: vec![make_sentinel_overlay(transparent)],
        wipe_type: 0,
        option: Vec::new(),
        progress: 0.5,
        mask_image_id: None,
        random_seed: 1,
    };

    let frames = vec![
        FrameSpec {
            ir_frame: RenderFrame::ordinary(f0_sprites),
            wgpu_frame: RenderFrame::ordinary(f0_wgpu),
            readback_key: "render-target:scene_b",
        },
        FrameSpec {
            ir_frame: RenderFrame::ordinary(f1_sprites),
            wgpu_frame: RenderFrame::ordinary(f1_wgpu),
            readback_key: "render-target:scene_b",
        },
        FrameSpec {
            ir_frame: RenderFrame::ordinary(f2_sprites.clone()),
            wgpu_frame: RenderFrame::ordinary(f2_sprites),
            readback_key: "render-target:scene_b",
        },
        FrameSpec {
            ir_frame: RenderFrame::ordinary(f3_sprites),
            wgpu_frame: RenderFrame::ordinary(f3_wgpu),
            readback_key: "render-target:scene_b",
        },
        FrameSpec {
            ir_frame: RenderFrame {
                sprites: Vec::new(),
                wipe: Some(f4_ir_wipe),
            },
            wgpu_frame: RenderFrame {
                sprites: Vec::new(),
                wipe: Some(f4_wgpu_wipe),
            },
            readback_key: "render-target:scene_a",
        },
    ];

    (images, handles, frames)
}

struct OracleApp {
    out_dir: PathBuf,
    result: Rc<RefCell<Option<Result<()>>>>,
}

impl OracleApp {
    fn execute_render(&self, elwt: &dyn ActiveEventLoop) -> Result<()> {
        fs::create_dir_all(&self.out_dir)
            .with_context(|| format!("create output dir {}", self.out_dir.display()))?;

        let window: &'static dyn Window = Box::leak(
            elwt.create_window(
                WindowAttributes::default()
                    .with_title("siglus-wgpu-oracle")
                    .with_surface_size(PhysicalSize::new(WIDTH, HEIGHT)),
            )
            .context("create winit window")?,
        );

        let mut renderer =
            pollster::block_on(Renderer::new(window)).context("initialize upstream Renderer")?;
        let adapter_name = renderer.adapter_name();
        renderer
            .resize_with_logical_viewport(WIDTH, HEIGHT, 1.0, WIDTH, HEIGHT, 0, 0, WIDTH, HEIGHT);

        let (images, handles, frames) = build_test_suite();

        // Export texture payloads with the exact `img_{hash:016x}` keys emitted in IR.
        let mut tex_manifest = String::from("{\n  \"textures\": [\n");
        for (idx, handle) in handles.iter().enumerate() {
            let img = images
                .get(handle)
                .ok_or_else(|| anyhow!("missing texture handle {idx}"))?;
            let hash = hash_rgba_image(img.width, img.height, &img.rgba);
            let key = format!("img_{hash:016x}");
            let filename = format!("tex_{idx}.rgba");
            fs::write(self.out_dir.join(&filename), &img.rgba)?;
            if idx > 0 {
                tex_manifest.push_str(",\n");
            }
            let _ = write!(
                tex_manifest,
                "    {{\"key\": \"{key}\", \"width\": {}, \"height\": {}, \"file\": \"{filename}\"}}",
                img.width, img.height
            );
        }
        tex_manifest.push_str("\n  ]\n}\n");
        fs::write(self.out_dir.join("textures_manifest.json"), tex_manifest)?;

        let mut frame_indices = Vec::with_capacity(frames.len());
        for (idx, spec) in frames.iter().enumerate() {
            let frame_index = (idx as u64) + 1;
            let translated =
                translate_siglus_render_frame(&spec.ir_frame, &images, WIDTH, HEIGHT, frame_index)
                    .map_err(anyhow::Error::msg)?;
            fs::write(
                self.out_dir.join(format!("frame_{idx}_ir.json")),
                &translated.ir_json,
            )?;

            let mut readbacks = Vec::new();
            for _attempt in 0..3 {
                renderer
                    .render_frame(&images, &spec.wgpu_frame)
                    .with_context(|| format!("upstream wgpu render_frame {idx}"))?;
                readbacks = renderer
                    .debug_read_render_chain_textures()
                    .with_context(|| format!("debug_read_render_chain_textures {idx}"))?;
                if readbacks.iter().any(|t| t.key == spec.readback_key) {
                    break;
                }
            }
            let target = readbacks
                .iter()
                .find(|t| t.key == spec.readback_key)
                .or_else(|| readbacks.iter().find(|t| t.key == "render-target:scene_b"))
                .or_else(|| readbacks.iter().find(|t| t.key == "render-target:scene_a"))
                .ok_or_else(|| {
                    let keys: Vec<&str> = readbacks.iter().map(|t| t.key.as_str()).collect();
                    anyhow!(
                        "frame {idx}: missing {} in wgpu readback (got {:?})",
                        spec.readback_key,
                        keys
                    )
                })?;

            if target.width != WIDTH || target.height != HEIGHT {
                bail!(
                    "frame {idx}: wgpu readback size {}x{} != expected {}x{}",
                    target.width,
                    target.height,
                    WIDTH,
                    HEIGHT
                );
            }
            let expected_len = (WIDTH as usize) * (HEIGHT as usize) * 4;
            if target.rgba.len() != expected_len {
                bail!(
                    "frame {idx}: wgpu readback len {} != expected {}",
                    target.rgba.len(),
                    expected_len
                );
            }
            fs::write(
                self.out_dir.join(format!("frame_{idx}_fb.rgba")),
                &target.rgba,
            )?;
            frame_indices.push(frame_index);
        }

        let indices_str = frame_indices
            .iter()
            .map(u64::to_string)
            .collect::<Vec<_>>()
            .join(", ");
        let escaped_adapter = adapter_name.replace('\\', "\\\\").replace('"', "\\\"");
        let manifest = format!(
            "{{\n  \"adapter_name\": \"{escaped_adapter}\",\n  \"width\": {WIDTH},\n  \"height\": {HEIGHT},\n  \"frame_count\": {},\n  \"frame_indices\": [{indices_str}]\n}}\n",
            frames.len()
        );
        fs::write(self.out_dir.join("manifest.json"), manifest)?;

        println!(
            "[OK] siglus_wgpu_oracle: adapter=\"{adapter_name}\" dumped {} frames ({WIDTH}x{HEIGHT}) to {}",
            frames.len(),
            self.out_dir.display()
        );
        Ok(())
    }
}

impl ApplicationHandler for OracleApp {
    fn can_create_surfaces(&mut self, elwt: &dyn ActiveEventLoop) {
        if self.result.borrow().is_none() {
            *self.result.borrow_mut() = Some(self.execute_render(elwt));
            elwt.exit();
        }
    }

    fn window_event(&mut self, _elwt: &dyn ActiveEventLoop, _id: WindowId, _event: WindowEvent) {}
}

fn parse_out_dir() -> Result<PathBuf> {
    let args: Vec<String> = env::args().skip(1).collect();
    let mut out_dir: Option<PathBuf> = None;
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
            other => bail!("unknown argument: {other}"),
        }
        i += 1;
    }
    out_dir.ok_or_else(|| anyhow!("missing required --out <dir>"))
}

fn main() -> ExitCode {
    env_logger::Builder::from_env(
        env_logger::Env::default().default_filter_or("wgpu_hal=info,wgpu_core=warn"),
    )
    .init();
    let out_dir = match parse_out_dir() {
        Ok(dir) => dir,
        Err(err) => {
            eprintln!("[FAIL] siglus_wgpu_oracle: {err:#}");
            return ExitCode::from(2);
        }
    };
    let event_loop = match EventLoop::new() {
        Ok(el) => el,
        Err(err) => {
            eprintln!("[FAIL] siglus_wgpu_oracle: EventLoop::new failed: {err:#}");
            return ExitCode::from(2);
        }
    };
    let result = Rc::new(RefCell::new(None));
    let app = OracleApp {
        out_dir,
        result: Rc::clone(&result),
    };
    if let Err(err) = event_loop.run_app(app) {
        eprintln!("[FAIL] siglus_wgpu_oracle: event loop error: {err:#}");
        return ExitCode::from(2);
    }
    let outcome = result.borrow_mut().take();
    match outcome {
        Some(Ok(())) => ExitCode::SUCCESS,
        Some(Err(err)) => {
            eprintln!("[FAIL] siglus_wgpu_oracle: {err:#}");
            ExitCode::from(2)
        }
        None => {
            eprintln!("[FAIL] siglus_wgpu_oracle: can_create_surfaces never fired");
            ExitCode::from(2)
        }
    }
}
