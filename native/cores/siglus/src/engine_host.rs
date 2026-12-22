// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Headless multi-engine host backed by real upstream `xmoezzz/siglus_rs`
//! runtimes (`siglus_scene_vm`, `reallive`, `avg32`) with fail-closed
//! `engine_detect::detect_game_root` routing and deterministic `virtual-clock`
//! stepping.

use core::ffi::{CStr, c_char};
use core::mem::size_of;
use std::collections::VecDeque;
use std::ffi::CString;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use anyhow::{Context, Result};
use avg32::{
    AVG32_HEIGHT, AVG32_WIDTH, Avg32Engine, EngineOptions as Avg32Options, Key as Avg32Key,
    Nls as Avg32Nls,
};
use engine_detect::{EngineKind, detect_game_root};
use reallive::Nls as RealLiveNls;
use reallive::engine::{Engine as RealLiveEngine, EngineOptions as RealLiveOptions};
use reallive::input::{
    Button as RealLiveButton, InputEvent as RealLiveInputEvent, Key as RealLiveKey,
};
use siglus_assets::gameexe::{GameexeConfig, decode_gameexe_dat_bytes};
use siglus_assets::scene_pck::ScenePck;
use siglus_scene_vm::assets::RgbaImage;
use siglus_scene_vm::audio::{AudioHub, pull_backend::PullAudioOutput};
use siglus_scene_vm::platform_time::advance_virtual_clock;
use siglus_scene_vm::resource::{
    find_initial_gameexe_path, find_scene_pck_path, load_gameexe_decode_options,
    load_scene_pck_decode_options, read_file_bytes,
};
use siglus_scene_vm::runtime::forms::syscom as syscom_form;
use siglus_scene_vm::runtime::globals::{
    SyscomPendingProc, SyscomPendingProcKind, SystemMessageBoxButton, SystemMessageBoxModalState,
    WipeState,
};
use siglus_scene_vm::runtime::input::{VmKey, VmMouseButton};
use siglus_scene_vm::runtime::wait::VmWait;
use siglus_scene_vm::runtime::{CommandContext, ProcKind};
use siglus_scene_vm::scene_stream::SceneStream;
use siglus_scene_vm::vm::{SceneVm, VmConfig};

use crate::abi::{
    URGAL_CORE_ERR_ABI_MISMATCH, URGAL_CORE_ERR_INTERNAL, URGAL_CORE_ERR_INVALID_ARG,
    URGAL_CORE_ERR_IO, URGAL_CORE_ERR_UNSUPPORTED, URGAL_KEY_DOWN, URGAL_KEY_REPEAT, URGAL_KEY_UP,
    URGAL_LOG_ERROR, URGAL_LOG_INFO, URGAL_MOUSE_BUTTON_LEFT, URGAL_MOUSE_BUTTON_MIDDLE,
    URGAL_MOUSE_BUTTON_RIGHT, URGAL_NLS_BIG5, URGAL_NLS_EUC_KR, URGAL_NLS_GBK, URGAL_NLS_SHIFT_JIS,
    URGAL_NLS_UTF8, URGAL_NLS_WINDOWS_1252, URGAL_PIXEL_FORMAT_RGBA8888, URGAL_POINTER_DOWN,
    URGAL_POINTER_MOVE, URGAL_POINTER_UP, URGAL_POINTER_WHEEL, URGAL_RENDER_MODE_CPU_FRAMEBUFFER,
    URGAL_RENDER_MODE_HYBRID, URGAL_RENDER_MODE_RENDER_IR, URGAL_STEP_FLAG_AUDIO_ACTIVE,
    URGAL_STEP_FLAG_FRAME_DIRTY, URGAL_STEP_FLAG_IR_DIRTY, URGAL_STEP_FLAG_QUIT_REQUESTED,
    UrgalCreateDescV1, UrgalFramebufferViewV1, UrgalHostCallbacksV1, UrgalRenderIrViewV1,
    UrgalStepResultV1, UrgalTextureViewV1,
};
use crate::render_backend::{
    ImageHashCache, translate_flat_rgba_frame, translate_siglus_render_frame_with_options,
};
use crate::vfs_bridge::{SAVE_NAMESPACE, UrgalGameFsAdapter, UrgalVfsClient};

const MAX_VIEWPORT_DIM: u32 = 8192;
const MAX_INPUT_QUEUE: usize = 256;

#[derive(Debug, Clone, Copy, Default)]
pub struct VirtualClock {
    elapsed_us: u64,
    frame_index: u64,
}

impl VirtualClock {
    pub fn advance(&mut self, dt_us: u64) -> u64 {
        self.elapsed_us = self.elapsed_us.saturating_add(dt_us);
        self.frame_index = self.frame_index.saturating_add(1);
        self.frame_index
    }

    pub fn elapsed_us(&self) -> u64 {
        self.elapsed_us
    }

    pub fn frame_index(&self) -> u64 {
        self.frame_index
    }
}

#[derive(Debug, Clone, Copy)]
pub enum InputEvent {
    Pointer {
        kind: u32,
        x: f32,
        y: f32,
        button: u32,
        wheel_delta_x: f32,
        wheel_delta_y: f32,
        modifiers: u32,
    },
    Key {
        kind: u32,
        keycode: u32,
        scancode: u32,
        unicode_cp: u32,
        modifiers: u32,
    },
    Resize {
        width: u32,
        height: u32,
    },
}

struct HostCallbackSink {
    callbacks: Option<UrgalHostCallbacksV1>,
}

impl HostCallbackSink {
    /// # Safety
    /// If `raw` is non-null, it must point to a valid `UrgalHostCallbacksV1` whose
    /// `user_data` and function pointers outlive the engine instance.
    unsafe fn from_raw(raw: *const UrgalHostCallbacksV1) -> Result<Self, i32> {
        if raw.is_null() {
            return Ok(Self { callbacks: None });
        }
        // SAFETY: Caller guarantees at least the leading `struct_size` field is readable.
        let struct_size = unsafe { core::ptr::addr_of!((*raw).struct_size).read() };
        if (struct_size as usize) < size_of::<UrgalHostCallbacksV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        // SAFETY: `struct_size` covers the full `UrgalHostCallbacksV1`.
        let cb = unsafe { *raw };
        Ok(Self {
            callbacks: Some(cb),
        })
    }

    fn log(&self, level: u32, msg: &str) {
        if let Some(cb) = self.callbacks
            && let Some(log_fn) = cb.log
        {
            let ptr = msg.as_ptr().cast::<c_char>();
            // SAFETY: `msg` is valid UTF-8 for `msg.len()` bytes.
            unsafe {
                log_fn(cb.user_data, level, ptr, msg.len());
            }
        }
    }

    fn set_window_title(&self, title: &str) {
        if let Some(cb) = self.callbacks
            && let Some(title_fn) = cb.set_window_title
        {
            let ptr = title.as_ptr().cast::<c_char>();
            // SAFETY: `title` is valid UTF-8 for `title.len()` bytes.
            unsafe {
                title_fn(cb.user_data, ptr, title.len());
            }
        }
    }

    fn request_quit(&self, exit_code: i32) {
        if let Some(cb) = self.callbacks
            && let Some(quit_fn) = cb.request_quit
        {
            // SAFETY: Host callback pointer was validated at creation.
            unsafe {
                quit_fn(cb.user_data, exit_code);
            }
        }
    }

    pub fn message_box(&self, title: &str, body: &str) {
        let formatted = format!("[message_box] {title}: {body}");
        self.log(URGAL_LOG_INFO, &formatted);
    }
}

// ---------------------------------------------------------------------------
// Upstream Siglus VM Boot Helpers (matching upstream `host.rs` & `vm_replay.rs`)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
struct SiglusBootConfig {
    start_scene: String,
    start_z: i32,
    menu_scene: String,
    menu_z: i32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SiglusProcType {
    Script,
    StartWarning,
    SyscomWarning,
    MsgBack,
    ReturnToMenu,
    GameEndWipe,
    Disp,
    EndGame,
    GameTimerStart,
    TimeWait,
}

#[derive(Debug, Clone)]
struct SiglusProcFrame {
    ty: SiglusProcType,
    option: i32,
    deadline_frame: Option<u32>,
}

#[derive(Debug, Default)]
struct SiglusProcFlow {
    stack: Vec<SiglusProcFrame>,
    booted_menu: bool,
    pending_syscom_proc: Option<SyscomPendingProc>,
}

impl SiglusProcFlow {
    fn push(&mut self, ty: SiglusProcType, option: i32) {
        self.stack.push(SiglusProcFrame {
            ty,
            option,
            deadline_frame: None,
        });
    }

    fn pop(&mut self) {
        let _ = self.stack.pop();
    }

    fn top(&self) -> Option<&SiglusProcFrame> {
        self.stack.last()
    }

    fn top_mut(&mut self) -> Option<&mut SiglusProcFrame> {
        self.stack.last_mut()
    }
}

fn try_load_gameexe(project_dir: &Path) -> Option<GameexeConfig> {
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

fn gameexe_screen_size(cfg: &GameexeConfig) -> Option<(u32, u32)> {
    let entry = cfg.get_entry("SCREEN_SIZE")?;
    let w = entry.item_unquoted(0)?.trim().parse::<u32>().ok()?;
    let h = entry.item_unquoted(1)?.trim().parse::<u32>().ok()?;
    if w == 0 || h == 0 {
        return None;
    }
    Some((w, h))
}

fn gameexe_scene_entry(cfg: &GameexeConfig, key: &str) -> Option<(String, i32)> {
    let entry = cfg.get_entry(key)?;
    let scene = entry.item_unquoted(0)?.trim().trim_matches('"').to_string();
    if scene.is_empty() {
        return None;
    }
    let z = entry
        .item_unquoted(1)
        .and_then(|s| s.trim().parse::<i32>().ok())
        .unwrap_or(0);
    Some((scene, z))
}

fn resolve_initial_size(project_dir: &Path, fallback: (u32, u32)) -> (u32, u32) {
    try_load_gameexe(project_dir)
        .as_ref()
        .and_then(gameexe_screen_size)
        .unwrap_or(fallback)
}

fn resolve_boot_config(project_dir: &Path) -> SiglusBootConfig {
    let cfg = try_load_gameexe(project_dir);
    let (start_scene, start_z) = cfg
        .as_ref()
        .and_then(|c| gameexe_scene_entry(c, "START_SCENE"))
        .unwrap_or_else(|| ("_start".to_string(), 0));
    let (menu_scene, menu_z) = cfg
        .as_ref()
        .and_then(|c| gameexe_scene_entry(c, "MENU_SCENE"))
        .unwrap_or_else(|| ("_menu".to_string(), 0));
    SiglusBootConfig {
        start_scene,
        start_z,
        menu_scene,
        menu_z,
    }
}

struct SiglusRuntime {
    boot: SiglusBootConfig,
    has_menu_scene: bool,
    flow: SiglusProcFlow,
    vm: SceneVm<'static>,
    redraw_count: u32,
    script_needs_pump: bool,
    script_resume_after_redraw: bool,
    suppress_render_once: bool,
    syscom_suspended_waits: Vec<(usize, VmWait, String)>,
    pending_exit: bool,
}

impl SiglusRuntime {
    fn open(
        project_dir: &Path,
        fallback_size: (u32, u32),
        sample_rate: u32,
    ) -> Result<(Self, (u32, u32))> {
        let initial_size = resolve_initial_size(project_dir, fallback_size);
        let boot = resolve_boot_config(project_dir);

        let pck_path = find_scene_pck_path(project_dir)
            .with_context(|| format!("locate Scene.pck under {}", project_dir.display()))?;
        let opt = load_scene_pck_decode_options(project_dir)?;
        let pck = ScenePck::load_lazy(&pck_path, &opt)
            .with_context(|| format!("open Scene.pck: {}", pck_path.display()))?;

        let matched_start = pck.find_scene_no(&boot.start_scene);
        let has_menu_scene = pck.find_scene_no(&boot.menu_scene).is_some();
        let scene_no = matched_start.unwrap_or(0);
        let (owner, range) = pck
            .scn_data_shared(scene_no)
            .with_context(|| format!("scene_no out of range: {scene_no}"))?;
        let mut stream =
            SceneStream::new_shared_range_with_string_codec(owner, range, pck.string_codec)?;
        stream.jump_to_z_label(boot.start_z.max(0) as usize)?;

        let mut ctx = CommandContext::new(project_dir.to_path_buf());
        if sample_rate != ctx.audio.sample_rate() {
            ctx.audio = AudioHub::new_with_sample_rate(sample_rate);
        }
        anyhow::ensure!(ctx.audio.is_enabled(), "upstream audio output unavailable");
        let active_append = ctx.globals.append_dir.clone();
        ctx.install_scene_metadata(&active_append, &pck)?;
        ctx.screen_w = initial_size.0;
        ctx.screen_h = initial_size.1;

        let mut vm = SceneVm::with_config(VmConfig::from_env(), stream, ctx);
        vm.install_initial_scene_pck(pck, active_append);
        let _ = syscom_form::load_global_save(&mut vm.ctx);
        if matched_start.is_some() {
            vm.restart_scene_name(&boot.start_scene, boot.start_z)?;
        }

        let mut flow = SiglusProcFlow::default();
        flow.push(SiglusProcType::Script, 0);
        flow.push(SiglusProcType::StartWarning, 0);

        Ok((
            Self {
                boot,
                has_menu_scene,
                flow,
                vm,
                redraw_count: 0,
                script_needs_pump: true,
                script_resume_after_redraw: false,
                suppress_render_once: false,
                syscom_suspended_waits: Vec::new(),
                pending_exit: false,
            },
            initial_size,
        ))
    }

    fn suspend_wait_for_syscom_excall(&mut self, key: &str) {
        let flow_depth = self.flow.stack.len();
        let saved_wait = std::mem::take(&mut self.vm.ctx.wait);
        self.vm.ctx.input.use_current();
        self.vm.ctx.script_input.use_current();
        self.syscom_suspended_waits
            .push((flow_depth, saved_wait, key.to_string()));
    }

    fn restore_wait_after_syscom_excall(&mut self, popped_depth: usize) {
        let should_restore = self
            .syscom_suspended_waits
            .last()
            .map(|(depth, _, _)| *depth == popped_depth)
            .unwrap_or(false);
        if !should_restore {
            return;
        }
        let Some((_depth, saved_wait, key)) = self.syscom_suspended_waits.pop() else {
            return;
        };
        self.vm.ctx.wait = saved_wait;
        self.vm.ctx.input.clear_all();
        self.vm.ctx.script_input.clear_all();
        if key == "SAVE_SCENE" {
            syscom_form::free_runtime_save_thumb_capture(
                &mut self.vm.ctx,
                syscom_form::CAPTURE_PRIOR_SAVE,
            );
        }
    }

    fn ensure_requested_script_proc(&mut self) {
        if self.vm.take_script_proc_request() {
            self.flow.push(SiglusProcType::Script, 0);
        }
    }

    fn syscom_warning_text(&self, kind: SyscomPendingProcKind) -> String {
        let keys: &[&str] = match kind {
            SyscomPendingProcKind::EndGame => &[
                "#WARNINGINFO.GAMEEND_WARNING_STR",
                "WARNINGINFO.GAMEEND_WARNING_STR",
            ],
            SyscomPendingProcKind::ReturnToSel => &[
                "#WARNINGINFO.RETURNSEL_WARNING_STR",
                "WARNINGINFO.RETURNSEL_WARNING_STR",
                "#WARNINGINFO.RETURNMENU_WARNING_STR",
                "WARNINGINFO.RETURNMENU_WARNING_STR",
            ],
            SyscomPendingProcKind::RestartScene => &[
                "#WARNINGINFO.SCENESTART_WARNING_STR",
                "WARNINGINFO.SCENESTART_WARNING_STR",
            ],
            SyscomPendingProcKind::Save | SyscomPendingProcKind::QuickSave => &[
                "#WARNINGINFO.SAVE_WARNING_STR",
                "WARNINGINFO.SAVE_WARNING_STR",
            ],
            SyscomPendingProcKind::Load | SyscomPendingProcKind::QuickLoad => &[
                "#WARNINGINFO.LOAD_WARNING_STR",
                "WARNINGINFO.LOAD_WARNING_STR",
            ],
            SyscomPendingProcKind::ReturnToMenu
            | SyscomPendingProcKind::BacklogLoad
            | SyscomPendingProcKind::MsgBack
            | SyscomPendingProcKind::OpenSyscomMenu
            | SyscomPendingProcKind::OpenSave
            | SyscomPendingProcKind::OpenLoad
            | SyscomPendingProcKind::OpenConfig
            | SyscomPendingProcKind::OpenConfigDialog => &[
                "#WARNINGINFO.RETURNMENU_WARNING_STR",
                "WARNINGINFO.RETURNMENU_WARNING_STR",
            ],
        };
        let default = match kind {
            SyscomPendingProcKind::EndGame => "終了してもよろしいですか？",
            SyscomPendingProcKind::ReturnToSel => "前の選択肢に戻ってもよろしいですか？",
            SyscomPendingProcKind::RestartScene => "途中から始めてもよろしいですか？",
            SyscomPendingProcKind::Save | SyscomPendingProcKind::QuickSave => {
                "セーブデータを上書きしてもよろしいですか？"
            }
            SyscomPendingProcKind::Load | SyscomPendingProcKind::QuickLoad => {
                "セーブデータをロードしてもよろしいですか？"
            }
            SyscomPendingProcKind::ReturnToMenu
            | SyscomPendingProcKind::BacklogLoad
            | SyscomPendingProcKind::MsgBack
            | SyscomPendingProcKind::OpenSyscomMenu
            | SyscomPendingProcKind::OpenSave
            | SyscomPendingProcKind::OpenLoad
            | SyscomPendingProcKind::OpenConfig
            | SyscomPendingProcKind::OpenConfigDialog => "タイトルに戻ってもよろしいですか？",
        };
        let cfg = self.vm.ctx.tables.gameexe.as_ref();
        keys.iter()
            .find_map(|key| cfg.and_then(|c| c.get_unquoted(key)))
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .unwrap_or_else(|| default.to_string())
    }

    fn begin_syscom_warning(&mut self, mut proc: SyscomPendingProc) {
        let kind = proc.kind;
        proc.warning = false;
        self.flow.pending_syscom_proc = Some(proc);
        self.vm.ctx.globals.system.messagebox_modal_result = None;
        let request_id = self.vm.ctx.native_ui.next_messagebox_request_id();
        let buttons = vec![
            SystemMessageBoxButton {
                label: "YES".to_string(),
                value: 0,
            },
            SystemMessageBoxButton {
                label: "NO".to_string(),
                value: 1,
            },
        ];
        let text = self.syscom_warning_text(kind);
        self.vm.ctx.globals.system.messagebox_modal = Some(SystemMessageBoxModalState {
            request_id,
            kind: 19,
            text,
            debug_only: false,
            buttons,
            cursor: 1,
            native_pending: false,
            complete_wait_with_value: false,
        });
        self.flow.push(SiglusProcType::SyscomWarning, 0);
    }

    fn load_wipe_params(&self) -> (i32, i32) {
        fn parse_pair(raw: &str) -> Option<(i32, i32)> {
            let nums: Vec<i32> = raw
                .split(|c: char| !(c == '-' || c.is_ascii_digit()))
                .filter(|s| !s.is_empty())
                .filter_map(|s| s.parse::<i32>().ok())
                .collect();
            if nums.len() >= 2 {
                Some((nums[0], nums[1]))
            } else {
                None
            }
        }
        let cfg = self.vm.ctx.tables.gameexe.as_ref();
        for key in ["LOAD.WIPE", "LOAD . WIPE", "#LOAD.WIPE", "#LOAD . WIPE"] {
            if let Some(pair) = cfg.and_then(|c| c.get_value(key)).and_then(parse_pair) {
                return pair;
            }
        }
        (0, 1000)
    }

    fn queue_end_game_proc(&mut self, proc: SyscomPendingProc) {
        let _ = self.vm.save_before_exit();
        self.flow.pending_syscom_proc = None;
        self.flow.push(SiglusProcType::Disp, 0);
        self.flow.push(SiglusProcType::EndGame, 0);
        if proc.fade_out {
            self.flow.push(SiglusProcType::GameEndWipe, 0);
        }
    }

    fn queue_return_to_menu_proc(&mut self, proc: SyscomPendingProc) {
        syscom_form::write_global_save(&self.vm.ctx);
        let option = if proc.leave_msgbk { 1 } else { 0 };
        self.flow.pending_syscom_proc = Some(proc.clone());
        self.flow.push(SiglusProcType::ReturnToMenu, option);
        if proc.fade_out {
            self.flow.push(SiglusProcType::GameEndWipe, 0);
            self.flow.push(SiglusProcType::Disp, 0);
        }
    }

    fn start_game_end_wipe(&mut self) {
        let (wipe_type, wipe_time) = self.load_wipe_params();
        if self.vm.ctx.globals.wipe.is_some() {
            self.vm.ctx.finish_wipe_runtime();
        }
        let stage_form_id = if self.vm.ctx.ids.form_global_stage != 0 {
            self.vm.ctx.ids.form_global_stage
        } else {
            siglus_scene_vm::runtime::forms::codes::FORM_GLOBAL_STAGE
        };
        self.vm.ctx.globals.start_wipe(WipeState::new(
            stage_form_id,
            None,
            None,
            wipe_type,
            wipe_time,
            0,
            0,
            Vec::new(),
            i32::MIN,
            i32::MAX,
            i32::MIN,
            i32::MAX,
            false,
            0,
            0,
        ));
    }

    fn finish_runtime_load(&mut self) {
        self.flow.stack.clear();
        self.flow.pending_syscom_proc = None;
        self.syscom_suspended_waits.clear();
        self.script_resume_after_redraw = false;
        self.suppress_render_once = true;
        self.vm.ctx.globals.syscom.pending_proc = None;
        self.vm.ctx.globals.syscom.menu_open = false;
        self.vm.ctx.globals.syscom.menu_kind = None;
        self.vm.ctx.globals.syscom.msg_back_open = false;
        self.flow.push(SiglusProcType::GameTimerStart, 0);
        self.flow.push(SiglusProcType::Script, 0);
        self.script_needs_pump = true;
    }

    fn perform_return_to_menu(&mut self, leave_msgbk: bool) -> Result<()> {
        let target_scene = self.boot.menu_scene.clone();
        let target_z = self.boot.menu_z;
        let saved_msgbk = if leave_msgbk {
            Some(self.vm.ctx.globals.msgbk_forms.clone())
        } else {
            None
        };
        self.vm.ctx.reset_active_append_to_initial();
        self.vm.restart_scene_name(&target_scene, target_z)?;
        if let Some(msgbk) = saved_msgbk {
            self.vm.ctx.globals.msgbk_forms = msgbk;
        }
        self.vm.ctx.globals.finish_wipe();
        self.flow.stack.clear();
        self.flow.pending_syscom_proc = None;
        self.flow.booted_menu = true;
        self.flow.push(SiglusProcType::Script, 0);
        self.flow.push(SiglusProcType::GameTimerStart, 0);
        Ok(())
    }

    fn perform_restart_from_scene(&mut self) -> Result<()> {
        let (target_scene, target_z) = self
            .vm
            .ctx
            .pending_scene_restart
            .take()
            .ok_or_else(|| anyhow::anyhow!("GLOBAL.RETURNMENU scene restart missing target"))?;
        syscom_form::write_global_save(&self.vm.ctx);
        self.vm.restart_scene_name(&target_scene, target_z)?;
        self.vm.ctx.globals.finish_wipe();
        self.flow.stack.clear();
        self.flow.pending_syscom_proc = None;
        self.flow.push(SiglusProcType::Script, 0);
        self.script_needs_pump = true;
        Ok(())
    }

    fn consume_syscom_pending_proc(&mut self) -> Result<bool> {
        let Some(proc) = self.vm.ctx.globals.syscom.pending_proc.take() else {
            return Ok(false);
        };
        self.vm.ctx.globals.syscom.menu_open = false;
        self.vm.ctx.globals.syscom.menu_kind = None;
        if proc.kind != SyscomPendingProcKind::MsgBack {
            self.vm.ctx.globals.syscom.msg_back_open = false;
        }

        match proc.kind {
            SyscomPendingProcKind::EndGame => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    self.queue_end_game_proc(proc);
                }
                Ok(true)
            }
            SyscomPendingProcKind::ReturnToMenu => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    self.queue_return_to_menu_proc(proc);
                }
                Ok(true)
            }
            SyscomPendingProcKind::RestartScene => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    self.perform_restart_from_scene()?;
                }
                Ok(true)
            }
            SyscomPendingProcKind::ReturnToSel => {
                if self.vm.restore_last_sel_point() {
                    self.flow.stack.clear();
                    self.flow.push(SiglusProcType::GameTimerStart, 0);
                    self.flow.push(SiglusProcType::Script, 0);
                    Ok(true)
                } else {
                    self.vm.ctx.unknown.record_note(
                        "SYSCOM.RETURN_TO_SEL requested without an in-memory SELPOINT snapshot",
                    );
                    Ok(false)
                }
            }
            SyscomPendingProcKind::Save => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    syscom_form::menu_save_slot(
                        &mut self.vm.ctx,
                        false,
                        proc.save_id.max(0) as usize,
                    );
                    syscom_form::write_global_save(&self.vm.ctx);
                }
                Ok(true)
            }
            SyscomPendingProcKind::Load => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    syscom_form::menu_load_slot(
                        &mut self.vm.ctx,
                        false,
                        proc.save_id.max(0) as usize,
                    );
                }
                Ok(true)
            }
            SyscomPendingProcKind::QuickSave => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    syscom_form::menu_save_slot(
                        &mut self.vm.ctx,
                        true,
                        proc.save_id.max(0) as usize,
                    );
                    syscom_form::write_global_save(&self.vm.ctx);
                }
                Ok(true)
            }
            SyscomPendingProcKind::QuickLoad => {
                if proc.warning {
                    self.begin_syscom_warning(proc);
                } else {
                    syscom_form::menu_load_slot(
                        &mut self.vm.ctx,
                        true,
                        proc.save_id.max(0) as usize,
                    );
                }
                Ok(true)
            }
            SyscomPendingProcKind::BacklogLoad => {
                if self.vm.restore_last_sel_point() {
                    self.flow.stack.clear();
                    self.flow.push(SiglusProcType::GameTimerStart, 0);
                    self.flow.push(SiglusProcType::Script, 0);
                    Ok(true)
                } else {
                    Ok(false)
                }
            }
            SyscomPendingProcKind::MsgBack => {
                if self.vm.ctx.globals.syscom.msg_back_open {
                    self.flow.push(SiglusProcType::MsgBack, 0);
                    Ok(true)
                } else {
                    Ok(false)
                }
            }
            SyscomPendingProcKind::OpenSyscomMenu => {
                if self.vm.call_syscom_configured_scene("CANCEL_SCENE")? {
                    self.ensure_requested_script_proc();
                    self.suspend_wait_for_syscom_excall("CANCEL_SCENE");
                    Ok(true)
                } else {
                    syscom_form::open_fallback_dialog(
                        &mut self.vm.ctx,
                        SyscomPendingProcKind::OpenSyscomMenu,
                    );
                    Ok(true)
                }
            }
            SyscomPendingProcKind::OpenSave => {
                if self.vm.call_syscom_configured_scene("SAVE_SCENE")? {
                    self.ensure_requested_script_proc();
                    self.suspend_wait_for_syscom_excall("SAVE_SCENE");
                    Ok(true)
                } else {
                    syscom_form::open_fallback_dialog(
                        &mut self.vm.ctx,
                        SyscomPendingProcKind::OpenSave,
                    );
                    Ok(true)
                }
            }
            SyscomPendingProcKind::OpenLoad => {
                if self.vm.call_syscom_configured_scene("LOAD_SCENE")? {
                    self.ensure_requested_script_proc();
                    self.suspend_wait_for_syscom_excall("LOAD_SCENE");
                    Ok(true)
                } else {
                    syscom_form::open_fallback_dialog(
                        &mut self.vm.ctx,
                        SyscomPendingProcKind::OpenLoad,
                    );
                    Ok(true)
                }
            }
            SyscomPendingProcKind::OpenConfig | SyscomPendingProcKind::OpenConfigDialog => {
                if proc.kind == SyscomPendingProcKind::OpenConfig
                    && self.vm.call_syscom_configured_scene("CONFIG_SCENE")?
                {
                    self.ensure_requested_script_proc();
                    self.suspend_wait_for_syscom_excall("CONFIG_SCENE");
                    Ok(true)
                } else {
                    syscom_form::open_fallback_dialog(&mut self.vm.ctx, proc.kind);
                    Ok(true)
                }
            }
        }
    }

    fn pump_vm(&mut self) -> Result<()> {
        self.script_needs_pump = false;
        self.ensure_requested_script_proc();

        self.vm.process_pending_button_actions()?;
        if self.vm.ctx.globals.syscom.pending_proc.is_some() {
            self.consume_syscom_pending_proc()?;
            self.ensure_requested_script_proc();
        }

        self.vm.begin_script_proc_pump();

        while let Some(proc) = self.flow.top().cloned() {
            match proc.ty {
                SiglusProcType::Script => {
                    let proc_gen_before = self.vm.proc_generation();
                    let running = self.vm.run_script_proc_continue()?;
                    if self.vm.take_runtime_load_completed() {
                        self.finish_runtime_load();
                        continue;
                    }
                    let proc_boundary = self.vm.proc_generation() != proc_gen_before;
                    let boundary_kind = self.vm.last_proc_kind();
                    let pop_script_proc = self.vm.take_script_proc_pop_request();
                    let halted = self.vm.is_halted();
                    let cur_scene = self
                        .vm
                        .current_scene_name()
                        .map(|s| s.to_string())
                        .unwrap_or_else(|| self.boot.start_scene.clone());
                    let pending = self.vm.ctx.globals.syscom.pending_proc.is_some();
                    let blocked = if pending { false } else { self.vm.is_blocked() };

                    self.ensure_requested_script_proc();
                    if pop_script_proc {
                        let popped_depth = self.flow.stack.len();
                        self.flow.pop();
                        self.restore_wait_after_syscom_excall(popped_depth);
                        continue;
                    }
                    if !running || halted {
                        self.flow.pop();
                        if !self.flow.booted_menu
                            && self.has_menu_scene
                            && cur_scene == self.boot.start_scene
                        {
                            self.flow.push(SiglusProcType::ReturnToMenu, 0);
                        }
                        continue;
                    }
                    if pending {
                        if self.consume_syscom_pending_proc()? {
                            continue;
                        }
                        if self.vm.is_blocked() {
                            break;
                        }
                    } else if proc_boundary {
                        match boundary_kind {
                            ProcKind::Disp => {
                                self.script_resume_after_redraw = true;
                                break;
                            }
                            ProcKind::Frame => {
                                self.script_resume_after_redraw = true;
                                self.suppress_render_once = true;
                                break;
                            }
                            ProcKind::Command
                            | ProcKind::MessageBlock
                            | ProcKind::MessageWait
                            | ProcKind::KeyWait
                            | ProcKind::TimeWait
                            | ProcKind::MovieWait
                            | ProcKind::WipeWait
                            | ProcKind::AudioWait
                            | ProcKind::EventWait
                            | ProcKind::Selection
                            | ProcKind::SystemModal
                            | ProcKind::Script => {
                                if blocked {
                                    break;
                                }
                                continue;
                            }
                        }
                    } else if blocked {
                        break;
                    }
                }
                SiglusProcType::StartWarning => {
                    let warning_exists = siglus_scene_vm::resource::game_file_exists(
                        &self
                            .vm
                            .ctx
                            .images
                            .project_dir()
                            .join("g00")
                            .join("___SYSEVE_WARNING.g00"),
                    ) || siglus_scene_vm::resource::game_file_exists(
                        &self
                            .vm
                            .ctx
                            .images
                            .project_dir()
                            .join("g00")
                            .join("___SYSEVE_WARNING.g01"),
                    );
                    if !warning_exists {
                        self.flow.pop();
                        continue;
                    }
                    let cur = self.redraw_count;
                    if let Some(top) = self.flow.top_mut() {
                        match top.option {
                            0 => {
                                top.option = 1;
                                self.flow.push(SiglusProcType::TimeWait, 0);
                                if let Some(wait) = self.flow.top_mut() {
                                    wait.deadline_frame = Some(cur.saturating_add(60));
                                }
                            }
                            _ => {
                                self.flow.pop();
                            }
                        }
                    }
                    break;
                }
                SiglusProcType::SyscomWarning => {
                    if self.vm.ctx.globals.system.messagebox_modal.is_some() {
                        break;
                    }
                    let result = self
                        .vm
                        .ctx
                        .globals
                        .system
                        .messagebox_modal_result
                        .take()
                        .unwrap_or(1);
                    let pending = self.flow.pending_syscom_proc.take();
                    self.flow.pop();
                    if result == 0 {
                        if let Some(proc) = pending {
                            match proc.kind {
                                SyscomPendingProcKind::EndGame => {
                                    self.queue_end_game_proc(proc);
                                }
                                SyscomPendingProcKind::ReturnToMenu => {
                                    self.queue_return_to_menu_proc(proc);
                                }
                                SyscomPendingProcKind::RestartScene => {
                                    self.perform_restart_from_scene()?;
                                }
                                SyscomPendingProcKind::Save => {
                                    syscom_form::menu_save_slot(
                                        &mut self.vm.ctx,
                                        false,
                                        proc.save_id.max(0) as usize,
                                    );
                                    syscom_form::write_global_save(&self.vm.ctx);
                                }
                                SyscomPendingProcKind::Load => {
                                    syscom_form::menu_load_slot(
                                        &mut self.vm.ctx,
                                        false,
                                        proc.save_id.max(0) as usize,
                                    );
                                }
                                SyscomPendingProcKind::QuickSave => {
                                    syscom_form::menu_save_slot(
                                        &mut self.vm.ctx,
                                        true,
                                        proc.save_id.max(0) as usize,
                                    );
                                    syscom_form::write_global_save(&self.vm.ctx);
                                }
                                SyscomPendingProcKind::QuickLoad => {
                                    syscom_form::menu_load_slot(
                                        &mut self.vm.ctx,
                                        true,
                                        proc.save_id.max(0) as usize,
                                    );
                                }
                                SyscomPendingProcKind::ReturnToSel
                                | SyscomPendingProcKind::BacklogLoad
                                | SyscomPendingProcKind::MsgBack
                                | SyscomPendingProcKind::OpenSyscomMenu
                                | SyscomPendingProcKind::OpenSave
                                | SyscomPendingProcKind::OpenLoad
                                | SyscomPendingProcKind::OpenConfig
                                | SyscomPendingProcKind::OpenConfigDialog => {}
                            }
                        }
                    } else if matches!(
                        pending.as_ref().map(|proc| proc.kind),
                        Some(SyscomPendingProcKind::RestartScene)
                    ) {
                        self.vm.ctx.pending_scene_restart = None;
                    } else if matches!(
                        pending.as_ref().map(|proc| proc.kind),
                        Some(SyscomPendingProcKind::Save)
                    ) {
                        syscom_form::free_runtime_save_thumb_capture(
                            &mut self.vm.ctx,
                            syscom_form::CAPTURE_PRIOR_SAVE,
                        );
                    }
                    continue;
                }
                SiglusProcType::MsgBack => {
                    if !self.vm.ctx.globals.syscom.msg_back_open {
                        self.flow.pop();
                        continue;
                    }
                    break;
                }
                SiglusProcType::Disp => {
                    self.flow.pop();
                    self.script_resume_after_redraw = true;
                    break;
                }
                SiglusProcType::GameEndWipe => {
                    let mut start = false;
                    if let Some(top) = self.flow.top_mut()
                        && top.option == 0
                    {
                        top.option = 1;
                        start = true;
                    }
                    if start {
                        self.start_game_end_wipe();
                        break;
                    }
                    if self.vm.ctx.globals.wipe_done() {
                        self.flow.pop();
                        continue;
                    }
                    break;
                }
                SiglusProcType::ReturnToMenu => {
                    let leave_msgbk = proc.option != 0;
                    self.perform_return_to_menu(leave_msgbk)?;
                    self.script_resume_after_redraw = true;
                    break;
                }
                SiglusProcType::EndGame => {
                    self.flow.pop();
                    syscom_form::write_global_save(&self.vm.ctx);
                    self.vm.ctx.globals.system.active_flag = false;
                    self.pending_exit = true;
                    break;
                }
                SiglusProcType::GameTimerStart => {
                    self.flow.pop();
                    continue;
                }
                SiglusProcType::TimeWait => {
                    let deadline = proc.deadline_frame.unwrap_or(self.redraw_count);
                    if self.redraw_count >= deadline {
                        self.flow.pop();
                        continue;
                    }
                    break;
                }
            }
            break;
        }
        Ok(())
    }

    /// Step one frame matching upstream `host.rs::step` + `redraw`.
    /// Returns `(should_render, exit_requested)`.
    fn step_frame(&mut self) -> Result<(bool, bool)> {
        if self.pending_exit {
            return Ok((false, true));
        }
        if self.script_needs_pump || self.vm.ctx.wait.needs_runtime_poll() {
            self.pump_vm()?;
        }
        if self.pending_exit {
            return Ok((false, true));
        }
        if self.script_needs_pump {
            self.pump_vm()?;
        }
        if self.pending_exit {
            return Ok((false, true));
        }

        let wait_poll_needed = self.vm.ctx.wait.needs_runtime_poll();
        self.vm.tick_frame()?;
        if self.vm.take_runtime_load_completed() {
            self.finish_runtime_load();
            return Ok((false, false));
        }
        if self.vm.ctx.globals.syscom.pending_proc.is_some() {
            self.consume_syscom_pending_proc()?;
            self.ensure_requested_script_proc();
            self.script_needs_pump = true;
        }
        if wait_poll_needed && !self.vm.is_blocked() {
            self.script_needs_pump = true;
        }
        self.ensure_requested_script_proc();

        let render_suppressed = self.suppress_render_once;
        self.suppress_render_once = false;
        if self.script_resume_after_redraw {
            self.script_resume_after_redraw = false;
            self.script_needs_pump = true;
        }
        self.redraw_count = self.redraw_count.saturating_add(1);
        Ok((
            !render_suppressed,
            self.pending_exit || !self.vm.ctx.globals.system.active_flag,
        ))
    }
}

fn with_runtime_io<R>(
    adapter: &Option<Arc<UrgalGameFsAdapter>>,
    save_dir: Option<&Path>,
    f: impl FnOnce() -> R,
) -> R {
    with_optional_vfs(adapter, || {
        if let Some(dir) = save_dir {
            siglus_scene_vm::original_save::with_host_save_dir(dir, f)
        } else {
            f()
        }
    })
}

fn with_optional_vfs<R>(adapter: &Option<Arc<UrgalGameFsAdapter>>, f: impl FnOnce() -> R) -> R {
    if let Some(a) = adapter {
        let cloned = Arc::clone(a);
        let provider: Arc<dyn game_fs::GameFsProvider> = cloned;
        game_fs::with_provider(provider, f)
    } else {
        f()
    }
}

enum ActiveRuntime {
    Siglus(Box<SiglusRuntime>),
    RealLive(Box<RealLiveEngine>),
    Avg32(Box<Avg32Engine>),
}

// ---------------------------------------------------------------------------
// Input & NLS Mapping Helpers
// ---------------------------------------------------------------------------

fn map_reallive_nls(nls: u32) -> RealLiveNls {
    match nls {
        URGAL_NLS_GBK => RealLiveNls::Gbk,
        URGAL_NLS_BIG5 => RealLiveNls::Big5,
        URGAL_NLS_EUC_KR => RealLiveNls::Korean,
        URGAL_NLS_UTF8 => RealLiveNls::Utf8,
        URGAL_NLS_WINDOWS_1252 => RealLiveNls::Western,
        URGAL_NLS_SHIFT_JIS => RealLiveNls::Sjis,
        _ => RealLiveNls::Sjis,
    }
}

fn map_avg32_nls(nls: u32) -> Avg32Nls {
    match nls {
        URGAL_NLS_GBK => Avg32Nls::Gbk,
        URGAL_NLS_BIG5 => Avg32Nls::Big5,
        URGAL_NLS_UTF8 => Avg32Nls::Utf8,
        URGAL_NLS_SHIFT_JIS => Avg32Nls::Sjis,
        _ => Avg32Nls::Sjis,
    }
}

fn map_siglus_mouse_button(button: u32) -> Option<VmMouseButton> {
    match button {
        URGAL_MOUSE_BUTTON_LEFT => Some(VmMouseButton::Left),
        URGAL_MOUSE_BUTTON_RIGHT => Some(VmMouseButton::Right),
        URGAL_MOUSE_BUTTON_MIDDLE => Some(VmMouseButton::Middle),
        _ => None,
    }
}

fn map_siglus_key(keycode: u32) -> Option<VmKey> {
    match keycode {
        0x1B => Some(VmKey::Escape),
        0x0D => Some(VmKey::Enter),
        0x20 => Some(VmKey::Space),
        0x08 => Some(VmKey::Backspace),
        0x2E => Some(VmKey::Delete),
        0x09 => Some(VmKey::Tab),
        0x10 => Some(VmKey::Shift),
        0x11 => Some(VmKey::Control),
        0x5B | 0x5C => Some(VmKey::Meta),
        0x12 => Some(VmKey::Alt),
        0x24 => Some(VmKey::Home),
        0x23 => Some(VmKey::End),
        0x25 => Some(VmKey::ArrowLeft),
        0x26 => Some(VmKey::ArrowUp),
        0x27 => Some(VmKey::ArrowRight),
        0x28 => Some(VmKey::ArrowDown),
        0x30..=0x39 => Some(VmKey::Digit((keycode - 0x30) as u8)),
        0x41..=0x5A => Some(VmKey::Letter((keycode as u8 as char).to_ascii_uppercase())),
        0x70..=0x7B => Some(VmKey::F((keycode - 0x6F) as u8)),
        _ => None,
    }
}

fn map_reallive_key(keycode: u32) -> Option<RealLiveKey> {
    match keycode {
        0x0D => Some(RealLiveKey::Enter),
        0x20 => Some(RealLiveKey::Space),
        0x1B => Some(RealLiveKey::Escape),
        0x26 => Some(RealLiveKey::Up),
        0x28 => Some(RealLiveKey::Down),
        0x25 => Some(RealLiveKey::Left),
        0x27 => Some(RealLiveKey::Right),
        0x21 => Some(RealLiveKey::PageUp),
        0x22 => Some(RealLiveKey::PageDown),
        0x24 => Some(RealLiveKey::Home),
        0x23 => Some(RealLiveKey::End),
        0x11 => Some(RealLiveKey::Ctrl),
        0x10 => Some(RealLiveKey::Shift),
        0x09 => Some(RealLiveKey::Tab),
        0x08 => Some(RealLiveKey::Backspace),
        0x30..=0x39 | 0x41..=0x5A => Some(RealLiveKey::Char(keycode as u8 as char)),
        _ => None,
    }
}

fn map_avg32_key(keycode: u32) -> Option<Avg32Key> {
    match keycode {
        0x0D => Some(Avg32Key::Enter),
        0x26 => Some(Avg32Key::Up),
        0x28 => Some(Avg32Key::Down),
        0x25 => Some(Avg32Key::Left),
        0x27 => Some(Avg32Key::Right),
        0x1B => Some(Avg32Key::Escape),
        0x20 => Some(Avg32Key::Space),
        0x21 => Some(Avg32Key::PageUp),
        0x22 => Some(Avg32Key::PageDown),
        0x08 => Some(Avg32Key::Backspace),
        _ => None,
    }
}

/// # Safety
/// If `ptr` is non-null, it must point to a valid NUL-terminated C string.
unsafe fn read_cstr_opt(ptr: *const c_char) -> Result<Option<String>, i32> {
    if ptr.is_null() {
        return Ok(None);
    }
    // SAFETY: Caller guarantees `ptr` is NUL-terminated.
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| URGAL_CORE_ERR_INVALID_ARG)?;
    if s.is_empty() {
        Ok(None)
    } else {
        Ok(Some(s.to_owned()))
    }
}

// ---------------------------------------------------------------------------
// EngineHost
// ---------------------------------------------------------------------------

pub(crate) struct FramebufferLease {
    pub(crate) view: UrgalFramebufferViewV1,
    _pixels: Arc<Vec<u8>>,
}

pub(crate) struct RenderIrLease {
    pub(crate) view: UrgalRenderIrViewV1,
    pub(crate) textures: Box<[UrgalTextureViewV1]>,
    _commands: Arc<Vec<u8>>,
    _flat_pixels: Arc<Vec<u8>>,
    _images: Vec<(u32, u64, Arc<RgbaImage>)>,
}

pub struct EngineHost {
    engine_kind: EngineKind,
    runtime: ActiveRuntime,
    render_mode: u32,
    nls: u32,
    logical_width: u32,
    logical_height: u32,
    clock: VirtualClock,
    vfs: Option<Arc<UrgalVfsClient>>,
    vfs_adapter: Option<Arc<UrgalGameFsAdapter>>,
    runtime_save_dir: Option<PathBuf>,
    host: HostCallbackSink,
    input_queue: VecDeque<InputEvent>,
    quit_requested: bool,
    last_error: CString,
    ir_json: Arc<Vec<u8>>,
    ir_command_count: u32,
    ir_generation: u64,
    framebuffer_rgba: Arc<Vec<u8>>,
    fb_generation: u64,
    retained_images: Vec<(u32, u64, Arc<RgbaImage>)>,
    texture_views: Vec<UrgalTextureViewV1>,
    image_hash_cache: ImageHashCache,
}

impl EngineHost {
    /// Create a new headless `EngineHost` backed by real upstream runtimes.
    ///
    /// # Safety
    /// `desc` must be a valid reference whose optional pointers (`game_root_utf8`,
    /// `save_root_utf8`, `vfs`, `host_callbacks`) remain valid as required by the ABI.
    pub unsafe fn create(desc: &UrgalCreateDescV1) -> Result<Self, i32> {
        if (desc.struct_size as usize) < size_of::<UrgalCreateDescV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        if desc.viewport_width == 0
            || desc.viewport_height == 0
            || desc.viewport_width > MAX_VIEWPORT_DIM
            || desc.viewport_height > MAX_VIEWPORT_DIM
        {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        match desc.render_mode {
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER
            | URGAL_RENDER_MODE_RENDER_IR
            | URGAL_RENDER_MODE_HYBRID => {}
            _ => return Err(URGAL_CORE_ERR_INVALID_ARG),
        }

        // SAFETY: Caller guarantees `desc.host_callbacks` (if non-null) outlives this instance.
        let host = unsafe { HostCallbackSink::from_raw(desc.host_callbacks) }?;

        let vfs = if desc.vfs.is_null() {
            None
        } else {
            // SAFETY: Caller guarantees `desc.vfs` is valid for the instance lifetime.
            match unsafe { UrgalVfsClient::from_raw(desc.vfs) } {
                Ok(client) => Some(Arc::new(client)),
                Err(_) => {
                    host.log(URGAL_LOG_ERROR, "urgal_siglus_core: invalid UrgalVfsV1 ABI");
                    return Err(URGAL_CORE_ERR_ABI_MISMATCH);
                }
            }
        };

        // SAFETY: Caller guarantees `game_root_utf8` and `save_root_utf8` are NUL-terminated if non-null.
        let game_dir = match unsafe { read_cstr_opt(desc.game_root_utf8) }? {
            Some(dir) => dir,
            None => {
                host.log(
                    URGAL_LOG_ERROR,
                    "urgal_siglus_core: game_root_utf8 is required for upstream engine detection",
                );
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
        };
        // SAFETY: Caller guarantees `save_root_utf8` is NUL-terminated if non-null.
        let save_dir = unsafe { read_cstr_opt(desc.save_root_utf8) }?.unwrap_or_default();

        let can_save = !save_dir.is_empty();
        let runtime_save_dir = if vfs.is_some() {
            Some(PathBuf::from(SAVE_NAMESPACE))
        } else if can_save {
            Some(PathBuf::from(&save_dir))
        } else {
            None
        };
        let vfs_adapter = vfs.as_ref().map(|client| {
            Arc::new(
                UrgalGameFsAdapter::new(Arc::clone(client), &game_dir).with_writable_save(can_save),
            )
        });

        let layout =
            match with_optional_vfs(&vfs_adapter, || detect_game_root(Path::new(&game_dir))) {
                Ok(layout) => layout,
                Err(err) => {
                    host.log(
                        URGAL_LOG_ERROR,
                        &format!("urgal_siglus_core: detect_game_root({game_dir}) failed: {err}"),
                    );
                    return Err(URGAL_CORE_ERR_INVALID_ARG);
                }
            };

        let fallback_size = (desc.viewport_width, desc.viewport_height);
        let sample_rate = if desc.audio_sample_rate == 0 {
            48_000
        } else {
            desc.audio_sample_rate
        };
        if !(8_000..=192_000).contains(&sample_rate) || desc.audio_channels > 2 {
            host.log(
                URGAL_LOG_ERROR,
                "urgal_siglus_core: unsupported audio format",
            );
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let (runtime, (logical_width, logical_height)) =
            with_runtime_io(&vfs_adapter, runtime_save_dir.as_deref(), || {
                let opened = match layout.kind {
                    EngineKind::Siglus => {
                        match SiglusRuntime::open(&layout.root, fallback_size, sample_rate) {
                            Ok((rt, sz)) => (ActiveRuntime::Siglus(Box::new(rt)), sz),
                            Err(err) => {
                                host.log(
                                    URGAL_LOG_ERROR,
                                    &format!("urgal_siglus_core: Siglus open failed: {err:#}"),
                                );
                                return Err(URGAL_CORE_ERR_IO);
                            }
                        }
                    }
                    EngineKind::RealLive => {
                        let mut opts = RealLiveOptions::headless(&layout.root);
                        opts.nls = Some(map_reallive_nls(desc.nls));
                        opts.virtual_clock = true;
                        opts.audio = false;
                        opts.persist = can_save;
                        opts.save_dir = runtime_save_dir.clone();
                        match RealLiveEngine::open(opts) {
                            Ok(mut engine) => {
                                let surf = engine.render();
                                let w = u32::try_from(surf.width).unwrap_or(fallback_size.0).max(1);
                                let h =
                                    u32::try_from(surf.height).unwrap_or(fallback_size.1).max(1);
                                (ActiveRuntime::RealLive(Box::new(engine)), (w, h))
                            }
                            Err(err) => {
                                host.log(
                                    URGAL_LOG_ERROR,
                                    &format!("urgal_siglus_core: RealLive open failed: {err:#}"),
                                );
                                return Err(URGAL_CORE_ERR_IO);
                            }
                        }
                    }
                    EngineKind::Avg32 => {
                        let opts = Avg32Options {
                            audio: false,
                            virtual_clock: true,
                            persist: can_save,
                            nls: map_avg32_nls(desc.nls),
                        };
                        match Avg32Engine::open_with_save_dir(
                            &layout.root,
                            opts,
                            runtime_save_dir.as_deref(),
                        ) {
                            Ok(engine) => (
                                ActiveRuntime::Avg32(Box::new(engine)),
                                (AVG32_WIDTH, AVG32_HEIGHT),
                            ),
                            Err(err) => {
                                host.log(
                                    URGAL_LOG_ERROR,
                                    &format!("urgal_siglus_core: AVG32 open failed: {err:#}"),
                                );
                                return Err(URGAL_CORE_ERR_IO);
                            }
                        }
                    }
                    EngineKind::Uk2 => {
                        host.log(
                            URGAL_LOG_ERROR,
                            "urgal_siglus_core: UK2 rendering is unsupported",
                        );
                        return Err(URGAL_CORE_ERR_UNSUPPORTED);
                    }
                    EngineKind::Unknown => {
                        host.log(
                            URGAL_LOG_ERROR,
                            &format!(
                                "urgal_siglus_core: unrecognized game root {} ({})",
                                layout.root.display(),
                                layout.evidence.join("; ")
                            ),
                        );
                        return Err(URGAL_CORE_ERR_UNSUPPORTED);
                    }
                };
                Ok(opened)
            })?;

        let initial_fb_len = (logical_width as usize)
            .saturating_mul(logical_height as usize)
            .saturating_mul(4);
        let mut instance = Self {
            engine_kind: layout.kind,
            runtime,
            render_mode: desc.render_mode,
            nls: desc.nls,
            logical_width,
            logical_height,
            clock: VirtualClock::default(),
            vfs,
            vfs_adapter,
            runtime_save_dir,
            host,
            input_queue: VecDeque::with_capacity(32),
            quit_requested: false,
            last_error: CString::new("").unwrap_or_default(),
            ir_json: Arc::new(Vec::new()),
            ir_command_count: 0,
            ir_generation: 0,
            framebuffer_rgba: Arc::new(vec![0u8; initial_fb_len]),
            fb_generation: 0,
            retained_images: Vec::new(),
            texture_views: Vec::new(),
            image_hash_cache: ImageHashCache::new(),
        };

        with_runtime_io(
            &instance.vfs_adapter.clone(),
            instance.runtime_save_dir.clone().as_deref(),
            || instance.capture_current_frame(),
        )?;
        if matches!(
            instance.engine_kind,
            EngineKind::RealLive | EngineKind::Avg32
        ) {
            instance.host.log(
                URGAL_LOG_INFO,
                "urgal_siglus_core: native audio unsupported for this engine (silent output)",
            );
        }

        let title = format!("Urgal ({})", instance.engine_kind.name());
        instance.host.set_window_title(&title);
        instance.host.log(
            URGAL_LOG_INFO,
            &format!(
                "urgal_siglus_core: initialized engine={} nls={} viewport={}x{}",
                instance.engine_kind.name(),
                instance.nls,
                instance.logical_width,
                instance.logical_height
            ),
        );
        Ok(instance)
    }

    pub fn detected_engine(&self) -> EngineKind {
        self.engine_kind
    }

    pub fn vfs(&self) -> Option<&UrgalVfsClient> {
        self.vfs.as_deref()
    }

    pub fn clock(&self) -> VirtualClock {
        self.clock
    }

    pub fn forward_message_box(&self, title: &str, body: &str) {
        self.host.message_box(title, body);
    }

    fn set_error(&mut self, msg: &str) {
        let sanitized = msg.replace('\0', " ");
        self.last_error = CString::new(sanitized).unwrap_or_default();
    }

    fn rebuild_texture_views_from_retained(&mut self) {
        self.texture_views.clear();
        self.texture_views.reserve(self.retained_images.len());
        for (tex_id, img_hash, img) in &self.retained_images {
            self.texture_views.push(UrgalTextureViewV1 {
                struct_size: size_of::<UrgalTextureViewV1>() as u32,
                texture_id: *tex_id,
                width: img.width,
                height: img.height,
                stride_bytes: img.width.saturating_mul(4),
                pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
                generation: *img_hash,
                pixels: img.rgba.as_ptr(),
                byte_len: img.rgba.len(),
            });
        }
    }

    fn rebuild_texture_view_from_framebuffer(&mut self) {
        self.retained_images.clear();
        self.texture_views.clear();
        self.texture_views.push(UrgalTextureViewV1 {
            struct_size: size_of::<UrgalTextureViewV1>() as u32,
            texture_id: 1,
            width: self.logical_width,
            height: self.logical_height,
            stride_bytes: self.logical_width.saturating_mul(4),
            pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
            generation: 0,
            pixels: self.framebuffer_rgba.as_ptr(),
            byte_len: self.framebuffer_rgba.len(),
        });
    }

    fn capture_current_frame(&mut self) -> Result<(), i32> {
        let frame_index = self.clock.frame_index();
        match &mut self.runtime {
            ActiveRuntime::Siglus(rt) => {
                let render_frame = rt.vm.ctx.render_frame_with_effects();
                let lw = rt.vm.ctx.screen_w.max(1);
                let lh = rt.vm.ctx.screen_h.max(1);
                let composite_cpu = self.render_mode != URGAL_RENDER_MODE_RENDER_IR;
                let out = translate_siglus_render_frame_with_options(
                    &render_frame,
                    &rt.vm.ctx.images,
                    lw,
                    lh,
                    frame_index,
                    composite_cpu,
                    Some(&mut self.image_hash_cache),
                )
                .map_err(|err| {
                    self.set_error(&err);
                    URGAL_CORE_ERR_INTERNAL
                })?;
                self.logical_width = out.logical_width;
                self.logical_height = out.logical_height;
                self.ir_json = Arc::new(out.ir_json);
                self.ir_command_count = out.command_count;
                self.ir_generation = self.ir_generation.saturating_add(1);
                self.framebuffer_rgba = Arc::new(out.framebuffer_rgba);
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.retained_images = out.referenced_images;
                self.rebuild_texture_views_from_retained();
            }
            ActiveRuntime::RealLive(engine) => {
                let surf = engine.render();
                let w = u32::try_from(surf.width).unwrap_or(1).max(1);
                let h = u32::try_from(surf.height).unwrap_or(1).max(1);
                let (ir_json, cmd_count) =
                    translate_flat_rgba_frame("reallive", w, h, &surf.rgba, frame_index).map_err(
                        |err| {
                            self.set_error(&err);
                            URGAL_CORE_ERR_INTERNAL
                        },
                    )?;
                self.logical_width = w;
                self.logical_height = h;
                self.ir_json = Arc::new(ir_json);
                self.ir_command_count = cmd_count;
                self.ir_generation = self.ir_generation.saturating_add(1);
                self.framebuffer_rgba = Arc::new(surf.rgba);
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.rebuild_texture_view_from_framebuffer();
            }
            ActiveRuntime::Avg32(engine) => {
                let rgba = engine.frame_rgba();
                let w = AVG32_WIDTH;
                let h = AVG32_HEIGHT;
                let (ir_json, cmd_count) =
                    translate_flat_rgba_frame("avg32", w, h, &rgba, frame_index).map_err(
                        |err| {
                            self.set_error(&err);
                            URGAL_CORE_ERR_INTERNAL
                        },
                    )?;
                self.logical_width = w;
                self.logical_height = h;
                self.ir_json = Arc::new(ir_json);
                self.ir_command_count = cmd_count;
                self.ir_generation = self.ir_generation.saturating_add(1);
                self.framebuffer_rgba = Arc::new(rgba);
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.rebuild_texture_view_from_framebuffer();
            }
        }
        Ok(())
    }

    fn drain_input_queue(&mut self) {
        while let Some(ev) = self.input_queue.pop_front() {
            match ev {
                InputEvent::Pointer {
                    kind,
                    x,
                    y,
                    button,
                    wheel_delta_y,
                    ..
                } => {
                    let ix = if x.is_finite() { x.round() as i32 } else { 0 };
                    let iy = if y.is_finite() { y.round() as i32 } else { 0 };
                    match &mut self.runtime {
                        ActiveRuntime::Siglus(rt) => {
                            if kind == URGAL_POINTER_MOVE
                                || kind == URGAL_POINTER_DOWN
                                || kind == URGAL_POINTER_UP
                            {
                                rt.vm.ctx.on_mouse_move(ix, iy);
                            }
                            if kind == URGAL_POINTER_DOWN
                                && let Some(btn) = map_siglus_mouse_button(button)
                            {
                                rt.vm.ctx.on_mouse_down(btn);
                            } else if kind == URGAL_POINTER_UP
                                && let Some(btn) = map_siglus_mouse_button(button)
                            {
                                rt.vm.ctx.on_mouse_up(btn);
                            } else if kind == URGAL_POINTER_WHEEL && wheel_delta_y.is_finite() {
                                rt.vm.ctx.on_mouse_wheel(wheel_delta_y.round() as i32);
                            }
                            rt.script_needs_pump = true;
                        }
                        ActiveRuntime::RealLive(engine) => {
                            if kind == URGAL_POINTER_MOVE
                                || kind == URGAL_POINTER_DOWN
                                || kind == URGAL_POINTER_UP
                            {
                                engine.machine.sys.input.mouse = (ix, iy);
                            }
                            let rl_btn = match button {
                                URGAL_MOUSE_BUTTON_LEFT => Some(RealLiveButton::Left),
                                URGAL_MOUSE_BUTTON_RIGHT => Some(RealLiveButton::Right),
                                _ => None,
                            };
                            if kind == URGAL_POINTER_DOWN
                                && let Some(btn) = rl_btn
                            {
                                engine.input(RealLiveInputEvent::Press(btn));
                            } else if kind == URGAL_POINTER_UP
                                && let Some(btn) = rl_btn
                            {
                                engine.input(RealLiveInputEvent::Release(btn));
                            } else if kind == URGAL_POINTER_WHEEL && wheel_delta_y.is_finite() {
                                if wheel_delta_y > 0.0 {
                                    engine
                                        .input(RealLiveInputEvent::Press(RealLiveButton::WheelUp));
                                } else if wheel_delta_y < 0.0 {
                                    engine.input(RealLiveInputEvent::Press(
                                        RealLiveButton::WheelDown,
                                    ));
                                }
                            }
                        }
                        ActiveRuntime::Avg32(engine) => {
                            if kind == URGAL_POINTER_MOVE
                                || kind == URGAL_POINTER_DOWN
                                || kind == URGAL_POINTER_UP
                            {
                                engine.mouse_move(ix, iy);
                            }
                            if matches!(button, URGAL_MOUSE_BUTTON_LEFT | URGAL_MOUSE_BUTTON_RIGHT)
                            {
                                let right = button == URGAL_MOUSE_BUTTON_RIGHT;
                                if kind == URGAL_POINTER_DOWN {
                                    engine.mouse_down(right);
                                } else if kind == URGAL_POINTER_UP {
                                    engine.mouse_release_if_pressed(right);
                                }
                            } else if kind == URGAL_POINTER_WHEEL
                                && wheel_delta_y.is_finite()
                                && wheel_delta_y != 0.0
                            {
                                engine.wheel(wheel_delta_y > 0.0);
                            }
                        }
                    }
                }
                InputEvent::Key { kind, keycode, .. } => match &mut self.runtime {
                    ActiveRuntime::Siglus(rt) => {
                        if let Some(vm_key) = map_siglus_key(keycode) {
                            if kind == URGAL_KEY_DOWN || kind == URGAL_KEY_REPEAT {
                                rt.vm.ctx.on_key_down(vm_key);
                            } else if kind == URGAL_KEY_UP {
                                rt.vm.ctx.on_key_up(vm_key);
                            }
                            rt.script_needs_pump = true;
                        }
                    }
                    ActiveRuntime::RealLive(engine) => {
                        if let Some(rl_key) = map_reallive_key(keycode) {
                            if kind == URGAL_KEY_DOWN || kind == URGAL_KEY_REPEAT {
                                engine.input(RealLiveInputEvent::KeyDown(rl_key));
                            } else if kind == URGAL_KEY_UP {
                                engine.input(RealLiveInputEvent::KeyUp(rl_key));
                            }
                        }
                    }
                    ActiveRuntime::Avg32(engine) => {
                        if (kind == URGAL_KEY_DOWN || kind == URGAL_KEY_REPEAT)
                            && let Some(avg_key) = map_avg32_key(keycode)
                        {
                            engine.key_down(avg_key);
                        }
                    }
                },
                InputEvent::Resize { width, height } => {
                    if let ActiveRuntime::Siglus(rt) = &mut self.runtime {
                        rt.vm.ctx.set_screen_size(width, height);
                        rt.script_needs_pump = true;
                        self.logical_width = width;
                        self.logical_height = height;
                    }
                }
            }
        }
    }

    pub fn step(&mut self, dt_us: u64) -> Result<UrgalStepResultV1, i32> {
        let adapter = self.vfs_adapter.clone();
        let save = self.runtime_save_dir.clone();
        with_runtime_io(&adapter, save.as_deref(), || self.step_scoped(dt_us))
    }

    fn step_scoped(&mut self, dt_us: u64) -> Result<UrgalStepResultV1, i32> {
        self.drain_input_queue();
        let frame_index = self.clock.advance(dt_us);
        let dt_ms: u32 = ((dt_us.saturating_add(500)) / 1000).min(u64::from(u32::MAX)) as u32;

        let mut should_render = true;
        match &mut self.runtime {
            ActiveRuntime::Siglus(rt) => {
                advance_virtual_clock(Duration::from_millis(u64::from(dt_ms)));
                match rt.step_frame() {
                    Ok((render_now, exit_now)) => {
                        should_render = render_now;
                        if exit_now && !self.quit_requested {
                            self.quit_requested = true;
                            self.host.request_quit(0);
                        }
                    }
                    Err(err) => {
                        self.set_error(&format!("Siglus step_frame error: {err:#}"));
                        return Err(URGAL_CORE_ERR_INTERNAL);
                    }
                }
            }
            ActiveRuntime::RealLive(engine) => {
                engine.tick(u64::from(dt_ms));
                if engine.finished() && !self.quit_requested {
                    self.quit_requested = true;
                    self.host.request_quit(0);
                }
            }
            ActiveRuntime::Avg32(engine) => {
                engine.advance_clock(u64::from(dt_ms));
                engine.tick();
                if !engine.running() && !self.quit_requested {
                    self.quit_requested = true;
                    self.host.request_quit(0);
                }
            }
        }

        if should_render {
            self.capture_current_frame()?;
        }

        let mut flags = match self.render_mode {
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER => URGAL_STEP_FLAG_FRAME_DIRTY,
            URGAL_RENDER_MODE_RENDER_IR => URGAL_STEP_FLAG_IR_DIRTY,
            URGAL_RENDER_MODE_HYBRID => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
            _ => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
        };
        if let ActiveRuntime::Siglus(rt) = &mut self.runtime {
            let ctx = &mut rt.vm.ctx;
            if ctx.audio.is_enabled()
                && (ctx.bgm.is_playing()
                    || ctx.se.is_playing_any()
                    || ctx.pcm.is_playing_any()
                    || ctx.koe.is_playing_any())
            {
                flags |= URGAL_STEP_FLAG_AUDIO_ACTIVE;
            }
        }
        if self.quit_requested {
            flags |= URGAL_STEP_FLAG_QUIT_REQUESTED;
        }

        Ok(UrgalStepResultV1 {
            struct_size: size_of::<UrgalStepResultV1>() as u32,
            flags,
            frame_index,
            next_poll_hint_ms: 16,
            exit_code: 0,
        })
    }

    fn fill_framebuffer_view(&self, out_view: &mut UrgalFramebufferViewV1) -> Result<(), i32> {
        if (out_view.struct_size as usize) < size_of::<UrgalFramebufferViewV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        out_view.width = self.logical_width;
        out_view.height = self.logical_height;
        out_view.stride_bytes = self.logical_width.saturating_mul(4);
        out_view.pixel_format = URGAL_PIXEL_FORMAT_RGBA8888;
        out_view.reserved = 0;
        out_view.generation = self.fb_generation;
        out_view.pixels = self.framebuffer_rgba.as_ptr();
        out_view.byte_len = self.framebuffer_rgba.len();
        Ok(())
    }

    fn fill_render_ir_view(&self, out_view: &mut UrgalRenderIrViewV1) -> Result<(), i32> {
        if (out_view.struct_size as usize) < size_of::<UrgalRenderIrViewV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        out_view.ir_version = 1;
        out_view.command_count = self.ir_command_count;
        out_view.texture_count = self.texture_views.len() as u32;
        out_view.generation = self.ir_generation;
        out_view.command_bytes = self.ir_json.as_ptr();
        out_view.command_byte_len = self.ir_json.len();
        out_view.textures = if self.texture_views.is_empty() {
            core::ptr::null()
        } else {
            self.texture_views.as_ptr()
        };
        Ok(())
    }

    pub(crate) fn framebuffer_lease(&self, generation: u64) -> FramebufferLease {
        let mut view = UrgalFramebufferViewV1 {
            struct_size: size_of::<UrgalFramebufferViewV1>() as u32,
            width: 0,
            height: 0,
            stride_bytes: 0,
            pixel_format: 0,
            reserved: 0,
            generation,
            pixels: core::ptr::null(),
            byte_len: 0,
        };
        self.fill_framebuffer_view(&mut view)
            .expect("native view size");
        view.generation = generation;
        FramebufferLease {
            view,
            _pixels: Arc::clone(&self.framebuffer_rgba),
        }
    }

    pub(crate) fn render_ir_lease(&self, generation: u64) -> RenderIrLease {
        let mut view = UrgalRenderIrViewV1 {
            struct_size: size_of::<UrgalRenderIrViewV1>() as u32,
            ir_version: 0,
            command_count: 0,
            texture_count: 0,
            generation,
            command_bytes: core::ptr::null(),
            command_byte_len: 0,
            textures: core::ptr::null(),
        };
        self.fill_render_ir_view(&mut view)
            .expect("native view size");
        let mut textures = self.texture_views.clone().into_boxed_slice();
        for tex in &mut textures {
            if tex.generation == 0 {
                tex.generation = generation;
            }
        }
        view.generation = generation;
        view.textures = if textures.is_empty() {
            core::ptr::null()
        } else {
            textures.as_ptr()
        };
        RenderIrLease {
            view,
            textures,
            _commands: Arc::clone(&self.ir_json),
            _flat_pixels: Arc::clone(&self.framebuffer_rgba),
            _images: self.retained_images.clone(),
        }
    }

    pub(crate) fn audio_output(&self) -> Option<PullAudioOutput> {
        match &self.runtime {
            ActiveRuntime::Siglus(rt) => Some(rt.vm.ctx.audio.pull_output()),
            ActiveRuntime::RealLive(_) | ActiveRuntime::Avg32(_) => None,
        }
    }

    pub fn push_input(&mut self, event: InputEvent) -> Result<(), i32> {
        if let InputEvent::Resize { width, height } = event
            && (width == 0 || height == 0 || width > MAX_VIEWPORT_DIM || height > MAX_VIEWPORT_DIM)
        {
            self.set_error("invalid viewport dimensions");
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        if self.input_queue.len() >= MAX_INPUT_QUEUE {
            self.input_queue.pop_front();
        }
        self.input_queue.push_back(event);
        Ok(())
    }

    pub(crate) fn last_error(&self) -> &CStr {
        &self.last_error
    }

    pub fn shutdown(&mut self) {
        with_runtime_io(&self.vfs_adapter, self.runtime_save_dir.as_deref(), || {
            if let ActiveRuntime::Avg32(engine) = &mut self.runtime {
                engine.shutdown();
            }
        });
        self.host
            .log(URGAL_LOG_INFO, "urgal_siglus_core: instance destroyed");
    }
}
