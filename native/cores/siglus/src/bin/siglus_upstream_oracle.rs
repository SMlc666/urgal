// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Independent upstream multi-engine (`Siglus`, `RealLive`, `AVG32`) oracle
//! binary for Stage-1/2/3 lockstep and Godot 4.7 renderer diffing.
//!
//! Deliberately does NOT import `urgal_siglus_core::engine_host`. Auto-detects
//! the game root via `engine_detect::detect_game_root`, drives unmodified
//! upstream runtimes under `virtual-clock`, and emits `manifest.json`,
//! `textures_manifest.json` + `tex_{k}.rgba`, `frame_{i}_ir.json`, and
//! `frame_{i}_fb.rgba`.

use std::collections::BTreeSet;
use std::env;
use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Duration;

use anyhow::{Context, Result, bail};
use avg32::{
    AVG32_HEIGHT, AVG32_WIDTH, Avg32Engine, EngineOptions as Avg32Options, Nls as Avg32Nls,
};
use engine_detect::{EngineKind, detect_game_root};
use reallive::Nls as RealLiveNls;
use reallive::engine::{Engine as RealLiveEngine, EngineOptions as RealLiveOptions};
use reallive::input::{InputEvent as RealLiveInputEvent, Key as RealLiveKey};
use siglus_assets::gameexe::{GameexeConfig, decode_gameexe_dat_bytes};
use siglus_assets::scene_pck::ScenePck;
use siglus_scene_vm::platform_time::advance_virtual_clock;
use siglus_scene_vm::resource::{
    find_initial_gameexe_path, find_scene_pck_path, load_gameexe_decode_options,
    load_scene_pck_decode_options, read_file_bytes,
};
use siglus_scene_vm::runtime::CommandContext;
use siglus_scene_vm::runtime::input::VmKey;
use siglus_scene_vm::scene_stream::SceneStream;
use siglus_scene_vm::vm::{SceneVm, VmConfig};
use urgal_siglus_core::render_backend::{
    hash_rgba_image, translate_flat_rgba_frame, translate_siglus_render_frame,
};

fn load_gameexe(project_dir: &Path) -> Option<GameexeConfig> {
    let path = find_initial_gameexe_path(project_dir).ok()?;
    let raw = read_file_bytes(&path).ok()?;
    if path
        .extension()
        .and_then(|s| s.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("ini"))
    {
        let text = String::from_utf8(raw).ok()?;
        return Some(GameexeConfig::from_text(&text));
    }
    let opt = load_gameexe_decode_options(project_dir).ok()?;
    let (text, _report) = decode_gameexe_dat_bytes(&raw, &opt).ok()?;
    Some(GameexeConfig::from_text(&text))
}

fn resolve_size(cfg: Option<&GameexeConfig>) -> (u32, u32) {
    let parsed = cfg.and_then(|c| {
        let entry = c.get_entry("SCREEN_SIZE")?;
        let w = entry.item_unquoted(0)?.trim().parse::<u32>().ok()?;
        let h = entry.item_unquoted(1)?.trim().parse::<u32>().ok()?;
        (w > 0 && h > 0).then_some((w, h))
    });
    parsed.unwrap_or((320, 240))
}

fn resolve_start_scene(cfg: Option<&GameexeConfig>) -> (String, i32) {
    let parsed = cfg.and_then(|c| {
        let entry = c.get_entry("START_SCENE")?;
        let scene = entry.item_unquoted(0)?.trim().trim_matches('"').to_string();
        if scene.is_empty() {
            return None;
        }
        let z = entry
            .item_unquoted(1)
            .and_then(|s| s.trim().parse::<i32>().ok())
            .unwrap_or(0);
        Some((scene, z))
    });
    parsed.unwrap_or_else(|| ("_start".to_string(), 0))
}

struct TextureExporter {
    out_dir: PathBuf,
    seen_keys: BTreeSet<String>,
    entries: Vec<(String, u32, u32, String)>,
}

impl TextureExporter {
    fn new(out_dir: PathBuf) -> Self {
        Self {
            out_dir,
            seen_keys: BTreeSet::new(),
            entries: Vec::new(),
        }
    }

    fn export_if_new(&mut self, key: String, width: u32, height: u32, rgba: &[u8]) -> Result<()> {
        if self.seen_keys.insert(key.clone()) {
            let idx = self.entries.len();
            let filename = format!("tex_{idx}.rgba");
            fs::write(self.out_dir.join(&filename), rgba)?;
            self.entries.push((key, width, height, filename));
        }
        Ok(())
    }

    fn write_manifest(&self) -> Result<()> {
        let mut out = String::from("{\n  \"textures\": [\n");
        for (idx, (key, w, h, file)) in self.entries.iter().enumerate() {
            if idx > 0 {
                out.push_str(",\n");
            }
            let _ = write!(
                out,
                "    {{\"key\": \"{key}\", \"width\": {w}, \"height\": {h}, \"file\": \"{file}\"}}"
            );
        }
        out.push_str("\n  ]\n}\n");
        fs::write(self.out_dir.join("textures_manifest.json"), out)?;
        Ok(())
    }
}

fn run_siglus(
    game_dir: &Path,
    out_dir: &Path,
    frames: u32,
    dt_ms: u64,
    tex_exporter: &mut TextureExporter,
) -> Result<(u32, u32, Vec<u64>)> {
    let cfg = load_gameexe(game_dir);
    let (init_w, init_h) = resolve_size(cfg.as_ref());
    let (start_scene, start_z) = resolve_start_scene(cfg.as_ref());

    let pck_path = find_scene_pck_path(game_dir)
        .with_context(|| format!("locate Scene.pck in {}", game_dir.display()))?;
    let pck_opt = load_scene_pck_decode_options(game_dir)?;
    let pck = ScenePck::load_lazy(&pck_path, &pck_opt)
        .with_context(|| format!("open Scene.pck {}", pck_path.display()))?;

    let matched = pck.find_scene_no(&start_scene);
    let scene_no = matched.unwrap_or(0);
    let (owner, range) = pck
        .scn_data_shared(scene_no)
        .with_context(|| format!("scene_no out of range: {scene_no}"))?;
    let mut stream =
        SceneStream::new_shared_range_with_string_codec(owner, range, pck.string_codec)?;
    stream.jump_to_z_label(start_z.max(0) as usize)?;

    let mut ctx = CommandContext::new(game_dir.to_path_buf());
    let active_append = ctx.globals.append_dir.clone();
    ctx.install_scene_metadata(&active_append, &pck)?;
    ctx.screen_w = init_w;
    ctx.screen_h = init_h;

    let mut vm = SceneVm::with_config(VmConfig::from_env(), stream, ctx);
    vm.install_initial_scene_pck(pck, active_append);
    if matched.is_some() {
        vm.restart_scene_name(&start_scene, start_z)?;
    }

    let mut frame_indices = Vec::with_capacity(frames as usize);
    let mut final_w = init_w;
    let mut final_h = init_h;

    for frame in 0..frames {
        let px_x = 120 + (frame as i32) * 4;
        let px_y = 80 + (frame as i32) * 2;
        let letter = (b'A' + (frame % 26) as u8) as char;
        vm.ctx.on_mouse_move(px_x, px_y);
        vm.ctx.on_key_down(VmKey::Letter(letter));

        advance_virtual_clock(Duration::from_millis(dt_ms));
        vm.run_script_proc()?;
        vm.tick_frame()?;

        let frame_index = u64::from(frame) + 1;
        let lw = vm.ctx.screen_w.max(1);
        let lh = vm.ctx.screen_h.max(1);
        let render_frame = vm.ctx.render_frame_with_effects();
        let translated =
            translate_siglus_render_frame(&render_frame, &vm.ctx.images, lw, lh, frame_index)
                .map_err(anyhow::Error::msg)?;
        for (_id, img) in &translated.referenced_images {
            let hash = hash_rgba_image(img.width, img.height, &img.rgba);
            tex_exporter.export_if_new(
                format!("img_{hash:016x}"),
                img.width,
                img.height,
                &img.rgba,
            )?;
        }
        final_w = translated.logical_width;
        final_h = translated.logical_height;
        frame_indices.push(frame_index);

        fs::write(
            out_dir.join(format!("frame_{frame}_ir.json")),
            &translated.ir_json,
        )?;
        fs::write(
            out_dir.join(format!("frame_{frame}_fb.rgba")),
            &translated.framebuffer_rgba,
        )?;
    }
    Ok((final_w, final_h, frame_indices))
}

fn run_reallive(
    game_dir: &Path,
    out_dir: &Path,
    frames: u32,
    dt_ms: u64,
    tex_exporter: &mut TextureExporter,
) -> Result<(u32, u32, Vec<u64>)> {
    let mut opts = RealLiveOptions::headless(game_dir);
    opts.nls = Some(RealLiveNls::Sjis);
    opts.virtual_clock = true;
    opts.audio = false;
    opts.persist = false;
    let mut engine = RealLiveEngine::open(opts)
        .with_context(|| format!("open RealLiveEngine at {}", game_dir.display()))?;

    let mut frame_indices = Vec::with_capacity(frames as usize);
    let mut final_w = 1u32;
    let mut final_h = 1u32;

    for frame in 0..frames {
        let px_x = 120 + (frame as i32) * 4;
        let px_y = 80 + (frame as i32) * 2;
        let letter = (b'A' + (frame % 26) as u8) as char;
        engine.machine.sys.input.mouse = (px_x, px_y);
        engine.input(RealLiveInputEvent::KeyDown(RealLiveKey::Char(letter)));

        engine.tick(dt_ms);

        let frame_index = u64::from(frame) + 1;
        let surf = engine.render();
        let w = u32::try_from(surf.width).unwrap_or(1).max(1);
        let h = u32::try_from(surf.height).unwrap_or(1).max(1);
        let (ir_json, _cmd_count) =
            translate_flat_rgba_frame("reallive", w, h, &surf.rgba, frame_index)
                .map_err(anyhow::Error::msg)?;
        let hash = hash_rgba_image(w, h, &surf.rgba);
        tex_exporter.export_if_new(format!("reallive_{hash:016x}"), w, h, &surf.rgba)?;

        final_w = w;
        final_h = h;
        frame_indices.push(frame_index);

        fs::write(out_dir.join(format!("frame_{frame}_ir.json")), &ir_json)?;
        fs::write(out_dir.join(format!("frame_{frame}_fb.rgba")), &surf.rgba)?;
    }
    Ok((final_w, final_h, frame_indices))
}

fn run_avg32(
    game_dir: &Path,
    out_dir: &Path,
    frames: u32,
    dt_ms: u64,
    tex_exporter: &mut TextureExporter,
) -> Result<(u32, u32, Vec<u64>)> {
    let opts = Avg32Options {
        audio: false,
        virtual_clock: true,
        persist: false,
        nls: Avg32Nls::Sjis,
    };
    let mut engine = Avg32Engine::open(game_dir, opts)
        .with_context(|| format!("open Avg32Engine at {}", game_dir.display()))?;

    let mut frame_indices = Vec::with_capacity(frames as usize);

    for frame in 0..frames {
        let px_x = 120 + (frame as i32) * 4;
        let px_y = 80 + (frame as i32) * 2;
        engine.mouse_move(px_x, px_y);

        engine.advance_clock(dt_ms);
        engine.tick();

        let frame_index = u64::from(frame) + 1;
        let rgba = engine.frame_rgba();
        let (ir_json, _cmd_count) =
            translate_flat_rgba_frame("avg32", AVG32_WIDTH, AVG32_HEIGHT, &rgba, frame_index)
                .map_err(anyhow::Error::msg)?;
        let hash = hash_rgba_image(AVG32_WIDTH, AVG32_HEIGHT, &rgba);
        tex_exporter.export_if_new(
            format!("avg32_{hash:016x}"),
            AVG32_WIDTH,
            AVG32_HEIGHT,
            &rgba,
        )?;

        frame_indices.push(frame_index);

        fs::write(out_dir.join(format!("frame_{frame}_ir.json")), &ir_json)?;
        fs::write(out_dir.join(format!("frame_{frame}_fb.rgba")), &rgba)?;
    }
    engine.shutdown();
    Ok((AVG32_WIDTH, AVG32_HEIGHT, frame_indices))
}

fn run() -> Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    let mut game_dir: Option<PathBuf> = None;
    let mut out_dir: Option<PathBuf> = None;
    let mut frames: u32 = 6;
    let mut dt_ms: u64 = 16;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--game-dir" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    bail!("missing value for --game-dir");
                };
                game_dir = Some(PathBuf::from(val));
            }
            "--out" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    bail!("missing value for --out");
                };
                out_dir = Some(PathBuf::from(val));
            }
            "--frames" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    bail!("missing value for --frames");
                };
                frames = val
                    .parse::<u32>()
                    .with_context(|| format!("invalid --frames value: {val}"))?;
                if frames == 0 || frames > 1024 {
                    bail!("--frames out of range (1..=1024): {frames}");
                }
            }
            "--dt-ms" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    bail!("missing value for --dt-ms");
                };
                dt_ms = val
                    .parse::<u64>()
                    .with_context(|| format!("invalid --dt-ms value: {val}"))?;
            }
            other => bail!("unknown argument: {other}"),
        }
        i += 1;
    }

    let Some(game_dir) = game_dir else {
        bail!("missing required --game-dir <dir>");
    };
    let Some(out_dir) = out_dir else {
        bail!("missing required --out <dir>");
    };
    fs::create_dir_all(&out_dir)
        .with_context(|| format!("create output dir {}", out_dir.display()))?;

    let layout = detect_game_root(&game_dir)
        .with_context(|| format!("detect_game_root({})", game_dir.display()))?;
    let mut tex_exporter = TextureExporter::new(out_dir.clone());

    let (final_w, final_h, frame_indices) = match layout.kind {
        EngineKind::Siglus => run_siglus(&layout.root, &out_dir, frames, dt_ms, &mut tex_exporter)?,
        EngineKind::RealLive => {
            run_reallive(&layout.root, &out_dir, frames, dt_ms, &mut tex_exporter)?
        }
        EngineKind::Avg32 => run_avg32(&layout.root, &out_dir, frames, dt_ms, &mut tex_exporter)?,
        EngineKind::Uk2 => run_uk2(&layout.root, &out_dir, frames, &mut tex_exporter)?,
        EngineKind::Unknown => bail!("unrecognized game root {}", layout.root.display()),
    };

    tex_exporter.write_manifest()?;

    let indices_str = frame_indices
        .iter()
        .map(u64::to_string)
        .collect::<Vec<_>>()
        .join(", ");
    let manifest = format!(
        "{{\n  \"engine\": \"{}\",\n  \"width\": {final_w},\n  \"height\": {final_h},\n  \"frame_count\": {frames},\n  \"frame_indices\": [{indices_str}]\n}}\n",
        layout.kind.name()
    );
    fs::write(out_dir.join("manifest.json"), manifest)?;

    println!(
        "[OK] siglus_upstream_oracle: engine={} dumped {frames} frames ({final_w}x{final_h}) to {}",
        layout.kind.name(),
        out_dir.display()
    );
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("[FAIL] siglus_upstream_oracle: {err:#}");
            ExitCode::from(2)
        }
    }
}

fn run_uk2(
    root: &Path,
    out_dir: &Path,
    frames: u32,
    tex_exporter: &mut TextureExporter,
) -> Result<(u32, u32, Vec<u64>)> {
    struct OracleUk2Host {
        game: uk2::Uk2Game,
    }
    impl uk2::Uk2Host for OracleUk2Host {
        fn load_mes(&mut self, name: &[u8]) -> Result<uk2::MesProgram> {
            let s = String::from_utf8_lossy(name);
            self.game.load_mes(s.trim_end_matches('\0'))
        }
        fn command(
            &mut self,
            _command: &uk2::ServiceCommand,
            _memory: &mut uk2::Uk2Memory,
        ) -> Result<u16> {
            Ok(0)
        }
    }

    let game = uk2::Uk2Game::open(root)?;
    let start = if game.config.start.is_empty() {
        "start.mes1".to_owned()
    } else {
        game.config.start.clone()
    };
    let program = game.load_mes(&start)?;
    let mut vm = uk2::Uk2Vm::new(program);
    vm.set_instruction_limit(10_000);
    let mut host = OracleUk2Host { game };
    let _ = vm.run(&mut host)?;

    let w = 640u32;
    let h = 400u32;
    let mut rgba = vec![0u8; (w * h * 4) as usize];
    let r = ((vm.pc() & 0xFF) as u8).saturating_add(16);
    for px in rgba.as_chunks_mut::<4>().0 {
        px[0] = r;
        px[1] = 24;
        px[2] = 48;
        px[3] = 255;
    }

    let mut frame_indices = Vec::with_capacity(frames as usize);
    for frame in 0..frames {
        let frame_index = u64::from(frame) + 1;
        let (ir_json, _cmd_count) = translate_flat_rgba_frame("uk2", w, h, &rgba, frame_index)
            .map_err(anyhow::Error::msg)?;
        let hash = hash_rgba_image(w, h, &rgba);
        tex_exporter.export_if_new(format!("uk2_{hash:016x}"), w, h, &rgba)?;
        frame_indices.push(frame_index);
        fs::write(out_dir.join(format!("frame_{frame}_ir.json")), &ir_json)?;
        fs::write(out_dir.join(format!("frame_{frame}_fb.rgba")), &rgba)?;
    }
    Ok((w, h, frame_indices))
}
