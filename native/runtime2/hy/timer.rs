//! Authored 0x48 wait admission and the ordinary 30-Hz host timer delivery.
//! No wall clock, automatic frame advance or rendering.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimerMode {
    Analysis,
    Hosted,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimerPhase {
    Idle,
    Analysis,
    Hosted,
    Released,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TimerSnapshot {
    pub generation: u64,
    pub phase: TimerPhase,
    pub remaining_ms: i64,
    pub pause_ticks: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimerAdvance {
    Rejected,
    NoTick,
    Waiting,
    Released,
    Resume,
}

/// Shared exact ordinary AVG nonzero-delivery accumulator.
pub(crate) fn delivery_ticks(elapsed: &mut f64, delta_seconds: f64) -> Option<i64> {
    if !delta_seconds.is_finite() || delta_seconds < 0.0 {
        return None;
    }
    let accumulated = *elapsed + delta_seconds * 30.0;
    let whole = (accumulated + 0.000001).floor();
    if !whole.is_finite() || whole < 0.0 || whole >= 9223372036854775808.0 {
        return None;
    }
    let ticks = whole as i64;
    *elapsed = accumulated - ticks as f64;
    Some(ticks)
}

pub(super) struct Timer {
    mode: TimerMode,
    state: TimerSnapshot,
    elapsed: f64,
}

impl Timer {
    pub(super) fn new() -> Self {
        Self {
            mode: TimerMode::Analysis,
            state: TimerSnapshot {
                generation: 0,
                phase: TimerPhase::Idle,
                remaining_ms: 0,
                pause_ticks: 0,
            },
            elapsed: 0.0,
        }
    }

    pub(super) fn set_mode(&mut self, mode: TimerMode) {
        assert!(!self.blocked());
        self.mode = mode;
    }

    pub(super) fn snapshot(&self) -> TimerSnapshot {
        self.state
    }
    pub(super) fn blocked(&self) -> bool {
        self.state.phase != TimerPhase::Idle
    }
    pub(super) fn can_start(&self) -> bool {
        self.state.generation != u64::MAX
    }

    pub(super) fn start(&mut self, ms: i64) {
        assert!(!self.blocked() && self.can_start());
        self.state.generation += 1;
        self.state.remaining_ms = ms.max(0);
        self.elapsed = 0.0;
        if self.mode == TimerMode::Hosted {
            // Source multiplies signed GDScript int, divides toward zero,
            // then admits one tick even for zero or negative authored waits.
            self.state.pause_ticks = (ms.wrapping_mul(30) / 1000).max(1);
            self.state.phase = TimerPhase::Hosted;
        } else {
            self.state.phase = if self.state.remaining_ms > 0 {
                TimerPhase::Analysis
            } else {
                TimerPhase::Idle
            };
        }
    }

    pub(super) fn reset(&mut self) {
        self.state.phase = TimerPhase::Idle;
        self.state.remaining_ms = 0;
        self.state.pause_ticks = 0;
        self.elapsed = 0.0;
    }

    pub(super) fn tick_ms(&mut self, generation: u64, delta_ms: i64) -> bool {
        if self.state.phase != TimerPhase::Analysis || generation != self.state.generation {
            return false;
        }
        // Legacy tick_wait accepts a signed integer; preserve wrapping
        // subtraction and zero clamp, including its negative analysis input.
        self.state.remaining_ms = self.state.remaining_ms.wrapping_sub(delta_ms).max(0);
        if self.state.remaining_ms == 0 {
            self.state.phase = TimerPhase::Idle;
        }
        true
    }

    pub(super) fn advance(
        &mut self,
        generation: u64,
        delta_seconds: f64,
        skipping: bool,
    ) -> TimerAdvance {
        if !matches!(self.state.phase, TimerPhase::Hosted | TimerPhase::Released)
            || generation != self.state.generation
            || !delta_seconds.is_finite()
            || delta_seconds < 0.0
        {
            return TimerAdvance::Rejected;
        }
        let Some(ticks) = delivery_ticks(&mut self.elapsed, delta_seconds) else {
            return TimerAdvance::Rejected;
        };
        if ticks == 0 {
            return TimerAdvance::NoTick;
        }
        if self.state.phase == TimerPhase::Released {
            self.state.phase = TimerPhase::Idle;
            return TimerAdvance::Resume;
        }
        self.state.pause_ticks -= ticks;
        self.state.remaining_ms = (((self.state.pause_ticks as f64 - self.elapsed) * 1000.0 / 30.0
            - 0.000001)
            .ceil() as i64)
            .max(0);
        if self.state.pause_ticks < 0 || skipping {
            self.state.remaining_ms = 0;
            self.state.phase = TimerPhase::Released;
            TimerAdvance::Released
        } else {
            TimerAdvance::Waiting
        }
    }
}
