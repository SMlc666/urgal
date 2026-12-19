// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Real upstream Kira 0.9 pull-mode audio backend for `urgal_siglus_core`.
//!
//! Drives `siglus_scene_vm::audio::AudioHub` configured with `PullAudioBackend`
//! (zero `cpal`, zero OS audio device, per-instance isolated `kira::Renderer`).
//! Decoding (WAV/OGG/FLAC/MP3) and track mixing/fading are handled natively by Kira.

use std::io::Cursor;
use std::sync::{Arc, Mutex};

use kira::sound::PlaybackState;
use kira::sound::static_sound::{StaticSoundData, StaticSoundHandle, StaticSoundSettings};
use kira::tween::Tween;
use siglus_scene_vm::audio::{AudioHub, TrackKind};

use crate::abi::{URGAL_CORE_ERR_INTERNAL, URGAL_CORE_ERR_INVALID_ARG};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AudioChannelKind {
    Bgm,
    Se,
    Voice,
}

impl AudioChannelKind {
    fn to_track(self) -> TrackKind {
        match self {
            Self::Bgm => TrackKind::Bgm,
            Self::Se => TrackKind::Se,
            Self::Voice => TrackKind::Koe,
        }
    }
}

struct ActiveHandle {
    kind: AudioChannelKind,
    handle: StaticSoundHandle,
}

struct KiraPullState {
    hub: AudioHub,
    handles: Vec<ActiveHandle>,
}

/// Encode a deterministic stereo 16-bit PCM RIFF WAVE sine wave (copyright-free
/// test fixture helper for Kira decode & pull verification).
pub fn encode_sine_wav_pcm16(
    sample_rate: u32,
    channels: u16,
    freq_hz: f32,
    amplitude: f32,
    frames: usize,
) -> Vec<u8> {
    let ch = channels.clamp(1, 2);
    let bits_per_sample: u16 = 16;
    let block_align = ch * (bits_per_sample / 8);
    let byte_rate = sample_rate * u32::from(block_align);
    let data_bytes = (frames * usize::from(block_align)) as u32;
    let riff_size = 36u32.saturating_add(data_bytes);

    let mut out = Vec::with_capacity(44 + data_bytes as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&riff_size.to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&ch.to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&bits_per_sample.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_bytes.to_le_bytes());

    let amp = amplitude.clamp(0.0, 1.0);
    for i in 0..frames {
        let phase = 2.0 * core::f32::consts::PI * freq_hz * (i as f32) / (sample_rate as f32);
        let sample = (phase.sin() * amp * 32767.0)
            .round()
            .clamp(-32768.0, 32767.0) as i16;
        for _ in 0..ch {
            out.extend_from_slice(&sample.to_le_bytes());
        }
    }
    out
}

/// Pull interleaved f32 PCM directly from an upstream `AudioHub` (`PullAudioBackend`).
pub fn pull_audio_hub_f32(
    hub: &AudioHub,
    out_interleaved: &mut [f32],
    frame_count: u32,
    channels: u32,
) -> Result<i32, i32> {
    if channels == 0 || channels > 8 {
        return Err(URGAL_CORE_ERR_INVALID_ARG);
    }
    if frame_count == 0 {
        return Ok(0);
    }
    let frames_usize = frame_count as usize;
    let total_samples = frames_usize
        .checked_mul(channels as usize)
        .ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
    if out_interleaved.len() < total_samples {
        return Err(URGAL_CORE_ERR_INVALID_ARG);
    }
    let frames_i32 = i32::try_from(frame_count).map_err(|_| URGAL_CORE_ERR_INVALID_ARG)?;
    let _rendered = hub.pull_pcm_f32(&mut out_interleaved[..total_samples], channels);
    Ok(frames_i32)
}

/// Per-instance Kira 0.9 pull-mode audio backend (zero `cpal`, zero global state).
pub struct AudioPullBackend {
    sample_rate: u32,
    channels: u32,
    state: Arc<Mutex<Option<KiraPullState>>>,
}

impl AudioPullBackend {
    pub fn new(sample_rate: u32, channels: u32) -> Self {
        let rate = sample_rate.max(8_000);
        let ch = channels.clamp(1, 2);
        Self {
            sample_rate: rate,
            channels: ch,
            state: Arc::new(Mutex::new(Some(KiraPullState {
                hub: AudioHub::new_with_sample_rate(rate),
                handles: Vec::new(),
            }))),
        }
    }

    pub fn is_active(&self) -> bool {
        if let Ok(guard) = self.state.lock()
            && let Some(st) = guard.as_ref()
        {
            return st
                .handles
                .iter()
                .any(|h| h.handle.state() != PlaybackState::Stopped);
        }
        false
    }

    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    pub fn channels(&self) -> u32 {
        self.channels
    }

    pub fn set_channel_volume(&self, kind: AudioChannelKind, gain: f32) {
        let raw = (gain.clamp(0.0, 1.0) * 255.0).round() as u8;
        if let Ok(mut guard) = self.state.lock()
            && let Some(st) = guard.as_mut()
        {
            st.hub.set_track_volume_raw(kind.to_track(), raw);
        }
    }

    pub fn stop_channel(&self, kind: AudioChannelKind) {
        if let Ok(mut guard) = self.state.lock()
            && let Some(st) = guard.as_mut()
        {
            st.handles.retain_mut(|item| {
                if item.kind == kind {
                    item.handle.stop(Tween::default());
                    false
                } else {
                    true
                }
            });
        }
    }

    pub fn stop_all(&self) {
        if let Ok(mut guard) = self.state.lock()
            && let Some(st) = guard.as_mut()
        {
            for item in &mut st.handles {
                item.handle.stop(Tween::default());
            }
            st.handles.clear();
        }
    }

    /// Decode an encoded audio stream (WAV / OGG / FLAC / MP3) natively via Kira
    /// and schedule it on the requested Siglus track.
    pub fn play_wav_bytes(
        &self,
        kind: AudioChannelKind,
        bytes: &[u8],
        gain: f32,
        looping: bool,
    ) -> Result<(), String> {
        let mut settings = StaticSoundSettings::new()
            .volume(kira::Volume::Amplitude(f64::from(gain.clamp(0.0, 2.0))));
        if looping {
            settings = settings.loop_region(0.0..);
        }
        let data = StaticSoundData::from_cursor(Cursor::new(bytes.to_vec()))
            .map_err(|e| format!("kira decode failed: {e}"))?
            .with_settings(settings);

        let mut guard = self
            .state
            .lock()
            .map_err(|_| "audio pull mutex poisoned".to_string())?;
        let Some(st) = guard.as_mut() else {
            return Err("audio backend already shut down".to_string());
        };
        if kind == AudioChannelKind::Bgm {
            st.handles.retain_mut(|item| {
                if item.kind == AudioChannelKind::Bgm {
                    item.handle.stop(Tween::default());
                    false
                } else {
                    true
                }
            });
        }
        let handle = st
            .hub
            .play_static(kind.to_track(), data)
            .map_err(|e| format!("kira play_static failed: {e:#}"))?;
        st.handles.push(ActiveHandle { kind, handle });
        Ok(())
    }

    /// Trigger a short deterministic sine tone decoded and mixed by Kira.
    pub fn trigger_tone(&self, freq_hz: f32, gain: f32, frames: usize) {
        let wav = encode_sine_wav_pcm16(self.sample_rate, 2, freq_hz, gain, frames.max(64));
        let _ = self.play_wav_bytes(AudioChannelKind::Se, &wav, 1.0, false);
    }

    pub fn pull_interleaved_f32(
        &self,
        out_interleaved: &mut [f32],
        frame_count: u32,
        channels: u32,
    ) -> Result<i32, i32> {
        let guard = self.state.lock().map_err(|_| URGAL_CORE_ERR_INTERNAL)?;
        let Some(st) = guard.as_ref() else {
            if channels == 0 || channels > 8 {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            let total = (frame_count as usize)
                .checked_mul(channels as usize)
                .ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
            if out_interleaved.len() < total {
                return Err(URGAL_CORE_ERR_INVALID_ARG);
            }
            out_interleaved[..total].fill(0.0);
            return i32::try_from(frame_count).map_err(|_| URGAL_CORE_ERR_INVALID_ARG);
        };
        pull_audio_hub_f32(&st.hub, out_interleaved, frame_count, channels)
    }

    pub fn shutdown(&self) {
        if let Ok(mut guard) = self.state.lock() {
            *guard = None;
        }
    }
}
