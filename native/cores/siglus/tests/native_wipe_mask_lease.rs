// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// One authored timed VM in its own executable: upstream virtual-clock time
// is process-global, so parallel unrelated unit tests must not advance it.
#![cfg(feature = "test-fixtures")]

use siglus_scene_vm::runtime::forms::codes::*;
use std::{ffi::CString, fs, mem::size_of, ptr, slice};
use urgal_siglus_core::{
    abi::*,
    fixture::{Code, gameexe_with_size, scene_chunk, scene_pack},
    render_backend::hash_rgba_image,
};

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
