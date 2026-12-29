// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Authored timed VMs run with independent owner-scoped virtual clocks.
#![cfg(feature = "test-fixtures")]

use siglus_scene_vm::runtime::forms::codes::*;
use std::{ffi::CString, fs, mem::size_of, ptr, slice};
use urgal_siglus_core::{
    abi::*,
    fixture::{Code, gameexe_with_size, scene_chunk, scene_pack},
    render_backend::hash_rgba_image,
};

#[path = "support/wipe_clock.rs"]
mod wipe_clock;
use wipe_clock::linear_wipe_progress_bits;

#[test]
fn generated_mask_vm_leases_one_texture_until_wipe_completion() {
    let dir = std::env::temp_dir().join(format!("urgal-wipe-mask-lease-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let mut code = Code::default();
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 0, ELM_STAGE_CREATE_OBJECT],
        &[1],
    );
    for (stage, red) in [(ELM_GLOBAL_FRONT, 41), (ELM_GLOBAL_BACK, 167)] {
        code.command(
            &[
                stage,
                ELM_STAGE_OBJECT,
                ELM_ARRAY,
                0,
                ELM_OBJECT_CREATE_RECT,
            ],
            &[0, 0, 64, 48, red, 50, 110, 255, 1, 0, 0],
        );
    }
    code.command_with_int_list(&[ELM_GLOBAL_WIPE_ALL], &[40, 96, 0], &[0, 5, 7]);
    code.command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )
    .unwrap();
    fs::write(dir.join("Gameexe.dat"), gameexe_with_size(64, 48, "start")).unwrap();
    let root = CString::new(dir.to_str().unwrap()).unwrap();
    let desc = UrgalCreateDescV1 {
        struct_size: size_of::<UrgalCreateDescV1>() as u32,
        engine_kind: URGAL_ENGINE_SIGLUS,
        nls: URGAL_NLS_SHIFT_JIS,
        render_mode: URGAL_RENDER_MODE_RENDER_IR,
        viewport_width: 64,
        viewport_height: 48,
        audio_sample_rate: 48000,
        audio_channels: 2,
        game_root_utf8: root.as_ptr(),
        save_root_utf8: ptr::null(),
        vfs: ptr::null(),
        host_callbacks: ptr::null(),
    };
    let new_ir = || UrgalRenderIrViewV1 {
        struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
        ir_version: 0,
        command_count: 0,
        texture_count: 0,
        generation: 0,
        command_bytes: ptr::null(),
        command_byte_len: 0,
        textures: ptr::null(),
    };
    // SAFETY: This test owns the sole engine, stable path and each outstanding
    // IR lease. All native pointers are inspected only before release.
    unsafe {
        let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
        // Even a small valid ABI viewport must not admit an oversized logical
        // dimension from the generated game's configuration before VM boot.
        for (width, height) in [(8193, 48), (64, 8193), (u32::MAX, 48)] {
            fs::write(
                dir.join("Gameexe.dat"),
                gameexe_with_size(width, height, "start"),
            )
            .unwrap();
            let mut invalid = ptr::null_mut();
            assert_eq!(
                (api.create.unwrap())(&desc, &mut invalid),
                URGAL_CORE_ERR_IO
            );
            assert!(invalid.is_null());
        }
        fs::write(dir.join("Gameexe.dat"), gameexe_with_size(64, 48, "start")).unwrap();
        let mut inst = ptr::null_mut();
        assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
        let mut step = UrgalStepResultV1 {
            struct_size: size_of::<UrgalStepResultV1>() as u32,
            ..Default::default()
        };
        let mut first = None;
        let mut held = None;
        let mut active = 0;
        for _ in 0..12 {
            assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
            let mut ir = new_ir();
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir),
                URGAL_CORE_OK
            );
            let textures = if ir.texture_count == 0 {
                &[]
            } else {
                slice::from_raw_parts(ir.textures, ir.texture_count as usize)
            };
            let masks: Vec<_> = textures
                .iter()
                .filter(|t| (t.width, t.height) == (64, 48))
                .collect();
            if let [mask] = masks.as_slice() {
                let pixels = slice::from_raw_parts(mask.pixels, mask.byte_len);
                let key = hash_rgba_image(64, 48, pixels);
                let plan = std::str::from_utf8(slice::from_raw_parts(
                    ir.command_bytes,
                    ir.command_byte_len,
                ))
                .unwrap();
                assert!(plan.contains(r#""wipe_type":40"#));
                assert!(plan.contains(&format!(r#""mask":"img_{key:016x}""#)));
                if let Some(prior) = first {
                    assert_eq!((mask.pixels, key), prior);
                } else {
                    first = Some((mask.pixels, key));
                }
                active += 1;
                if active == 5 {
                    held = Some((ir, **mask, key));
                    break;
                }
            } else {
                assert!(masks.is_empty());
            }
            (api.release_render_ir.unwrap())(inst, &ir);
        }
        let (ir, mask, key) = held.expect("five actual VM wipe progress frames");
        // A previously acquired lease must still hold the original bytes even
        // after the VM completes the wipe and no longer refers to that mask.
        for _ in 0..8 {
            assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
        }
        assert_eq!(
            hash_rgba_image(64, 48, slice::from_raw_parts(mask.pixels, mask.byte_len)),
            key
        );
        (api.release_render_ir.unwrap())(inst, &ir);
        let mut gone = new_ir();
        assert_eq!(
            (api.acquire_render_ir.unwrap())(inst, &mut gone),
            URGAL_CORE_OK
        );
        let textures = if gone.texture_count == 0 {
            &[]
        } else {
            slice::from_raw_parts(gone.textures, gone.texture_count as usize)
        };
        assert!(textures.iter().all(|t| (t.width, t.height) != (64, 48)));
        (api.release_render_ir.unwrap())(inst, &gone);
        (api.destroy.unwrap())(inst);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn authored_wipe_interrupt_restart_and_resize_retain_only_live_leases() {
    let dir = std::env::temp_dir().join(format!("urgal-wipe-lifecycle-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let mut code = urgal_siglus_core::fixture::wipe_lifecycle_code(64, 48);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )
    .unwrap();
    fs::write(dir.join("Gameexe.dat"), gameexe_with_size(64, 48, "start")).unwrap();
    let root = CString::new(dir.to_str().unwrap()).unwrap();
    let desc = UrgalCreateDescV1 {
        struct_size: size_of::<UrgalCreateDescV1>() as u32,
        engine_kind: URGAL_ENGINE_SIGLUS,
        nls: URGAL_NLS_SHIFT_JIS,
        render_mode: URGAL_RENDER_MODE_RENDER_IR,
        viewport_width: 64,
        viewport_height: 48,
        audio_sample_rate: 48000,
        audio_channels: 2,
        game_root_utf8: root.as_ptr(),
        save_root_utf8: ptr::null(),
        vfs: ptr::null(),
        host_callbacks: ptr::null(),
    };
    let new_ir = || UrgalRenderIrViewV1 {
        struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
        ir_version: 0,
        command_count: 0,
        texture_count: 0,
        generation: 0,
        command_bytes: ptr::null(),
        command_byte_len: 0,
        textures: ptr::null(),
    };
    let number = |plan: &str, field: &str| -> String {
        plan.split_once(&format!(r#""{field}":"#))
            .unwrap()
            .1
            .split([',', '}'])
            .next()
            .unwrap()
            .to_owned()
    };
    // SAFETY: all descriptors refer to this owned engine; the bytes below are
    // read only while their matching IR lease is outstanding, even across step/resize.
    unsafe {
        let api = &*urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
        let mut inst = ptr::null_mut();
        assert_eq!((api.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
        let mut step = UrgalStepResultV1 {
            struct_size: size_of::<UrgalStepResultV1>() as u32,
            ..Default::default()
        };
        let mut held: Option<(UrgalRenderIrViewV1, UrgalTextureViewV1, Vec<u8>, Vec<u8>)> = None;
        let mut previous = None;
        let mut seeds = [0; 3];
        let mut keys = [0; 3];
        let mut checked_held = 0;
        for frame in 0..17 {
            // Resize within the fresh third wipe. The held old mask must stay
            // immutable, while the next lease has the new logical dimensions.
            if frame == 12 {
                assert_eq!((api.on_resize.unwrap())(inst, 65, 49), URGAL_CORE_OK);
            }
            assert_eq!((api.step.unwrap())(inst, 16_000, &mut step), URGAL_CORE_OK);
            if let Some((old, mask, bytes, plan)) = held.take() {
                assert_eq!(slice::from_raw_parts(mask.pixels, mask.byte_len), &bytes);
                assert_eq!(
                    slice::from_raw_parts(old.command_bytes, old.command_byte_len),
                    &plan
                );
                assert_eq!(
                    (api.acquire_render_ir.unwrap())(inst, &mut new_ir()),
                    URGAL_CORE_ERR_INVALID_ARG
                );
                (api.release_render_ir.unwrap())(inst, &old);
                checked_held += 1;
            }
            let mut ir = new_ir();
            assert_eq!(
                (api.acquire_render_ir.unwrap())(inst, &mut ir),
                URGAL_CORE_OK
            );
            let plan =
                std::str::from_utf8(slice::from_raw_parts(ir.command_bytes, ir.command_byte_len))
                    .unwrap();
            let textures = if ir.texture_count == 0 {
                &[]
            } else {
                slice::from_raw_parts(ir.textures, ir.texture_count as usize)
            };
            let masks: Vec<_> = textures
                .iter()
                .filter(|t| t.texture_id == u32::MAX)
                .collect();
            let (w, h) = if frame < 12 { (64, 48) } else { (65, 49) };
            assert!(plan.contains(&format!(r#""logical_size":[{w},{h}]"#)));
            let group = match frame {
                0..=2 => Some(0),
                3..=5 => Some(1),
                9..=15 => Some(2),
                _ => None,
            };
            // Retired NEXT colors must disappear from the actual ABI material lease.
            let mut colors = textures
                .iter()
                .filter(|t| (t.width, t.height) == (1, 1))
                .map(|t| slice::from_raw_parts(t.pixels, t.byte_len).to_vec())
                .collect::<Vec<_>>();
            colors.sort();
            let expected_colors: &[u8] = match group {
                Some(0) => &[41, 167],
                Some(1) => &[95, 167],
                Some(2) => &[95, 211],
                None if frame < 9 => &[95],
                None => &[211],
                _ => unreachable!(),
            };
            assert_eq!(
                colors,
                expected_colors
                    .iter()
                    .map(|&red| vec![red, 50, 110, 255])
                    .collect::<Vec<_>>()
            );
            if let Some(group) = group {
                let [mask] = masks.as_slice() else {
                    panic!("frame {frame}: expected one active mask")
                };
                assert_eq!((mask.width, mask.height), (w, h));
                assert_eq!(mask.generation, ir.generation);
                let hash = hash_rgba_image(w, h, slice::from_raw_parts(mask.pixels, mask.byte_len));
                let seed: u32 = number(plan, "random_seed").parse().unwrap();
                let progress: f32 = number(plan, "progress").parse().unwrap();
                // Initial and restarted 192-ms wipes advance at 16 ms;
                // the natural final wipe lasts 96 ms using the same host step.
                let (elapsed_steps, duration_steps) = match frame {
                    0 | 1 | 3 | 4 | 9 | 10 => (0, 1),
                    2 | 5 => (1, 12),
                    _ => (frame - 10, 6),
                };
                assert_eq!(
                    progress.to_bits(),
                    linear_wipe_progress_bits(elapsed_steps, duration_steps),
                    "frame {frame}: exact authored lifetime and independent Q16 clock"
                );
                assert!(plan.contains(r#""wipe_type":40"#));
                assert!(plan.contains(&format!(r#""mask":"img_{hash:016x}""#)));
                if matches!(frame, 0 | 3 | 9) {
                    seeds[group] = seed;
                    keys[group] = hash;
                }
                assert_eq!(seed, seeds[group]);
                if let Some((old_group, old_w, old_h, old_hash, old_pixels)) = previous {
                    if (group, w, h) == (old_group, old_w, old_h) {
                        assert_eq!((hash, mask.pixels), (old_hash, old_pixels));
                    } else {
                        assert_ne!(hash, old_hash);
                    }
                }
                previous = Some((group, w, h, hash, mask.pixels));
                if matches!(frame, 2 | 5 | 11 | 15) {
                    held = Some((
                        ir,
                        **mask,
                        slice::from_raw_parts(mask.pixels, mask.byte_len).to_vec(),
                        plan.as_bytes().to_vec(),
                    ));
                    continue;
                }
            } else {
                assert!(
                    masks.is_empty(),
                    "cancelled/completed frame {frame} retained a mask"
                );
                assert!(!plan.contains(r#""kind":"wipe_composite""#));
            }
            (api.release_render_ir.unwrap())(inst, &ir);
        }
        assert_eq!(checked_held, 4);
        assert!(held.is_none());
        assert!(seeds[0] != seeds[1] && seeds[1] != seeds[2] && seeds[0] != seeds[2]);
        assert!(keys[0] != keys[1] && keys[1] != keys[2] && keys[0] != keys[2]);
        (api.destroy.unwrap())(inst);
        println!(
            "[OK] native authored restart, explicit end, mid-wipe resize and natural completion retired four held mask leases"
        );
    }
    fs::remove_dir_all(dir).unwrap();
}
