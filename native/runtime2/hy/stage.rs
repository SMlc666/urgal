//! Authored stage/actor opcode state and synchronous host commands only.
use super::super::{calendar::Calendar, image::ScriptImage};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StageState {
    pub pending_bg: i64,
    pub active_bg: i64,
    pub pending_chars: [i64; 3],
    pub active_chars: [i64; 3],
    pub shift_mode: i64,
    pub rain_active: bool,
    pub rain_level: i64,
    pub rain_intensity: i64,
    pub place_id: i64,
    pub place_label_id: i64,
    pub screen_fx1: bool,
    pub screen_fx2: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CalendarPanel {
    Date,
    Time,
}

/// Calendar signals are emitted even when the authored value is unchanged.
/// The host receives the final calendar, including clamped date and fraction.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CalendarNotification {
    DateSet { month: u8, day: u8 },
    TimeSet { hour: u8, minute: u8 },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StageNotification {
    BackgroundSet(i64),
    BackgroundBlack,
    BackgroundWhite,
    ActorSet {
        id: i64,
        slot: i64,
    },
    ActorClear {
        slot: i64,
    },
    ActorCommit {
        mode: i64,
        chars: [i64; 3],
    },
    RainLevel(i64),
    RainOn(i64),
    RainOff,
    PlaceLabel(i64),
    PlaceSet(i64),
    RainIntensity {
        intensity: i64,
        tier: i64,
    },
    ActorShift {
        direction: i64,
        chars: [i64; 3],
    },
    ScreenFx {
        panel: CalendarPanel,
        enabled: bool,
        immediate: bool,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StageCommit {
    Full {
        bg: i64,
        chars: [i64; 3],
        transition: i64,
        move_mode: i64,
        full_bank: bool,
    },
    ActorBank {
        chars: [i64; 3],
        move_mode: i64,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StageCommand {
    Notify(StageNotification),
    Commit(StageCommit),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StageDisposition {
    Immediate,
    AwaitPresentation,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StageWait {
    pub generation: u64,
    pub commit: StageCommit,
}

/// Source VM signal controller. Renderer/profile owns actual resource and
/// transition policy, and may return AwaitPresentation for a commit.
/// An ordinary hosted actor-bank motion must await its real completion.
/// A neutral analysis observer may return Immediate. No pixel generation.
pub trait StageHost {
    fn accepts(&self, image: &ScriptImage<'_>, state: &StageState, command: &StageCommand) -> bool;
    fn notify(&self, image: &ScriptImage<'_>, state: &StageState, command: StageNotification);
    fn commit(
        &self,
        image: &ScriptImage<'_>,
        state: &StageState,
        generation: u64,
        command: StageCommit,
    ) -> StageDisposition;
    /// Full-stage asset selection uses the currently committed authored
    /// clock, even when TEXT/WAIT advanced it without a DATE_SET signal.
    fn accepts_at(
        &self,
        image: &ScriptImage<'_>,
        state: &StageState,
        _calendar: Option<&Calendar>,
        command: &StageCommand,
    ) -> bool {
        self.accepts(image, state, command)
    }
    fn commit_at(
        &self,
        image: &ScriptImage<'_>,
        state: &StageState,
        _calendar: Option<&Calendar>,
        generation: u64,
        command: StageCommit,
    ) -> StageDisposition {
        self.commit(image, state, generation, command)
    }
    /// Pure calendar analysis does not need a stage host. When one is
    /// supplied, calendar display signals require explicit host admission.
    fn accepts_calendar(
        &self,
        _image: &ScriptImage<'_>,
        _calendar: &Calendar,
        _command: CalendarNotification,
    ) -> bool {
        false
    }
    fn calendar_changed(
        &self,
        _image: &ScriptImage<'_>,
        _calendar: &Calendar,
        _command: CalendarNotification,
    ) {
        unreachable!("unadmitted calendar display host")
    }
    /// Map is a separate host screen, not an ordinary stage commit.
    fn accepts_map(&self, _image: &ScriptImage<'_>, _wait: &MapWait) -> bool {
        false
    }
    fn map_requested(&self, _image: &ScriptImage<'_>, _wait: MapWait) {
        unreachable!("unadmitted map host")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MapWait {
    pub generation: u64,
    pub script_id: u32,
    pub site: i64,
    pub mask: u16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MapState {
    pub enabled: [bool; 16],
}
impl MapState {
    pub(super) fn new() -> Self {
        Self {
            enabled: [false; 16],
        }
    }
    pub fn effective_mask(&self) -> u16 {
        let mask = self.enabled[..10]
            .iter()
            .enumerate()
            .fold(0, |mask, (i, enabled)| {
                mask | if *enabled { 1u16 << i } else { 0 }
            });
        if mask == 0 { 1 } else { mask }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Emission {
    pub(super) state: StageState,
    pub(super) command: StageCommand,
}

pub(super) struct StagePlan {
    pub(super) operands: usize,
    pub(super) events: [Option<Emission>; 2],
    pub(super) final_state: StageState,
}

impl StagePlan {
    pub(super) fn rain_recheck(&self) -> bool {
        self.events.iter().flatten().any(|e| {
            matches!(
                e.command,
                StageCommand::Commit(StageCommit::Full { .. })
                    | StageCommand::Notify(StageNotification::RainIntensity { .. })
            )
        })
    }
    pub(super) fn commits(&self) -> bool {
        self.events
            .iter()
            .flatten()
            .any(|event| matches!(event.command, StageCommand::Commit(_)))
    }
}

impl StageState {
    pub(super) fn new() -> Self {
        Self {
            pending_bg: -1,
            active_bg: -1,
            pending_chars: [-1; 3],
            active_chars: [-1; 3],
            shift_mode: 0,
            rain_active: false,
            rain_level: 0,
            rain_intensity: 100,
            place_id: 0,
            place_label_id: 0,
            screen_fx1: true,
            screen_fx2: true,
        }
    }

    pub fn rain_tier(&self) -> i64 {
        (self.rain_intensity / 50).clamp(0, 4)
    }

    pub(super) fn rain_pair(&self, previous: i64) -> i64 {
        if self.place_id != 2 {
            return -1;
        }
        if self.active_bg < 0 || self.active_bg % 1000 >= 998 {
            if previous >= 0 {
                self.rain_tier() + if previous >= 5 { 5 } else { 0 }
            } else {
                -1
            }
        } else {
            self.rain_tier() + if self.active_bg / 1000 == 1 { 5 } else { 0 }
        }
    }

    fn set_weather(&mut self, value: i64) -> StageNotification {
        self.rain_intensity = value.clamp(0, 255);
        self.rain_level = self.rain_tier();
        StageNotification::RainIntensity {
            intensity: self.rain_intensity,
            tier: self.rain_level,
        }
    }

    fn actor(&mut self, id: i64, slot: i64) {
        if !(0..3).contains(&slot) {
            return;
        }
        let slot = slot as usize;
        let chars = &mut self.pending_chars;
        if id >= 0 {
            if slot == 0 && chars[0] < 0 && chars[1] >= 0 && chars[2] < 0 {
                if self.shift_mode == 0 {
                    self.shift_mode = 2;
                } else if self.shift_mode == 1 {
                    self.shift_mode = 0;
                }
                chars[2] = chars[1];
                chars[1] = -1;
                chars[0] = id;
                return;
            }
            if slot == 2 && chars[0] < 0 && chars[1] >= 0 && chars[2] < 0 {
                if self.shift_mode == 0 {
                    self.shift_mode = 1;
                } else if self.shift_mode == 2 {
                    self.shift_mode = 0;
                }
                chars[0] = chars[1];
                chars[1] = -1;
                chars[2] = id;
                return;
            }
            self.shift_mode = 0;
            chars[slot] = id;
            return;
        }
        if slot != 1 && chars[0] >= 0 && chars[1] < 0 && chars[2] >= 0 {
            let movement = if slot == 0 { 1 } else { 2 };
            if self.shift_mode == 0 {
                self.shift_mode = movement;
            } else if self.shift_mode == 3 - movement {
                self.shift_mode = 0;
            }
            *chars = [-1, chars[2 - slot], -1];
            return;
        }
        self.shift_mode = 0;
        chars[slot] = -1;
    }

    fn full_commit(&mut self, transition: i64, move_records: bool) -> StageCommit {
        self.active_bg = self.pending_bg;
        self.active_chars = self.pending_chars;
        let movement = if move_records { self.shift_mode } else { 0 };
        self.shift_mode = 0;
        StageCommit::Full {
            bg: self.active_bg,
            chars: self.active_chars,
            transition,
            move_mode: movement,
            full_bank: !move_records,
        }
    }

    fn actor_commit(&mut self, selector: i64) -> StageCommit {
        if selector == 2 {
            self.active_chars = self.pending_chars;
            let movement = self.shift_mode;
            self.shift_mode = 0;
            StageCommit::ActorBank {
                chars: self.active_chars,
                move_mode: movement,
            }
        } else {
            self.full_commit(
                if selector == 1 { 2 } else { selector },
                selector != 0 && selector != 1,
            )
        }
    }

    pub(super) fn plan(&self, op: u16, stack: &[i64]) -> StagePlan {
        let top = |n| stack.iter().rev().nth(n).copied().unwrap_or(0);
        let mut state = *self;
        let mut events = [None; 2];
        let mut count = 0;
        let mut emit = |state: StageState, command: StageCommand| {
            events[count] = Some(Emission { state, command });
            count += 1;
        };
        use StageCommand::{Commit, Notify};
        use StageNotification as N;
        let operands = match op {
            0x5c | 0x5d | 0x5e | 0x62 | 0x63 | 0x64 => {
                let immediate = matches!(op, 0x62..=0x64);
                let (bg, notice, base) = match op {
                    0x5c | 0x62 => {
                        let bg = top(usize::from(immediate));
                        (bg, N::BackgroundSet(bg), 1)
                    }
                    0x5d | 0x63 => (-2, N::BackgroundBlack, 0),
                    _ => (-3, N::BackgroundWhite, 0),
                };
                state.pending_bg = bg;
                emit(state, Notify(notice));
                if immediate {
                    let command = state.full_commit(top(0), false);
                    emit(state, Commit(command));
                }
                base + usize::from(immediate)
            }
            0x5f | 0x60 | 0x65 | 0x66 => {
                let immediate = matches!(op, 0x65 | 0x66);
                let offset = usize::from(immediate);
                let slot = top(offset);
                let (id, notice, base) = if matches!(op, 0x5f | 0x65) {
                    let id = top(offset + 1);
                    (id, N::ActorSet { id, slot }, 2)
                } else {
                    (-1, N::ActorClear { slot }, 1)
                };
                state.actor(id, slot);
                emit(state, Notify(notice));
                if immediate {
                    let command = state.actor_commit(top(0));
                    emit(state, Commit(command));
                }
                base + offset
            }
            0x61 => {
                let command = state.full_commit(top(0), false);
                emit(state, Commit(command));
                1
            }
            0x67 | 0x68 => {
                state.shift_mode = if op == 0x67 { 3 } else { 4 };
                if op == 0x68 {
                    state.pending_chars = [-1; 3];
                }
                state.active_chars = state.pending_chars;
                emit(
                    state,
                    Notify(N::ActorCommit {
                        mode: state.shift_mode,
                        chars: state.active_chars,
                    }),
                );
                state.shift_mode = 0;
                0
            }
            0x69 => {
                state.rain_level = top(0);
                emit(state, Notify(N::RainLevel(top(0))));
                1
            }
            0x6a => {
                state.rain_active = true;
                emit(state, Notify(N::RainOn(state.rain_level)));
                0
            }
            0x6b => {
                state.rain_active = false;
                emit(state, Notify(N::RainOff));
                0
            }
            0x6c => {
                state.place_label_id = top(0);
                emit(state, Notify(N::PlaceLabel(top(0))));
                1
            }
            0x76 => {
                let value = top(0);
                if (0..=5).contains(&value) {
                    state.place_id = value;
                    emit(state, Notify(N::PlaceSet(value)));
                }
                1
            }
            0x84 | 0x85 => {
                let direction = if op == 0x84 { 1 } else { -1 };
                let chars = state.pending_chars;
                state.pending_chars = if direction > 0 {
                    [-1, chars[0], chars[1]]
                } else {
                    [chars[1], chars[2], -1]
                };
                state.active_chars = state.pending_chars;
                emit(
                    state,
                    Notify(N::ActorShift {
                        direction,
                        chars: state.active_chars,
                    }),
                );
                state.shift_mode = 0;
                0
            }
            0x86..=0x89 => {
                let immediate = top(0) != 0;
                let enabled = matches!(op, 0x86 | 0x88);
                let (panel, field) = if op <= 0x87 {
                    (CalendarPanel::Date, &mut state.screen_fx1)
                } else {
                    (CalendarPanel::Time, &mut state.screen_fx2)
                };
                if *field != enabled {
                    *field = enabled;
                    emit(
                        state,
                        Notify(N::ScreenFx {
                            panel,
                            enabled,
                            immediate,
                        }),
                    );
                }
                1
            }
            0x91 | 0x93 | 0x95..=0x98 => {
                let amount = top(0);
                let value = match op {
                    0x91 => Some(amount),
                    0x93 => (0..4).contains(&amount).then_some(amount.wrapping_mul(50)),
                    0x95 => Some(state.rain_intensity.wrapping_add(amount)),
                    0x96 => Some(state.rain_intensity.wrapping_sub(amount)),
                    0x97 if amount >= 0 => Some(if state.rain_tier() == 4 {
                        255
                    } else {
                        state
                            .rain_intensity
                            .wrapping_add(amount)
                            .max((state.rain_tier() + 1) * 50)
                    }),
                    0x98 if amount >= 0 => Some(if state.rain_tier() == 0 {
                        0
                    } else {
                        state
                            .rain_intensity
                            .wrapping_sub(amount)
                            .min(state.rain_tier() * 50 - 1)
                    }),
                    _ => None,
                };
                if let Some(value) = value {
                    let notice = state.set_weather(value);
                    emit(state, Notify(notice));
                }
                1
            }
            _ => unreachable!("qualified stage selector"),
        };
        StagePlan {
            operands,
            events,
            final_state: state,
        }
    }
}
