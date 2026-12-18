// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Independent upstream `siglus_scene_vm` oracle binary for Stage-1/2/3 lockstep.
//!
//! Deliberately does NOT import `urgal_siglus_core::engine_host`. Drives
//! upstream `siglus_assets` + `siglus_scene_vm` directly under `virtual-clock`
//! and emits `manifest.json`, `frame_{i}_ir.json`, and `frame_{i}_fb.rgba`.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Duration;

use anyhow::{Context, Result, bail};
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
use urgal_siglus_core::render_backend::translate_siglus_render_frame;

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

    let cfg = load_gameexe(&game_dir);
    let (init_w, init_h) = resolve_size(cfg.as_ref());
    let (start_scene, start_z) = resolve_start_scene(cfg.as_ref());

    let pck_path = find_scene_pck_path(&game_dir)
        .with_context(|| format!("locate Scene.pck in {}", game_dir.display()))?;
    let pck_opt = load_scene_pck_decode_options(&game_dir)?;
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

    let mut ctx = CommandContext::new(game_dir.clone());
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

    let indices_str = frame_indices
        .iter()
        .map(u64::to_string)
        .collect::<Vec<_>>()
        .join(", ");
    let manifest = format!(
        "{{\n  \"width\": {final_w},\n  \"height\": {final_h},\n  \"frame_count\": {frames},\n  \"frame_indices\": [{indices_str}]\n}}\n"
    );
    fs::write(out_dir.join("manifest.json"), manifest)?;

    println!(
        "[OK] siglus_upstream_oracle: dumped {frames} frames ({final_w}x{final_h}) to {}",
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
