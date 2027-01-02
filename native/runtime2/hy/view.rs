//! Retained logical SR stage selection + authored text paint prefix. The
//! caller owns real textures, transitions and surface presentation.
use super::super::{
    calendar::Calendar,
    image::ScriptImage,
    text::{ReadKey, RevealRun, TextBarrier},
};
use super::{
    StageCommand, StageDisposition, StageHost, StageState, Vm,
    session::{Advance, Batch, Services, Session, State, Wait},
    stage::{CalendarNotification, StageCommit, StageNotification},
};
use std::cell::Cell;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StageVariant {
    pub asset: i64,
    pub perspective_rain: bool,
    pub masked_window_rain: bool,
}
/// Exact authored SR selector in HySurfaceRenderer.stage_variant.
pub fn stage_variant(code: i64, hour: u8, place: i64) -> StageVariant {
    let mut asset = if (1000..4000).contains(&code) && code % 1000 < 700 {
        code % 1000
    } else {
        code
    };
    let mut perspective_rain = false;
    let mut masked_window_rain = false;
    if (0..500).contains(&asset) {
        let period = if !(6..19).contains(&hour) {
            2
        } else if hour < 10 {
            3
        } else if hour >= 17 {
            1
        } else {
            0
        };
        asset = asset - asset % 10 + if (1..=3).contains(&place) { 4 } else { 0 } + period;
        let bank = code / 1000;
        perspective_rain = place == 2 && bank == 2;
        masked_window_rain = place == 2 && (0..=1).contains(&bank);
    }
    StageVariant {
        asset,
        perspective_rain,
        masked_window_rain,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StageBank {
    pub bg: i64,
    pub actors: [i64; 3],
    pub variant: Option<StageVariant>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DrawRequest {
    pub generation: u64,
    pub outgoing: StageBank,
    pub incoming: StageBank,
    pub command: StageCommit,
}

/// Renderer-facing retained bank selection. Only a full commit selects a
/// new art variant; clock/place edits and actor-only updates retain it.
/// Logical requests are not GPU submission/completion receipts.
pub struct RetainedView {
    bank: Cell<StageBank>,
    draw: Cell<Option<DrawRequest>>,
}
impl Default for RetainedView {
    fn default() -> Self {
        Self {
            bank: Cell::new(StageBank {
                bg: -2,
                actors: [-1; 3],
                variant: None,
            }),
            draw: Cell::new(None),
        }
    }
}
impl RetainedView {
    pub fn bank(&self) -> StageBank {
        self.bank.get()
    }
    pub fn pending_draw(&self) -> Option<DrawRequest> {
        self.draw.get()
    }
    fn draw_completed(&self, generation: u64) -> bool {
        if !self.draw.get().is_some_and(|r| r.generation == generation) {
            return false;
        }
        self.draw.set(None);
        true
    }
    /// Accept a real renderer's terminal presentation/release receipt only
    /// for the currently owned draw and VM wait. Releasing never consumes
    /// the next draw's request.
    pub fn acknowledge_draw(
        &self,
        session: &mut Session<'_>,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
    ) -> Advance {
        if !matches!(session.state(),State::Waiting(Wait::Stage(w)) if w.generation==generation)
            || !self.draw_completed(generation)
        {
            return Advance::Rejected;
        }
        session.stage_presented(services, budget, generation)
    }
    /// Caller invokes after successful scene load/presentation reset.
    pub fn reset_scene(&self) {
        self.bank.set(Self::default().bank());
        self.draw.set(None);
    }
    pub fn frame<'a>(&self, vm: &'a Vm<'_>, reveal: &RevealClock) -> Option<FramePlan<'a>> {
        let (date, _, _) = vm.calendar()?.snapshot();
        let text = vm.text()?;
        let stage = vm.stage_state();
        let bank = self.bank();
        let variant = (bank.bg == stage.active_bg)
            .then_some(bank.variant)
            .flatten();
        let total_chars = text.message().chars().count();
        let visible_chars = if let Some(run) = text.reveal_run() {
            reveal.visible_for(text.barrier()?, run)?
        } else {
            total_chars
        };
        Some(FramePlan {
            bg: stage.active_bg,
            actors: stage.active_chars,
            variant,
            date: date.parts(),
            weekday: date.weekday(),
            date_enabled: stage.screen_fx1,
            time_enabled: stage.screen_fx2,
            place_label: stage.place_label_id,
            rain_active: stage.rain_active,
            rain_level: stage.rain_level,
            novel: text.novel_mode(),
            message_visible: text.visible(),
            message: text.message(),
            visible_chars,
            waiting_click: matches!(text.barrier(), Some(TextBarrier::Click { .. })),
        })
    }
}
impl StageHost for RetainedView {
    fn accepts(&self, _: &ScriptImage<'_>, _: &StageState, command: &StageCommand) -> bool {
        !matches!(command, StageCommand::Commit(StageCommit::Full { .. }))
            && self.draw.get().is_none()
    }
    fn accepts_at(
        &self,
        _: &ScriptImage<'_>,
        _: &StageState,
        calendar: Option<&Calendar>,
        command: &StageCommand,
    ) -> bool {
        self.draw.get().is_none()
            && (!matches!(command, StageCommand::Commit(StageCommit::Full { .. }))
                || calendar.is_some())
    }
    fn notify(&self, _: &ScriptImage<'_>, _: &StageState, command: StageNotification) {
        if let StageNotification::ActorCommit { chars, .. }
        | StageNotification::ActorShift { chars, .. } = command
        {
            let mut bank = self.bank();
            bank.actors = chars;
            self.bank.set(bank);
        }
    }
    fn commit(
        &self,
        image: &ScriptImage<'_>,
        state: &StageState,
        generation: u64,
        command: StageCommit,
    ) -> StageDisposition {
        self.commit_at(image, state, None, generation, command)
    }
    fn commit_at(
        &self,
        _: &ScriptImage<'_>,
        state: &StageState,
        calendar: Option<&Calendar>,
        generation: u64,
        command: StageCommit,
    ) -> StageDisposition {
        let outgoing = self.bank();
        let incoming = match command {
            StageCommit::Full { bg, chars, .. } => {
                let (_, _, h, _) = calendar
                    .expect("full bank admitted with calendar")
                    .snapshot()
                    .0
                    .parts();
                StageBank {
                    bg,
                    actors: chars,
                    variant: Some(stage_variant(bg, h, state.place_id)),
                }
            }
            StageCommit::ActorBank { chars, .. } => StageBank {
                actors: chars,
                ..outgoing
            },
        };
        self.bank.set(incoming);
        self.draw.set(Some(DrawRequest {
            generation,
            outgoing,
            incoming,
            command,
        }));
        // A real renderer must acknowledge the exact request after terminal
        // presentation/release. This does not claim source-specific fades.
        StageDisposition::AwaitPresentation
    }
    fn accepts_calendar(&self, _: &ScriptImage<'_>, _: &Calendar, _: CalendarNotification) -> bool {
        true
    }
    fn calendar_changed(&self, _: &ScriptImage<'_>, _: &Calendar, _: CalendarNotification) {}
}

#[derive(Debug, PartialEq, Eq)]
pub struct FramePlan<'a> {
    pub bg: i64,
    pub actors: [i64; 3],
    pub variant: Option<StageVariant>,
    pub date: (u8, u8, u8, u8),
    pub weekday: i64,
    pub date_enabled: bool,
    pub time_enabled: bool,
    pub place_label: i64,
    pub rain_active: bool,
    pub rain_level: i64,
    pub novel: bool,
    pub message_visible: bool,
    pub message: &'a str,
    pub visible_chars: usize,
    pub waiting_click: bool,
}

/// Source 427549/436178 delay units, with user scaling of the interval.
pub fn reveal_interval(speed: i64, protected: bool, user_delay: i64) -> i64 {
    if speed <= 0 {
        return 0;
    }
    let interval = 30000 / speed;
    if protected || interval <= 0 {
        return interval;
    }
    let percent = user_delay.clamp(0, 100);
    if percent == 0 {
        0
    } else {
        (interval * percent / 100).max(1)
    }
}

/// Owner-latched logical prefix; no automatic VM dispatch or read marks.
/// The production renderer acknowledges the painted prefix separately.
#[derive(Default)]
pub struct RevealClock {
    active: Option<(u64, RevealRun, i64, f64)>,
}
impl RevealClock {
    pub fn bind(&mut self, vm: &Vm<'_>, user_delay: i64, skip_requested: bool) -> bool {
        let Some(text) = vm.text() else { return false };
        let Some(TextBarrier::Reveal(g)) = text.barrier() else {
            return false;
        };
        let Some(run) = text.reveal_run() else {
            return false;
        };
        if self.active.is_some_and(|(old, ..)| old == g) {
            return false;
        }
        let interval = reveal_interval(text.speed(), text.dispatch_override(), user_delay);
        let visible = if interval == 0
            || run.instant_prefix
            || (text.dispatch_override() && skip_requested)
        {
            run.total_chars
        } else {
            run.start_chars
        };
        self.active = Some((g, run, interval, visible as f64));
        true
    }
    pub fn advance(&mut self, generation: u64, delta: f64) -> bool {
        if !delta.is_finite() || delta < 0.0 {
            return false;
        }
        let Some((g, run, interval, visible)) = &mut self.active else {
            return false;
        };
        if *g != generation {
            return false;
        }
        let next = if *interval == 0 {
            run.total_chars as f64
        } else {
            let next = *visible + delta * 3000.0 / *interval as f64;
            let cell = next.ceil();
            if delta > 0.0 && cell - next <= 1e-9 {
                cell
            } else {
                next
            }
        };
        *visible = next.min(run.total_chars as f64);
        true
    }
    pub fn fill(&mut self, generation: u64) -> bool {
        let Some((g, run, _, visible)) = &mut self.active else {
            return false;
        };
        if *g != generation {
            return false;
        }
        *visible = run.total_chars as f64;
        true
    }
    pub fn complete(&self, generation: u64) -> bool {
        self.active.is_some_and(|(g, run, _, visible)| {
            g == generation && visible >= run.total_chars as f64
        })
    }
    /// Actual paint acknowledgement; a clock reaching the last glyph is
    /// necessary but never by itself a rendered/presented frame.
    pub fn acknowledge_paint(
        &self,
        session: &mut Session<'_>,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        mark_read: impl FnOnce(ReadKey),
    ) -> Option<Batch> {
        if !self.complete(generation) {
            return None;
        }
        session.reveal_presented(services, budget, generation, mark_read)
    }
    fn visible_for(&self, wait: TextBarrier, run: RevealRun) -> Option<usize> {
        let TextBarrier::Reveal(g) = wait else {
            return None;
        };
        self.active
            .filter(|(owner, stored, ..)| *owner == g && *stored == run)
            .map(|(_, _, _, visible)| visible as usize)
    }
    pub fn reset(&mut self) {
        self.active = None;
    }
}
