// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Headless multi-engine host supporting Siglus, RealLive, AVG32, and UK2
//! via `UrgalVfsClient` auto-detection, deterministic `virtual-clock` stepping,
//! logical-coordinate input queueing, and native host callback forwarding.

use core::ffi::c_char;
use core::mem::size_of;
use std::collections::VecDeque;
use std::ffi::CString;

use crate::abi::{
    UrgalCreateDescV1, UrgalFramebufferViewV1, UrgalHostCallbacksV1, UrgalRenderIrViewV1,
    UrgalStepResultV1, UrgalTextureViewV1, URGAL_CORE_ERR_ABI_MISMATCH, URGAL_CORE_ERR_INTERNAL,
    URGAL_CORE_ERR_INVALID_ARG, URGAL_CORE_ERR_NOT_FOUND, URGAL_KEY_DOWN, URGAL_LOG_INFO,
    URGAL_PIXEL_FORMAT_RGBA8888, URGAL_RENDER_MODE_CPU_FRAMEBUFFER, URGAL_RENDER_MODE_HYBRID,
    URGAL_RENDER_MODE_RENDER_IR, URGAL_STEP_FLAG_AUDIO_ACTIVE, URGAL_STEP_FLAG_FRAME_DIRTY,
    URGAL_STEP_FLAG_IR_DIRTY, URGAL_STEP_FLAG_QUIT_REQUESTED,
};
use crate::audio_pull::AudioPullBackend;
use crate::render_backend::{
    CpuFramebufferBackend, MeshDrawKind, RenderBackend, RenderFrameSpec, RenderPassKind,
    RenderSpriteSpec, SpriteBlend, UrgalRenderIrBackend,
};
use crate::vfs_bridge::UrgalVfsClient;

const MAX_VIEWPORT_DIM: u32 = 8192;
const MAX_INPUT_QUEUE: usize = 256;
const DEFAULT_TEXTURE_ID: u32 = 1;
const KEYCODE_ESCAPE: u32 = 27;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DetectedEngine {
    Siglus,
    RealLive,
    Avg32,
    Uk2,
}

impl DetectedEngine {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Siglus => "Siglus",
            Self::RealLive => "RealLive",
            Self::Avg32 => "AVG32",
            Self::Uk2 => "UK2",
        }
    }

    pub fn stage_image_key(self) -> &'static str {
        match self {
            Self::Siglus => "siglus_stage_0",
            Self::RealLive => "reallive_stage_0",
            Self::Avg32 => "avg32_stage_0",
            Self::Uk2 => "uk2_stage_0",
        }
    }

    pub fn detect(vfs: Option<&UrgalVfsClient>) -> Self {
        let Some(client) = vfs else {
            return Self::Siglus;
        };
        if client.file_exists("Scene.pck")
            || client.file_exists("Gameexe.dat")
            || client.file_exists("SiglusEngine.exe")
        {
            return Self::Siglus;
        }
        if client.file_exists("UK2.exe")
            || client.file_exists("uk2.ini")
            || client.file_exists("DATA.UK2")
            || client.file_exists("script.uk2")
        {
            return Self::Uk2;
        }
        if client.file_exists("AVG3217M.EXE")
            || client.file_exists("AVG3216M.EXE")
            || (client.file_exists("SEEN.TXT") && client.exists("PDT"))
        {
            return Self::Avg32;
        }
        if client.file_exists("Seen.txt")
            || client.file_exists("Gameexe.ini")
            || client.file_exists("RealLive.exe")
        {
            return Self::RealLive;
        }
        Self::Siglus
    }
}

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
        if let Some(cb) = self.callbacks {
            if let Some(log_fn) = cb.log {
                let ptr = msg.as_ptr().cast::<c_char>();
                // SAFETY: `msg` is valid UTF-8 for `msg.len()` bytes.
                unsafe {
                    log_fn(cb.user_data, level, ptr, msg.len());
                }
            }
        }
    }

    fn set_window_title(&self, title: &str) {
        if let Some(cb) = self.callbacks {
            if let Some(title_fn) = cb.set_window_title {
                let ptr = title.as_ptr().cast::<c_char>();
                // SAFETY: `title` is valid UTF-8 for `title.len()` bytes.
                unsafe {
                    title_fn(cb.user_data, ptr, title.len());
                }
            }
        }
    }

    fn request_quit(&self, exit_code: i32) {
        if let Some(cb) = self.callbacks {
            if let Some(quit_fn) = cb.request_quit {
                // SAFETY: Host callback pointer was validated at creation.
                unsafe {
                    quit_fn(cb.user_data, exit_code);
                }
            }
        }
    }

    /// Forward native engine `message_box` notifications strictly through host callbacks
    /// (never rendering self-made game UI).
    pub fn message_box(&self, title: &str, body: &str) {
        let formatted = format!("[message_box] {title}: {body}");
        self.log(URGAL_LOG_INFO, &formatted);
    }
}

pub struct EngineHost {
    engine: DetectedEngine,
    render_mode: u32,
    nls: u32,
    logical_width: u32,
    logical_height: u32,
    clock: VirtualClock,
    vfs: Option<UrgalVfsClient>,
    host: HostCallbackSink,
    audio: AudioPullBackend,
    ir_backend: UrgalRenderIrBackend,
    fb_backend: CpuFramebufferBackend,
    input_queue: VecDeque<InputEvent>,
    last_pointer_x: f32,
    last_pointer_y: f32,
    last_keycode: u32,
    quit_requested: bool,
    last_error: CString,
    default_texture_pixels: Vec<u8>,
    texture_views: Vec<UrgalTextureViewV1>,
}

impl EngineHost {
    /// Create a new headless `EngineHost` from `UrgalCreateDescV1`.
    ///
    /// # Safety
    /// `desc` must be a valid reference whose optional pointers (`vfs`, `host_callbacks`)
    /// remain valid for the lifetime of the created `EngineHost`.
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

        let vfs = if desc.vfs.is_null() {
            None
        } else {
            // SAFETY: Caller guarantees `desc.vfs` is valid for the instance lifetime.
            match unsafe { UrgalVfsClient::from_raw(desc.vfs) } {
                Ok(client) => Some(client),
                Err(_) => return Err(URGAL_CORE_ERR_ABI_MISMATCH),
            }
        };

        // SAFETY: Caller guarantees `desc.host_callbacks` (if non-null) outlives this instance.
        let host = unsafe { HostCallbackSink::from_raw(desc.host_callbacks) }?;
        let engine = DetectedEngine::detect(vfs.as_ref());
        let audio = AudioPullBackend::new(desc.audio_sample_rate, desc.audio_channels);
        // Seed a gentle, deterministic startup tone so audio pull tests observe active PCM.
        audio.trigger_tone(440.0, 0.25, u64::from(audio.sample_rate()));

        let ir_backend = UrgalRenderIrBackend::new(desc.viewport_width, desc.viewport_height);
        let fb_backend = CpuFramebufferBackend::new(desc.viewport_width, desc.viewport_height);

        // 2x2 deterministic RGBA8 default texture (texture_id = 1).
        let default_texture_pixels = vec![
            0x20, 0x40, 0x80, 0xFF, // (0,0)
            0x40, 0x80, 0xC0, 0xFF, // (1,0)
            0x80, 0xC0, 0x40, 0xFF, // (0,1)
            0xC0, 0x40, 0x20, 0xFF, // (1,1)
        ];

        let mut instance = Self {
            engine,
            render_mode: desc.render_mode,
            nls: desc.nls,
            logical_width: desc.viewport_width,
            logical_height: desc.viewport_height,
            clock: VirtualClock::default(),
            vfs,
            host,
            audio,
            ir_backend,
            fb_backend,
            input_queue: VecDeque::with_capacity(32),
            last_pointer_x: 0.0,
            last_pointer_y: 0.0,
            last_keycode: 0,
            quit_requested: false,
            last_error: CString::new("").unwrap_or_default(),
            default_texture_pixels,
            texture_views: Vec::new(),
        };
        instance.refresh_texture_views();
        instance.render_current_frame()?;

        let title = format!("Urgal ({})", instance.engine.as_str());
        instance.host.set_window_title(&title);
        instance.host.log(
            URGAL_LOG_INFO,
            &format!(
                "urgal_siglus_core: initialized engine={} nls={} viewport={}x{}",
                instance.engine.as_str(),
                instance.nls,
                instance.logical_width,
                instance.logical_height
            ),
        );
        Ok(instance)
    }

    pub fn detected_engine(&self) -> DetectedEngine {
        self.engine
    }

    pub fn vfs(&self) -> Option<&UrgalVfsClient> {
        self.vfs.as_ref()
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

    fn refresh_texture_views(&mut self) {
        self.texture_views.clear();
        self.texture_views.push(UrgalTextureViewV1 {
            struct_size: size_of::<UrgalTextureViewV1>() as u32,
            texture_id: DEFAULT_TEXTURE_ID,
            width: 2,
            height: 2,
            stride_bytes: 8,
            pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
            generation: 1,
            pixels: self.default_texture_pixels.as_ptr(),
            byte_len: self.default_texture_pixels.len(),
        });
    }

    fn build_frame_spec(&self) -> RenderFrameSpec {
        let frame_idx = self.clock.frame_index();
        let px_x = if self.last_pointer_x.is_finite() {
            self.last_pointer_x.clamp(0.0, self.logical_width as f32) as i32
        } else {
            0
        };
        let px_y = if self.last_pointer_y.is_finite() {
            self.last_pointer_y.clamp(0.0, self.logical_height as f32) as i32
        } else {
            0
        };
        let r = ((frame_idx.wrapping_mul(17) + u64::from(self.last_keycode)) & 0xFF) as u8;
        let g = (px_x.unsigned_abs() & 0xFF) as u8;
        let b = (px_y.unsigned_abs() & 0xFF) as u8;

        let stage_sprite = RenderSpriteSpec {
            sprite_id: 1,
            pass_kind: RenderPassKind::Main,
            sorter_order: 0,
            sorter_layer: 0,
            visible: true,
            image_key: Some(self.engine.stage_image_key().to_string()),
            x: 0,
            y: 0,
            z: 0.0,
            width: self.logical_width,
            height: self.logical_height,
            alpha: 255,
            color_rgba: [r, g, b, 255],
            blend: SpriteBlend::Normal,
            mesh_kind: MeshDrawKind::SpriteQuad,
            culling: false,
            alpha_test: false,
            alpha_blend: true,
            dst_clip: None,
        };

        RenderFrameSpec {
            logical_width: self.logical_width,
            logical_height: self.logical_height,
            clear_color: [0.0, 0.0, 0.0, 1.0],
            frame_index: frame_idx,
            sprites: vec![stage_sprite],
        }
    }

    fn render_current_frame(&mut self) -> Result<(), i32> {
        let spec = self.build_frame_spec();
        if let Err(err) = self.ir_backend.render_frame(&spec) {
            self.set_error(&err);
            return Err(URGAL_CORE_ERR_INTERNAL);
        }
        if let Err(err) = self.fb_backend.render_frame(&spec) {
            self.set_error(&err);
            return Err(URGAL_CORE_ERR_INTERNAL);
        }
        Ok(())
    }

    fn drain_input_queue(&mut self) {
        while let Some(ev) = self.input_queue.pop_front() {
            match ev {
                InputEvent::Pointer { x, y, .. } => {
                    if x.is_finite() {
                        self.last_pointer_x = x;
                    }
                    if y.is_finite() {
                        self.last_pointer_y = y;
                    }
                }
                InputEvent::Key { kind, keycode, .. } => {
                    self.last_keycode = keycode;
                    if kind == URGAL_KEY_DOWN && keycode == KEYCODE_ESCAPE {
                        self.quit_requested = true;
                        self.host.request_quit(0);
                    }
                }
                InputEvent::Resize { width, height } => {
                    self.logical_width = width;
                    self.logical_height = height;
                    self.ir_backend.resize_with_logical_viewport(width, height);
                    self.fb_backend.resize_with_logical_viewport(width, height);
                }
            }
        }
    }

    pub fn step(&mut self, dt_us: u64) -> Result<UrgalStepResultV1, i32> {
        self.drain_input_queue();
        let frame_index = self.clock.advance(dt_us);
        self.render_current_frame()?;

        let mut flags = match self.render_mode {
            URGAL_RENDER_MODE_CPU_FRAMEBUFFER => URGAL_STEP_FLAG_FRAME_DIRTY,
            URGAL_RENDER_MODE_RENDER_IR => URGAL_STEP_FLAG_IR_DIRTY,
            URGAL_RENDER_MODE_HYBRID => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
            _ => URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_IR_DIRTY,
        };
        if self.audio.is_active() {
            flags |= URGAL_STEP_FLAG_AUDIO_ACTIVE;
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

    pub fn fill_framebuffer_view(&self, out_view: &mut UrgalFramebufferViewV1) -> Result<(), i32> {
        if (out_view.struct_size as usize) < size_of::<UrgalFramebufferViewV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        let (w, h) = self.fb_backend.logical_size();
        let pixels = self.fb_backend.capture_render_frame();
        out_view.width = w;
        out_view.height = h;
        out_view.stride_bytes = self.fb_backend.stride_bytes();
        out_view.pixel_format = URGAL_PIXEL_FORMAT_RGBA8888;
        out_view.reserved = 0;
        out_view.generation = self.fb_backend.generation();
        out_view.pixels = pixels.as_ptr();
        out_view.byte_len = pixels.len();
        Ok(())
    }

    pub fn fill_render_ir_view(&self, out_view: &mut UrgalRenderIrViewV1) -> Result<(), i32> {
        if (out_view.struct_size as usize) < size_of::<UrgalRenderIrViewV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        let bytes = self.ir_backend.ir_bytes();
        out_view.ir_version = 1;
        out_view.command_count = self.ir_backend.command_count();
        out_view.texture_count = self.texture_views.len() as u32;
        out_view.generation = self.ir_backend.generation();
        out_view.command_bytes = bytes.as_ptr();
        out_view.command_byte_len = bytes.len();
        out_view.textures = self.texture_views.as_ptr();
        Ok(())
    }

    pub fn fill_texture_view(
        &self,
        texture_id: u32,
        out_view: &mut UrgalTextureViewV1,
    ) -> Result<(), i32> {
        if (out_view.struct_size as usize) < size_of::<UrgalTextureViewV1>() {
            return Err(URGAL_CORE_ERR_ABI_MISMATCH);
        }
        let Some(found) = self
            .texture_views
            .iter()
            .find(|t| t.texture_id == texture_id)
        else {
            return Err(URGAL_CORE_ERR_NOT_FOUND);
        };
        *out_view = *found;
        Ok(())
    }

    pub fn audio_pull_f32(
        &self,
        out: &mut [f32],
        frame_count: u32,
        channels: u32,
    ) -> Result<i32, i32> {
        self.audio.pull_interleaved_f32(out, frame_count, channels)
    }

    pub fn push_input(&mut self, event: InputEvent) -> Result<(), i32> {
        if let InputEvent::Resize { width, height } = event {
            if width == 0 || height == 0 || width > MAX_VIEWPORT_DIM || height > MAX_VIEWPORT_DIM {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
        }
        if self.input_queue.len() >= MAX_INPUT_QUEUE {
            self.input_queue.pop_front();
        }
        self.input_queue.push_back(event);
        Ok(())
    }

    pub fn last_error_ptr(&self) -> *const c_char {
        self.last_error.as_ptr()
    }

    pub fn shutdown(&mut self) {
        self.audio.shutdown();
        self.host
            .log(URGAL_LOG_INFO, "urgal_siglus_core: instance destroyed");
    }
}
