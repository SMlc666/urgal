//! Source audio command and state semantics only: no transport, assets or playback.
use super::super::image::ScriptImage;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AudioChannel {
    Voice,
    Bgm,
    Se,
    Environment,
    Rain,
}

pub type PositionPair = [i32; 2];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AudioCommand {
    VoicePlay {
        id: i64,
        pair: PositionPair,
    },
    Volume {
        channel: AudioChannel,
        percent: u8,
    },
    BgmPlay {
        id: i64,
        looped: bool,
        option: bool,
    },
    BgmStop {
        option: bool,
    },
    SeOnce {
        id: i64,
        pair: PositionPair,
    },
    SeStop,
    EnvironmentPlay {
        id: i64,
        option: bool,
        pair: PositionPair,
    },
    EnvironmentStop {
        option: bool,
    },
    RainPair(i64),
}

/// The actual host owns resource routing, gains and cancellation. Admission
/// happens before any VM operand consumption. A command receipt is not proof
/// of audio playback, a transport completion or decoded material.
pub trait AudioHost {
    fn accepts(&self, command: &AudioCommand) -> bool;
    fn command(&self, image: &ScriptImage<'_>, state: &AudioState, command: AudioCommand);
    /// Unlock is a separate profile event; ordinary audio play never implies
    /// it. Actual profile storage and persistence belong to the host.
    fn accepts_bgm_unlock(&self, _image: &ScriptImage<'_>, _track: u8) -> bool {
        false
    }
    fn bgm_unlocked(&self, _image: &ScriptImage<'_>, _track: u8) {
        unreachable!("unadmitted BGM profile event")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AudioState {
    pub pending_voice_id: i64,
    pub voice_volume_pct: u8,
    pub bgm_volume_pct: u8,
    pub se_volume_pct: u8,
    pub env_volume_pct: u8,
    pub rain_volume_pct: u8,
    pub rain_audio_id: i64,
    pub looping_bgm_id: i64,
    pub active_env_id: i64,
    pub active_env_pair: PositionPair,
    pub pending_voice_pair: PositionPair,
    pub pending_se_pair: PositionPair,
    pub pending_env_pair: PositionPair,
}

#[derive(Clone, Copy)]
pub(super) struct AudioPlan {
    pub(super) operands: usize,
    pub(super) command: Option<AudioCommand>,
    pair: Option<(AudioChannel, PositionPair)>,
}

impl AudioState {
    pub(super) fn new() -> Self {
        Self {
            pending_voice_id: -1,
            voice_volume_pct: 100,
            bgm_volume_pct: 100,
            se_volume_pct: 100,
            env_volume_pct: 100,
            rain_volume_pct: 100,
            rain_audio_id: -1,
            looping_bgm_id: -1,
            active_env_id: -1,
            active_env_pair: [0; 2],
            pending_voice_pair: [0; 2],
            pending_se_pair: [0; 2],
            pending_env_pair: [0; 2],
        }
    }

    pub(super) fn plan(&self, op: u16, stack: &[i64]) -> AudioPlan {
        let top = |n| stack.iter().rev().nth(n).copied().unwrap_or(0);
        let (operands, command, pair) = match op {
            0x4b => (
                1,
                Some(AudioCommand::VoicePlay {
                    id: top(0),
                    pair: self.pending_voice_pair,
                }),
                None,
            ),
            0x4c | 0x50 | 0x53 | 0x56 | 0x5a | 0x83 => {
                let channel = match op {
                    0x4c => AudioChannel::Voice,
                    0x50 | 0x53 => AudioChannel::Bgm,
                    0x56 => AudioChannel::Se,
                    0x83 => AudioChannel::Rain,
                    _ => AudioChannel::Environment,
                };
                let percent = top(0);
                (
                    1,
                    (0..=100)
                        .contains(&percent)
                        .then_some(AudioCommand::Volume {
                            channel,
                            percent: percent as u8,
                        }),
                    None,
                )
            }
            0x4d | 0x57 | 0x5b => {
                let channel = match op {
                    0x4d => AudioChannel::Voice,
                    0x57 => AudioChannel::Se,
                    _ => AudioChannel::Environment,
                };
                // Godot Vector2i narrows both source signed64 values to signed32.
                (2, None, Some((channel, [top(1) as i32, top(0) as i32])))
            }
            0x4e | 0x51 => (
                2,
                Some(AudioCommand::BgmPlay {
                    id: top(1),
                    looped: op == 0x4e,
                    option: top(0) != 0,
                }),
                None,
            ),
            0x4f | 0x52 => (
                1,
                Some(AudioCommand::BgmStop {
                    option: top(0) != 0,
                }),
                None,
            ),
            0x54 => (
                1,
                Some(AudioCommand::SeOnce {
                    id: top(0),
                    pair: self.pending_se_pair,
                }),
                None,
            ),
            0x55 => (0, Some(AudioCommand::SeStop), None),
            0x58 => (
                2,
                Some(AudioCommand::EnvironmentPlay {
                    id: top(1),
                    option: top(0) != 0,
                    pair: self.pending_env_pair,
                }),
                None,
            ),
            0x59 => (
                1,
                Some(AudioCommand::EnvironmentStop {
                    option: top(0) != 0,
                }),
                None,
            ),
            0x8a | 0x8c => (
                1,
                Some(AudioCommand::BgmPlay {
                    id: top(0),
                    looped: op == 0x8a,
                    option: true,
                }),
                None,
            ),
            0x8b | 0x8d => (0, Some(AudioCommand::BgmStop { option: true }), None),
            0x8e => (
                1,
                Some(AudioCommand::EnvironmentPlay {
                    id: top(0),
                    option: false,
                    pair: self.pending_env_pair,
                }),
                None,
            ),
            0x8f => (
                0,
                Some(AudioCommand::EnvironmentStop { option: true }),
                None,
            ),
            _ => unreachable!("qualified audio selector"),
        };
        AudioPlan {
            operands,
            command,
            pair,
        }
    }

    pub(super) fn rain_plan(&self, next: i64) -> Option<AudioPlan> {
        (next != self.rain_audio_id).then_some(AudioPlan {
            operands: 0,
            command: Some(AudioCommand::RainPair(next)),
            pair: None,
        })
    }

    pub(super) fn apply(
        &mut self,
        plan: AudioPlan,
        image: &ScriptImage<'_>,
        host: Option<&dyn AudioHost>,
    ) {
        if let Some((channel, pair)) = plan.pair {
            match channel {
                AudioChannel::Voice => self.pending_voice_pair = pair,
                AudioChannel::Se => self.pending_se_pair = pair,
                AudioChannel::Environment => self.pending_env_pair = pair,
                AudioChannel::Bgm | AudioChannel::Rain => {
                    unreachable!("channel placement has no source opcode")
                }
            }
        }
        let Some(command) = plan.command else {
            return;
        };
        match command {
            AudioCommand::VoicePlay { id, .. } => self.pending_voice_id = id,
            AudioCommand::Volume { channel, percent } => match channel {
                AudioChannel::Voice => self.voice_volume_pct = percent,
                AudioChannel::Bgm => self.bgm_volume_pct = percent,
                AudioChannel::Se => self.se_volume_pct = percent,
                AudioChannel::Environment => self.env_volume_pct = percent,
                AudioChannel::Rain => self.rain_volume_pct = percent,
            },
            AudioCommand::BgmPlay { id, looped, .. } => {
                self.looping_bgm_id = if looped { id } else { -1 }
            }
            AudioCommand::BgmStop { .. } => self.looping_bgm_id = -1,
            AudioCommand::EnvironmentPlay { id, pair, .. } => {
                self.active_env_id = id;
                self.active_env_pair = pair;
            }
            AudioCommand::EnvironmentStop { .. } => self.active_env_id = -1,
            AudioCommand::SeOnce { .. } | AudioCommand::SeStop => (),
            AudioCommand::RainPair(id) => self.rain_audio_id = id,
        }
        // The source synchronous signal sees updated state but the placement
        // pair is still present until the corresponding play emission returns.
        host.expect("audio command admitted")
            .command(image, self, command);
        match command {
            AudioCommand::VoicePlay { .. } => self.pending_voice_pair = [0; 2],
            AudioCommand::SeOnce { .. } => self.pending_se_pair = [0; 2],
            AudioCommand::EnvironmentPlay { .. } => self.pending_env_pair = [0; 2],
            _ => (),
        }
    }
}
