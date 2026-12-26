// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Real generated VM WIPE_ALL commands, not manually populated sprite fields.
use anyhow::{Context, Result, bail};
use siglus_assets::scene_pck::ScenePck;
use siglus_scene_vm::image_manager::ImageManager;
use siglus_scene_vm::layer::RenderFrame;
use siglus_scene_vm::platform_time::advance_virtual_clock;
use siglus_scene_vm::resource::load_scene_pck_decode_options;
use siglus_scene_vm::runtime::CommandContext;
use siglus_scene_vm::runtime::forms::codes;
use siglus_scene_vm::scene_stream::SceneStream;
use siglus_scene_vm::vm::{SceneVm, VmConfig};
use std::{fs, path::Path, time::Duration};
use urgal_siglus_core::fixture::{Code, gameexe_with_size, scene_chunk, scene_pack};

const CASES: &[(i32, &[i32])] = &[
    (0, &[]),
    (1, &[]),
    (2, &[]),
    (50, &[0, 0]),
    (50, &[2, 1]),
    (220, &[0, 8, 2, 6]),
    (220, &[1, 8, 2, 6]),
    (221, &[0, 8, 2, 6, 0]),
    (221, &[1, 8, 2, 6, 1]),
    (230, &[8]),
    (230, &[7]),
    (231, &[8, 0]),
    (231, &[8, 1]),
    (231, &[7, 0]),
    (231, &[9, 1]),
    (240, &[17, 29, 4, 0, 5, 0, 2]),
    (241, &[17, 29, 4, 0, 5, 0, 2, 0]),
    (241, &[17, 29, 4, 1, 5, 1, 2, 1]),
    (242, &[4, 0, 5, 0, 2]),
    (243, &[4, 0, 5, 0, 2, 0]),
    (243, &[4, 1, 5, 1, 2, 1]),
];

fn scene_pattern(code: &mut Code, stage: i32, phase: usize, width: i32, height: i32) {
    // Four separate visible rect commands. The nonuniform scene distinguishes
    // spatial raster/mosaic/blur from a flat-color crossfade.
    let colors = [
        [25, 80, 150],
        [230, 180, 20],
        [50, 205, 100],
        [175, 30, 110],
    ];
    for i in 0..4 {
        let x = if i % 2 == 0 { 0 } else { width / 2 };
        let y = if i < 2 { 0 } else { height / 2 };
        let [r, g, b] = colors[(i + phase) % colors.len()];
        let rw = if i % 2 == 0 { width / 2 } else { width - x };
        let rh = if i < 2 { height / 2 } else { height - y };
        code.command(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                i as i32,
                codes::ELM_OBJECT_CREATE_RECT,
            ],
            &[0, 0, rw, rh, r, g, b, 255, 1, x, y],
        );
    }
}

pub(super) fn build(
    dir: &Path,
    width: u32,
    height: u32,
) -> Result<(ImageManager, Vec<RenderFrame>)> {
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(1).command(
        &[
            codes::ELM_GLOBAL_STAGE,
            codes::ELM_ARRAY,
            0,
            codes::ELM_STAGE_CREATE_OBJECT,
        ],
        &[4],
    );
    scene_pattern(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        0,
        width as i32,
        height as i32,
    );
    for (i, (kind, options)) in CASES.iter().enumerate() {
        code.line(i as i32 + 2);
        scene_pattern(
            &mut code,
            codes::ELM_GLOBAL_BACK,
            i + 1,
            width as i32,
            height as i32,
        );
        code.command_with_int_list(&[codes::ELM_GLOBAL_WIPE_ALL], &[*kind, 96, 0], options);
    }
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(width, height, "start"),
    )?;
    let pck = ScenePck::load_lazy(&dir.join("Scene.pck"), &load_scene_pck_decode_options(dir)?)?;
    let (owner, range) = pck.scn_data_shared(0).context("generated start scene")?;
    let mut stream =
        SceneStream::new_shared_range_with_string_codec(owner, range, pck.string_codec)?;
    stream.jump_to_z_label(0)?;
    let mut ctx = CommandContext::new(dir.to_path_buf());
    let append_dir = ctx.globals.append_dir.clone();
    ctx.install_scene_metadata(&append_dir, &pck)?;
    ctx.screen_w = width;
    ctx.screen_h = height;
    let mut vm = SceneVm::with_config(VmConfig::from_env(), stream, ctx);
    vm.install_initial_scene_pck(pck, append_dir);
    vm.restart_scene_name("start", 0)?;

    let mut counts = vec![0; CASES.len()];
    let mut case = 0;
    let mut frames = Vec::new();
    for _ in 0..CASES.len() * 15 {
        advance_virtual_clock(Duration::from_millis(16));
        vm.run_script_proc()?;
        vm.tick_frame()?;
        let frame = vm.ctx.render_frame_with_effects();
        let Some(wipe) = frame.wipe.as_ref() else {
            if case == CASES.len() - 1 && counts[case] >= 3 {
                break;
            }
            continue;
        };
        let matches_case = |i: usize| wipe.wipe_type == CASES[i].0 && wipe.option == CASES[i].1;
        if !matches_case(case) {
            if counts[case] < 3 || case + 1 >= CASES.len() || !matches_case(case + 1) {
                bail!(
                    "unexpected VM wipe type={} options={:?}, case={case} counts={counts:?}",
                    wipe.wipe_type,
                    wipe.option
                );
            }
            case += 1;
        }
        if wipe.current.is_empty() || wipe.next.is_empty() {
            bail!("VM wipe inputs are missing at case {case}");
        }
        if wipe.progress > 0.0 && wipe.progress < 1.0 {
            counts[case] += 1;
            frames.push(frame);
        }
    }
    if counts.iter().any(|&count| count != 5) {
        bail!("not all authored VM wipe cases were sampled: {counts:?}");
    }
    println!(
        "[OK] authored VM WIPE_ALL cases={} frames={counts:?}",
        CASES.len()
    );
    Ok((vm.ctx.images, frames))
}
