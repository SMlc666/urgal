// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Pure software PCM f32 pull-mode mixer backend with BGM / SE / Voice tracks
//! and RIFF WAVE (PCM16 / IEEE float32) decoding.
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

/// Logical audio bus / track category matching SiglusEngine BGM / SE / KOE(Voice).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AudioChannelKind {
    Bgm,
    Se,
    Voice,
}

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
        looping: bool,
    },
}

#[derive(Debug, Clone)]
struct PullVoice {
    kind: AudioChannelKind,
    source: VoiceSource,
    gain: f32,
    paused: bool,
}

#[derive(Debug)]
pub struct PullMixerState {
    sample_rate: u32,
    channels: u32,
    sample_clock: u64,
    master_gain: f32,
    bgm_gain: f32,
    se_gain: f32,
    voice_gain: f32,
    voices: Vec<PullVoice>,
}

/// Decoded interleaved IEEE-754 float32 PCM audio buffer.
#[derive(Debug, Clone)]
pub struct DecodedWav {
    pub sample_rate: u32,
    pub channels: u32,
    pub samples: Vec<f32>,
}

/// Decode a RIFF WAVE byte stream (format 1 = PCM16LE, format 3 = IEEE f32LE)
/// into interleaved `f32` samples in `[-1.0, 1.0]`.
pub fn decode_wav_pcm_f32(bytes: &[u8]) -> Result<DecodedWav, String> {
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err("not a RIFF WAVE stream".to_string());
    }
    let mut pos = 12usize;
    let mut audio_format: u16 = 0;
    let mut channels: u16 = 0;
    let mut sample_rate: u32 = 0;
    let mut bits_per_sample: u16 = 0;
    let mut data_slice: Option<&[u8]> = None;

    while pos + 8 <= bytes.len() {
        let chunk_id = &bytes[pos..pos + 4];
        let chunk_size = u32::from_le_bytes([
            bytes[pos + 4],
            bytes[pos + 5],
            bytes[pos + 6],
            bytes[pos + 7],
        ]) as usize;
        pos += 8;
        if pos + chunk_size > bytes.len() {
            return Err("truncated WAV chunk".to_string());
        }
        let payload = &bytes[pos..pos + chunk_size];
        if chunk_id == b"fmt " {
            if payload.len() < 16 {
                return Err("truncated WAV fmt chunk".to_string());
            }
            audio_format = u16::from_le_bytes([payload[0], payload[1]]);
            channels = u16::from_le_bytes([payload[2], payload[3]]);
            sample_rate = u32::from_le_bytes([payload[4], payload[5], payload[6], payload[7]]);
            bits_per_sample = u16::from_le_bytes([payload[14], payload[15]]);
        } else if chunk_id == b"data" {
            data_slice = Some(payload);
        }
        pos += chunk_size + (chunk_size & 1);
    }

    let data = data_slice.ok_or_else(|| "WAV missing data chunk".to_string())?;
    if channels == 0 || (channels as u32) > MAX_CHANNELS || sample_rate == 0 {
        return Err("invalid WAV channel count or sample rate".to_string());
    }

    let mut samples = Vec::new();
    match (audio_format, bits_per_sample) {
        (1, 16) => {
            let count = data.len() / 2;
            samples.reserve(count);
            for chunk in data.chunks_exact(2) {
                let s = i16::from_le_bytes([chunk[0], chunk[1]]);
                samples.push((f32::from(s) / 32768.0).clamp(-1.0, 1.0));
            }
        }
        (3, 32) => {
            let count = data.len() / 4;
            samples.reserve(count);
            for chunk in data.chunks_exact(4) {
                let s = f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]);
                samples.push(if s.is_finite() {
                    s.clamp(-1.0, 1.0)
                } else {
                    0.0
                });
            }
        }
        _ => {
            return Err(format!(
                "unsupported WAV format={audio_format} bits={bits_per_sample}"
            ));
        }
    }

    Ok(DecodedWav {
        sample_rate,
        channels: u32::from(channels),
        samples,
    })
}

/// Linearly resample interleaved f32 PCM from `src_rate` to `dst_rate`.
fn resample_linear(samples: &[f32], channels: u32, src_rate: u32, dst_rate: u32) -> Vec<f32> {
    if src_rate == dst_rate || src_rate == 0 || dst_rate == 0 || channels == 0 {
        return samples.to_vec();
    }
    let ch = channels as usize;
    let src_frames = samples.len() / ch;
    if src_frames <= 1 {
        return samples.to_vec();
    }
    let dst_frames =
        ((src_frames as u64) * u64::from(dst_rate) / u64::from(src_rate)).max(1) as usize;
    let mut out = Vec::with_capacity(dst_frames * ch);
    let ratio = (src_rate as f64) / (dst_rate as f64);
    for df in 0..dst_frames {
        let src_pos = (df as f64) * ratio;
        let idx0 = (src_pos.floor() as usize).min(src_frames - 1);
        let idx1 = (idx0 + 1).min(src_frames - 1);
        let frac = (src_pos - idx0 as f64) as f32;
        for c in 0..ch {
            let s0 = samples[idx0 * ch + c];
            let s1 = samples[idx1 * ch + c];
            out.push(s0 + (s1 - s0) * frac);
        }
    }
    out
}

/// Encode a deterministic stereo 16-bit PCM RIFF WAVE sine wave (copyright-free
/// synthetic fixture helper).
pub fn encode_sine_wav_pcm16(
    sample_rate: u32,
    channels: u16,
    freq_hz: f32,
    amplitude: f32,
    duration_frames: usize,
) -> Vec<u8> {
    let ch = channels.max(1) as usize;
    let data_bytes = duration_frames * ch * 2;
    let riff_size = 36 + data_bytes;
    let mut out = Vec::with_capacity(44 + data_bytes);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(riff_size as u32).to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&(ch as u16).to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    let byte_rate = sample_rate * (ch as u32) * 2;
    out.extend_from_slice(&byte_rate.to_le_bytes());
    let block_align = (ch as u16) * 2;
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(data_bytes as u32).to_le_bytes());

    let amp = amplitude.clamp(0.0, 0.95);
    let sr = sample_rate.max(1) as f32;
    for f in 0..duration_frames {
        let phase = (f as f32 / sr) * freq_hz * TAU;
        let val = (phase.sin() * amp * 32767.0)
            .round()
            .clamp(-32768.0, 32767.0) as i16;
        for _ in 0..ch {
            out.extend_from_slice(&val.to_le_bytes());
        }
    }
    out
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
            bgm_gain: 1.0,
            se_gain: 1.0,
            voice_gain: 1.0,
            voices: Vec::new(),
        }
    }

    fn channel_gain(&self, kind: AudioChannelKind) -> f32 {
        match kind {
            AudioChannelKind::Bgm => self.bgm_gain,
            AudioChannelKind::Se => self.se_gain,
            AudioChannelKind::Voice => self.voice_gain,
        }
    }

    fn mix_into(&mut self, out: &mut [f32], frame_count: u32, out_channels: u32) {
        let frames = frame_count as usize;
        let ch_count = out_channels as usize;
        let total_samples = frames * ch_count;
        out[..total_samples].fill(0.0);

        let sr = self.sample_rate as f32;
        let master = self.master_gain;
        let bgm_g = self.bgm_gain;
        let se_g = self.se_gain;
        let voice_g = self.voice_gain;

        for frame_idx in 0..frames {
            let tick = self.sample_clock;
            let base = frame_idx * ch_count;

            for voice in &mut self.voices {
                if voice.paused {
                    continue;
                }
                let bus_gain = match voice.kind {
                    AudioChannelKind::Bgm => bgm_g,
                    AudioChannelKind::Se => se_g,
                    AudioChannelKind::Voice => voice_g,
                };
                let effective_gain = voice.gain * bus_gain * master;
                match &mut voice.source {
                    VoiceSource::SineTone {
                        freq_hz,
                        remaining_frames,
                    } => {
                        if *remaining_frames == 0 {
                            continue;
                        }
                        let phase = (tick as f32 / sr) * (*freq_hz) * TAU;
                        let val = phase.sin() * effective_gain;
                        for sample in &mut out[base..base + ch_count] {
                            *sample += val;
                        }
                        *remaining_frames -= 1;
                    }
                    VoiceSource::PcmBuffer {
                        samples,
                        channels,
                        cursor_frame,
                        looping,
                    } => {
                        let src_ch = (*channels).max(1) as usize;
                        let total_src_frames = samples.len() / src_ch;
                        if total_src_frames == 0 {
                            continue;
                        }
                        if *cursor_frame >= total_src_frames {
                            if *looping {
                                *cursor_frame %= total_src_frames;
                            } else {
                                continue;
                            }
                        }
                        let src_base = (*cursor_frame) * src_ch;
                        for c in 0..ch_count {
                            let src_idx = src_base + c.min(src_ch - 1);
                            out[base + c] += samples[src_idx] * effective_gain;
                        }
                        *cursor_frame += 1;
                        if *looping && *cursor_frame >= total_src_frames {
                            *cursor_frame = 0;
                        }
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
                looping,
            } => {
                let src_ch = (*channels).max(1) as usize;
                let total = samples.len() / src_ch;
                total > 0 && (*looping || *cursor_frame < total)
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

    pub fn active_voice_count(&self, kind: AudioChannelKind) -> usize {
        match self.state.lock() {
            Ok(guard) => match guard.as_ref() {
                Some(s) => s.voices.iter().filter(|v| v.kind == kind).count(),
                None => 0,
            },
            Err(_) => 0,
        }
    }

    pub fn set_channel_gain(&self, kind: AudioChannelKind, gain: f32) {
        if !gain.is_finite() {
            return;
        }
        let g = gain.clamp(0.0, 2.0);
        if let Ok(mut guard) = self.state.lock()
            && let Some(mixer) = guard.as_mut()
        {
            match kind {
                AudioChannelKind::Bgm => mixer.bgm_gain = g,
                AudioChannelKind::Se => mixer.se_gain = g,
                AudioChannelKind::Voice => mixer.voice_gain = g,
            }
        }
    }

    pub fn channel_gain(&self, kind: AudioChannelKind) -> f32 {
        match self.state.lock() {
            Ok(guard) => guard.as_ref().map_or(1.0, |m| m.channel_gain(kind)),
            Err(_) => 1.0,
        }
    }

    pub fn stop_channel(&self, kind: AudioChannelKind) {
        if let Ok(mut guard) = self.state.lock()
            && let Some(mixer) = guard.as_mut()
        {
            mixer.voices.retain(|v| v.kind != kind);
        }
    }

    pub fn set_channel_paused(&self, kind: AudioChannelKind, paused: bool) {
        if let Ok(mut guard) = self.state.lock()
            && let Some(mixer) = guard.as_mut()
        {
            for v in &mut mixer.voices {
                if v.kind == kind {
                    v.paused = paused;
                }
            }
        }
    }

    pub fn trigger_tone(&self, freq_hz: f32, gain: f32, duration_frames: u64) {
        if !freq_hz.is_finite() || freq_hz <= 0.0 || !gain.is_finite() || duration_frames == 0 {
            return;
        }
        if let Ok(mut guard) = self.state.lock()
            && let Some(mixer) = guard.as_mut()
        {
            mixer.voices.push(PullVoice {
                kind: AudioChannelKind::Se,
                source: VoiceSource::SineTone {
                    freq_hz,
                    remaining_frames: duration_frames,
                },
                gain: gain.clamp(0.0, 1.0),
                paused: false,
            });
        }
    }

    pub fn push_pcm_voice(&self, samples: Vec<f32>, channels: u32, gain: f32) {
        self.push_channel_pcm(AudioChannelKind::Se, samples, channels, gain, false);
    }

    pub fn push_channel_pcm(
        &self,
        kind: AudioChannelKind,
        samples: Vec<f32>,
        channels: u32,
        gain: f32,
        looping: bool,
    ) {
        if samples.is_empty() || channels == 0 || !gain.is_finite() {
            return;
        }
        if let Ok(mut guard) = self.state.lock()
            && let Some(mixer) = guard.as_mut()
        {
            if kind == AudioChannelKind::Bgm {
                mixer.voices.retain(|v| v.kind != AudioChannelKind::Bgm);
            }
            mixer.voices.push(PullVoice {
                kind,
                source: VoiceSource::PcmBuffer {
                    samples,
                    channels: channels.min(MAX_CHANNELS),
                    cursor_frame: 0,
                    looping,
                },
                gain: gain.clamp(0.0, 1.0),
                paused: false,
            });
        }
    }

    /// Decode a RIFF WAVE buffer, resample if needed to the mixer's sample rate,
    /// and schedule it onto the requested Siglus channel (`Bgm`, `Se`, or `Voice`).
    pub fn play_wav_bytes(
        &self,
        kind: AudioChannelKind,
        wav_bytes: &[u8],
        gain: f32,
        looping: bool,
    ) -> Result<(), String> {
        let decoded = decode_wav_pcm_f32(wav_bytes)?;
        let target_sr = self.sample_rate();
        let resampled = resample_linear(
            &decoded.samples,
            decoded.channels,
            decoded.sample_rate,
            target_sr,
        );
        self.push_channel_pcm(kind, resampled, decoded.channels, gain, looping);
        Ok(())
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wav_decode_and_multitrack_bgm_se_voice_mix() {
        let bgm_wav = encode_sine_wav_pcm16(48_000, 2, 440.0, 0.35, 1024);
        let se_wav = encode_sine_wav_pcm16(48_000, 2, 880.0, 0.25, 256);
        let voice_wav = encode_sine_wav_pcm16(24_000, 1, 660.0, 0.25, 128);

        let backend = AudioPullBackend::new(48_000, 2);
        backend
            .play_wav_bytes(AudioChannelKind::Bgm, &bgm_wav, 0.8, true)
            .expect("decode BGM wav");
        backend
            .play_wav_bytes(AudioChannelKind::Se, &se_wav, 0.9, false)
            .expect("decode SE wav");
        backend
            .play_wav_bytes(AudioChannelKind::Voice, &voice_wav, 0.9, false)
            .expect("decode Voice wav (with 24kHz->48kHz resample)");

        assert_eq!(backend.active_voice_count(AudioChannelKind::Bgm), 1);
        assert_eq!(backend.active_voice_count(AudioChannelKind::Se), 1);
        assert_eq!(backend.active_voice_count(AudioChannelKind::Voice), 1);

        let mut buf = vec![0.0f32; 512 * 2];
        let written = backend.pull_interleaved_f32(&mut buf, 512, 2).unwrap();
        assert_eq!(written, 512);
        assert_eq!(backend.sample_clock(), 512);
        let peak = buf.iter().copied().map(f32::abs).fold(0.0f32, f32::max);
        assert!(peak > 0.2, "expected non-zero mixed PCM peak, got {peak}");
        assert!(buf.iter().all(|s| s.is_finite() && *s >= -1.0 && *s <= 1.0));

        // One-shot SE and Voice finished after 256 frames; looping BGM remains active.
        assert_eq!(backend.active_voice_count(AudioChannelKind::Bgm), 1);
        assert_eq!(backend.active_voice_count(AudioChannelKind::Se), 0);
        assert_eq!(backend.active_voice_count(AudioChannelKind::Voice), 0);

        // Pausing BGM yields exact silence while preserving the track.
        backend.set_channel_paused(AudioChannelKind::Bgm, true);
        backend.pull_interleaved_f32(&mut buf, 128, 2).unwrap();
        assert!(buf[..256].iter().all(|&s| s == 0.0));
        backend.set_channel_paused(AudioChannelKind::Bgm, false);
        backend.pull_interleaved_f32(&mut buf, 128, 2).unwrap();
        assert!(buf[..256].iter().any(|&s| s.abs() > 0.05));
    }
}
