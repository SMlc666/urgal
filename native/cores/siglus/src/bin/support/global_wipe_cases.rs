// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Real generated VM WIPE_ALL commands, not manually populated sprite fields.
use anyhow::{Context, Result, bail};
use siglus_assets::scene_pck::ScenePck;
use siglus_scene_vm::GeneratedWipeMaskCache;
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
    (200, &[0, 1, 1]),
    (200, &[1, 0, 1]),
    (200, &[2, 2, 2]),
    (200, &[3, 1, 0]),
    (210, &[0, 0]),
    (210, &[5, 1]),
    (210, &[11, 1, 17, 29]),
    (211, &[4, 1]),
    (211, &[6, 0]),
    (211, &[10, 1]),
    (212, &[0]),
    (212, &[5]),
    (212, &[6]),
    (212, &[11, 0, 17, 29]),
    (213, &[1]),
    (213, &[7]),
    (214, &[4]),
    (214, &[10]),
    (215, &[1, 0, 5, 8, 40, 30]),
    (215, &[2, 1, 8, 4, 55, 35]),
    (215, &[0, 0, -5, 2, 80, 47]),
    // Both existing logical viewports have inclusive top=0.5 at the
    // exact middle VM tick. The old normalized reference lost row zero.
    (215, &[0, 0, 0, 1, 65, 8]),
    (215, &[2, 1, 0, 1, 65, 8]),
    (900, &[0]),
    (900, &[1]),
    (901, &[0, 16000, 1, 0, 0]),
    (901, &[1, 16000, -1, 3, 1]),
    (901, &[1, 16000, 1, 3, 0]),
    (5, &[0, 1, 7]),
    (10, &[1, 3, 5]),
    (11, &[0, 4, 7]),
    (20, &[2, 3, 5, 1, 1]),
    (21, &[1, 4, 6, 2, 0]),
    (22, &[0, 3, 5, 4, 1]),
    (30, &[1, 3, 5, 7, 0]),
    (31, &[0, 5, 3, 6, 1]),
    (32, &[2, 2, 5, 0, 1]),
    (40, &[0, 5, 7]),
    (41, &[1, 1, 3]),
    (42, &[2, 0, 3]),
    (43, &[0, 4, 7]),
    (44, &[1, 3]),
    (60, &[0, 0, 1]),
    (61, &[1, 2, 0]),
    (62, &[2, 1, 1]),
    (63, &[0, 1]),
    (64, &[1, 1, 0]),
    (65, &[2, 0, 1]),
    (66, &[0, 2, 0]),
    (67, &[1, 3, 1]),
    (68, &[2, 1, 0]),
    (69, &[0, 0, 1]),
    (70, &[1, 10, 14, 0, 0, 1]),
    (71, &[2, 10, 14, 1, 1, 0]),
    (72, &[0, 10, 14, 0, 2, 1]),
    (73, &[1, 10, 14, 1, 3, 0]),
    (74, &[2, 10, 14, 0, 0, 1]),
    (75, &[0, 10, 14, 1, 1, 0]),
    (76, &[1, 10, 14, 0, 2, 1]),
    (77, &[2, 10, 14, 1, 3, 0]),
    (78, &[0, 10, 14, 0, 0, 1]),
    (79, &[1, 10, 14, 1, 1, 0]),
    (80, &[1, 0]),
    (81, &[0, 1]),
    (82, &[2, 0]),
    (83, &[1, 1]),
    (90, &[0, 13, 9, 0, 1]),
    (91, &[1, 13, 9, 1, 0]),
    (92, &[2, 13, 9, 0, 1]),
    (93, &[0, 13, 9, 1, 0]),
    (100, &[0, 3]),
    (101, &[1, 2, 7]),
    (102, &[0, 1, 9]),
    (110, &[2, 2]),
    (111, &[1, 3, 8, 7]),
    (120, &[0, 1, 1]),
    (121, &[2, 0, 7, 1]),
    (122, &[1, 1, 9, 0]),
    (130, &[0, 0, 7]),
    (131, &[1, 1, 9]),
    (132, &[2, 0, 6, 7]),
    (140, &[0, 1]),
    (141, &[1, 7, 0]),
    (142, &[2, 5, 1]),
    (150, &[0, 12, 9, 1, 0]),
    (151, &[1, 12, 9, 7, 1]),
    (152, &[2, 12, 9, 7, 0]),
    (40, &[0, 5, 7]),
    (300, &[0, 450, 0]),
    (300, &[1, 450, 0]),
    (300, &[0, 300, 1]),
    (300, &[1, 600, 2]),
    (300, &[0, 1200, 0]),
    (301, &[0, 450, 0]),
    (301, &[1, 450, 0]),
    (301, &[1, 300, 1]),
    (301, &[0, 600, 2]),
    (301, &[1, 1200, 0]),
];

// These raw authored values intentionally exercise the upstream renderer's
// fallback, not its unimplemented original effect semantics. The final
// known generated-mask case independently tests the same endpoint rules.
const FALLBACK_CASES: &[(i32, &[i32])] = &[
    (6, &[0]),
    (6, &[1]),
    (199, &[2]),
    (900, &[2]),                 // MASK_WIPE_ALL names an absent generated BMP.
    (901, &[0, 16000, 0, 0, 0]), // same absent BMP, rotating-mask negative control.
    (3, &[]),                    // unsupported outside the mask family, generic fallback negative.
];
const MASK_ENDPOINT_CONTROL: (i32, &[i32]) = (5, &[0, 2, 7]);

/// A small, asymmetric generated 24-bit BMP mask; no media from an existing game.
fn write_mask_bmp(dir: &Path) -> Result<()> {
    const W: usize = 7;
    const H: usize = 5;
    const STRIDE: usize = (W * 3 + 3) & !3;
    let mut bmp = vec![0; 54 + STRIDE * H];
    let len = bmp.len() as u32;
    bmp[..2].copy_from_slice(b"BM");
    bmp[2..6].copy_from_slice(&len.to_le_bytes());
    bmp[10..14].copy_from_slice(&54_u32.to_le_bytes());
    bmp[14..18].copy_from_slice(&40_u32.to_le_bytes());
    bmp[18..22].copy_from_slice(&(W as u32).to_le_bytes());
    bmp[22..26].copy_from_slice(&(H as u32).to_le_bytes());
    bmp[26..28].copy_from_slice(&1_u16.to_le_bytes());
    bmp[28..30].copy_from_slice(&24_u16.to_le_bytes());
    for y in 0..H {
        for x in 0..W {
            let gray = if (x + 2 * y) % 5 < 2 { 32 } else { 224 };
            let offset = 54 + y * STRIDE + x * 3;
            bmp[offset..offset + 3].fill(gray);
        }
    }
    fs::write(dir.join("wipe-test.bmp"), bmp)?;
    Ok(())
}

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
    write_mask_bmp(dir)?;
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
    let cases: Vec<_> = CASES
        .iter()
        .chain(FALLBACK_CASES)
        .copied()
        .chain(std::iter::once(MASK_ENDPOINT_CONTROL))
        .collect();
    for (i, (kind, options)) in cases.iter().enumerate() {
        code.line(i as i32 + 2);
        scene_pattern(
            &mut code,
            codes::ELM_GLOBAL_BACK,
            i + 1,
            width as i32,
            height as i32,
        );
        if matches!(*kind, 900 | 901) {
            code.typed_command_with_int_list(
                &[codes::ELM_GLOBAL_MASK_WIPE_ALL],
                &[
                    (codes::FM_STR, if i < CASES.len() { 0 } else { 1 }),
                    (codes::FM_INT, *kind),
                    (codes::FM_INT, 96),
                    (codes::FM_INT, 0),
                ],
                options,
            );
        } else {
            code.command_with_int_list(&[codes::ELM_GLOBAL_WIPE_ALL], &[*kind, 96, 0], options);
        }
    }
    let mut vm = fixture_vm(
        dir,
        width,
        height,
        code,
        &["wipe-test.bmp", "missing-generated-mask.bmp"],
    )?;

    let mut counts = vec![0; cases.len()];
    let mut previous_progress = vec![None; cases.len()];
    let mut case = 0;
    let mut frames = Vec::new();
    let mut mask_cache = GeneratedWipeMaskCache::default();
    let mut completed = false;
    for _ in 0..cases.len() * 15 {
        advance_virtual_clock(Duration::from_millis(16));
        vm.run_script_proc()?;
        vm.tick_frame()?;
        let frame = vm.ctx.render_frame_with_effects();
        let Some(wipe) = frame.wipe.as_ref() else {
            if case == cases.len() - 1 && counts[case] == 6 {
                if frame.sprites.is_empty() {
                    bail!("VM retired the final wipe without a visible completion scene");
                }
                completed = true;
                break;
            }
            continue;
        };
        let matches_case = |i: usize| wipe.wipe_type == cases[i].0 && wipe.option == cases[i].1;
        if !matches_case(case) {
            if counts[case] < 3 || case + 1 >= cases.len() || !matches_case(case + 1) {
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
        let fallback = case >= CASES.len() && case < CASES.len() + FALLBACK_CASES.len();
        if fallback {
            if wipe.mask_image_id.is_some()
                || mask_cache.resolve(Some(wipe), width, height).is_some()
            {
                bail!("unexpected material for authored raw fallback at case {case}");
            }
        } else if matches!(wipe.wipe_type, 900 | 901) {
            let mask = wipe
                .mask_image_id
                .as_ref()
                .and_then(|h| vm.ctx.images.get(h))
                .context("actual MASK_WIPE did not resolve the generated mask")?;
            if mask.width != 7 || mask.height != 5 {
                bail!("unexpected actual mask dimensions");
            }
        }
        if case >= CASES.len() {
            // Capture the actual initial VM frame once, retaining the five
            // interior samples. Completion retires the WIPE plan.
            if previous_progress[case] != Some(wipe.progress) {
                previous_progress[case] = Some(wipe.progress);
                counts[case] += 1;
                frames.push(frame);
            }
        } else if wipe.progress > 0.0 && wipe.progress < 1.0 {
            counts[case] += 1;
            frames.push(frame);
        }
    }
    if !completed
        || counts
            .iter()
            .enumerate()
            .any(|(i, &count)| count != if i < CASES.len() { 5 } else { 6 })
    {
        bail!("not all authored VM wipe cases were sampled: {counts:?}");
    }
    println!(
        "[OK] authored VM WIPE_ALL cases={} frames={counts:?}",
        cases.len()
    );
    Ok((vm.ctx.images, frames))
}

/// Actual native order-limited scroll WIPE with an opaque stationary UNDER
/// and two overlapping independently alpha96 moving source rectangles on
/// each side. Do not synthesize target alpha or render plans at test time.
pub(super) fn build_transparent_alpha(
    dir: &Path,
    width: u32,
    height: u32,
    blend: i32,
) -> Result<(ImageManager, Vec<RenderFrame>)> {
    if !(0..=4).contains(&blend) {
        bail!("invalid native OBJECT.BLEND property");
    }
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(10).command(
        &[
            codes::ELM_GLOBAL_STAGE,
            codes::ELM_ARRAY,
            0,
            codes::ELM_STAGE_CREATE_OBJECT,
        ],
        &[4],
    );
    let rect = |code: &mut Code, stage, id, order, x, y, w, h, rgba: [i32; 4]| {
        code.command(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                id,
                codes::ELM_OBJECT_CREATE_RECT,
            ],
            &[0, 0, w, h, rgba[0], rgba[1], rgba[2], rgba[3], 1, x, y],
        );
        code.typed_command_overload(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                id,
                codes::ELM_OBJECT_ORDER,
            ],
            1,
            &[(codes::FM_INT, order)],
        );
        if id == 2 {
            // Real native property; first moving layer keeps Normal so the
            // second overlapping alpha96 sprite has a nonzero destination.
            code.typed_command_overload(
                &[
                    stage,
                    codes::ELM_STAGE_OBJECT,
                    codes::ELM_ARRAY,
                    id,
                    codes::ELM_OBJECT_BLEND,
                ],
                1,
                &[(codes::FM_INT, blend)],
            );
        }
    };
    rect(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        0,
        0,
        0,
        0,
        width as i32,
        height as i32,
        [0, 0, 200, 255],
    );
    rect(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        1,
        10,
        0,
        0,
        48,
        40,
        [240, 0, 0, 96],
    );
    rect(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        2,
        11,
        8,
        8,
        40,
        40,
        [0, 240, 0, 96],
    );
    rect(
        &mut code,
        codes::ELM_GLOBAL_BACK,
        1,
        10,
        8,
        0,
        48,
        40,
        [240, 240, 0, 96],
    );
    rect(
        &mut code,
        codes::ELM_GLOBAL_BACK,
        2,
        11,
        16,
        8,
        40,
        40,
        [0, 240, 240, 96],
    );
    code.typed_command_with_int_list_named(
        &[codes::ELM_GLOBAL_WIPE],
        &[
            (codes::FM_INT, 200),
            (codes::FM_INT, 96),
            (codes::FM_INT, 0),
        ],
        &[0, 1, 1],
        &[(4, 10), (5, 11), (6, 0), (7, 0)],
    );
    code.command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
    let mut vm = fixture_vm(dir, width, height, code, &[])?;
    let mut frames = Vec::new();
    for _ in 0..12 {
        advance_virtual_clock(Duration::from_millis(16));
        vm.run_script_proc()?;
        vm.tick_frame()?;
        let frame = vm.ctx.render_frame_with_effects();
        let Some(wipe) = frame.wipe.as_ref() else {
            continue;
        };
        if wipe.wipe_type != 200
            || wipe.under.len() != 1
            || wipe.current.len() != 2
            || wipe.next.len() != 2
        {
            bail!("Unexpected actual native transparent WIPE partition");
        }
        let expected = siglus_scene_vm::layer::SpriteBlend::from_i64(i64::from(blend));
        for side in [&wipe.current, &wipe.next] {
            if side[0].sprite.blend != siglus_scene_vm::layer::SpriteBlend::Normal
                || side[1].sprite.blend != expected
            {
                bail!("Native moving layer OBJECT.BLEND was not applied");
            }
        }
        for sprite in wipe.current.iter().chain(&wipe.next) {
            let image = sprite
                .sprite
                .image_id
                .as_ref()
                .and_then(|h| vm.ctx.images.get(h))
                .context("native alpha96 source texture missing")?;
            let (pixels, remainder) = image.rgba.as_chunks::<4>();
            if !remainder.is_empty() || pixels.iter().any(|p| p[3] != 96) {
                bail!("Native moving source alpha changed from authored 96");
            }
        }
        frames.push(frame);
    }
    if frames.len() < 5 {
        bail!("Missing actual native transparent WIPE frames");
    }
    Ok((vm.ctx.images, frames))
}

fn fixture_vm(
    dir: &Path,
    width: u32,
    height: u32,
    mut code: Code,
    strings: &[&str],
) -> Result<SceneVm<'static>> {
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), strings))]),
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
    Ok(vm)
}

/// A real authored interruption and restart, including ordinary frames after
/// explicit and natural completion. The normal 627-frame matrix is unchanged.
pub(super) fn build_lifecycle(
    dir: &Path,
    width: u32,
    height: u32,
) -> Result<(ImageManager, Vec<RenderFrame>)> {
    fs::create_dir_all(dir)?;
    let code = urgal_siglus_core::fixture::wipe_lifecycle_code(width, height);
    let mut vm = fixture_vm(dir, width, height, code, &[])?;
    let mut frames = Vec::new();
    for i in 0..17 {
        advance_virtual_clock(Duration::from_millis(16));
        vm.run_script_proc()?;
        vm.tick_frame()?;
        let frame = vm.ctx.render_frame_with_effects();
        let expected_wait = match i {
            0..=5 => Some(false),
            9..=15 => Some(true),
            _ => None,
        };
        if vm.ctx.globals.wipe.as_ref().map(|w| w.wait_flag) != expected_wait
            || frame.wipe.is_some() != expected_wait.is_some()
        {
            bail!("authored wipe lifecycle lost its expected active/wait state at frame {i}");
        }
        frames.push(frame);
    }
    println!(
        "[OK] authored nonblocking WIPE_ALL retrigger, WIPE_END, and fresh natural completion (17 frames)"
    );
    Ok((vm.ctx.images, frames))
}
