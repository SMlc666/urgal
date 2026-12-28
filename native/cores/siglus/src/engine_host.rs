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

use crate::render_backend::CapturedFramebuffer;
use crate::render_texture::FrameTexture;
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
use siglus_scene_vm::audio::{AudioHub, pull_backend::PullAudioOutput};
use siglus_scene_vm::platform_time::{ScopedVirtualClock, advance_virtual_clock};
use siglus_scene_vm::resource::{
    find_initial_gameexe_path, find_scene_pck_path, load_gameexe_decode_options,
    load_scene_pck_decode_options, read_file_bytes,
};
use siglus_scene_vm::runtime::CommandContext;
use siglus_scene_vm::runtime::forms::{codes, syscom};
use siglus_scene_vm::runtime::globals::{SyscomPendingProcKind, WipeState};
use siglus_scene_vm::runtime::input::{VmKey, VmMouseButton};
use siglus_scene_vm::runtime::{
    DecideAction, DecideScope, DecidedWait, PointerReceipt, ProcKind, SelectedChoice,
    SelectedGroup, SelectedMwnd,
};
use siglus_scene_vm::scene_stream::SceneStream;
use siglus_scene_vm::vm::{SceneVm, VmConfig};

use crate::abi::{
    URGAL_CORE_ERR_ABI_MISMATCH, URGAL_CORE_ERR_INTERNAL, URGAL_CORE_ERR_INVALID_ARG,
    URGAL_CORE_ERR_IO, URGAL_CORE_ERR_NOT_FOUND, URGAL_CORE_ERR_UNSUPPORTED, URGAL_KEY_DOWN,
    URGAL_KEY_REPEAT, URGAL_KEY_UP, URGAL_LOG_ERROR, URGAL_LOG_INFO, URGAL_MOUSE_BUTTON_LEFT,
    URGAL_MOUSE_BUTTON_MIDDLE, URGAL_MOUSE_BUTTON_RIGHT, URGAL_NLS_BIG5, URGAL_NLS_EUC_KR,
    URGAL_NLS_GBK, URGAL_NLS_SHIFT_JIS, URGAL_NLS_UTF8, URGAL_NLS_WINDOWS_1252,
    URGAL_PIXEL_FORMAT_RGBA8888, URGAL_POINTER_DOWN, URGAL_POINTER_MOVE, URGAL_POINTER_UP,
    URGAL_POINTER_WHEEL, URGAL_RENDER_MODE_CPU_FRAMEBUFFER, URGAL_RENDER_MODE_HYBRID,
    URGAL_RENDER_MODE_RENDER_IR, URGAL_STEP_FLAG_AUDIO_ACTIVE,
    URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE, URGAL_STEP_FLAG_FRAME_DIRTY, URGAL_STEP_FLAG_IR_DIRTY,
    URGAL_STEP_FLAG_QUIT_REQUESTED, UrgalCreateDescV1, UrgalFramebufferViewV1,
    UrgalHostCallbacksV1, UrgalRenderIrViewV1, UrgalStepResultV1, UrgalTextureViewV1,
};
use crate::render_backend::{
    MAX_VIEWPORT_DIM, RenderFrameCache, translate_flat_rgba_frame, validate_logical_dimensions,
};
use crate::vfs_bridge::{SAVE_NAMESPACE, UrgalGameFsAdapter, UrgalVfsClient};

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

fn load_gameexe(project_dir: &Path) -> Result<GameexeConfig> {
    let path = find_initial_gameexe_path(project_dir)?;
    let raw = read_file_bytes(&path)?;
    if path
        .extension()
        .and_then(|s| s.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("ini"))
    {
        let text = String::from_utf8(raw)?;
        return Ok(GameexeConfig::from_text(&text));
    }
    let opt = load_gameexe_decode_options(project_dir)?;
    let (text, _report) = decode_gameexe_dat_bytes(&raw, &opt)?;
    Ok(GameexeConfig::from_text(&text))
}

#[cfg(not(feature = "configured-only-resources"))]
fn try_load_gameexe(project_dir: &Path) -> Option<GameexeConfig> {
    load_gameexe(project_dir).ok()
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

#[cfg(not(feature = "configured-only-resources"))]
fn resolve_initial_size(project_dir: &Path, fallback: (u32, u32)) -> (u32, u32) {
    try_load_gameexe(project_dir)
        .as_ref()
        .and_then(gameexe_screen_size)
        .unwrap_or(fallback)
}

fn boot_config_from(cfg: Option<&GameexeConfig>) -> SiglusBootConfig {
    let (start_scene, start_z) = cfg
        .and_then(|c| gameexe_scene_entry(c, "START_SCENE"))
        .unwrap_or_else(|| ("_start".to_string(), 0));
    let (menu_scene, menu_z) = cfg
        .and_then(|c| gameexe_scene_entry(c, "MENU_SCENE"))
        .unwrap_or_else(|| ("_menu".to_string(), 0));
    SiglusBootConfig {
        start_scene,
        start_z,
        menu_scene,
        menu_z,
    }
}

#[derive(Clone, Copy)]
enum MenuReturnPhase {
    PresentBeforeWipe { leave_msgbk: bool },
    StartWipe { leave_msgbk: bool },
    Fading { leave_msgbk: bool },
    Restart { leave_msgbk: bool },
}

struct SiglusRuntime {
    vm: SceneVm<'static>,
    boot: SiglusBootConfig,
    booted_menu: bool,
    can_save: bool,
    menu_return: Option<MenuReturnPhase>,
    render_cache: RenderFrameCache,
}

impl SiglusRuntime {
    fn open(
        project_dir: &Path,
        fallback_size: (u32, u32),
        sample_rate: u32,
        can_save: bool,
    ) -> Result<(Self, (u32, u32))> {
        #[cfg(not(feature = "configured-only-resources"))]
        let (initial_size, boot) = (
            resolve_initial_size(project_dir, fallback_size),
            boot_config_from(try_load_gameexe(project_dir).as_ref()),
        );

        #[cfg(feature = "configured-only-resources")]
        let (initial_size, boot) = {
            let cfg =
                load_gameexe(project_dir).context("open explicitly configured Gameexe data")?;
            (
                gameexe_screen_size(&cfg).unwrap_or(fallback_size),
                boot_config_from(Some(&cfg)),
            )
        };

        // Gameexe can override the caller's already validated viewport. Admit
        // its logical dimensions before VM or generated wipe allocations.
        validate_logical_dimensions(initial_size.0, initial_size.1).map_err(anyhow::Error::msg)?;
        let pck_path = find_scene_pck_path(project_dir)
            .with_context(|| format!("locate Scene.pck under {}", project_dir.display()))?;
        let opt = load_scene_pck_decode_options(project_dir)?;
        let pck = ScenePck::load_lazy(&pck_path, &opt)
            .with_context(|| format!("open Scene.pck: {}", pck_path.display()))?;

        // Match upstream's initial stream bootstrap. The authoritative named
        // restart below must still resolve the start in the active append;
        // scene zero is never a substitute for a missing authored start.
        let scene_no = pck.find_scene_no(&boot.start_scene).unwrap_or(0);
        let (owner, range) = pck
            .scn_data_shared(scene_no)
            .with_context(|| format!("scene_no out of range: {scene_no}"))?;
        let mut stream =
            SceneStream::new_shared_range_with_string_codec(owner, range, pck.string_codec)?;
        stream.jump_to_z_label(boot.start_z.max(0) as usize)?;

        let mut ctx = CommandContext::with_audio(
            project_dir.to_path_buf(),
            AudioHub::new_with_sample_rate(sample_rate),
        );
        anyhow::ensure!(ctx.audio.is_enabled(), "upstream audio output unavailable");
        let active_append = ctx.globals.append_dir.clone();
        ctx.install_scene_metadata(&active_append, &pck)?;
        ctx.screen_w = initial_size.0;
        ctx.screen_h = initial_size.1;

        let mut vm = SceneVm::with_config(VmConfig::from_env(), stream, ctx);
        vm.install_initial_scene_pck(pck, active_append);
        // Normal upstream initialization loads global/read/config state before
        // restarting local script state. Only use the explicit host save root
        // already installed by with_runtime_io; never fall back to game files.
        if can_save {
            syscom::load_global_save(&mut vm.ctx)
                .context("load global save during engine initialization")?;
        }
        vm.restart_scene_name(&boot.start_scene, boot.start_z)?;
        Ok((
            Self {
                vm,
                boot,
                booted_menu: false,
                can_save,
                menu_return: None,
                render_cache: RenderFrameCache::default(),
            },
            initial_size,
        ))
    }

    fn finish_boot_script(&mut self, running: bool) -> Result<()> {
        if !self.booted_menu
            && (!running || self.vm.is_halted())
            && self.vm.current_scene_name() == Some(self.boot.start_scene.as_str())
            && self.vm.ctx.globals.system.active_flag
        {
            self.restart_menu(false)?;
        }
        Ok(())
    }

    fn restart_menu(&mut self, leave_msgbk: bool) -> Result<()> {
        // Follow upstream host ReturnToMenu: restore the initial append,
        // restart the configured menu, finish its wipe and present the restart
        // frame before running the new script on the next step.
        let saved_msgbk = leave_msgbk.then(|| self.vm.ctx.globals.msgbk_forms.clone());
        self.vm.ctx.reset_active_append_to_initial();
        self.vm
            .restart_scene_name(&self.boot.menu_scene, self.boot.menu_z)?;
        if let Some(msgbk) = saved_msgbk {
            self.vm.ctx.globals.msgbk_forms = msgbk;
        }
        self.vm.ctx.globals.finish_wipe();
        self.render_cache = RenderFrameCache::default();
        self.booted_menu = true;
        Ok(())
    }

    fn host_transition_active(&self) -> bool {
        self.menu_return.is_some() || self.vm.ctx.globals.syscom.pending_proc.is_some()
    }

    fn observe_runtime_activity(&self) -> u32 {
        use crate::abi::*;
        let ctx = &self.vm.ctx;
        // The host procedure owns the VM even if an old script wait remains.
        if let Some(request) = ctx.globals.syscom.pending_proc.as_ref() {
            return match request.kind {
                SyscomPendingProcKind::ReturnToMenu => URGAL_INPUT_ACTIVITY_HOST_RETURN_MENU,
                SyscomPendingProcKind::RestartScene => URGAL_INPUT_ACTIVITY_HOST_RESTART_SCENE,
                SyscomPendingProcKind::EndGame => URGAL_INPUT_ACTIVITY_HOST_END_GAME,
                SyscomPendingProcKind::ReturnToSel
                | SyscomPendingProcKind::Save
                | SyscomPendingProcKind::Load
                | SyscomPendingProcKind::QuickSave
                | SyscomPendingProcKind::QuickLoad
                | SyscomPendingProcKind::BacklogLoadCall
                | SyscomPendingProcKind::BacklogLoad
                | SyscomPendingProcKind::MsgBack
                | SyscomPendingProcKind::OpenSyscomMenu
                | SyscomPendingProcKind::OpenSave
                | SyscomPendingProcKind::OpenLoad
                | SyscomPendingProcKind::OpenConfig
                | SyscomPendingProcKind::OpenConfigDialog => {
                    URGAL_INPUT_ACTIVITY_HOST_PENDING_OTHER
                }
            };
        }
        if self.menu_return.is_some() {
            return URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION;
        }
        if self.vm.is_halted() {
            return URGAL_INPUT_ACTIVITY_HALTED;
        }
        if ctx.observe_group_wait_identity().is_some() {
            return URGAL_INPUT_ACTIVITY_GROUP_WAIT;
        }
        // These are existing public VmWait facts. Do not call a poll or script
        // pump while observing, nor infer a private wait type from its last proc.
        let w = &ctx.wait;
        let mwnd_animation = w.mwnd_animation_waiting();
        let message_key = w.message_key_waiting();
        let mut active = URGAL_INPUT_ACTIVITY_UNKNOWN;
        for (present, kind) in [
            (w.system_modal_active(), URGAL_INPUT_ACTIVITY_MODAL),
            (
                w.message_reveal_waiting(),
                URGAL_INPUT_ACTIVITY_MESSAGE_REVEAL,
            ),
            (message_key, URGAL_INPUT_ACTIVITY_MESSAGE_KEY),
            (
                w.waiting_for_key() && !message_key,
                URGAL_INPUT_ACTIVITY_KEY_WAIT,
            ),
            (mwnd_animation, URGAL_INPUT_ACTIVITY_MWND_ANIMATION),
            (
                w.until.is_some() && !mwnd_animation,
                URGAL_INPUT_ACTIVITY_TIME_WAIT,
            ),
            (w.until_frame.is_some(), URGAL_INPUT_ACTIVITY_FRAME_WAIT),
            (w.audio.is_some(), URGAL_INPUT_ACTIVITY_AUDIO_WAIT),
            (w.event.is_some(), URGAL_INPUT_ACTIVITY_EVENT_WAIT),
            (w.movie.is_some(), URGAL_INPUT_ACTIVITY_MOVIE_WAIT),
            (w.quake.is_some(), URGAL_INPUT_ACTIVITY_QUAKE_WAIT),
            (w.wipe, URGAL_INPUT_ACTIVITY_WIPE_WAIT),
        ] {
            if present {
                if active != URGAL_INPUT_ACTIVITY_UNKNOWN {
                    return URGAL_INPUT_ACTIVITY_MIXED;
                }
                active = kind;
            }
        }
        if active != URGAL_INPUT_ACTIVITY_UNKNOWN {
            return active;
        }
        if w.needs_continuous_frame() {
            return URGAL_INPUT_ACTIVITY_OTHER_CONTINUOUS;
        }
        if w.pending_value.is_some() {
            return URGAL_INPUT_ACTIVITY_PENDING_RETURN;
        }
        if w.needs_runtime_poll() {
            return URGAL_INPUT_ACTIVITY_OTHER_POLL;
        }
        URGAL_INPUT_ACTIVITY_UNKNOWN
    }

    fn queue_menu_return(&mut self, after_tick: bool) -> Result<()> {
        let Some(request) = self.vm.ctx.globals.syscom.pending_proc.as_ref() else {
            return Ok(());
        };
        // GLOBAL.RETURNMENU() is the ordinary no-warning/no-SE path. Target
        // overloads request RestartScene with a warning; those and all other
        // host procedures remain unadmitted and must not be bypassed by SCRIPT.
        if request.kind != SyscomPendingProcKind::ReturnToMenu || request.warning || request.se_play
        {
            return Ok(());
        }
        if self.menu_return.is_some() {
            return Ok(());
        }
        let request = self
            .vm
            .ctx
            .globals
            .syscom
            .pending_proc
            .take()
            .expect("observed menu request");
        self.vm.ctx.globals.syscom.menu_open = false;
        self.vm.ctx.globals.syscom.menu_kind = None;
        self.vm.ctx.globals.syscom.msg_back_open = false;
        // Match host queue_return_to_menu_proc's persist-before-fade ordering
        // only when an explicit writable save root is authorized.
        if self.can_save {
            syscom::write_global_save(&self.vm.ctx);
        }
        if request.fade_out {
            // A request made during tick_frame is staged for the next pump's
            // DISP; a script request has already reached that present boundary.
            self.menu_return = Some(if after_tick {
                MenuReturnPhase::PresentBeforeWipe {
                    leave_msgbk: request.leave_msgbk,
                }
            } else {
                MenuReturnPhase::StartWipe {
                    leave_msgbk: request.leave_msgbk,
                }
            });
        } else if after_tick {
            self.menu_return = Some(MenuReturnPhase::Restart {
                leave_msgbk: request.leave_msgbk,
            });
        } else {
            self.restart_menu(request.leave_msgbk)?;
        }
        Ok(())
    }

    fn start_menu_return_wipe(&mut self) {
        // Same LOAD.WIPE parsing and exact WipeState as upstream host
        // start_game_end_wipe, including its genuine default.
        let cfg = self.vm.ctx.tables.gameexe.as_ref();
        let (wipe_type, wipe_time) = ["LOAD.WIPE", "LOAD . WIPE", "#LOAD.WIPE", "#LOAD . WIPE"]
            .into_iter()
            .find_map(|key| {
                let raw = cfg.and_then(|c| c.get_value(key))?;
                let mut nums = raw
                    .split(|c: char| !(c == '-' || c.is_ascii_digit()))
                    .filter(|s| !s.is_empty())
                    .filter_map(|s| s.parse::<i32>().ok());
                Some((nums.next()?, nums.next()?))
            })
            .unwrap_or((0, 1000));
        if self.vm.ctx.globals.wipe.is_some() {
            self.vm.ctx.finish_wipe_runtime();
        }
        let stage_form_id = if self.vm.ctx.ids.form_global_stage != 0 {
            self.vm.ctx.ids.form_global_stage
        } else {
            codes::FORM_GLOBAL_STAGE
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

    /// Return true if the host, rather than SCRIPT, owns this ordinary frame.
    fn service_host_menu_before_script(&mut self) -> Result<bool> {
        if self.vm.ctx.globals.syscom.pending_proc.is_some() {
            self.queue_menu_return(false)?;
            // An unadmitted host procedure remains pending. Never execute the
            // instruction after the command which transferred control to it.
            return Ok(true);
        }
        let Some(phase) = self.menu_return.take() else {
            return Ok(false);
        };
        match phase {
            MenuReturnPhase::PresentBeforeWipe { leave_msgbk } => {
                self.menu_return = Some(MenuReturnPhase::StartWipe { leave_msgbk });
            }
            MenuReturnPhase::StartWipe { leave_msgbk } => {
                self.start_menu_return_wipe();
                self.menu_return = Some(MenuReturnPhase::Fading { leave_msgbk });
            }
            MenuReturnPhase::Fading { leave_msgbk } => {
                if self.vm.ctx.globals.wipe_done() {
                    self.restart_menu(leave_msgbk)?;
                } else {
                    self.menu_return = Some(phase);
                }
            }
            MenuReturnPhase::Restart { leave_msgbk } => self.restart_menu(leave_msgbk)?,
        }
        Ok(true)
    }
}

fn with_runtime_io<R>(
    vm_clock: &Option<ScopedVirtualClock>,
    adapter: &Option<Arc<UrgalGameFsAdapter>>,
    save_dir: Option<&Path>,
    f: impl FnOnce() -> R,
) -> R {
    let run = || {
        with_optional_vfs(adapter, || {
            if let Some(dir) = save_dir {
                siglus_scene_vm::original_save::with_host_save_dir(dir, f)
            } else {
                f()
            }
        })
    };
    if let Some(clock) = vm_clock {
        clock.with_scope(run)
    } else {
        run()
    }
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
    _flat_pixels: Option<Arc<Vec<u8>>>,
    _images: Vec<(u32, FrameTexture)>,
}

pub struct EngineHost {
    engine_kind: EngineKind,
    runtime: ActiveRuntime,
    render_mode: u32,
    nls: u32,
    logical_width: u32,
    logical_height: u32,
    clock: VirtualClock,
    // Scope the upstream VM clock independently of the ABI frame counter.
    vm_clock: Option<ScopedVirtualClock>,
    vfs: Option<Arc<UrgalVfsClient>>,
    vfs_adapter: Option<Arc<UrgalGameFsAdapter>>,
    runtime_save_dir: Option<PathBuf>,
    host: HostCallbackSink,
    input_queue: VecDeque<InputEvent>,
    input_frame: Option<(u64, Option<DecidedWait>)>,
    selbtn_frame: Option<(Option<SelectedChoice>, Option<SelectedChoice>)>,
    group_frame: Option<(Option<SelectedGroup>, Option<SelectedGroup>)>,
    mwnd_frame: Option<(Option<SelectedMwnd>, Option<SelectedMwnd>)>,
    quit_requested: bool,
    last_error: CString,
    ir_json: Arc<Vec<u8>>,
    ir_command_count: u32,
    ir_generation: u64,
    framebuffer: CapturedFramebuffer,
    fb_generation: u64,
    retained_images: Vec<(u32, FrameTexture)>,
    texture_views: Vec<UrgalTextureViewV1>,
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
        let vm_clock = (layout.kind == EngineKind::Siglus).then(ScopedVirtualClock::default);
        let (runtime, (logical_width, logical_height)) =
            with_runtime_io(&vm_clock, &vfs_adapter, runtime_save_dir.as_deref(), || {
                let opened = match layout.kind {
                    EngineKind::Siglus => {
                        match SiglusRuntime::open(
                            &layout.root,
                            fallback_size,
                            sample_rate,
                            can_save,
                        ) {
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

        let mut instance = Self {
            engine_kind: layout.kind,
            runtime,
            render_mode: desc.render_mode,
            nls: desc.nls,
            logical_width,
            logical_height,
            clock: VirtualClock::default(),
            vm_clock: vm_clock.clone(),
            vfs,
            vfs_adapter,
            runtime_save_dir,
            host,
            input_queue: VecDeque::with_capacity(32),
            input_frame: None,
            selbtn_frame: None,
            group_frame: None,
            mwnd_frame: None,
            quit_requested: false,
            last_error: CString::new("").unwrap_or_default(),
            ir_json: Arc::new(Vec::new()),
            ir_command_count: 0,
            ir_generation: 0,
            // The owner captures the first frame before publishing this instance.
            framebuffer: CapturedFramebuffer::eager(Vec::new()),
            fb_generation: 0,
            retained_images: Vec::new(),
            texture_views: Vec::new(),
        };

        with_runtime_io(
            &vm_clock,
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

    #[cfg(test)]
    pub(crate) fn siglus_test_position(&self) -> (Option<&str>, i32, bool) {
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            panic!("not a Siglus runtime");
        };
        (
            rt.vm.current_scene_name(),
            rt.vm.current_line_no(),
            rt.vm.is_halted(),
        )
    }

    #[cfg(test)]
    pub(crate) fn siglus_test_pending_return(&self) -> Option<(SyscomPendingProcKind, bool)> {
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            panic!("not a Siglus runtime");
        };
        rt.vm
            .ctx
            .globals
            .syscom
            .pending_proc
            .as_ref()
            .map(|p| (p.kind, p.warning))
    }

    #[cfg(test)]
    pub(crate) fn siglus_test_wipe(&self) -> Option<(i32, i32, f32)> {
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            panic!("not a Siglus runtime");
        };
        rt.vm
            .ctx
            .globals
            .wipe
            .as_ref()
            .map(|w| (w.wipe_type, w.wipe_time_ms, w.progress()))
    }

    #[cfg(test)]
    pub(crate) fn siglus_test_save_markers(&self) -> (i64, i64, i64) {
        use siglus_scene_vm::runtime::forms::{codes, syscom};
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            panic!("not a Siglus runtime");
        };
        let ctx = &rt.vm.ctx;
        let cfg = syscom::config_state_for_save(ctx);
        (
            ctx.globals.int_lists[&(codes::ELM_GLOBAL_G as u32)][7],
            cfg.message_speed,
            cfg.sound_user_volume[0],
        )
    }

    #[cfg(test)]
    pub(crate) fn resident_cpu_framebuffer_bytes(&self) -> usize {
        self.framebuffer.materialized().map_or(0, |rgba| rgba.len())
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
        for (tex_id, img) in &self.retained_images {
            self.texture_views.push(UrgalTextureViewV1 {
                struct_size: size_of::<UrgalTextureViewV1>() as u32,
                texture_id: *tex_id,
                width: img.width,
                height: img.height,
                stride_bytes: img.width.saturating_mul(4),
                pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
                generation: self.fb_generation,
                pixels: img.rgba().as_ptr(),
                byte_len: img.rgba().len(),
            });
        }
    }

    fn rebuild_texture_view_from_framebuffer(&mut self) {
        self.retained_images.clear();
        self.texture_views.clear();
        let rgba = self
            .framebuffer
            .materialized()
            .expect("flat engine framebuffer");
        self.texture_views.push(UrgalTextureViewV1 {
            struct_size: size_of::<UrgalTextureViewV1>() as u32,
            texture_id: 1,
            width: self.logical_width,
            height: self.logical_height,
            stride_bytes: self.logical_width.saturating_mul(4),
            pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
            generation: self.fb_generation,
            pixels: rgba.as_ptr(),
            byte_len: rgba.len(),
        });
    }

    fn capture_current_frame(&mut self) -> Result<bool, i32> {
        let frame_index = self.clock.frame_index();
        let cpu_frame_omits_emote = match &mut self.runtime {
            ActiveRuntime::Siglus(rt) => {
                let render_frame = rt.vm.ctx.render_frame_with_effects();
                let lw = rt.vm.ctx.screen_w.max(1);
                let lh = rt.vm.ctx.screen_h.max(1);
                let out = rt
                    .render_cache
                    .translate_for_host(
                        render_frame,
                        &rt.vm.ctx.images,
                        lw,
                        lh,
                        frame_index,
                        self.render_mode == URGAL_RENDER_MODE_RENDER_IR,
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
                self.framebuffer = out.framebuffer_rgba;
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.retained_images = out.referenced_images;
                self.rebuild_texture_views_from_retained();
                out.cpu_frame_omits_emote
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
                self.framebuffer = CapturedFramebuffer::eager(surf.rgba);
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.rebuild_texture_view_from_framebuffer();
                false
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
                self.framebuffer = CapturedFramebuffer::eager(rgba);
                self.fb_generation = self.fb_generation.saturating_add(1);
                self.rebuild_texture_view_from_framebuffer();
                false
            }
        };
        Ok(cpu_frame_omits_emote)
    }

    fn drain_input_queue(&mut self) -> (Option<DecidedWait>, Option<PointerReceipt>) {
        let mut decided = None;
        let mut selected = None;
        while let Some(ev) = self.input_queue.pop_front() {
            // Only a final actual release can bind the immediate SCRIPT pump.
            // Do not credit a selection across another queued input event.
            selected = None;
            if let ActiveRuntime::Siglus(rt) = &mut self.runtime {
                rt.vm.ctx.revalidate_decide_input_proofs();
            }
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
                            let ctx = &mut rt.vm.ctx;
                            let position_valid = x.is_finite()
                                && y.is_finite()
                                && x >= 0.0
                                && y >= 0.0
                                && f64::from(x) < f64::from(ctx.screen_w)
                                && f64::from(y) < f64::from(ctx.screen_h)
                                && u32::try_from(ix).is_ok_and(|ix| ix < ctx.screen_w)
                                && u32::try_from(iy).is_ok_and(|iy| iy < ctx.screen_h);
                            if !position_valid {
                                ctx.invalidate_decide_pointer_proof();
                            }
                            if kind == URGAL_POINTER_MOVE
                                || kind == URGAL_POINTER_DOWN
                                || kind == URGAL_POINTER_UP
                            {
                                ctx.on_mouse_move(ix, iy);
                            }
                            if kind == URGAL_POINTER_DOWN
                                && let Some(btn) = map_siglus_mouse_button(button)
                            {
                                ctx.on_mouse_down_observed(btn, position_valid);
                            } else if kind == URGAL_POINTER_UP
                                && let Some(btn) = map_siglus_mouse_button(button)
                            {
                                match ctx.on_pointer_up_observed(btn, position_valid) {
                                    Some(PointerReceipt::Decide(receipt)) => {
                                        decided = Some(receipt)
                                    }
                                    Some(
                                        receipt @ (PointerReceipt::Selection(_)
                                        | PointerReceipt::Group(_)
                                        | PointerReceipt::Mwnd(_)),
                                    ) => {
                                        selected = Some(receipt);
                                    }
                                    None => {}
                                }
                            } else if kind == URGAL_POINTER_WHEEL && wheel_delta_y.is_finite() {
                                ctx.on_mouse_wheel(wheel_delta_y.round() as i32);
                            }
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
                                rt.vm
                                    .ctx
                                    .on_key_down_observed(vm_key, kind == URGAL_KEY_REPEAT);
                            } else if kind == URGAL_KEY_UP {
                                decided = rt.vm.ctx.on_key_up_observed(vm_key).or(decided);
                            }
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
                        rt.vm.ctx.invalidate_decide_pointer_proof();
                        rt.vm.ctx.set_screen_size(width, height);
                        self.logical_width = width;
                        self.logical_height = height;
                    }
                }
            }
            if let ActiveRuntime::Siglus(rt) = &mut self.runtime {
                rt.vm.ctx.revalidate_decide_input_proofs();
            }
        }
        (decided, selected)
    }

    pub(crate) fn observe_input(&self) -> Result<crate::abi::UrgalInputObservationV1, i32> {
        use crate::abi::{
            URGAL_INPUT_OFFER_ENTER, URGAL_INPUT_OFFER_PRIMARY_POINTER,
            URGAL_INPUT_SCOPE_HARD_DECIDE, URGAL_INPUT_SCOPE_MESSAGE_KEY,
            URGAL_INPUT_SCOPE_UNOBSERVED, UrgalInputObservationV1,
        };
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            return Err(URGAL_CORE_ERR_UNSUPPORTED);
        };
        if !self.input_queue.is_empty() {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        }
        let Some((frame_index, decided)) = self.input_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let wait = (!rt.vm.is_halted() && !rt.host_transition_active())
            .then(|| rt.vm.ctx.observe_decide_wait())
            .flatten();
        let mut result = UrgalInputObservationV1 {
            struct_size: size_of::<UrgalInputObservationV1>() as u32,
            scope: URGAL_INPUT_SCOPE_UNOBSERVED,
            offers: 0,
            consumed: 0,
            frame_index,
            wait_sequence: 0,
            consumed_wait_sequence: 0,
            runtime_activity: rt.observe_runtime_activity(),
            runtime_reserved: 0,
            proc_generation: rt.vm.proc_generation(),
        };
        if let Some(wait) = wait {
            result.scope = match wait.scope {
                DecideScope::Hard => URGAL_INPUT_SCOPE_HARD_DECIDE,
                DecideScope::MessageKey => URGAL_INPUT_SCOPE_MESSAGE_KEY,
            };
            result.wait_sequence = wait.generation;
            if wait.enter {
                result.offers |= URGAL_INPUT_OFFER_ENTER;
            }
            if wait.primary_pointer {
                result.offers |= URGAL_INPUT_OFFER_PRIMARY_POINTER;
            }
        }
        if let Some(decided) = decided {
            result.consumed_wait_sequence = decided.generation;
            result.consumed = match decided.action {
                DecideAction::Enter => URGAL_INPUT_OFFER_ENTER,
                DecideAction::PrimaryPointer => URGAL_INPUT_OFFER_PRIMARY_POINTER,
            };
        }
        Ok(result)
    }

    pub(crate) fn observe_selbtn(&self) -> Result<crate::abi::UrgalSelbtnObservationV1, i32> {
        use crate::abi::{
            URGAL_SELBTN_MAX_CHOICES, URGAL_SELBTN_SCOPE_HELD, URGAL_SELBTN_SCOPE_OFFERS,
            URGAL_SELBTN_SCOPE_UNOBSERVED, UrgalSelbtnChoiceV1, UrgalSelbtnObservationV1,
        };
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            return Err(URGAL_CORE_ERR_UNSUPPORTED);
        };
        if !self.input_queue.is_empty() {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        }
        let Some((frame_index, _)) = self.input_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let Some((delivered, consumed)) = self.selbtn_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let mut result = UrgalSelbtnObservationV1 {
            struct_size: size_of::<UrgalSelbtnObservationV1>() as u32,
            scope: URGAL_SELBTN_SCOPE_UNOBSERVED,
            choice_count: 0,
            held_slot: 0,
            frame_index,
            wait_sequence: 0,
            delivered_sequence: delivered.map_or(0, |r| r.generation),
            consumed_sequence: consumed.map_or(0, |r| r.generation),
            delivered_slot: delivered.map_or(0, |r| r.slot as u32),
            consumed_slot: consumed.map_or(0, |r| r.slot as u32),
            choices: [UrgalSelbtnChoiceV1::default(); URGAL_SELBTN_MAX_CHOICES],
        };
        if !rt.vm.is_halted() && !rt.host_transition_active() {
            if let Some(wait) = rt.vm.ctx.observe_selbtn_wait() {
                if wait.choices.len() > URGAL_SELBTN_MAX_CHOICES {
                    return Err(URGAL_CORE_ERR_INTERNAL);
                }
                result.scope = URGAL_SELBTN_SCOPE_OFFERS;
                result.wait_sequence = wait.generation;
                result.choice_count = wait.choices.len() as u32;
                for (out, row) in result.choices.iter_mut().zip(wait.choices) {
                    *out = UrgalSelbtnChoiceV1 {
                        slot: row.slot as u32,
                        left: row.left,
                        top: row.top,
                        right: row.right,
                        bottom: row.bottom,
                    };
                }
            } else if let Some((generation, slot)) = rt.vm.ctx.observe_held_selbtn() {
                result.scope = URGAL_SELBTN_SCOPE_HELD;
                result.wait_sequence = generation;
                result.held_slot = slot as u32;
            }
        }
        Ok(result)
    }

    pub(crate) fn observe_group(
        &mut self,
        include_choices: bool,
    ) -> Result<crate::abi::UrgalGroupObservationV1, i32> {
        use crate::abi::{
            URGAL_GROUP_MAX_CHOICES, URGAL_GROUP_SCOPE_HALTED, URGAL_GROUP_SCOPE_HELD,
            URGAL_GROUP_SCOPE_OFFERS, URGAL_GROUP_SCOPE_UNADMITTED_WAIT,
            URGAL_GROUP_SCOPE_UNOBSERVED, UrgalGroupChoiceV1, UrgalGroupObservationV1,
        };
        let ActiveRuntime::Siglus(rt) = &mut self.runtime else {
            return Err(URGAL_CORE_ERR_UNSUPPORTED);
        };
        if !self.input_queue.is_empty() {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        }
        let Some((frame_index, _)) = self.input_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let Some((delivered, consumed)) = self.group_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let mut row = UrgalGroupObservationV1 {
            struct_size: size_of::<UrgalGroupObservationV1>() as u32,
            scope: URGAL_GROUP_SCOPE_UNOBSERVED,
            choice_count: 0,
            hovered_valid: 0,
            frame_index,
            wait_sequence: 0,
            delivered_sequence: delivered.map_or(0, |r| r.generation),
            consumed_sequence: consumed.map_or(0, |r| r.generation),
            hovered_number: 0,
            held_number: 0,
            delivered_number: delivered.map_or(0, |r| r.number),
            consumed_number: consumed.map_or(0, |r| r.number),
            choices: [UrgalGroupChoiceV1::default(); URGAL_GROUP_MAX_CHOICES],
        };
        if rt.host_transition_active() {
            return Ok(row);
        }
        if rt.vm.is_halted() {
            row.scope = URGAL_GROUP_SCOPE_HALTED;
            return Ok(row);
        }
        if let Some(generation) = rt.vm.ctx.observe_group_wait_identity() {
            row.scope = URGAL_GROUP_SCOPE_UNADMITTED_WAIT;
            row.wait_sequence = generation;
        }
        if !include_choices {
            // The default caller learns the real native wait type without
            // cataloging geometry, dispatching input, or admitting actions.
            return Ok(row);
        }
        if let Some(held) = rt.vm.ctx.observe_held_group() {
            row.scope = URGAL_GROUP_SCOPE_HELD;
            row.wait_sequence = held.generation;
            row.held_number = held.number;
        } else {
            let wait = with_runtime_io(
                &self.vm_clock,
                &self.vfs_adapter,
                self.runtime_save_dir.as_deref(),
                || rt.vm.ctx.observe_group_wait(),
            );
            if let Some(wait) = wait {
                row.scope = URGAL_GROUP_SCOPE_OFFERS;
                row.wait_sequence = wait.generation;
                row.choice_count = wait.choices.len() as u32;
                if let Some(hovered) = wait.hovered {
                    row.hovered_valid = 1;
                    row.hovered_number = hovered;
                }
                for (out, choice) in row.choices.iter_mut().zip(wait.choices) {
                    *out = UrgalGroupChoiceV1 {
                        number: choice.number,
                        x: choice.x,
                        y: choice.y,
                    };
                }
            }
        }
        Ok(row)
    }

    pub(crate) fn observe_mwnd(
        &self,
        include_choices: bool,
    ) -> Result<crate::abi::UrgalMwndObservationV1, i32> {
        use crate::abi::*;
        let ActiveRuntime::Siglus(rt) = &self.runtime else {
            return Err(URGAL_CORE_ERR_UNSUPPORTED);
        };
        if !self.input_queue.is_empty() {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        }
        let Some((frame_index, _)) = self.input_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let Some((delivered, consumed)) = self.mwnd_frame else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        let mut row = UrgalMwndObservationV1 {
            struct_size: size_of::<UrgalMwndObservationV1>() as u32,
            scope: URGAL_MWND_SCOPE_UNOBSERVED,
            choice_count: 0,
            hovered_valid: 0,
            frame_index,
            wait_sequence: 0,
            delivered_sequence: delivered.map_or(0, |r| r.generation),
            consumed_sequence: consumed.map_or(0, |r| r.generation),
            hovered_slot: 0,
            held_slot: 0,
            delivered_slot: delivered.map_or(0, |r| r.slot as u32),
            consumed_slot: consumed.map_or(0, |r| r.slot as u32),
            choices: [UrgalMwndChoiceV1::default(); URGAL_MWND_MAX_CHOICES],
        };
        if rt.host_transition_active() || rt.vm.is_halted() {
            return Ok(row);
        }
        if let Some(generation) = rt.vm.ctx.observe_mwnd_wait_identity() {
            row.scope = URGAL_MWND_SCOPE_UNADMITTED_WAIT;
            row.wait_sequence = generation;
        }
        if !include_choices {
            return Ok(row);
        }
        let (held, wait) = with_runtime_io(
            &self.vm_clock,
            &self.vfs_adapter,
            self.runtime_save_dir.as_deref(),
            || (rt.vm.ctx.observe_held_mwnd(), rt.vm.ctx.observe_mwnd_wait()),
        );
        if let Some(held) = held {
            row.scope = URGAL_MWND_SCOPE_HELD;
            row.wait_sequence = held.generation;
            row.held_slot = held.slot as u32;
        } else if let Some(wait) = wait {
            row.scope = URGAL_MWND_SCOPE_OFFERS;
            row.wait_sequence = wait.generation;
            row.choice_count = wait.choices.len() as u32;
            if let Some(slot) = wait.hovered {
                row.hovered_valid = 1;
                row.hovered_slot = slot as u32;
            }
            for (out, choice) in row.choices.iter_mut().zip(wait.choices) {
                *out = UrgalMwndChoiceV1 {
                    slot: choice.slot as u32,
                    x: choice.x,
                    y: choice.y,
                };
            }
        }
        Ok(row)
    }

    pub fn step(&mut self, dt_us: u64) -> Result<UrgalStepResultV1, i32> {
        let adapter = self.vfs_adapter.clone();
        let save = self.runtime_save_dir.clone();
        let vm_clock = self.vm_clock.clone();
        with_runtime_io(&vm_clock, &adapter, save.as_deref(), || {
            self.step_scoped(dt_us)
        })
    }

    fn step_scoped(&mut self, dt_us: u64) -> Result<UrgalStepResultV1, i32> {
        self.input_frame = None;
        self.selbtn_frame = None;
        self.group_frame = None;
        self.mwnd_frame = None;
        let host_transition =
            matches!(&self.runtime, ActiveRuntime::Siglus(rt) if rt.host_transition_active());
        let (mut decided, mut selector) = self.drain_input_queue();
        if host_transition {
            // Ordinary physical input still reaches the host, but an old
            // script wait cannot supply an admitted receipt during host flow.
            decided = None;
            selector = None;
        }
        let mut consumed = None;
        let mut group_consumed = None;
        let mut mwnd_consumed = None;
        let frame_index = self.clock.advance(dt_us);
        let dt_ms: u32 = ((dt_us.saturating_add(500)) / 1000).min(u64::from(u32::MAX)) as u32;

        match &mut self.runtime {
            ActiveRuntime::Siglus(rt) => {
                advance_virtual_clock(Duration::from_millis(u64::from(dt_ms)));
                let host_frame = match rt.service_host_menu_before_script() {
                    Ok(value) => value,
                    Err(err) => {
                        self.set_error(&format!("Siglus return-to-menu error: {err:#}"));
                        return Err(URGAL_CORE_ERR_INTERNAL);
                    }
                };
                if !host_frame {
                    let mut proc_generation_before = rt.vm.proc_generation();
                    let script = match selector {
                        Some(PointerReceipt::Selection(choice)) => rt
                            .vm
                            .run_script_proc_observed_selection(choice)
                            .map(|(running, receipt)| {
                                consumed = receipt;
                                running
                            }),
                        Some(PointerReceipt::Group(group)) => rt
                            .vm
                            .run_script_proc_observed_group(group)
                            .map(|(running, receipt)| {
                                group_consumed = receipt;
                                running
                            }),
                        Some(PointerReceipt::Mwnd(mwnd)) => rt
                            .vm
                            .run_script_proc_observed_mwnd(mwnd)
                            .map(|(running, receipt)| {
                                mwnd_consumed = receipt;
                                running
                            }),
                        Some(PointerReceipt::Decide(_)) | None => rt.vm.run_script_proc(),
                    };
                    let mut running = match script {
                        Ok(running) => running,
                        Err(err) => {
                            self.set_error(&format!("Siglus run_script_proc error: {err:#}"));
                            return Err(URGAL_CORE_ERR_INTERNAL);
                        }
                    };
                    // Match SiglusHost::pump_vm: completed script-side
                    // waits can continue in the same frame_main_proc pass.
                    // Keep the existing VM infinite-loop guard across that
                    // pass, and never collapse a real presentation boundary,
                    // pending host procedure or unowned SCRIPT stack change.
                    while running
                        && !rt.vm.is_halted()
                        && rt.vm.ctx.globals.syscom.pending_proc.is_none()
                        && rt.vm.proc_generation() != proc_generation_before
                        && !matches!(
                            rt.vm.last_proc_kind(),
                            ProcKind::Disp | ProcKind::Frame | ProcKind::Script
                        )
                    {
                        if rt.vm.is_blocked()
                            || matches!(
                                rt.vm.last_proc_kind(),
                                ProcKind::Disp | ProcKind::Frame | ProcKind::Script
                            )
                        {
                            break;
                        }
                        proc_generation_before = rt.vm.proc_generation();
                        running = match rt.vm.run_script_proc_continue() {
                            Ok(running) => running,
                            Err(err) => {
                                self.set_error(&format!("Siglus run_script_proc error: {err:#}"));
                                return Err(URGAL_CORE_ERR_INTERNAL);
                            }
                        };
                    }
                    let menu_result = if rt.vm.ctx.globals.syscom.pending_proc.is_some() {
                        rt.queue_menu_return(false)
                    } else {
                        rt.finish_boot_script(running)
                    };
                    if let Err(err) = menu_result {
                        self.set_error(&format!("Siglus startup/menu error: {err:#}"));
                        return Err(URGAL_CORE_ERR_INTERNAL);
                    }
                }
                rt.vm.ctx.revalidate_decide_input_proofs();
                if let Err(err) = rt.vm.tick_frame() {
                    self.set_error(&format!("Siglus tick_frame error: {err:#}"));
                    return Err(URGAL_CORE_ERR_INTERNAL);
                }
                if let Err(err) = rt.queue_menu_return(true) {
                    self.set_error(&format!("Siglus return-to-menu after frame error: {err:#}"));
                    return Err(URGAL_CORE_ERR_INTERNAL);
                }
                rt.vm.ctx.revalidate_decide_input_proofs();
                if !rt.vm.ctx.globals.system.active_flag && !self.quit_requested {
                    self.quit_requested = true;
                    self.host.request_quit(0);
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

        let cpu_frame_omits_emote = self.capture_current_frame()?;

        let mut flags = match self.render_mode {
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER => URGAL_STEP_FLAG_FRAME_DIRTY,
            URGAL_RENDER_MODE_RENDER_IR => URGAL_STEP_FLAG_IR_DIRTY,
            URGAL_RENDER_MODE_HYBRID => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
            _ => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
        };
        if cpu_frame_omits_emote && (flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0 {
            flags |= URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE;
        }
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

        self.input_frame = Some((frame_index, decided));
        let selected = match selector {
            Some(PointerReceipt::Selection(choice)) => Some(choice),
            Some(
                PointerReceipt::Decide(_) | PointerReceipt::Group(_) | PointerReceipt::Mwnd(_),
            )
            | None => None,
        };
        let group_selected = match selector {
            Some(PointerReceipt::Group(group)) => Some(group),
            Some(
                PointerReceipt::Decide(_) | PointerReceipt::Selection(_) | PointerReceipt::Mwnd(_),
            )
            | None => None,
        };
        self.selbtn_frame = Some((selected, consumed));
        self.group_frame = Some((group_selected, group_consumed));
        let mwnd_selected = match selector {
            Some(PointerReceipt::Mwnd(mwnd)) => Some(mwnd),
            _ => None,
        };
        self.mwnd_frame = Some((mwnd_selected, mwnd_consumed));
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
        let rgba = self.framebuffer.pixels();
        out_view.pixels = rgba.as_ptr();
        out_view.byte_len = rgba.len();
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
            _pixels: Arc::clone(self.framebuffer.pixels()),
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
            tex.generation = generation;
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
            // Siglus leases only own their referenced native images; a
            // flat engine's IR texture instead points into its eager CPU
            // framebuffer. Acquiring native Siglus IR must not materialize
            // an unrelated CPU fallback or retain historical full frames.
            _flat_pixels: match &self.runtime {
                ActiveRuntime::RealLive(_) | ActiveRuntime::Avg32(_) => Some(Arc::clone(
                    self.framebuffer
                        .materialized()
                        .expect("flat engine framebuffer"),
                )),
                ActiveRuntime::Siglus(_) => None,
            },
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
        with_runtime_io(
            &self.vm_clock,
            &self.vfs_adapter,
            self.runtime_save_dir.as_deref(),
            || {
                if let ActiveRuntime::Avg32(engine) = &mut self.runtime {
                    engine.shutdown();
                }
            },
        );
        self.host
            .log(URGAL_LOG_INFO, "urgal_siglus_core: instance destroyed");
    }
}
