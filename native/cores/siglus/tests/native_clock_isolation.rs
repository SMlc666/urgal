// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
#![cfg(feature = "test-fixtures")]

use siglus_scene_vm::runtime::forms::codes::*;
use std::{
    ffi::CString,
    fs,
    mem::size_of,
    path::{Path, PathBuf},
    ptr, slice,
    sync::atomic::{AtomicU64, Ordering},
};
use urgal_siglus_core::{
    abi::*,
    fixture::{Code, gameexe_with_size, scene_chunk, scene_pack, write_siglus_emote_fixture},
};

#[path = "support/wipe_clock.rs"]
mod wipe_clock;
use wipe_clock::linear_wipe_progress_bits;

const AUTHORED_WIPE_DURATION_MS: i32 = 96;

struct Fixture(PathBuf);
impl Fixture {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let dir = std::env::temp_dir().join(format!(
            "urgal-clock-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).unwrap();
        Self(dir)
    }

    fn wipe() -> Self {
        let fixture = Self::new();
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
        code.command_with_int_list(
            &[ELM_GLOBAL_WIPE_ALL],
            &[40, AUTHORED_WIPE_DURATION_MS, 0],
            &[0, 5, 7],
        );
        code.command(&[ELM_GLOBAL_TIMEWAIT], &[48]);
        code.command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
        fs::write(
            fixture.0.join("Scene.pck"),
            scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
        )
        .unwrap();
        fs::write(
            fixture.0.join("Gameexe.dat"),
            gameexe_with_size(64, 48, "start"),
        )
        .unwrap();
        fixture
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct Instance {
    api: &'static UrgalCoreInputObservationApiV1,
    ptr: *mut UrgalCoreInstance,
    // Keep the create descriptor's string alive through destroy.
    _root: CString,
}

#[derive(Debug, Eq, PartialEq)]
struct Frame {
    frame: u64,
    progress_bits: Option<u32>,
    hard_wait: bool,
    runtime_activity: u32,
    proc_generation: u64,
    emote: bool,
    textures: u32,
}

impl Instance {
    fn new(path: &Path) -> Self {
        let root = CString::new(path.to_str().unwrap()).unwrap();
        let desc = UrgalCreateDescV1 {
            struct_size: size_of::<UrgalCreateDescV1>() as u32,
            engine_kind: URGAL_ENGINE_SIGLUS,
            nls: URGAL_NLS_SHIFT_JIS,
            render_mode: URGAL_RENDER_MODE_RENDER_IR,
            viewport_width: 64,
            viewport_height: 48,
            audio_sample_rate: 48_000,
            audio_channels: 2,
            game_root_utf8: root.as_ptr(),
            save_root_utf8: ptr::null(),
            vfs: ptr::null(),
            host_callbacks: ptr::null(),
        };
        // SAFETY: generated path and descriptor are valid; all calls stay on
        // the creator thread, and every acquired lease is released.
        unsafe {
            let base = urgal_core_get_api(URGAL_CORE_ABI_VERSION_1);
            assert!(!base.is_null());
            assert!(((*base).struct_size as usize) >= size_of::<UrgalCoreInputObservationApiV1>());
            let api = &*base.cast::<UrgalCoreInputObservationApiV1>();
            assert_eq!(
                api.observation_version,
                URGAL_CORE_INPUT_OBSERVATION_VERSION_1
            );
            let mut inst = ptr::null_mut();
            assert_eq!((api.base.create.unwrap())(&desc, &mut inst), URGAL_CORE_OK);
            assert!(!inst.is_null());
            Self {
                api,
                ptr: inst,
                _root: root,
            }
        }
    }

    fn step(&mut self, dt: u64) -> Frame {
        // SAFETY: this owned pointer is live on its creator thread.
        unsafe {
            let mut step = UrgalStepResultV1 {
                struct_size: size_of::<UrgalStepResultV1>() as u32,
                ..Default::default()
            };
            assert_eq!(
                (self.api.base.step.unwrap())(self.ptr, dt, &mut step),
                URGAL_CORE_OK
            );
            let mut ir = UrgalRenderIrViewV1 {
                struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
                ir_version: 0,
                command_count: 0,
                texture_count: 0,
                generation: 0,
                command_bytes: ptr::null(),
                command_byte_len: 0,
                textures: ptr::null(),
            };
            assert_eq!(
                (self.api.base.acquire_render_ir.unwrap())(self.ptr, &mut ir),
                URGAL_CORE_OK
            );
            let bytes = slice::from_raw_parts(ir.command_bytes, ir.command_byte_len).to_vec();
            let textures = ir.texture_count;
            (self.api.base.release_render_ir.unwrap())(self.ptr, &ir);
            let commands = std::str::from_utf8(&bytes).unwrap();
            let mut observation = UrgalInputObservationV1 {
                struct_size: size_of::<UrgalInputObservationV1>() as u32,
                scope: 0,
                offers: 0,
                consumed: 0,
                frame_index: 0,
                wait_sequence: 0,
                consumed_wait_sequence: 0,
                runtime_activity: 0,
                runtime_reserved: 0,
                proc_generation: 0,
            };
            assert_eq!(
                (self.api.observe_input.unwrap())(self.ptr, &mut observation),
                URGAL_CORE_OK
            );
            assert_eq!(observation.frame_index, step.frame_index);
            let progress_bits = commands.split_once("\"progress\":").map(|(_, tail)| {
                let token = tail.split([',', '}']).next().unwrap();
                token.parse::<f32>().unwrap().to_bits()
            });
            Frame {
                frame: step.frame_index,
                progress_bits,
                hard_wait: observation.scope == URGAL_INPUT_SCOPE_HARD_DECIDE,
                runtime_activity: observation.runtime_activity,
                proc_generation: observation.proc_generation,
                emote: commands.contains("\"emote_sprite\""),
                textures,
            }
        }
    }
}
impl Drop for Instance {
    fn drop(&mut self) {
        // SAFETY: no lease or foreign callback outlives this instance.
        unsafe { (self.api.base.destroy.unwrap())(self.ptr) }
    }
}

fn baseline(path: &Path, steps: &[u64]) -> Vec<Frame> {
    let mut instance = Instance::new(path);
    steps.iter().map(|&dt| instance.step(dt)).collect()
}

#[test]
fn generated_native_clocks_do_not_advance_each_other() {
    let wipe = Fixture::wipe();
    let emote = Fixture::new();
    write_siglus_emote_fixture(&emote.0).unwrap();

    // Single-host timing remains the ordinary three-step witness and both
    // the actual 96-ms wipe and following timed wait must finish naturally.
    let a_steps = [
        16_000, 16_000, 16_000, 0, 16_000, 16_000, 16_000, 16_000, 16_000, 16_000, 16_000, 16_000,
        16_000, 16_000, 16_000, 16_000,
    ];
    let b_steps = [48_000, 0, 11_500, 93_000, 16_000, 8_000, 16_000, 16_000];
    let a_alone = baseline(&wipe.0, &a_steps);
    let b_alone = baseline(&emote.0, &b_steps);
    let expected_progress = [
        Some(0),
        Some(0),
        Some(16),
        Some(16),
        Some(32),
        Some(48),
        Some(64),
        Some(80),
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
    ]
    .map(|elapsed| {
        elapsed.map(|milliseconds| {
            linear_wipe_progress_bits(milliseconds, AUTHORED_WIPE_DURATION_MS as u64)
        })
    });
    assert_eq!(
        a_alone
            .iter()
            .take(3)
            .map(|f| f.progress_bits)
            .collect::<Vec<_>>(),
        expected_progress[..3],
        "the ordinary three-step witness carries exact independent Q16 ticks"
    );
    assert_eq!(
        a_alone
            .iter()
            .map(|frame| frame.progress_bits)
            .collect::<Vec<_>>(),
        expected_progress,
        "unchanged independent 96-ms wipe, including a zero step"
    );
    assert_eq!(
        a_alone.iter().position(|frame| frame.hard_wait),
        Some(12),
        "unchanged native forced wait after wipe and TIMEWAIT"
    );
    assert!(a_alone[12..].iter().all(|frame| frame.hard_wait));
    let first_emote = b_alone
        .iter()
        .position(|frame| frame.emote)
        .expect("authored CREATE_EMOTE");
    assert!(
        b_alone
            .iter()
            .skip(first_emote + 1)
            .any(|frame| !frame.emote),
        "TIMEWAIT then FREE"
    );

    let mut a = Instance::new(&wipe.0);
    let mut b = Instance::new(&emote.0);
    let mut actual_a = Vec::new();
    let mut actual_b = Vec::new();
    for (index, dt) in a_steps.into_iter().enumerate() {
        // A receives the exact same steps. B is driven only between them,
        // including a zero step, a long pause of A, and a sub-ms dt.
        if (2..2 + b_steps.len()).contains(&index) {
            actual_b.push(b.step(b_steps[index - 2]));
        }
        actual_a.push(a.step(dt));
    }
    eprintln!(
        "generated A alone first3={:?}, interleaved first3={:?}",
        a_alone
            .iter()
            .take(3)
            .map(|f| f.progress_bits.map(f32::from_bits))
            .collect::<Vec<_>>(),
        actual_a
            .iter()
            .take(3)
            .map(|f| f.progress_bits.map(f32::from_bits))
            .collect::<Vec<_>>(),
    );
    assert_eq!(actual_a, a_alone);
    assert_eq!(actual_b, b_alone);

    // Destruction/recreation is not a time advance or reset of another VM.
    // Keep one instance suspended while the other finishes and is replaced.
    drop(a);
    let mut fresh_a = Instance::new(&wipe.0);
    let mut first = Vec::new();
    first.push(fresh_a.step(a_steps[0]));
    drop(b);
    let mut fresh_b = Instance::new(&emote.0);
    first.push(fresh_a.step(a_steps[1]));
    for (index, dt) in b_steps.into_iter().enumerate() {
        assert_eq!(fresh_b.step(dt), b_alone[index]);
    }
    drop(fresh_b);
    for dt in a_steps.into_iter().skip(2) {
        first.push(fresh_a.step(dt));
    }
    assert_eq!(first, a_alone);
}
