// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Pure software PCM f32 pull-mode mixer backend.
//!
//! Zero `cpal` and zero process-global `OnceLock` state: each core instance owns
//! an independent `Arc<Mutex<Option<PullMixerState>>>` so multiple instances
//! can mix deterministically in isolation.

use std::f32::consts::TAU;
use std::sync::{Arc, Mutex};

use crate::abi::URGAL_CORE_ERR_INVALID_ARG;

const DEFAULT_SAMPLE_RATE: u32 = 48_000;
const DEFAULT_CHANNELS: u32 = 2;
const MAX_CHANNELS: u32 = 8;

#[derive(Debug, Clone)]
enum VoiceSource {
    SineTone {
        freq_hz: f32,
        remaining_frames: u64,
    },
    PcmBuffer {
        samples: Vec<f32>,
        channels: u32,
        cursor_frame: usize,
    },
}

#[derive(Debug, Clone)]
struct PullVoice {
    source: VoiceSource,
    gain: f32,
}

#[derive(Debug)]
pub struct PullMixerState {
    sample_rate: u32,
    channels: u32,
    sample_clock: u64,
    master_gain: f32,
    voices: Vec<PullVoice>,
}

impl PullMixerState {
    fn new(sample_rate: u32, channels: u32) -> Self {
        let sr = if sample_rate == 0 {
            DEFAULT_SAMPLE_RATE
        } else {
            sample_rate
        };
        let ch = if channels == 0 {
            DEFAULT_CHANNELS
        } else {
            channels.min(MAX_CHANNELS)
        };
        Self {
            sample_rate: sr,
            channels: ch,
            sample_clock: 0,
            master_gain: 1.0,
            voices: Vec::new(),
        }
    }

    fn mix_into(&mut self, out: &mut [f32], frame_count: u32, out_channels: u32) {
        let frames = frame_count as usize;
        let ch_count = out_channels as usize;
        let total_samples = frames * ch_count;
        out[..total_samples].fill(0.0);

        let sr = self.sample_rate as f32;
        for frame_idx in 0..frames {
            let tick = self.sample_clock;
            let base = frame_idx * ch_count;

            for voice in &mut self.voices {
                match &mut voice.source {
                    VoiceSource::SineTone {
                        freq_hz,
                        remaining_frames,
                    } => {
                        if *remaining_frames == 0 {
                            continue;
                        }
                        let phase = (tick as f32 / sr) * (*freq_hz) * TAU;
                        let val = phase.sin() * voice.gain * self.master_gain;
                        for sample in &mut out[base..base + ch_count] {
                            *sample += val;
                        }
                        *remaining_frames -= 1;
                    }
                    VoiceSource::PcmBuffer {
                        samples,
                        channels,
                        cursor_frame,
                    } => {
                        let src_ch = (*channels).max(1) as usize;
                        let total_src_frames = samples.len() / src_ch;
                        if *cursor_frame >= total_src_frames {
                            continue;
                        }
                        let src_base = (*cursor_frame) * src_ch;
                        for c in 0..ch_count {
                            let src_idx = src_base + c.min(src_ch - 1);
                            out[base + c] += samples[src_idx] * voice.gain * self.master_gain;
                        }
                        *cursor_frame += 1;
                    }
                }
            }

            for sample in &mut out[base..base + ch_count] {
                *sample = if sample.is_finite() {
                    sample.clamp(-1.0, 1.0)
                } else {
                    0.0
                };
            }

            self.sample_clock = self.sample_clock.saturating_add(1);
        }

        self.voices.retain(|voice| match &voice.source {
            VoiceSource::SineTone {
                remaining_frames, ..
            } => *remaining_frames > 0,
            VoiceSource::PcmBuffer {
                samples,
                channels,
                cursor_frame,
            } => {
                let src_ch = (*channels).max(1) as usize;
                *cursor_frame < (samples.len() / src_ch)
            }
        });
    }
}

#[derive(Clone)]
pub struct AudioPullBackend {
    state: Arc<Mutex<Option<PullMixerState>>>,
}

impl AudioPullBackend {
    pub fn new(sample_rate: u32, channels: u32) -> Self {
        Self {
            state: Arc::new(Mutex::new(Some(PullMixerState::new(sample_rate, channels)))),
        }
    }

    pub fn sample_rate(&self) -> u32 {
        match self.state.lock() {
            Ok(guard) => match guard.as_ref() {
                Some(s) => s.sample_rate,
                None => DEFAULT_SAMPLE_RATE,
            },
            Err(_) => DEFAULT_SAMPLE_RATE,
        }
    }

    pub fn channels(&self) -> u32 {
        match self.state.lock() {
            Ok(guard) => match guard.as_ref() {
                Some(s) => s.channels,
                None => DEFAULT_CHANNELS,
            },
            Err(_) => DEFAULT_CHANNELS,
        }
    }

    pub fn sample_clock(&self) -> u64 {
        match self.state.lock() {
            Ok(guard) => match guard.as_ref() {
                Some(s) => s.sample_clock,
                None => 0,
            },
            Err(_) => 0,
        }
    }

    pub fn is_active(&self) -> bool {
        match self.state.lock() {
            Ok(guard) => match guard.as_ref() {
                Some(s) => !s.voices.is_empty(),
                None => false,
            },
            Err(_) => false,
        }
    }

    pub fn trigger_tone(&self, freq_hz: f32, gain: f32, duration_frames: u64) {
        if !freq_hz.is_finite() || freq_hz <= 0.0 || !gain.is_finite() || duration_frames == 0 {
            return;
        }
        if let Ok(mut guard) = self.state.lock() {
            if let Some(mixer) = guard.as_mut() {
                mixer.voices.push(PullVoice {
                    source: VoiceSource::SineTone {
                        freq_hz,
                        remaining_frames: duration_frames,
                    },
                    gain: gain.clamp(0.0, 1.0),
                });
            }
        }
    }

    pub fn push_pcm_voice(&self, samples: Vec<f32>, channels: u32, gain: f32) {
        if samples.is_empty() || channels == 0 || !gain.is_finite() {
            return;
        }
        if let Ok(mut guard) = self.state.lock() {
            if let Some(mixer) = guard.as_mut() {
                mixer.voices.push(PullVoice {
                    source: VoiceSource::PcmBuffer {
                        samples,
                        channels: channels.min(MAX_CHANNELS),
                        cursor_frame: 0,
                    },
                    gain: gain.clamp(0.0, 1.0),
                });
            }
        }
    }

    pub fn shutdown(&self) {
        if let Ok(mut guard) = self.state.lock() {
            *guard = None;
        }
    }

    /// Pull interleaved IEEE-754 float32 PCM frames into `out`.
    ///
    /// Enforces `frame_count <= i32::MAX` and `channels > 0`.
    pub fn pull_interleaved_f32(
        &self,
        out: &mut [f32],
        frame_count: u32,
        channels: u32,
    ) -> Result<i32, i32> {
        if channels == 0 || channels > MAX_CHANNELS {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let clamped_frames = i32::try_from(frame_count).map_err(|_| URGAL_CORE_ERR_INVALID_ARG)?;
        if clamped_frames == 0 {
            return Ok(0);
        }
        let needed = (frame_count as usize)
            .checked_mul(channels as usize)
            .ok_or(URGAL_CORE_ERR_INVALID_ARG)?;
        if out.len() < needed {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }

        let mut guard = self.state.lock().map_err(|_| URGAL_CORE_ERR_INVALID_ARG)?;
        match guard.as_mut() {
            Some(mixer) => mixer.mix_into(&mut out[..needed], frame_count, channels),
            None => out[..needed].fill(0.0),
        }
        Ok(clamped_frames)
    }
}
